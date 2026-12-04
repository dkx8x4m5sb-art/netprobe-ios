import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class ProbeEngine {
    enum Phase: String {
        case idle
        case preparing
        case running
        case finished
        case failed
    }

    private(set) var phase: Phase = .idle
    private(set) var samples: [Sample] = []
    private(set) var elapsed: Double = 0
    private(set) var currentBps: Double = 0
    private(set) var totalBytes: Int = 0
    private(set) var cpuPercent: Double = 0
    private(set) var liveLoss: Double?
    private(set) var liveJitter: Double?
    private(set) var liveIsSenderSide = false
    private(set) var result: RunResult?
    private(set) var errorText: String?
    private(set) var statusText: String = ""
    private(set) var runningConfig: TestConfig?
    /// 外网模式下实际使用的节点，结果里要带上
    private(set) var activeNode: SpeedNode?

    private var transport: TrafficTransport?
    private var cancelRequested = false
    private var session: Task<Void, Never>?

    var progress: Double {
        guard let c = runningConfig, c.durationSeconds > 0 else { return 0 }
        return min(1, elapsed / c.durationSeconds)
    }

    var peakBps: Double {
        samples.map(\.bps).max() ?? 0
    }

    func reset() {
        session?.cancel()
        transport?.cleanup()
        transport = nil
        session = nil
        cancelRequested = false
        phase = .idle
        samples = []
        elapsed = 0
        currentBps = 0
        totalBytes = 0
        cpuPercent = 0
        liveLoss = nil
        liveJitter = nil
        result = nil
        errorText = nil
        statusText = ""
        runningConfig = nil
        activeNode = nil
    }

    func cancel() {
        cancelRequested = true
    }

    func start(_ config: TestConfig, node: SpeedNode? = nil) {
        if phase == .preparing || phase == .running { return }
        reset()
        runningConfig = config
        liveIsSenderSide = config.mode != .loopback && config.effectiveDirection == .upload

        let t: TrafficTransport
        switch config.mode {
        case .outbound:
            guard let node else {
                errorText = "没有可用的测速节点，请先在设置里检查节点列表"
                phase = .failed
                return
            }
            activeNode = node
            t = OutboundTransport(config: config, node: node)
        case .loopback: t = LoopbackTransport(config: config)
        case .lanClient: t = LANClientTransport(config: config)
        case .lanServer: t = LANServerTransport(config: config)
        }
        transport = t

        session = Task { [weak self] in
            await self?.run(config: config, transport: t)
        }
    }

    private func run(config: TestConfig, transport t: TrafficTransport) async {
        let cpuStart = ProcessCPU.totalSeconds()
        phase = .preparing
        switch config.mode {
        case .lanServer:
            statusText = "等待对端连入…"
        case .outbound:
            statusText = activeNode.map { "连接 \($0.name)…" } ?? "连接节点…"
        default:
            statusText = "建立连接…"
        }

        do {
            try await t.prepare()
            try t.beginTraffic()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            phase = .failed
            t.cleanup()
            return
        }

        if cancelRequested {
            t.endTraffic()
            t.cleanup()
            phase = .idle
            return
        }

        phase = .running
        statusText = ""

        let startNs = MonoClock.now()
        let durationNs = UInt64(config.durationSeconds * 1_000_000_000)
        let deadline = startNs &+ durationNs

        var lastBytes = 0
        var lastNs = startNs
        var index = 0
        var lastPublish: Double = -.infinity
        // 采样固定 100 ms，读数按用户设定的间隔推送；
        // 数字变化太密时滚动动画会互相打断，看起来就是一片糊影。
        let publishInterval = max(0.05, Double(config.displayIntervalMs) / 1000)

        while true {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if Task.isCancelled { break }

            let now = MonoClock.now()
            let bytes = t.liveBytes
            let deltaBytes = max(0, bytes - lastBytes)
            let dt = MonoClock.delta(from: lastNs, to: now)
            let bps = dt > 0 ? Double(deltaBytes) * 8 / dt : 0

            lastBytes = bytes
            lastNs = now

            elapsed = MonoClock.delta(from: startNs, to: now)
            if elapsed - lastPublish >= publishInterval {
                currentBps = bps
                lastPublish = elapsed
            }
            totalBytes = bytes
            samples.append(Sample(index: index, t: elapsed, bps: bps))
            index += 1

            if let r = t.udpReport {
                liveLoss = r.expected > 0 ? r.lossPercent : nil
                liveJitter = r.expected > 0 ? r.jitterMs : nil
            }

            if cancelRequested || now >= deadline { break }
        }

        let measuredSeconds = max(0.05, MonoClock.delta(from: startNs, to: MonoClock.now()))
        statusText = "收尾…"

        // 收尾里含等待对端回传结果的阻塞调用，挪到后台线程，避免卡住界面
        _ = try? await onBackground { () -> Void in t.endTraffic() }
        let authoritative = t.finalBytes
        let udp = t.udpReport
        let quality = t.quality
        let rttSamples = await t.measureRTT(samples: 20)
        let cpuSeconds = ProcessCPU.totalSeconds() - cpuStart

        let atReceiver = config.receiverIsLocal
        let summary = buildSummary(config: config, samples: samples,
                                   totalBytes: authoritative, seconds: measuredSeconds,
                                   atReceiver: atReceiver)

        let node = activeNode
        let result = RunResult(
            config: config,
            totalBytes: authoritative,
            measuredSeconds: measuredSeconds,
            summary: summary,
            samples: samples,
            cpuPercent: measuredSeconds > 0 ? cpuSeconds / measuredSeconds * 100 : 0,
            rtt: rttSamples.flatMap { RoundTripStats(samples: $0) },
            udp: (udp?.expected ?? 0) > 0 ? udp?.toCodable() : nil,
            measuredAtReceiver: atReceiver,
            thermalState: Self.thermalDescription(),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            deviceModel: Self.machineIdentifier(),
            osVersion: UIDevice.current.systemVersion,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
            note: noteText(config: config, atReceiver: atReceiver),
            nodeID: config.mode.isOutbound ? node?.id : nil,
            nodeName: config.mode.isOutbound ? node?.name : nil,
            nodeCarrier: config.mode.isOutbound ? node?.carrier : nil,
            connectMs: quality?.connectMs,
            probeLossPercent: quality.map { $0.lossPercent }
        )

        self.result = result
        self.totalBytes = authoritative
        self.cpuPercent = result.cpuPercent
        phase = .finished
        statusText = ""

        t.cleanup()
        transport = nil
    }

    private func noteText(config: TestConfig, atReceiver: Bool) -> String? {
        if atReceiver { return nil }
        if config.mode.isOutbound {
            return "上行按本机已发出字节统计，可能含少量尚在发送缓冲中的数据"
        }
        return "上行方向由对端统计，本机曲线为发送侧参考值"
    }

    private func buildSummary(config: TestConfig, samples: [Sample],
                              totalBytes: Int, seconds: Double,
                              atReceiver: Bool) -> Summary {
        let warm = min(max(0, config.warmupSeconds), seconds * 0.5)
        var window = samples.filter { $0.t >= warm }
        if window.isEmpty { window = samples }
        let values = window.map(\.bps)

        let overall = seconds > 0 ? Double(totalBytes) * 8 / seconds : 0

        if atReceiver {
            return Summary(avgBps: overall,
                           medianBps: Stats.median(values),
                           p95Bps: Stats.percentile(values, 0.95),
                           peakBps: values.max() ?? 0,
                           steadyBps: Stats.mean(values))
        }

        // 发送侧无法给出可信的瞬时曲线，统一用对端回传的全程平均，
        // 避免把「写进内核缓冲」当成已上链路
        return Summary(avgBps: overall, medianBps: overall,
                       p95Bps: values.max() ?? overall, peakBps: values.max() ?? overall,
                       steadyBps: overall)
    }

    static func thermalDescription() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "正常"
        case .fair: return "偏热"
        case .serious: return "过热降频"
        case .critical: return "严重过热"
        @unknown default: return "未知"
        }
    }

    static func machineIdentifier() -> String {
        var sysinfo = utsname()
        uname(&sysinfo)
        return withUnsafeBytes(of: &sysinfo.machine) { raw in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}
