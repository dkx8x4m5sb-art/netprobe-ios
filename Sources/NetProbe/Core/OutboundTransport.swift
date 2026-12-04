import Foundation

/// 线程安全的字节累加器。
final class ByteCounter: @unchecked Sendable {
    private var n = 0
    private let lock = NSLock()

    func add(_ v: Int) {
        guard v > 0 else { return }
        lock.lock(); n += v; lock.unlock()
    }

    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return n
    }
}

/// URLSession 回调。回调被塞进一个串行 OperationQueue，因此这些方法的调用是顺序的。
final class OutboundDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let counter: ByteCounter
    var onComplete: ((URLSessionTask, Error?) -> Void)?
    var onConnect: ((Double) -> Void)?

    init(counter: ByteCounter) {
        self.counter = counter
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        counter.add(data.count)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        counter.add(Int(bytesSent))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didFinishCollecting metrics: URLSessionTaskMetrics) {
        // TransactionMetrics 没有现成的“连接耗时”字段，用起止时间相减。
        // 连接被复用时这两个日期为 nil，属于正常情况，跳过即可。
        guard let t = metrics.transactionMetrics.last,
              let start = t.connectStartDate,
              let end = t.connectEndDate else { return }
        let ms = end.timeIntervalSince(start) * 1000
        if ms.isFinite && ms > 0 {
            onConnect?(ms)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        onComplete?(task, error)
    }
}

/// 外网测速：对 HTTP 端点做流式下载与上传。
///
/// 计数只看真正经过链路的字节：下载由 `didReceive data` 累加，
/// 上传由 `didSendBodyData` 累加，都不依赖应用层缓冲区。
/// 请求一律关掉 `Accept-Encoding`，否则 URLSession 会解开 gzip，
/// 数到的是解压后的大小，比链路实际传输的多，结果会虚高。
final class OutboundTransport: TrafficTransport {
    private let config: TestConfig
    private let node: SpeedNode
    private let counter = ByteCounter()
    private let lock = NSLock()

    private var session: URLSession?
    private var delegate: OutboundDelegate?
    private var tasks: [URLSessionTask] = []
    private var stopped = false

    private var connectSamples: [Double] = []
    private var probeAttempts = 0
    private var probeFailures = 0
    private let uploadBody: Data

    /// 单个请求搬运的字节量，读完后再续一个，避免依赖节点的文件大小。
    private let chunkBytes = 16 * 1024 * 1024

