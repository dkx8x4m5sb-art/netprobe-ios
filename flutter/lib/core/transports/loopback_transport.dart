import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../clock.dart';
import '../models.dart';
import 'net_ops.dart';
import 'transport.dart';
import 'udp.dart';

/// 回环模式：在同一进程内起 server 与 client，流量真实走 127.0.0.1:port。
/// 接收侧计数与业务同进程，因此读到的就是内核真正交付的字节，不需要控制通道回传。
class LoopbackTransport extends TrafficTransport {
  LoopbackTransport({required this.config});

  final TestConfig config;
  final Counter _recvCounter = Counter();
  final Counter _sentCounter = Counter();
  final UDPReportBox _udpBox = UDPReportBox();
  bool _stopped = false;

  SocketAcceptor? _acceptor;
  final List<Socket> _clients = [];
  final List<Socket> _servers = [];
  final List<Future<void>> _sends = [];

  RawDatagramSocket? _udpServer;
  RawDatagramSocket? _udpClient;
  int _udpServerPort = 0;
  int _udpClientPort = 0;
  StreamSubscription<RawSocketEvent>? _udpServerSub;
  StreamSubscription<RawSocketEvent>? _udpClientSub;

  SocketAcceptor? _rttAcceptor;
  Socket? _rttClient;
  Socket? _rttEcho;
  StreamSubscription<List<int>>? _rttEchoSub;
  StreamSubscription<List<int>>? _rttClientSub;
  int _rttRecvBytes = 0;
  Completer<void>? _rttWaiter;

  @override
  int get liveBytes =>
      config.transport == Transport.udp ? _udpBox.totalBytes : _recvCounter.value;

  @override
  int get finalBytes => liveBytes;

  @override
  UDPReport? get udpReport =>
      config.transport == Transport.udp ? _udpBox.snapshot : null;

