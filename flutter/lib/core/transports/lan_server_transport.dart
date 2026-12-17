import 'dart:async';
import 'dart:io';

import '../clock.dart';
import '../errors.dart';
import '../models.dart';
import 'control_channel.dart';
import 'net_ops.dart';
import 'transport.dart';
import 'udp.dart';

/// LAN 服务端模式：本机监听，等待对端连入。
/// 上行方向由本机统计收到的字节，因此这里的数字是权威口径；
/// 下行方向本机只在发送，无法知道对端实际收到多少，会标记为发送侧参考。
class LANServerTransport extends TrafficTransport {
  LANServerTransport({required this.config});

  final TestConfig config;
  final Counter _recvCounter = Counter();
  final Counter _sentCounter = Counter();
  final UDPReportBox _udpBox = UDPReportBox();
  bool _stopped = false;
  bool _udpStarted = false;

  ServerSocket? _controlServer;
  ServerSocket? _dataServer;
  SocketAcceptor? _controlAcceptor;
  SocketAcceptor? _dataAcceptor;
  ControlChannel? _control;
  RawDatagramSocket? _udp;
  StreamSubscription<RawSocketEvent>? _udpSub;
  final List<Socket> _dataSockets = [];
  final List<Future<void>> _sends = [];
  Future<void>? _ctlLoop;

  InternetAddress? _peerAddr;
  int _peerPort = 0;

  int _peerStreams = 1;
  int _peerBlock = 65536;
  Direction _peerDirection = Direction.upload;
  Transport _peerTransport = Transport.tcp;
  double _peerUDPRate = 0;
  int _peerUDPPacket = 1200;

  @override
  int get liveBytes => _peerDirection == Direction.upload
      ? _recvCounter.value
      : _sentCounter.value;

  @override
  int get finalBytes => liveBytes;

  @override
  bool get liveIsSenderSide => _peerDirection != Direction.upload;

  @override
  UDPReport? get udpReport =>
      _peerTransport == Transport.udp && _peerDirection == Direction.upload
          ? _udpBox.snapshot
          : null;

  @override
  Future<void> prepare() async {
    try {
      _controlServer =
          await ServerSocket.bind(InternetAddress.anyIPv4, config.port);
    } catch (e) {
      throw ProbeException('绑定端口失败：${config.host}:${config.port} $e');
    }
    _controlAcceptor = SocketAcceptor(_controlServer!);
    _dataServer = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    _dataAcceptor = SocketAcceptor(_dataServer!);
    _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _udpSub = _udp!.listen((ev) {
      if (ev == RawSocketEvent.read) udpDrain(_udp!, _onDatagram);
    });

    final Socket controlSocket;
    try {
      controlSocket = await _controlAcceptor!
          .next(timeout: const Duration(seconds: 60));
    } catch (_) {
      throw ProbeException('60 秒内没有对端连入 ${config.port} 端口');
    }
    final ch = ControlChannel(controlSocket);
    _control = ch;

    final hello = await ch.waitFor('hello', const Duration(seconds: 8));
    if (hello == null) {
      throw const ProbeException('对端未发送 hello');
    }

    ch.send({
      'cmd': 'ready',
      'v': 1,
      'dataPort': _dataServer!.port,
      'udpPort': _udp!.port,
    });

    final cfg = await ch.waitFor('config', const Duration(seconds: 8));
    if (cfg == null) {
      throw const ProbeException('对端未发送 config');
    }
    _peerStreams = (cfg['streams'] as num?)?.toInt() ?? 1;
    if (_peerStreams < 1) _peerStreams = 1;
    _peerBlock = (cfg['block'] as num?)?.toInt() ?? 65536;
    if (_peerBlock < 1024) _peerBlock = 1024;
    _peerDirection = _directionOf(cfg['direction'], Direction.upload);
    _peerTransport = _transportOf(cfg['transport'], Transport.tcp);
    _peerUDPRate = (cfg['udpRateBps'] as num?)?.toDouble() ?? 0;
    _peerUDPPacket = (cfg['udpPacket'] as num?)?.toInt() ?? 1200;
    if (_peerUDPPacket < 64) _peerUDPPacket = 64;

    if (_peerDirection == Direction.bidirectional &&
        _peerTransport == Transport.udp) {
      ch.send({
        'cmd': 'ok',
        'v': 1,
        'ok': false,
        'message': 'UDP 不支持双向',
      });
      throw const ProbeException('UDP 不支持双向测试');
    }

    ch.send({'cmd': 'ok', 'v': 1, 'ok': true});

    if (_peerTransport == Transport.tcp) {
      while (_dataSockets.length < _peerStreams) {
        try {
          final s = await _dataAcceptor!
              .next(timeout: const Duration(seconds: 15));
          _dataSockets.add(s);
        } catch (_) {
          break;
        }
      }
      if (_dataSockets.isEmpty) {
        throw const ProbeException('对端未建立数据连接');
      }
    }

    if (await ch.waitFor('start', const Duration(seconds: 20)) == null) {
      throw const ProbeException('等待对端开始测试超时');
    }

    if (_peerTransport == Transport.udp) {
      await _learnPeerAddress();
    }
  }

