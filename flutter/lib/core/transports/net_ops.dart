import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../clock.dart';
import 'udp.dart';

/// TCP 发送：持续写入固定块，直到 [stopped] 返回 true 或连接断开。
/// 用异步生成器 + `addStream` 让 Dart 运行时的背压接管，避免内存无限堆积。
Future<void> tcpSend(
  Socket socket,
  int blockSize,
  bool Function() stopped,
  void Function(int) onSent,
) async {
  final size = blockSize < 1024 ? 1024 : blockSize;
  final block = Uint8List(size)..fillRange(0, size, 0x5A);
  Stream<List<int>> gen() async* {
    while (!stopped()) {
      onSent(size);
      yield block;
    }
  }

  try {
    await socket.addStream(gen());
  } catch (_) {
    // 对端关闭或本端销毁时会抛错，正常结束路径
  }
}

/// TCP 接收：按块累加收到的字节数。
void tcpReceive(Socket socket, void Function(int) onRecv) {
  socket.listen(
    (data) => onRecv(data.length),
    onError: (Object _) {},
    cancelOnError: false,
  );
}

/// UDP 打流：按目标速率令牌桶发包（`bitsPerSecond <= 0` 表示不限速）。
Future<void> udpBlast(
  RawDatagramSocket socket,
  InternetAddress dest,
  int destPort,
  int packetSize,
  double bitsPerSecond,
  bool Function() stopped,
  void Function(int) onSent,
) async {
  final size = packetSize < UDPFrame.headerSize + 8
      ? UDPFrame.headerSize + 8
      : packetSize;
  final buf = Uint8List(size)..fillRange(0, size, 0x5A);
  var seq = 0;

  if (bitsPerSecond <= 0) {
    var sinceYield = 0;
    while (!stopped()) {
      UDPFrame.encode(buf, seq, MonoClock.nowMicros32());
      try {
        socket.send(buf, dest, destPort);
      } catch (_) {}
      onSent(size);
      seq = (seq + 1) & 0xFFFFFFFF;
      if (++sinceYield >= 16) {
        sinceYield = 0;
        // 让出事件循环，否则同 isolate 的接收回调永远排不上，缓冲区会被撑爆
        await Future<void>.delayed(Duration.zero);
      }
    }
    return;
  }

  // 令牌桶：按 1ms 粒度结算，突发上限限制在 64 个包，避免长时间停顿后一次性倾泻
  final bytesPerSecond = bitsPerSecond / 8;
  final capBurst = size * 64.0;
  var budget = 0.0;
  var last = MonoClock.nowUs();

  while (!stopped()) {
    final now = MonoClock.nowUs();
    final dt = (now - last) / 1000000.0;
    if (dt < 0.001) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      continue;
    }
    last = now;
    budget = math.min(budget + bytesPerSecond * dt, capBurst);

    var sentCount = 0;
    while (budget >= size && !stopped() && sentCount < 4000) {
      UDPFrame.encode(buf, seq, MonoClock.nowMicros32());
      try {
        socket.send(buf, dest, destPort);
      } catch (_) {}
      onSent(size);
      budget -= size;
      seq = (seq + 1) & 0xFFFFFFFF;
      sentCount++;
    }
    if (sentCount == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }
}

/// 把 RawDatagramSocket 已排队的报文全部取出来。
void udpDrain(
  RawDatagramSocket socket,
  void Function(Datagram d) onData, {
  int max = 1024,
}) {
  var n = 0;
  while (n < max) {
    final d = socket.receive();
    if (d == null) break;
    onData(d);
    n++;
  }
}

/// 等待 socket 关闭后的清理安全网：忽略销毁过程中的一切异常。
Future<void> safeClose(StreamSubscription<dynamic>? sub) async {
  try {
    await sub?.cancel();
  } catch (_) {}
}

/// 把 `ServerSocket` 的接入连接排成队列，支持带超时的 `next()`。
class SocketAcceptor {
  SocketAcceptor(this.server) {
    _sub = server.listen((s) {
      if (_waiters.isNotEmpty) {
        _waiters.removeAt(0).complete(s);
      } else {
        _queue.add(s);
      }
    });
  }

  final ServerSocket server;
  final List<Socket> _queue = [];
  final List<Completer<Socket>> _waiters = [];
  late final StreamSubscription<Socket> _sub;

  Future<Socket> next({Duration timeout = const Duration(seconds: 5)}) {
    if (_queue.isNotEmpty) return Future.value(_queue.removeAt(0));
    final c = Completer<Socket>();
    _waiters.add(c);
    return c.future.timeout(timeout, onTimeout: () {
      _waiters.remove(c);
      throw TimeoutException('等待连接超时');
    });
  }

  Future<void> close() async {
    try {
      await _sub.cancel();
    } catch (_) {}
    try {
      await server.close();
    } catch (_) {}
  }
}
