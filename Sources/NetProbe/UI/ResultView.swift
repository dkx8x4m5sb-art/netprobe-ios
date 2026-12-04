import SwiftUI

struct ResultDetail: View {
    let result: RunResult

    @State private var jsonURL: URL?
    @State private var csvURL: URL?

    private var sm: Summary { result.summary }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            headline

            Sparkline(samples: result.samples)
                .frame(height: 130)
                .padding(.vertical, 4)

            section("吞吐") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                    StatCell(title: "平均", value: MetricFormat.mbps(sm.avgBps), accent: true)
                    StatCell(title: "中位", value: MetricFormat.mbps(sm.medianBps))
                    StatCell(title: "P95", value: MetricFormat.mbps(sm.p95Bps))
                    StatCell(title: "峰值", value: MetricFormat.mbps(sm.peakBps))
                    StatCell(title: "稳态", value: MetricFormat.mbps(sm.steadyBps))
                    StatCell(title: "总字节", value: MetricFormat.bytes(result.totalBytes))
                }
            }

            if let udp = result.udp {
                section("UDP 质量") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                        StatCell(title: "丢包率", value: MetricFormat.percent(udp.lossPercent),
                                 accent: udp.lossPercent > 1)
                        StatCell(title: "抖动", value: MetricFormat.ms(udp.jitterMs))
                        StatCell(title: "收/应到", value: "\(udp.received)/\(udp.expected)")
                    }
                }
            }

            if let rtt = result.rtt {
                section("时延") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                        StatCell(title: "P50", value: MetricFormat.ms(rtt.p50Ms), accent: true)
                        StatCell(title: "P95", value: MetricFormat.ms(rtt.p95Ms))
                        StatCell(title: "最小/最大", value: String(format: "%.1f/%.1f", rtt.minMs, rtt.maxMs))
                    }
                }
            }

            if result.isOutbound {
                section("节点与链路") {
                    VStack(spacing: 8) {
                        infoRow("节点", result.nodeName ?? "—")
                        infoRow("运营方", result.nodeCarrier ?? "—")
                        if let c = result.connectMs {
                            infoRow("建连", MetricFormat.ms(c))
                        }
                        if let l = result.probeLossPercent {
                            infoRow("探测失败", MetricFormat.percent(l))
                        }
                    }
                }
            }

            section("运行环境") {
                VStack(spacing: 8) {
                    infoRow("模式", "\(result.config.mode.short) · \(result.config.transport.title) · \(result.config.effectiveDirection.title)")
                    infoRow("参数", "\(result.config.streams) 流 · \(MetricFormat.bytes(result.config.blockSize)) · \(Int(result.config.durationSeconds)) s")
                    infoRow("CPU 占用", String(format: "%.0f%%（单核为 100%%）", result.cpuPercent))
                    infoRow("设备", "\(result.deviceModel) · iOS \(result.osVersion)")
                    infoRow("热状态", result.lowPowerMode ? "\(result.thermalState) · 低电量模式" : result.thermalState)
                    if let note = result.note {
                        infoRow("口径", note)
                    }
                }
            }

            if jsonURL != nil || csvURL != nil {
                HStack(spacing: 12) {
                    if let u = jsonURL {
                        ShareLink(item: u) {
                            Label("JSON", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    if let u = csvURL {
                        ShareLink(item: u) {
                            Label("CSV", systemImage: "tablecells")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .onAppear {
            if jsonURL == nil { jsonURL = Exporter.json(result) }
            if csvURL == nil { csvURL = Exporter.csv(result) }
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let n = result.nodeName {
                Text(n)
                    .font(.subheadline.weight(.medium))
            }
            Text(result.createdAt.formatted(date: .abbreviated, time: .standard))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(MetricFormat.mbpsValue(sm.steadyBps))
                    .font(.system(size: 46, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(MetricFormat.mbpsUnit(sm.steadyBps))
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            Text(result.measuredAtReceiver
                 ? "接收端统计，可信口径"
                 : "发送端统计，含未上链路的缓冲")
                .font(.caption2)
                .foregroundStyle(result.measuredAtReceiver ? Color.secondary : Color.orange)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(v)
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum Exporter {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static func json(_ r: RunResult) -> URL? {
        guard let data = try? encoder.encode(r) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appending(path: "netprobe-\(r.id.uuidString.prefix(8)).json")
        try? data.write(to: url, options: .atomic)
        return url
    }

    static func csv(_ r: RunResult) -> URL? {
        var lines = ["index,seconds,bps,mbps"]
        for s in r.samples {
            lines.append("\(s.index),\(String(format: "%.2f", s.t)),\(String(format: "%.0f", s.bps)),\(String(format: "%.3f", s.bps / 1_000_000))")
        }
        lines.append("")
        lines.append("mode,transport,direction,streams,block,duration_s,total_bytes,avg_mbps,median_mbps,p95_mbps,peak_mbps,steady_mbps,cpu_percent,loss_percent,jitter_ms,rtt_p50_ms")
        let sm = r.summary
        lines.append([
            r.config.mode.rawValue,
            r.config.transport.rawValue,
            r.config.effectiveDirection.rawValue,
            "\(r.config.streams)",
            "\(r.config.blockSize)",
            String(format: "%.1f", r.config.durationSeconds),
            "\(r.totalBytes)",
            String(format: "%.3f", sm.avgBps / 1e6),
            String(format: "%.3f", sm.medianBps / 1e6),
            String(format: "%.3f", sm.p95Bps / 1e6),
            String(format: "%.3f", sm.peakBps / 1e6),
            String(format: "%.3f", sm.steadyBps / 1e6),
            String(format: "%.1f", r.cpuPercent),
            r.udp.map { String(format: "%.3f", $0.lossPercent) } ?? "",
            r.udp.map { String(format: "%.3f", $0.jitterMs) } ?? "",
            r.rtt.map { String(format: "%.2f", $0.p50Ms) } ?? ""
        ].joined(separator: ","))

        let url = FileManager.default.temporaryDirectory
            .appending(path: "netprobe-\(r.id.uuidString.prefix(8)).csv")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
