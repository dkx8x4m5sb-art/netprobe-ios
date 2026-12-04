import Foundation

/// 单调时钟。测速期间系统校时会跳变，`Date()` 不可用于区间计时。
enum MonoClock {
    @inline(__always)
    static func now() -> UInt64 {
        DispatchTime.now().uptimeNanoseconds
    }

    @inline(__always)
    static func delta(from a: UInt64, to b: UInt64) -> Double {
        b >= a ? Double(b - a) / 1_000_000_000 : 0
    }

    /// 设备开机以来的微秒数（截断为 32 位），用于 UDP 帧内时间戳。
    @inline(__always)
    static func nowMicros32() -> UInt32 {
        UInt32(truncatingIfNeeded: DispatchTime.now().uptimeNanoseconds / 1_000)
    }
}
