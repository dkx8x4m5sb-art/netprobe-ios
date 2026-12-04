import Foundation

/// UDP 数据帧头：4 字节序号 + 4 字节发送时刻（微秒，截断到 32 位）。
/// 接收端靠序号算丢包，靠时间戳算单向时延抖动。
enum UDPFrame {
    static let headerSize = 8

    @inline(__always)
    static func encode(seq: UInt32, tsMicros: UInt32, into buf: UnsafeMutableRawPointer) {
        var s = seq.bigEndian
        var t = tsMicros.bigEndian
        withUnsafeBytes(of: &s) { buf.copyMemory(from: $0.baseAddress!, byteCount: 4) }
        withUnsafeBytes(of: &t) { (buf + 4).copyMemory(from: $0.baseAddress!, byteCount: 4) }
    }

    @inline(__always)
    static func decode(_ buf: UnsafeRawPointer) -> (seq: UInt32, tsMicros: UInt32) {
        let s = buf.loadUnaligned(as: UInt32.self).bigEndian
        let t = (buf + 4).loadUnaligned(as: UInt32.self).bigEndian
        return (s, t)
    }
}

/// UDP 接收侧统计。所有字段都在锁内更新，读取时给快照。
final class UDPReportBox {
    private let lock = NSLock()
    private var maxSeq: UInt32 = 0
    private var received: Int = 0
    private var jitterMs: Double = 0
    private var lastTransit: Double = 0
    private var haveLast = false
    private var started = false
    private var bytes: Int = 0

    func record(seq: UInt32, tsMicros: UInt32, recvMicros: UInt32, payloadBytes: Int) {
        lock.lock()
        defer { lock.unlock() }

        if !started {
            started = true
            maxSeq = seq
        } else if seq > maxSeq {
            maxSeq = seq
        }
        received += 1
        bytes += payloadBytes

        // 32 位微秒环绕在 71 分钟后才会发生，单次测试内不会触发
        let transit = Double(recvMicros &- tsMicros) / 1000.0
        if haveLast {
            let d = abs(transit - lastTransit)
            jitterMs += (d - jitterMs) / 16.0
        }
        lastTransit = transit
        haveLast = true
    }

    func addBytes(_ n: Int) {
        lock.lock(); bytes += n; lock.unlock()
    }

    var totalBytes: Int {
        lock.lock(); defer { lock.unlock() }
        return bytes
    }

    var snapshot: UDPReport {
        lock.lock(); defer { lock.unlock() }
        let expected = started ? Int(maxSeq) + 1 : 0
        let lost = max(0, expected - received)
        return UDPReport(received: received, expected: expected, lost: lost, jitterMs: jitterMs)
    }
}

struct UDPReport: Sendable {
    let received: Int
    let expected: Int
    let lost: Int
    let jitterMs: Double

    var lossPercent: Double {
        guard expected > 0 else { return 0 }
        return Double(lost) / Double(expected) * 100
    }

    static let empty = UDPReport(received: 0, expected: 0, lost: 0, jitterMs: 0)

    func toCodable() -> UDPLossStats {
        UDPLossStats(received: received, expected: expected, lost: lost,
                     lossPercent: lossPercent, jitterMs: jitterMs)
    }
}
