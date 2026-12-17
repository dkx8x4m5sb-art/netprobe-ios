import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 行分隔 JSON（NDJSON）控制通道。控制通道只走控制信令，数据一律走独立连接，
/// 避免控制消息和流量在同一条流上互相阻塞。协议与 `tools/peer_server.py` 一致。
class ControlChannel {
  ControlChannel(this.socket) {
    _sub = socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      if (line.trim().isEmpty) return;
      _queue.add(line);
      _wake();
    }, onError: (Object _) {
      _closed = true;
      _wake();
    }, onDone: () {
      _closed = true;
      _wake();
    }, cancelOnError: false);
  }

  final Socket socket;
  final List<String> _queue = [];
  bool _closed = false;
  Completer<void>? _waiter;
  StreamSubscription<String>? _sub;

  void _wake() {
    final w = _waiter;
    _waiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  void send(Map<String, dynamic> m) {
    socket.write('${jsonEncode(m)}\n');
  }

  Future<Map<String, dynamic>?> recv(Duration timeout) async {
    final end = DateTime.now().add(timeout);
    while (true) {
      if (_queue.isNotEmpty) {
        final line = _queue.removeAt(0);
        try {
          final d = jsonDecode(line);
          if (d is Map) return Map<String, dynamic>.from(d);
        } catch (_) {}
        continue;
      }
      if (_closed) return null;
      final remain = end.difference(DateTime.now());
      if (remain <= Duration.zero) return null;
      final c = Completer<void>();
      _waiter = c;
      await c.future.timeout(remain, onTimeout: () {});
      if (identical(_waiter, c)) _waiter = null;
    }
  }

  Future<Map<String, dynamic>?> waitFor(String cmd, Duration timeout) async {
    final end = DateTime.now().add(timeout);
    while (true) {
      final remain = end.difference(DateTime.now());
      if (remain <= Duration.zero) return null;
      final m = await recv(remain);
      if (m == null) return null;
      if (m['cmd'] == cmd) return m;
    }
  }

  Future<void> close() async {
    try {
      await _sub?.cancel();
    } catch (_) {}
    try {
      socket.destroy();
    } catch (_) {}
  }
}