  @override
  Future<void> prepare() async {
    if (config.transport == Transport.tcp) {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _acceptor = SocketAcceptor(server);
      final streams = config.streams < 1 ? 1 : config.streams;
      for (var i = 0; i < streams; i++) {
        final client = await Socket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
          timeout: const Duration(seconds: 2),
        );
        final Socket accepted;
        try {
          accepted = await _acceptor!
              .next(timeout: const Duration(seconds: 2));
        } catch (_) {
          client.destroy();
          throw StateError('回环 accept 超时');
        }
        _clients.add(client);
        _servers.add(accepted);
      }
    } else {
      final server = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4, 0,
          reuseAddress: true);
      final client = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4, 0,
          reuseAddress: true);
      _udpServer = server;
      _udpClient = client;
      _udpServerPort = server.port;
      _udpClientPort = client.port;
      _udpServerSub = server.listen((ev) {
        if (ev == RawSocketEvent.read) udpDrain(server, _onDatagram);
      });
      _udpClientSub = client.listen((ev) {
        if (ev == RawSocketEvent.read) udpDrain(client, _onDatagram);
      });
    }

    // 时延探针单独用一条 TCP 连接，避免和吞吐流互相干扰
    final echo = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _rttAcceptor = SocketAcceptor(echo);
    _rttClient = await Socket.connect(
      InternetAddress.loopbackIPv4,
      echo.port,
      timeout: const Duration(seconds: 2),
    );
    try {
      _rttEcho = await _rttAcceptor!.next(timeout: const Duration(seconds: 2));
    } catch (_) {
      throw StateError('时延探针握手超时');
    }
    _rttClientSub = _rttClient!.listen(_onRttData, onError: (Object _) {});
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
    final dir = config.effectiveDirection;

    if (config.transport == Transport.tcp) {
      for (var i = 0; i < _clients.length; i++) {
        final c = _clients[i];
        final s = _servers[i];
        switch (dir) {
          case Direction.download:
            _sends.add(
                tcpSend(s, config.blockSize, () => _stopped, _sentCounter.add));
            tcpReceive(c, _recvCounter.add);
          case Direction.upload:
            _sends.add(
                tcpSend(c, config.blockSize, () => _stopped, _sentCounter.add));
            tcpReceive(s, _recvCounter.add);
          case Direction.bidirectional:
            _sends.add(
                tcpSend(c, config.blockSize, () => _stopped, _sentCounter.add));
            tcpReceive(s, _recvCounter.add);
            _sends.add(
                tcpSend(s, config.blockSize, () => _stopped, _sentCounter.add));
            tcpReceive(c, _recvCounter.add);
        }
      }
    } else {
      final server = _udpServer;
      final client = _udpClient;
      if (server == null || client == null) return;
      final dest = InternetAddress.loopbackIPv4;
      if (dir == Direction.download) {
        _sends.add(udpBlast(
          server,
          dest,
          _udpClientPort,
          config.udpPacketSize,
          config.effectiveUDPRate,
          () => _stopped,
          _sentCounter.add,
        ));
      } else {
        _sends.add(udpBlast(
          client,
          dest,
          _udpServerPort,
          config.udpPacketSize,
          config.effectiveUDPRate,
          () => _stopped,
          _sentCounter.add,
        ));
      }
    }

    // 时延回声常驻
    _rttEchoSub = _rttEcho?.listen((data) {
      try {
        _rttEcho?.add(data);
      } catch (_) {}
    }, onError: (Object _) {});
  }

  @override
  Future<void> endTraffic() async {
    _stopped = true;
    for (final s in [..._clients, ..._servers]) {
      try {
        s.destroy();
      } catch (_) {}
    }
    try {
      _udpServer?.close();
    } catch (_) {}
    try {
      _udpClient?.close();
    } catch (_) {}
    try {
      await Future.wait(_sends).timeout(const Duration(seconds: 3));
    } catch (_) {}
    _sends.clear();
  }

  void _onRttData(List<int> d) {
    _rttRecvBytes += d.length;
    final w = _rttWaiter;
    _rttWaiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<bool> _waitRtt(int target, Duration timeout) async {
    final end = DateTime.now().add(timeout);
    while (_rttRecvBytes < target) {
      final remain = end.difference(DateTime.now());
      if (remain <= Duration.zero) return false;
      final c = Completer<void>();
      _rttWaiter = c;
      try {
        await c.future.timeout(remain);
      } catch (_) {
        if (identical(_rttWaiter, c)) _rttWaiter = null;
        return _rttRecvBytes >= target;
      }
      if (identical(_rttWaiter, c)) _rttWaiter = null;
    }
    return true;
  }

  @override
  Future<List<double>?> measureRTT(int samples) async {
    final client = _rttClient;
    if (client == null) return null;
    final out = <double>[];
    final payload = Uint8List(8)..fillRange(0, 8, 0x5A);
    final n = samples < 1 ? 1 : samples;
    for (var i = 0; i < n; i++) {
      final target = _rttRecvBytes + 8;
      final t0 = MonoClock.nowUs();
      try {
        client.add(payload);
      } catch (_) {
        break;
      }
      final ok = await _waitRtt(target, const Duration(seconds: 2));
      if (!ok) break;
      out.add(MonoClock.deltaSeconds(t0, MonoClock.nowUs()) * 1000);
    }
    return out.isEmpty ? null : out;
  }

  @override
  void cleanup() {
    _stopped = true;
    final sockets = <Socket>[
      ..._clients,
      ..._servers,
      if (_rttClient != null) _rttClient!,
      if (_rttEcho != null) _rttEcho!,
    ];
    for (final s in sockets) {
      try {
        s.destroy();
      } catch (_) {}
    }
    _clients.clear();
    _servers.clear();
    _rttClientSub?.cancel();
    _rttEchoSub?.cancel();
    _udpServerSub?.cancel();
    _udpClientSub?.cancel();
    try {
      _udpServer?.close();
    } catch (_) {}
    try {
      _udpClient?.close();
    } catch (_) {}
    _acceptor?.close();
    _rttAcceptor?.close();
    _acceptor = null;
    _rttAcceptor = null;
  }
}
