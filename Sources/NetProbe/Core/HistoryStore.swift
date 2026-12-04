import Foundation
import Observation

@MainActor
@Observable
final class HistoryStore {
    private(set) var items: [RunResult] = []

    private let fileURL: URL = {
        let dir = URL.documentsDirectory
        return dir.appending(path: "netprobe-runs.json")
    }()

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init() {
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        items = (try? decoder.decode([RunResult].self, from: data)) ?? []
    }

    func add(_ r: RunResult) {
        items.insert(r, at: 0)
        if items.count > 200 { items.removeLast(items.count - 200) }
        persist()
    }

    func delete(_ r: RunResult) {
        items.removeAll { $0.id == r.id }
        persist()
    }

    func clear() {
        items.removeAll()
        persist()
    }

    private func persist() {
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func exportJSON(_ r: RunResult) -> URL? {
        guard let data = try? encoder.encode(r) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appending(path: "netprobe-\(r.id.uuidString.prefix(8)).json")
        try? data.write(to: url, options: .atomic)
        return url
    }

    func exportCSV(_ r: RunResult) -> URL? {
        var lines = ["index,seconds,bps,mbps"]
        for s in r.samples {
            lines.append("\(s.index),\(String(format: "%.2f", s.t)),\(String(format: "%.0f", s.bps)),\(String(format: "%.3f", s.bps / 1_000_000))")
        }
        lines.append("")
        lines.append("mode,transport,direction,streams,block,duration_s,total_bytes,avg_mbps,median_mbps,p95_mbps,peak_mbps,steady_mbps,cpu_percent,loss_percent,jitter_ms,rtt_p50_ms")
        let sm = r.summary
        let row = [
            r.config.mode.rawValue, r.config.transport.rawValue, r.config.effectiveDirection.rawValue,
            "\(r.config.streams)", "\(r.config.blockSize)", String(format: "%.1f", r.config.durationSeconds),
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
        ].joined(separator: ",")
        lines.append(row)

        let text = lines.joined(separator: "\n")
        let url = FileManager.default.temporaryDirectory
            .appending(path: "netprobe-\(r.id.uuidString.prefix(8)).csv")
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
