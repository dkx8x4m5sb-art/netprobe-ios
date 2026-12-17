import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' hide Summary;

import 'clock.dart';
import 'device_info.dart';
import 'errors.dart';
import 'metrics.dart';
import 'models.dart';
import 'speed_node.dart';
import 'transports/lan_client_transport.dart';
import 'transports/lan_server_transport.dart';
import 'transports/loopback_transport.dart';
import 'transports/outbound_transport.dart';
import 'transports/transport.dart';

enum ProbePhase { idle, preparing, running, finished, failed }

/// 进程 CPU 时间（Android/Linux 读 `/proc/self/stat`，等价于 iOS 的 task_thread_times_info）。
class ProcessCPU {
  ProcessCPU._();

  static double totalSeconds() {
    try {
      final stat = File('/proc/self/stat').readAsStringSync();
      final close = stat.lastIndexOf(')');
      if (close < 0) return 0;
      final rest = stat.substring(close + 2).trim().split(RegExp(r'\s+'));
      // rest[0] 是 state（字段 3）；utime 为字段 14 → rest[11]，stime → rest[12]
      if (rest.length < 13) return 0;
      final utime = double.tryParse(rest[11]) ?? 0;
      final stime = double.tryParse(rest[12]) ?? 0;
      // Android bionic 的 CLK_TCK 固定为 100
      return (utime + stime) / 100.0;
    } catch (_) {
      return 0;
    }
  }
}

/// 测速引擎：驱动任一 [TrafficTransport]，固定 100 ms 采样，
/// 按用户设定的刷新间隔推送实时读数，结束后生成并保存 [RunResult]。
class ProbeEngine extends ChangeNotifier {
  ProbePhase phase = ProbePhase.idle;
  final List<Sample> _samples = [];
  double elapsed = 0;
  double currentBps = 0;
  int totalBytes = 0;
  double cpuPercent = 0;
  double? liveLoss;
  double? liveJitter;
  bool liveIsSenderSide = false;
  RunResult? result;
  String? errorText;
  String statusText = '';
  TestConfig? runningConfig;

  /// 外网模式下实际使用的节点，结果里要带上
  SpeedNode? activeNode;

  TrafficTransport? _transport;
  bool _cancelRequested = false;
  int _runToken = 0;
  bool _disposed = false;

  List<Sample> get samples => List.unmodifiable(_samples);

  double get progress {
    final c = runningConfig;
    if (c == null || c.durationSeconds <= 0) return 0;
    final p = elapsed / c.durationSeconds;
    return p < 0 ? 0 : (p > 1 ? 1 : p);
  }

  double get peakBps {
    var m = 0.0;
    for (final s in _samples) {
      if (s.bps > m) m = s.bps;
    }
    return m;
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _runToken++;
    _cancelRequested = true;
    _transport?.cleanup();
    _transport = null;
    super.dispose();
  }

  void reset() {
    _runToken++;
    _cancelRequested = false;
    _transport?.cleanup();
    _transport = null;
    phase = ProbePhase.idle;
    _samples.clear();
    elapsed = 0;
    currentBps = 0;
    totalBytes = 0;
    cpuPercent = 0;
    liveLoss = null;
    liveJitter = null;
    result = null;
    errorText = null;
    statusText = '';
    runningConfig = null;
    activeNode = null;
    _emit();
  }

  void cancel() {
    _cancelRequested = true;
  }

  Future<void> start(TestConfig config, {SpeedNode? node}) async {
    if (phase == ProbePhase.preparing || phase == ProbePhase.running) return;
    reset();
    final token = ++_runToken;
    runningConfig = config;
    liveIsSenderSide =
        config.mode != TestMode.loopback &&
        config.effectiveDirection == Direction.upload;

    final TrafficTransport t;
    switch (config.mode) {
      case TestMode.outbound:
        if (node == null) {
          errorText = '没有可用的测速节点，请先在设置里检查节点列表';
          phase = ProbePhase.failed;
          _emit();
          return;
        }
        activeNode = node;
        t = OutboundTransport(config: config, node: node);
      case TestMode.loopback:
        t = LoopbackTransport(config: config);
      case TestMode.lanClient:
        t = LANClientTransport(config: config);
      case TestMode.lanServer:
        t = LANServerTransport(config: config);
    }
    _transport = t;
    _emit();
    await _run(config, t, token);
  }

