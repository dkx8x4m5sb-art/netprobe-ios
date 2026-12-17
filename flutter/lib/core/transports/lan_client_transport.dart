import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../clock.dart';
import '../errors.dart';
import '../models.dart';
import 'control_channel.dart';
import 'net_ops.dart';
import 'transport.dart';
import 'udp.dart';

/// LAN 客户端模式：由本机发起全部连接，对端只负责监听。
/// 这样不需要反向拨号，NAT 后面也能用。
class LANClientTransport extends TrafficTransport {
  LANClientTransport({required this.config});

  final TestConfig config;
  final Counter _recvCounter = Counter();
  final Counter _sentCounter = Counter();
  final UDPReportBox _udpBox = UDPReportBox();
  bool _stopped = false;

  ControlChannel? _control;
  final List<Socket> _dataSockets = [];
  final List<Future<void>> _sends = [];
  int _dataPort = 0;
  int _udpPort = 0;
  RawDatagramSocket? _udp;
  InternetAddress? _udpDest;
  StreamSubscription<RawSocketEvent>? _udpSub;
  int? _authoritativeBytes;
  UDPReport? _authoritativeUDP;

  @override
  int get liveBytes => config.effectiveDirection == Direction.upload
      ? _sentCounter.value
      : _recvCounter.value;

  @override
  int get finalBytes => _authoritativeBytes ?? liveBytes;

  @override
  bool get liveIsSenderSide => config.effectiveDirection == Direction.upload;

  @override
  UDPReport? get udpReport {
    if (config.transport != Transport.udp) return null;
    return _authoritativeUDP ?? _udpBox.snapshot;
  }

