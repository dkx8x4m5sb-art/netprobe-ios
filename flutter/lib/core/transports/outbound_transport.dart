import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../clock.dart';
import '../errors.dart';
import '../metrics.dart';
import '../models.dart';
import '../speed_node.dart';
import 'transport.dart';

/// 外网测速：对 HTTP 端点做流式下载与上传。
///
/// 计数只看真正经过链路的字节：下载按响应流回调的 `chunk.length` 累加，
/// 上传按写入请求体的字节累加（Dart 的 `HttpClientRequest` 不暴露更底层的
/// 「已上链路」计数，所以上行仍是发送端口径）。
/// 请求一律关掉 `Accept-Encoding` 并设 `autoUncompress = false`，
/// 否则运行时解开 gzip 后数到的是解压后的大小，结果会虚高。
class OutboundTransport extends TrafficTransport {
  final TestConfig config;
  final SpeedNode node;

  final HttpClient _client = HttpClient();
  final Counter _counter = Counter();
  final List<double> _connectSamples = [];
  int _probeAttempts = 0;
  int _probeFailures = 0;
  final Uint8List _uploadBody = _makeUploadBody();
  final List<Future<void>> _loops = [];
  bool _stopped = false;

  /// 单个请求搬运的字节量，读完后再续一个，避免依赖节点的文件大小。
  static const int chunkBytes = 16 * 1024 * 1024;

  OutboundTransport({required this.config, required this.node});

  static Uint8List _makeUploadBody() {
    final b = Uint8List(8 * 1024 * 1024);
    var x = 0x12345678;
    for (var i = 0; i < b.length; i++) {
      x = (x * 1103515245 + 12345) & 0x7fffffff;
      b[i] = (x >> 16) & 0xff;
    }
    return b;
  }

  @override
  int get liveBytes => _counter.value;

  @override
  int get finalBytes => _counter.value;

  @override
  bool get liveIsSenderSide => config.effectiveDirection == Direction.upload;

  @override
  ProbeQuality? get quality {
    if (_probeAttempts == 0 && _connectSamples.isEmpty) return null;
    return ProbeQuality(
      attempts: _probeAttempts,
      failures: _probeFailures,
      connectMs: _connectSamples.isEmpty ? null : Stats.median(_connectSamples),
    );
  }

  // MARK: - TrafficTransport

  @override
  Future<void> prepare() async {
    if (node.downloadRequestUri(1024) == null) {
      throw const ProbeException('节点下载地址无效');
    }
    if (config.effectiveDirection != Direction.download &&
        !node.supportsUpload) {
      throw ProbeException(
          '「${node.name}」不支持上传，请改用 Cloudflare 或添加带上传端点的自定义节点');
    }

    _client.autoUncompress = false;
    _client.connectionTimeout = const Duration(seconds: 12);
    _client.idleTimeout = const Duration(seconds: 4);
    _client.maxConnectionsPerHost = config.streams + 2 < 4 ? 4 : config.streams + 2;

    await _measureConnect();
  }

  /// 建连耗时：单独做一次 TCP（https 时含 TLS）握手，作为节点路由质量的参考。
  Future<void> _measureConnect() async {
    final uri = node.latencyRequestUri;
    if (uri == null) return;
    final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
    final sw = Stopwatch()..start();
    try {
      if (uri.scheme == 'https') {
        final s = await SecureSocket.connect(uri.host, port,
            timeout: const Duration(seconds: 8));
        sw.stop();
        await s.close();
      } else {
        final s = await Socket.connect(uri.host, port,
            timeout: const Duration(seconds: 8));
        sw.stop();
        await s.close();
      }
      final ms = sw.elapsedMicroseconds / 1000.0;
      if (ms.isFinite && ms > 0) _connectSamples.add(ms);
    } catch (_) {
      // 握手失败不阻断测试，后面真正的打流会给出结果
    }
  }

  @override
  void beginTraffic() {
    final dir = config.effectiveDirection;
    final streams = config.streams < 1 ? 1 : config.streams;
    if (dir == Direction.download || dir == Direction.bidirectional) {
      for (var i = 0; i < streams; i++) {
        _loops.add(_downloadLoop());
      }
    }
    if (dir == Direction.upload || dir == Direction.bidirectional) {
      for (var i = 0; i < streams; i++) {
        _loops.add(_uploadLoop());
      }
    }
  }

  @override
  Future<void> endTraffic() async {
    _stopped = true;
    _client.close(force: true);
    try {
      await Future.wait(_loops).timeout(const Duration(seconds: 3));
    } catch (_) {}
    _loops.clear();
  }

  Future<void> _downloadLoop() async {
    while (!_stopped) {
      final uri = node.downloadRequestUri(chunkBytes);
      if (uri == null) return;
      try {
        final req = await _client.getUrl(uri);
        req.headers.set('Accept-Encoding', 'identity');
        req.headers.set('Cache-Control', 'no-cache');
        req.headers.set('User-Agent', HTTPHeaders.browserUA);
        if (!node.usesByteParameter) {
          req.headers.set('Range', 'bytes=0-${chunkBytes - 1}');
        }
        final resp = await req.close();
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          await resp.listen((_) {}, onError: (_) {}).cancel();
          return;
        }
        var got = 0;
        await for (final chunk in resp) {
          _counter.add(chunk.length);
          got += chunk.length;
          if (_stopped || got >= chunkBytes) break;
        }
        // await for 的 break 会自动取消订阅并关掉这条连接
      } catch (_) {
        if (_stopped) return;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  }

  Future<void> _uploadLoop() async {
    while (!_stopped) {
      final uri = node.uploadRequestUri();
      if (uri == null) return;
      try {
        final req = await _client.postUrl(uri);
        req.headers.set('Content-Type', 'application/octet-stream');
        req.headers.set('Accept-Encoding', 'identity');
        req.headers.set('User-Agent', HTTPHeaders.browserUA);
        while (!_stopped) {
          req.add(_uploadBody);
          _counter.add(_uploadBody.length);
          await req.flush();
        }
        await req.close();
      } catch (_) {
        if (_stopped) return;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  }

  // MARK: - 延迟与质量

  @override
  Future<List<double>?> measureRTT(int samples) async {
    final uri = node.latencyRequestUri;
    if (uri == null) return null;

    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 6)
      ..idleTimeout = const Duration(seconds: 2);

    final out = <double>[];
    var failures = 0;
    final n = samples < 1 ? 1 : samples;

    for (var i = 0; i < n; i++) {
      try {
        final req =
            await client.getUrl(uri).timeout(const Duration(seconds: 6));
        req.headers.set('Accept-Encoding', 'identity');
        req.headers.set('Range', 'bytes=0-0');
        req.headers.set('User-Agent', HTTPHeaders.browserUA);
        final t0 = MonoClock.nowUs();
        final resp = await req.close().timeout(const Duration(seconds: 6));
        final sub = resp.listen((_) {}, onError: (_) {});
        await sub.cancel();
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          failures++;
        } else {
          out.add(MonoClock.deltaSeconds(t0, MonoClock.nowUs()) * 1000);
        }
      } catch (_) {
        failures++;
      }
    }
    client.close(force: true);

    _probeAttempts += n;
    _probeFailures += failures;
    return out.isEmpty ? null : out;
  }

  @override
  void cleanup() {
    _stopped = true;
    _client.close(force: true);
  }
}
