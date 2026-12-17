import 'dart:typed_data';

import '../metrics.dart';

/// UDP 数据帧头：4 字节序号 + 4 字节发送时刻（微秒，截断到 32 位）。
/// 接收端靠序号算丢包，靠时间戳算单向时延抖动。
class UDPFrame {
  UDPFrame._();

  static const int headerSize = 8;

  static void encode(Uint8List buf, int seq, int tsMicros) {
    final bd = ByteData.sublistView(buf);
    bd.setUint32(0, seq & 0xFFFFFFFF, Endian.big);
    bd.setUint32(4, tsMicros & 0xFFFFFFFF, Endian.big);
  }

  static int seqOf(Uint8List buf) =>
      ByteData.sublistView(buf, 0, 4).getUint32(0, Endian.big);

  static int tsOf(Uint8List buf) =>
      ByteData.sublistView(buf, 4, 8).getUint32(0, Endian.big);
}

class UDPReport {
  final int received;
  final int expected;
  final int lost;
  final double jitterMs;

  const UDPReport({
    required this.received,
    required this.expected,
    required this.lost,
    required this.jitterMs,
  });

  double get lossPercent => expected > 0 ? lost / expected * 100 : 0;

  static const empty = UDPReport(received: 0, expected: 0, lost: 0, jitterMs: 0);

  UDPLossStats toCodable() => UDPLossStats(
        received: received,
        expected: expected,
        lost: lost,
        lossPercent: lossPercent,
        jitterMs: jitterMs,
      );
}

/// UDP 接收侧统计。
class UDPReportBox {
  int _maxSeq = 0;
  int _received = 0;
  double _jitterMs = 0;
  double _lastTransit = 0;
  bool _haveLast = false;
  bool _started = false;
  int _bytes = 0;

  void record(int seq, int tsMicros, int recvMicros, int payloadBytes) {
    if (!_started) {
      _started = true;
      _maxSeq = seq;
    } else if (seq > _maxSeq) {
      _maxSeq = seq;
    }
    _received += 1;
    _bytes += payloadBytes;

    // 32 位微秒环绕在 71 分钟后才会发生，单次测试内不会触发
    final transit =
        ((recvMicros - tsMicros) & 0xFFFFFFFF) / 1000.0;
    if (_haveLast) {
      final d = (transit - _lastTransit).abs();
      _jitterMs += (d - _jitterMs) / 16.0;
    }
    _lastTransit = transit;
    _haveLast = true;
  }

  void addBytes(int n) => _bytes += n;

  int get totalBytes => _bytes;

  UDPReport get snapshot {
    final expected = _started ? _maxSeq + 1 : 0;
    final lost = expected - _received > 0 ? expected - _received : 0;
    return UDPReport(
      received: _received,
      expected: expected,
      lost: lost,
      jitterMs: _jitterMs,
    );
  }
}