  static Future<InternetAddress?> _resolve(String host) async {
    final parsed = InternetAddress.tryParse(host);
    if (parsed != null) return parsed;
    try {
      final list = await InternetAddress.lookup(host);
      for (final a in list) {
        if (a.type == InternetAddressType.IPv4) return a;
      }
      return list.isEmpty ? null : list.first;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> prepare() async {
    final Socket sock;
    try {
      sock = await Socket.connect(config.host, config.port,
          timeout: const Duration(seconds: 5));
    } catch (e) {
      throw ProbeException('连接失败：$e');
    }
    final ch = ControlChannel(sock);
    _control = ch;

    ch.send({'cmd': 'hello', 'v': 1});
    final ready = await ch.waitFor('ready', const Duration(seconds: 6));
    if (ready == null) {
      throw const ProbeException('对端未返回 ready，请确认已运行 peer_server.py');
    }
    _dataPort = (ready['dataPort'] as num?)?.toInt() ?? 0;
    _udpPort = (ready['udpPort'] as num?)?.toInt() ?? 0;

    ch.send({
      'cmd': 'config',
      'v': 1,
      'transport': config.transport.name,
      'direction': config.effectiveDirection.name,
      'streams': config.streams,
      'block': config.blockSize,
      'durationMs': (config.durationSeconds * 1000).round(),
      'udpRateBps': config.effectiveUDPRate,
      'udpPacket': config.udpPacketSize,
      'tcpNoDelay': config.tcpNoDelay,
      'sndBuf': config.sendBufferBytes,
      'rcvBuf': config.recvBufferBytes,
      'warmupMs': (config.warmupSeconds * 1000).round(),
    });

    final ack = await ch.waitFor('ok', const Duration(seconds: 6));
    if (ack == null) throw const ProbeException('对端未确认配置');
    if (ack['ok'] == false) {
      throw ProbeException(
          (ack['message'] as String?) ?? '对端拒绝该配置');
    }

    if (config.transport == Transport.tcp) {
      if (_dataPort <= 0) {
        throw const ProbeException('对端未提供 dataPort');
      }
      final streams = config.streams < 1 ? 1 : config.streams;
      for (var i = 0; i < streams; i++) {
        try {
          _dataSockets.add(await Socket.connect(config.host, _dataPort,
              timeout: const Duration(seconds: 5)));
        } catch (e) {
          throw ProbeException('数据连接失败：$e');
        }
      }
    } else {
      if (_udpPort <= 0) {
        throw const ProbeException('对端未提供 udpPort');
      }
      final dest = await _resolve(config.host);
      if (dest == null) throw ProbeException('地址无法解析：${config.host}');
      _udpDest = dest;
      final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _udp = s;
      _udpSub = s.listen((ev) {
        if (ev == RawSocketEvent.read) udpDrain(s, _onDatagram);
      });
      // 先发一个 1 字节探测包，让服务端知道下行时该往哪个地址打。
      // 刻意小于帧头长度，接收侧会忽略它，不污染丢包统计。
      s.send(Uint8List(1), dest, _udpPort);
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
  }

  void _onDatagram(Datagram d) {
    final data = d.data;
    if (data.length >= UDPFrame.headerSize) {
      _udpBox.record(
        UDPFrame.seqOf(data),
        UDPFrame.tsOf(data),
        MonoClock.nowMicros32(),
        data.length,
      );
    }
  }

  @override
  void beginTraffic() {
    final ch = _control;
    if (ch == null) return;
    ch.send({'cmd': 'start', 'v': 1});

    final dir = config.effectiveDirection;
    if (config.transport == Transport.tcp) {
      for (final s in _dataSockets) {
        switch (dir) {
          case Direction.upload:
            _sends.add(
                tcpSend(s, config.blockSize, () => _stopped, _sentCounter.add));
          case Direction.download:
            tcpReceive(s, _recvCounter.add);
          case Direction.bidirectional:
            _sends.add(
                tcpSend(s, config.blockSize, () => _stopped, _sentCounter.add));
            tcpReceive(s, _recvCounter.add);
        }
      }
    } else {
      if (dir == Direction.download) {
        // 监听器已在 prepare 中挂好，只负责收与统计
      } else {
        final udp = _udp;
        final dest = _udpDest;
        if (udp != null && dest != null) {
          _sends.add(udpBlast(
            udp,
            dest,
            _udpPort,
            config.udpPacketSize,
            config.effectiveUDPRate,
            () => _stopped,
            _sentCounter.add,
          ));
        }
      }
    }
  }

  @override
  Future<void> endTraffic() async {
    _stopped = true;
    for (final s in _dataSockets) {
      try {
        s.destroy();
      } catch (_) {}
    }
    try {
      await Future.wait(_sends).timeout(const Duration(seconds: 3));
    } catch (_) {}
    _sends.clear();

    final ch = _control;
    if (ch == null) return;
    ch.send({'cmd': 'stop', 'v': 1});

    // 上行方向本机只有发送计数，真实 goodput 必须由对端统计后回传
    final res = await ch.waitFor('result', const Duration(seconds: 4));
    if (res != null) {
      if (config.effectiveDirection == Direction.upload ||
          config.transport == Transport.udp) {
        final rx = (res['rxBytes'] as num?)?.toInt();
        if (rx != null && rx > 0) _authoritativeBytes = rx;
      }
      if (config.transport == Transport.udp) {
        final lost = (res['lost'] as num?)?.toInt();
        final expected = (res['expected'] as num?)?.toInt();
        if (lost != null && expected != null) {
          final received = expected - lost;
          _authoritativeUDP = UDPReport(
            received: received < 0 ? 0 : received,
            expected: expected,
            lost: lost,
            jitterMs: (res['jitterMs'] as num?)?.toDouble() ?? 0,
          );
        }
      }
    }
  }

  @override
  Future<List<double>?> measureRTT(int samples) async {
    final ch = _control;
    if (ch == null) return null;
    final out = <double>[];
    final n = samples < 1 ? 1 : samples;
    for (var i = 0; i < n; i++) {
      final t0 = MonoClock.nowUs();
      ch.send({'cmd': 'ping', 'v': 1, 't': t0 / 1000000.0});
      final pong = await ch.waitFor('pong', const Duration(seconds: 2));
      if (pong == null) break;
      out.add(MonoClock.deltaSeconds(t0, MonoClock.nowUs()) * 1000);
    }
    return out.isEmpty ? null : out;
  }

  @override
  void cleanup() {
    _stopped = true;
    for (final s in _dataSockets) {
      try {
        s.destroy();
      } catch (_) {}
    }
    _dataSockets.clear();
    _udpSub?.cancel();
    try {
      _udp?.close();
    } catch (_) {}
    final ch = _control;
    _control = null;
    if (ch != null) {
      ch.close();
    }
  }
}
