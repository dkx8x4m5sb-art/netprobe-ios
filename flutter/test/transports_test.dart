import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:netprobe/core/models.dart';
import 'package:netprobe/core/speed_node.dart';
import 'package:netprobe/core/transports/lan_client_transport.dart';
import 'package:netprobe/core/transports/lan_server_transport.dart';
import 'package:netprobe/core/transports/loopback_transport.dart';
import 'package:netprobe/core/transports/outbound_transport.dart';

class _TestServer {
  late HttpServer server;
  int uploaded = 0;
  int downRequests = 0;
  int rangeRequests = 0;

  int get port => server.port;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      try {
        final path = req.uri.path;
        if (path == '/down') {
          downRequests++;
          final want =
              int.tryParse(req.uri.queryParameters['bytes'] ?? '') ?? 65536;
          final n = want > 2 * 1024 * 1024 ? 2 * 1024 * 1024 : want;
          req.response.statusCode = 200;
          req.response.headers.contentLength = n;
          await _writeBytes(req.response, n);
          await req.response.close();
        } else if (path == '/range') {
          rangeRequests++;
          const total = 2 * 1024 * 1024;
          var start = 0;
          var end = total - 1;
          final range = req.headers.value('range');
          if (range != null && range.startsWith('bytes=')) {
            final p = range.substring(6).split('-');
            start = int.tryParse(p[0]) ?? 0;
            end = (int.tryParse(p.length > 1 ? p[1] : '') ?? total - 1)
                .clamp(0, total - 1);
          }
          final len = end - start + 1;
          req.response.statusCode = range != null ? 206 : 200;
          req.response.headers.contentLength = len;
          await _writeBytes(req.response, len);
          await req.response.close();
        } else if (path == '/up') {
          await for (final c in req) {
            uploaded += c.length;
          }
          req.response.statusCode = 200;
          req.response.write('ok');
          await req.response.close();
        } else if (path == '/latency') {
          req.response.statusCode = 200;
          req.response.headers.contentLength = 1;
          req.response.add([65]);
          await req.response.close();
        } else {
          req.response.statusCode = 404;
          await req.response.close();
        }
      } catch (_) {
        // 客户端中途断开属正常
      }
    });
  }

  Future<void> _writeBytes(HttpResponse res, int n) async {
    final chunk = Uint8List(64 * 1024)..fillRange(0, 64 * 1024, 0x41);
    var left = n;
    while (left > 0) {
      final take = left > chunk.length ? chunk.length : left;
      res.add(take == chunk.length ? chunk : chunk.sublist(0, take));
      left -= take;
    }
  }

  Future<void> close() => server.close(force: true);
}

SpeedNode _localNode(int port, {String path = '/down?bytes={bytes}'}) {
  return SpeedNode(
    id: 'local',
    name: 'local',
    region: NodeRegion.custom,
    carrier: 'test',
    downloadURL: 'http://127.0.0.1:$port$path',
    uploadURL: 'http://127.0.0.1:$port/up',
    latencyURL: 'http://127.0.0.1:$port/latency',
  );
}

