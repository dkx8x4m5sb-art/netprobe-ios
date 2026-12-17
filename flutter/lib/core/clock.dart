/// 单调时钟。
///
/// 测速期间系统校时会跳变，`DateTime.now()` 不可用于区间计时。
/// Dart 的 [Stopwatch] 基于平台单调时钟（Android 上是 CLOCK_MONOTONIC）。
class MonoClock {
  MonoClock._();

  static final Stopwatch _sw = Stopwatch()..start();

  /// 开机以来的微秒数（等价于 iOS 版的 uptimeNanoseconds / 1000）。
  static int nowUs() => _sw.elapsedMicroseconds;

  static double deltaSeconds(int fromUs, int toUs) =>
      toUs >= fromUs ? (toUs - fromUs) / 1000000.0 : 0.0;

  /// 截断到 32 位的微秒时间戳，用于 UDP 帧头。
  static int nowMicros32() => nowUs() & 0xFFFFFFFF;
}