    init(config: TestConfig, node: SpeedNode) {
        self.config = config
        self.node = node
        var d = Data(count: 8 * 1024 * 1024)
        d.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress, raw.count > 0 {
                arc4random_buf(base, raw.count)
            }
        }
        self.uploadBody = d
    }

    var liveBytes: Int { counter.value }
    var finalBytes: Int { counter.value }
    var liveIsSenderSide: Bool { config.effectiveDirection == .upload }

    var quality: ProbeQuality? {
        lock.lock()
        let connects = connectSamples
        let attempts = probeAttempts
        let fails = probeFailures
        lock.unlock()
        guard attempts > 0 || !connects.isEmpty else { return nil }
        return ProbeQuality(attempts: attempts,
                            failures: fails,
                            connectMs: connects.isEmpty ? nil : Stats.median(connects))
    }

    // MARK: - TrafficTransport

    func prepare() async throws {
        guard node.downloadRequestURL(bytes: 1024) != nil else {
            throw ProbeError.protocolViolation("节点下载地址无效")
        }
        if config.effectiveDirection != .download && !node.supportsUpload {
            throw ProbeError.unsupported("「\(node.name)」不支持上传，请改用 Cloudflare 或添加带上传端点的自定义节点")
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 600
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.httpMaximumConnectionsPerHost = max(4, config.streams + 2)
        cfg.waitsForConnectivity = false
        cfg.allowsExpensiveNetworkAccess = true

        let d = OutboundDelegate(counter: counter)
        d.onConnect = { [weak self] ms in
            guard let self else { return }
            self.lock.lock()
            self.connectSamples.append(ms)
            self.lock.unlock()
        }
        d.onComplete = { [weak self] task, error in
            self?.handleComplete(task, error: error)
        }

        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.name = "netprobe.outbound"
        q.qualityOfService = .userInitiated

        delegate = d
        session = URLSession(configuration: cfg, delegate: d, delegateQueue: q)
    }

    func beginTraffic() throws {
        guard let session, let delegate else {
            throw ProbeError.protocolViolation("会话未创建")
        }
        let dir = config.effectiveDirection
        if dir == .download || dir == .bidirectional {
            for _ in 0..<max(1, config.streams) { spawnDownload(session, delegate) }
        }
        if dir == .upload || dir == .bidirectional {
            for _ in 0..<max(1, config.streams) { spawnUpload(session, delegate) }
        }
    }

    func endTraffic() {
        lock.lock()
        stopped = true
        let pending = tasks
        tasks.removeAll()
        lock.unlock()
        for t in pending { t.cancel() }
    }

    func cleanup() {
        endTraffic()
        session?.invalidateAndCancel()
        session = nil
        delegate = nil
    }

    // MARK: - 请求构造与续发

    private func spawnDownload(_ session: URLSession, _ delegate: OutboundDelegate) {
        guard let url = node.downloadRequestURL(bytes: chunkBytes) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue(HTTPHeaders.browserUA, forHTTPHeaderField: "User-Agent")
        if !node.usesByteParameter {
            req.setValue("bytes=0-\(chunkBytes - 1)", forHTTPHeaderField: "Range")
        }
        let t = session.dataTask(with: req)
        t.taskDescription = "download"
        lock.lock(); tasks.append(t); lock.unlock()
        t.resume()
    }

    private func spawnUpload(_ session: URLSession, _ delegate: OutboundDelegate) {
        guard let url = node.uploadRequestURL() else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        req.setValue(HTTPHeaders.browserUA, forHTTPHeaderField: "User-Agent")
        let t = session.uploadTask(with: req, from: uploadBody)
        t.taskDescription = "upload"
        lock.lock(); tasks.append(t); lock.unlock()
        t.resume()
    }

    private func handleComplete(_ task: URLSessionTask, error: Error?) {
        lock.lock()
        tasks.removeAll { $0 === task }
        let isStopped = stopped
        lock.unlock()

        guard !isStopped, error == nil else { return }
        // 非 2xx（例如 Range 越界返回 416）说明这条流没有意义，停掉比空转好。
        if let http = task.response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            return
        }
        guard let session, let delegate else { return }

        switch task.taskDescription {
        case "download": spawnDownload(session, delegate)
        case "upload": spawnUpload(session, delegate)
        default: break
        }
    }

    // MARK: - 延迟与质量

    func measureRTT(samples: Int) async -> [Double]? {
        guard let url = node.latencyRequestURL else { return nil }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.httpMaximumConnectionsPerHost = 1
        cfg.waitsForConnectivity = false
        let s = URLSession(configuration: cfg)
        defer { s.invalidateAndCancel() }

        var out: [Double] = []
        var failures = 0
        let n = max(1, samples)

        for _ in 0..<n {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            req.setValue(HTTPHeaders.browserUA, forHTTPHeaderField: "User-Agent")
            let t0 = MonoClock.now()
            do {
                let (_, resp) = try await s.data(for: req)
                if let http = resp as? HTTPURLResponse,
                   !(200...299).contains(http.statusCode) {
                    failures += 1
                } else {
                    out.append(MonoClock.delta(from: t0, to: MonoClock.now()) * 1000)
                }
            } catch {
                failures += 1
            }
        }

        lock.lock()
        probeAttempts += n
        probeFailures += failures
        lock.unlock()

        return out.isEmpty ? nil : out
    }
}