void main() {
  test('OutboundTransport 模板下载、RTT 与建连', () async {
    final srv = _TestServer();
    await srv.start();
    final node = _localNode(srv.port);
    final cfg = TestConfig(
      mode: TestMode.outbound,
      direction: Direction.download,
      durationSeconds: 1,
      streams: 2,
      warmupSeconds: 0,
    );
    final t = OutboundTransport(config: cfg, node: node);
    try {
      await t.prepare();
      t.beginTraffic();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(t.liveBytes, greaterThan(0));
      expect(t.liveIsSenderSide, isFalse);

      await t.endTraffic();
      expect(t.finalBytes, greaterThan(0));
      expect(srv.downRequests, greaterThan(0));

      final rtt = await t.measureRTT(3);
      expect(rtt, isNotNull);
      expect(rtt!.length, 3);
      expect(t.quality, isNotNull);
      expect(t.quality!.connectMs, isNotNull);
      expect(t.quality!.attempts, 3);
      expect(t.quality!.lossPercent, 0);
    } finally {
      t.cleanup();
      await srv.close();
    }
  });

  test('OutboundTransport Range 下载', () async {
    final srv = _TestServer();
    await srv.start();
    final node = _localNode(srv.port, path: '/range');
    final cfg = TestConfig(
      mode: TestMode.outbound,
      direction: Direction.download,
      durationSeconds: 1,
      streams: 1,
      warmupSeconds: 0,
    );
    final t = OutboundTransport(config: cfg, node: node);
    try {
      await t.prepare();
      t.beginTraffic();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await t.endTraffic();
      expect(t.finalBytes, greaterThanOrEqualTo(2 * 1024 * 1024));
      expect(srv.rangeRequests, greaterThan(0));
    } finally {
      t.cleanup();
      await srv.close();
    }
  });

  test('OutboundTransport 上传计数', () async {
    final srv = _TestServer();
    await srv.start();
    final node = _localNode(srv.port);
    final cfg = TestConfig(
      mode: TestMode.outbound,
      direction: Direction.upload,
      durationSeconds: 1,
      streams: 1,
      warmupSeconds: 0,
    );
    final t = OutboundTransport(config: cfg, node: node);
    try {
      await t.prepare();
      expect(t.liveIsSenderSide, isTrue);
      t.beginTraffic();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await t.endTraffic();
      expect(t.finalBytes, greaterThan(0));
      expect(srv.uploaded, greaterThan(0));
    } finally {
      t.cleanup();
      await srv.close();
    }
  });

  test('OutboundTransport 不支持上传的节点报错', () async {
    const node = SpeedNode(
      id: 'ro',
      name: '只读',
      region: NodeRegion.custom,
      carrier: 'x',
      downloadURL: 'http://127.0.0.1:1/x',
      latencyURL: 'http://127.0.0.1:1/x',
    );
    final cfg = TestConfig(mode: TestMode.outbound, direction: Direction.upload);
    final t = OutboundTransport(config: cfg, node: node);
    expect(() => t.prepare(), throwsA(anything));
    t.cleanup();
  });

  test('LoopbackTransport TCP 下行与 RTT', () async {
    final cfg = TestConfig(
      mode: TestMode.loopback,
      transport: Transport.tcp,
      direction: Direction.download,
      durationSeconds: 1,
      streams: 2,
      blockSize: 64 * 1024,
      warmupSeconds: 0,
    );
    final t = LoopbackTransport(config: cfg);
    try {
      await t.prepare();
      t.beginTraffic();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(t.liveBytes, greaterThan(0));

      final rtt = await t.measureRTT(5);
      expect(rtt, isNotNull);
      expect(rtt!.length, 5);
      expect(rtt.every((e) => e > 0), isTrue);

      await t.endTraffic();
      expect(t.finalBytes, greaterThan(0));
    } finally {
      t.cleanup();
    }
  });

  test('LoopbackTransport UDP 下行统计', () async {
    final cfg = TestConfig(
      mode: TestMode.loopback,
      transport: Transport.udp,
      direction: Direction.download,
      durationSeconds: 1,
      streams: 1,
      warmupSeconds: 0,
      udpTargetBitsPerSecond: 50000000,
      udpPacketSize: 1200,
    );
    final t = LoopbackTransport(config: cfg);
    try {
      await t.prepare();
      t.beginTraffic();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      final r = t.udpReport;
      expect(r, isNotNull);
      expect(r!.expected, greaterThan(0));
      expect(r.received, greaterThan(0));
      expect(r.lossPercent, lessThan(10));
      expect(t.finalBytes, greaterThan(0));
      await t.endTraffic();
    } finally {
      t.cleanup();
    }
  });

  test('LAN 客户端 / 服务端 TCP 上行配对', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();

    final serverCfg = TestConfig(
      mode: TestMode.lanServer,
      transport: Transport.tcp,
      direction: Direction.upload,
      port: port,
      streams: 1,
      durationSeconds: 1,
      warmupSeconds: 0,
    );
    final clientCfg = TestConfig(
      mode: TestMode.lanClient,
      transport: Transport.tcp,
      direction: Direction.upload,
      host: '127.0.0.1',
      port: port,
      streams: 1,
      durationSeconds: 1,
      warmupSeconds: 0,
    );

    final srv = LANServerTransport(config: serverCfg);
    final cli = LANClientTransport(config: clientCfg);
    try {
      final srvPrepare = srv.prepare();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await cli.prepare();
      // 客户端在 beginTraffic 里发 start，服务端的 prepare 才返回
      cli.beginTraffic();
      await srvPrepare;
      srv.beginTraffic();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(srv.liveBytes, greaterThan(0));
      expect(cli.liveBytes, greaterThan(0));

      final rtt = await cli.measureRTT(3);
      expect(rtt, isNotNull);
      expect(rtt!.length, 3);

      await Future.wait([cli.endTraffic(), srv.endTraffic()]);
      expect(cli.finalBytes, greaterThan(0));
      // 上行以服务端收到的字节为权威口径
      expect(cli.finalBytes, srv.finalBytes);
    } finally {
      cli.cleanup();
      srv.cleanup();
    }
  });
}