  Future<void> _run(
      TestConfig config, TrafficTransport t, int token) async {
    final cpuStart = ProcessCPU.totalSeconds();
    phase = ProbePhase.preparing;
    switch (config.mode) {
      case TestMode.lanServer:
        statusText = '等待对端连入…';
      case TestMode.outbound:
        statusText = activeNode != null ? '连接 ${activeNode!.name}…' : '连接节点…';
      default:
        statusText = '建立连接…';
    }
    _emit();

    try {
      await t.prepare();
      if (token != _runToken) {
        t.cleanup();
        return;
      }
      t.beginTraffic();
    } catch (e) {
      if (token != _runToken) return;
      errorText = e is ProbeException ? e.message : e.toString();
      phase = ProbePhase.failed;
      t.cleanup();
      _emit();
      return;
    }

    if (_cancelRequested || token != _runToken) {
      await t.endTraffic();
      t.cleanup();
      if (token == _runToken) {
        phase = ProbePhase.idle;
        _emit();
      }
      return;
    }

    phase = ProbePhase.running;
    statusText = '';
    _emit();

    final startUs = MonoClock.nowUs();
    final durationUs = (config.durationSeconds * 1000000).round();
    final deadlineUs = startUs + durationUs;

    var lastBytes = 0;
    var lastUs = startUs;
    var index = 0;
    var lastPublish = -1e18;
    // 采样固定 100 ms，读数按用户设定的间隔推送；
    // 数字变化太密时滚动动画会互相打断，看起来就是一片糊影。
    final publishInterval =
        (config.displayIntervalMs < 50 ? 50 : config.displayIntervalMs) / 1000.0;

    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (token != _runToken) return;

      final nowUs = MonoClock.nowUs();
      final bytes = t.liveBytes;
      final deltaBytes = bytes > lastBytes ? bytes - lastBytes : 0;
      final dt = MonoClock.deltaSeconds(lastUs, nowUs);
      final bps = dt > 0 ? deltaBytes * 8 / dt : 0.0;

      lastBytes = bytes;
      lastUs = nowUs;

      elapsed = MonoClock.deltaSeconds(startUs, nowUs);
      if (elapsed - lastPublish >= publishInterval) {
        currentBps = bps;
        lastPublish = elapsed;
      }
      totalBytes = bytes;
      _samples.add(Sample(index: index, t: elapsed, bps: bps));
      index++;

      final r = t.udpReport;
      if (r != null) {
        liveLoss = r.expected > 0 ? r.lossPercent : null;
        liveJitter = r.expected > 0 ? r.jitterMs : null;
      }

      _emit();
      if (_cancelRequested || nowUs >= deadlineUs) break;
    }

    final measuredSeconds =
        math.max(0.05, MonoClock.deltaSeconds(startUs, MonoClock.nowUs()));
    statusText = '收尾…';
    _emit();

    await t.endTraffic();
    if (token != _runToken) {
      t.cleanup();
      return;
    }

    final authoritative = t.finalBytes;
    final udp = t.udpReport;
    final quality = t.quality;
    final rttSamples = await t.measureRTT(20);
    if (token != _runToken) {
      t.cleanup();
      return;
    }
    final cpuSeconds = ProcessCPU.totalSeconds() - cpuStart;

    final atReceiver = config.receiverIsLocal;
    final summary = _buildSummary(
        config, List<Sample>.from(_samples), authoritative, measuredSeconds,
        atReceiver);

    // 热状态与省电模式在测试结束时读取，反映的是这轮测试的负载条件
    await DeviceInfo.refresh();

    final node = activeNode;
    final outbound = config.mode.isOutbound;
    final result = RunResult(
      config: config,
      totalBytes: authoritative,
      measuredSeconds: measuredSeconds,
      summary: summary,
      samples: List<Sample>.from(_samples),
      cpuPercent: measuredSeconds > 0
          ? ((cpuSeconds / measuredSeconds * 100).clamp(0.0, 800.0))
          : 0,
      rtt: rttSamples != null ? RoundTripStats.fromSamples(rttSamples) : null,
      udp: (udp != null && udp.expected > 0) ? udp.toCodable() : null,
      measuredAtReceiver: atReceiver,
      thermalState: DeviceInfo.thermalState,
      lowPowerMode: DeviceInfo.lowPowerMode,
      deviceModel: DeviceInfo.deviceModel,
      osVersion: DeviceInfo.osVersion,
      appVersion: '1.0.0',
      note: _noteText(config, atReceiver),
      nodeID: outbound ? node?.id : null,
      nodeName: outbound ? node?.name : null,
      nodeCarrier: outbound ? node?.carrier : null,
      connectMs: quality?.connectMs,
      probeLossPercent: quality?.lossPercent,
    );

    this.result = result;
    totalBytes = authoritative;
    cpuPercent = result.cpuPercent;
    phase = ProbePhase.finished;
    statusText = '';
    _emit();

    t.cleanup();
    _transport = null;
  }

  String? _noteText(TestConfig config, bool atReceiver) {
    if (atReceiver) return null;
    if (config.mode.isOutbound) {
      return '上行按本机已发出字节统计，可能含少量尚在发送缓冲中的数据';
    }
    return '上行方向由对端统计，本机曲线为发送侧参考值';
  }

  Summary _buildSummary(TestConfig config, List<Sample> samples,
      int totalBytes, double seconds, bool atReceiver) {
    final warm = math.min(
        math.max(0.0, config.warmupSeconds), seconds * 0.5);
    var window = samples.where((s) => s.t >= warm).toList();
    if (window.isEmpty) window = samples;
    final values = window.map((s) => s.bps).toList();

    final overall = seconds > 0 ? totalBytes * 8 / seconds : 0.0;
    var vmax = 0.0;
    for (final v in values) {
      if (v > vmax) vmax = v;
    }

    if (atReceiver) {
      return Summary(
        avgBps: overall,
        medianBps: Stats.median(values),
        p95Bps: Stats.percentile(values, 0.95),
        peakBps: vmax,
        steadyBps: Stats.mean(values),
      );
    }

    // 发送侧无法给出可信的瞬时曲线，统一用对端回传的全程平均，
    // 避免把「写进内核缓冲」当成已上链路
    final peak = vmax > overall ? vmax : overall;
    return Summary(
      avgBps: overall,
      medianBps: overall,
      p95Bps: peak,
      peakBps: peak,
      steadyBps: overall,
    );
  }
}