  static Direction _directionOf(Object? raw, Direction fallback) {
    for (final d in Direction.values) {
      if (d.name == raw) return d;
    }
    return fallback;
  }

  static Transport _transportOf(Object? raw, Transport fallback) {
    for (final t in Transport.values) {
      if (t.name == raw) return t;
    }
    return fallback;
  }

  /// 客户端在 prepare 阶段会先发一个 1 字节探测包（小于帧头长度，不参与统计），
  /// 这里等它到达，下行时才知道往哪打。
  Future<void> _learnPeerAddress() async {
    final deadline = DateTime.now().add(const Duration(milliseconds: 800));
    while (_peerPort == 0 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  void _onDatagram(Datagram d) {
    if (_peerPort == 0) {
      _peerAddr = d.address;
      _peerPort = d.port;
    }
    final data = d.data;
    if (data.length >= UDPFrame.headerSize) {
      if (_udpStarted && _peerDirection == Direction.upload) {
        _udpBox.record(
          UDPFrame.seqOf(data),
          UDPFrame.tsOf(data),
          MonoClock.nowMicros32(),
          data.length,
        );
      }
    }
  }

  @override
  void beginTraffic() {
    _udpStarted = true;
    if (_peerTransport == Transport.tcp) {
      for (final s in _dataSockets) {
        switch (_peerDirection) {
          case Direction.upload:
            tcpReceive(s, _recvCounter.add);
          case Direction.download:
            _sends.add(
                tcpSend(s, _peerBlock, () => _stopped, _sentCounter.add));
          case Direction.bidirectional:
            _sends.add(
                tcpSend(s, _peerBlock, () => _stopped, _sentCounter.add));
            tcpReceive(s, _recvCounter.add);
        }
      }
    } else {
      final udp = _udp;
      final addr = _peerAddr;
      if (_peerDirection == Direction.download && udp != null && addr != null) {
        _sends.add(udpBlast(
          udp,
          addr,
          _peerPort,
          _peerUDPPacket,
          _peerUDPRate,
          () => _stopped,
          _sentCounter.add,
        ));
      }
    }

    _ctlLoop = _controlPingLoop();
  }

  Future<void> _controlPingLoop() async {
    final ch = _control;
    if (ch == null) return;
    while (!_stopped) {
      final m = await ch.recv(const Duration(milliseconds: 500));
      if (m == null) continue;
      if (m['cmd'] == 'ping') {
        ch.send({'cmd': 'pong', 'v': 1, 't': m['t']});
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
    try {
      await _ctlLoop?.timeout(const Duration(seconds: 1));
    } catch (_) {}
    _ctlLoop = null;

    final ch = _control;
    if (ch == null) return;
    final snap = _udpBox.snapshot;
    ch.send({
      'cmd': 'result',
      'v': 1,
      'rxBytes': _recvCounter.value,
      'txBytes': _sentCounter.value,
      'lost': snap.lost,
      'expected': snap.expected,
      'jitterMs': snap.jitterMs,
      'elapsedMs': config.durationSeconds * 1000,
    });
    // 留一点时间把最后一个包刷出去
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }

  @override
  Future<List<double>?> measureRTT(int samples) async {
    // 服务端只被动应答 ping，自身不发起测量
    return null;
  }

  @override
  void cleanup() {
    _stopped = true;
    _controlPingLoopDone();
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
    if (ch != null) ch.close();
    _controlAcceptor?.close();
    _dataAcceptor?.close();
    _controlAcceptor = null;
    _dataAcceptor = null;
    try {
      _controlServer?.close();
    } catch (_) {}
    try {
      _dataServer?.close();
    } catch (_) {}
  }

  void _controlPingLoopDone() {
    // _ctlLoop 在 _stopped 置位后最多 500ms 自行退出
  }
}
