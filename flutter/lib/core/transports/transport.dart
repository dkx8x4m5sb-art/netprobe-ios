import '../models.dart';
import 'udp.dart';

/// 收发统计用的小工具（Dart 单 isolate 事件循环下不需要锁）。
class Counter {
  int _v = 0;

  int get value => _v;

  void add(int n) {
    if (n > 0) _v += n;
  }

  void reset() => _v = 0;
}

/// 外网模式才有的一组质量指标。
///
/// `failures` 是延迟探测里超时或被拒的次数占比，属于**应用层**观测：
/// HTTP 跑在 TCP 上，真丢包会被重传掩盖，所以这里的数字比链路丢包率偏低，
/// 用来横向比较节点质量可以，不能当成物理层丢包。
class ProbeQuality {
  final int attempts;
  final int failures;
  final double? connectMs;

  const ProbeQuality({
    required this.attempts,
    required this.failures,
    this.connectMs,
  });

  double get lossPercent => attempts > 0 ? failures / attempts * 100 : 0;
}

/// 各类传输实现的统一接口。
abstract class TrafficTransport {
  /// 运行中可读的最佳估计（回环与接收侧准确；发送侧含未上链路的缓冲）
  int get liveBytes;

  /// 结束后可读的权威字节数（接收端口径）
  int get finalBytes;

  bool get liveIsSenderSide => false;

  UDPReport? get udpReport => null;

  ProbeQuality? get quality => null;

  Future<void> prepare();

  void beginTraffic();

  Future<void> endTraffic();

  Future<List<double>?> measureRTT(int samples);

  void cleanup();
}

/// 把方向枚举映射成协议里的字符串（与 iOS 版 `Direction.rawValue` 一致）。
String directionWire(Direction d) => d.name;
