import Foundation

struct Sample: Codable, Identifiable, Sendable {
    var id: Int { index }
    let index: Int
    /// 距测试开始的秒数
    let t: Double
    /// 比特/秒
    let bps: Double
}

struct Summary: Codable, Sendable {
    let avgBps: Double
    let medianBps: Double
    let p95Bps: Double
    let peakBps: Double
    /// 剔除预热段后的平均
    let steadyBps: Double
}

enum Stats {
    static func mean(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        return v.reduce(0, +) / Double(v.count)
    }

    static func percentile(_ v: [Double], _ p: Double) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        if s.count == 1 { return s[0] }
        let rank = min(max(p, 0), 1) * Double(s.count - 1)
        let lo = Int(rank.rounded(.down))
        let hi = Int(rank.rounded(.up))
        if lo == hi { return s[lo] }
        let w = rank - Double(lo)
        return s[lo] * (1 - w) + s[hi] * w
    }

    static func median(_ v: [Double]) -> Double { percentile(v, 0.5) }
}

struct RoundTripStats: Codable, Sendable {
    let count: Int
    let p50Ms: Double
    let p95Ms: Double
    let minMs: Double
    let maxMs: Double

    init?(samples: [Double]) {
        guard !samples.isEmpty else { return nil }
        count = samples.count
        p50Ms = Stats.median(samples)
        p95Ms = Stats.percentile(samples, 0.95)
        minMs = samples.min() ?? 0
        maxMs = samples.max() ?? 0
    }
}

struct UDPLossStats: Codable, Sendable {
    let received: Int
    let expected: Int
    let lost: Int
    let lossPercent: Double
    let jitterMs: Double
}

struct RunResult: Codable, Identifiable, Sendable {
    var id = UUID()
    var createdAt = Date()
    var config: TestConfig
    var totalBytes: Int
    var measuredSeconds: Double
    var summary: Summary
    var samples: [Sample]
    var cpuPercent: Double
    var rtt: RoundTripStats?
    var udp: UDPLossStats?
    /// 吞吐数字来自接收端还是发送端（发送端含未上链路的缓冲，仅作参考）
    var measuredAtReceiver: Bool
    var thermalState: String
    var lowPowerMode: Bool
    var deviceModel: String
    var osVersion: String
    var appVersion: String
    var note: String?

    // MARK: - 外网测速专用（旧记录里为空）

    var nodeID: String?
    var nodeName: String?
    var nodeCarrier: String?
    /// TCP/TLS 建连耗时中位数，毫秒
    var connectMs: Double?
    /// 应用层探测失败率，见 ProbeQuality 的说明
    var probeLossPercent: Double?

    var mbps: Double { summary.steadyBps / 1_000_000 }

    var isOutbound: Bool { config.mode.isOutbound }
}

enum MetricFormat {
    static func mbps(_ bps: Double) -> String {
        let m = bps / 1_000_000
        if m >= 1000 { return String(format: "%.2f", m / 1000) + " Gbps" }
        if m >= 100 { return String(format: "%.1f", m) + " Mbps" }
        if m >= 1 { return String(format: "%.2f", m) + " Mbps" }
        return String(format: "%.0f", bps / 1000) + " Kbps"
    }

    static func mbpsValue(_ bps: Double) -> String {
        let m = bps / 1_000_000
        if m >= 1000 { return String(format: "%.2f", m / 1000) }
        if m >= 100 { return String(format: "%.1f", m) }
        if m >= 1 { return String(format: "%.2f", m) }
        return String(format: "%.0f", m)
    }

    static func mbpsUnit(_ bps: Double) -> String {
        bps / 1_000_000 >= 1000 ? "Gbps" : (bps / 1_000_000 >= 1 ? "Mbps" : "Mbps")
    }

    static func bytes(_ n: Int) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(n)
        var i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return i == 0 ? "\(n) B" : String(format: "%.2f %@", v, units[i])
    }

    static func seconds(_ s: Double) -> String {
        String(format: "%.1f s", s)
    }

    static func percent(_ p: Double) -> String {
        String(format: "%.2f%%", p)
    }

    static func ms(_ v: Double) -> String {
        String(format: "%.1f ms", v)
    }
}
