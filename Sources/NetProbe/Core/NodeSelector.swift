import Foundation

/// 自动选点：并发探测候选节点的首字节时间，按升序返回。
///
/// 只用一次小请求（`Range: bytes=0-0`）测，不做带内打流，
/// 一是快，二是不会因为选点本身消耗掉几十 MB 流量。
enum NodeSelector {
    struct Ranked: Identifiable {
        let node: SpeedNode
        let latencyMs: Double
        var id: String { node.id }
    }

    static func probe(_ node: SpeedNode, timeout: TimeInterval = 4) async -> Double? {
        guard let url = node.latencyRequestURL else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = timeout
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        req.setValue(HTTPHeaders.browserUA, forHTTPHeaderField: "User-Agent")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.waitsForConnectivity = false
        let s = URLSession(configuration: cfg)
        defer { s.invalidateAndCancel() }

        let t0 = MonoClock.now()
        do {
            let (_, resp) = try await s.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return MonoClock.delta(from: t0, to: MonoClock.now()) * 1000
        } catch {
            return nil
        }
    }

    /// 上游条件 `needUpload` 为真时只保留支持上传的节点，避免选出来的节点跑不了上行。
    static func rank(_ nodes: [SpeedNode],
                     needUpload: Bool,
                     timeout: TimeInterval = 4) async -> [Ranked] {
        let candidates = needUpload ? nodes.filter(\.supportsUpload) : nodes
        guard !candidates.isEmpty else { return [] }

        return await withTaskGroup(of: (SpeedNode, Double?).self) { group in
            for n in candidates {
                group.addTask { (n, await probe(n, timeout: timeout)) }
            }
            var out: [Ranked] = []
            for await (node, ms) in group {
                if let ms, ms.isFinite, ms > 0 {
                    out.append(Ranked(node: node, latencyMs: ms))
                }
            }
            return out.sorted { $0.latencyMs < $1.latencyMs }
        }
    }

    static func best(in nodes: [SpeedNode], needUpload: Bool) async -> SpeedNode? {
        await rank(nodes, needUpload: needUpload).first?.node
    }
}
