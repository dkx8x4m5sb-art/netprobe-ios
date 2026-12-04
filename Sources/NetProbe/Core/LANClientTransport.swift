import Foundation
import Darwin

/// LAN 客户端模式：由本机发起全部连接，对端只负责监听。
/// 这样不需要反向拨号，NAT 后面也能用。
final class LANClientTransport: TrafficTransport {
    private let config: TestConfig
    private let recvCounter = Counter()
    private let sentCounter = Counter()
    private let stop = StopToken()
    private let pool = WorkerPool()
    private let udpBox = UDPReportBox()

    private var control: ControlChannel?
    private var dataFds: [Int32] = []
    private var dataPort: UInt16 = 0
    private var udpPort: UInt16 = 0
    private var udpFd: Int32 = -1
    private var udpServerAddr = sockaddr_in()

    private var authoritativeBytes: Int?
    private var authoritativeUDP: UDPReport?

    init(config: TestConfig) {
        self.config = config
    }

    var liveBytes: Int {
        if config.effectiveDirection == .upload { return sentCounter.value }
        return recvCounter.value
    }

    var finalBytes: Int {
        if let a = authoritativeBytes { return a }
        return liveBytes
    }

    var liveIsSenderSide: Bool {
        config.effectiveDirection == .upload
    }

    var udpReport: UDPReport? {
        if config.transport != .udp { return nil }
        if let a = authoritativeUDP { return a }
        return udpBox.snapshot
    }

    func prepare() async throws {
        try await onBackground { try self.prepareSync() }
    }

    private func prepareSync() throws {
        let fd = try Sock.connect(host: config.host, port: config.port, timeoutMs: 5000)
        let ch = ControlChannel(fd: fd)
        control = ch

        try ch.send(WireMessage(cmd: "hello"))
        guard let ready = ch.waitFor("ready", timeout: 6) else {
            throw ProbeError.protocolViolation("对端未返回 ready，请确认已运行 peer_server.py")
        }
        dataPort = ready.dataPort ?? 0
        udpPort = ready.udpPort ?? 0

        var cfg = WireMessage(cmd: "config")
        cfg.transport = config.transport.rawValue
        cfg.direction = config.effectiveDirection.rawValue
        cfg.streams = config.streams
        cfg.block = config.blockSize
        cfg.durationMs = Int(config.durationSeconds * 1000)
        cfg.udpRateBps = config.effectiveUDPRate
        cfg.udpPacket = config.udpPacketSize
        cfg.tcpNoDelay = config.tcpNoDelay
        cfg.sndBuf = config.sendBufferBytes
        cfg.rcvBuf = config.recvBufferBytes
        cfg.warmupMs = Int(config.warmupSeconds * 1000)
        try ch.send(cfg)

        guard let ack = ch.waitFor("ok", timeout: 6) else {
            throw ProbeError.protocolViolation("对端未确认配置")
        }
        if ack.ok == false {
            throw ProbeError.unsupported(ack.message ?? "对端拒绝该配置")
        }

        if config.transport == .tcp {
            guard dataPort > 0 else { throw ProbeError.protocolViolation("对端未提供 dataPort") }
            for _ in 0..<max(1, config.streams) {
                let dfd = try Sock.connect(host: config.host, port: dataPort, timeoutMs: 5000)
                Sock.setNoDelay(dfd, config.tcpNoDelay)
                Sock.setBuffers(dfd, send: config.sendBufferBytes, recv: config.recvBufferBytes)
                Sock.setRecvTimeout(dfd, ms: 100)
                dataFds.append(dfd)
            }
        } else {
            guard udpPort > 0 else { throw ProbeError.protocolViolation("对端未提供 udpPort") }
            guard let dest = Sock.makeAddr(host: config.host, port: udpPort) else {
                throw ProbeError.badAddress(config.host)
            }
            udpServerAddr = dest
            let s = try Sock.udpSocket(port: 0, send: config.sendBufferBytes, recv: config.recvBufferBytes)
            udpFd = s.fd
            Sock.setRecvTimeout(udpFd, ms: 100)
            // 先发一个 1 字节探测包，让服务端知道下行时该往哪个地址打。
            // 刻意小于帧头长度，接收侧会忽略它，不污染丢包统计。
            let probe: [UInt8] = [0x00]
            probe.withUnsafeBytes { _ = Sock.sendTo(udpFd, buffer: $0.baseAddress!, length: 1, dest: udpServerAddr) }
            usleep(80_000)
        }
    }

    func beginTraffic() throws {
        guard let ch = control else { throw ProbeError.protocolViolation("控制通道未建立") }
        try ch.send(WireMessage(cmd: "start"))

        let dir = config.effectiveDirection

        if config.transport == .tcp {
            for (i, fd) in dataFds.enumerated() {
                switch dir {
                case .upload:
                    pool.spawn("lan-ul-w\(i)") { Streams.tcpWrite(fd: fd, block: self.config.blockSize, stop: self.stop, sent: self.sentCounter) }
                case .download:
                    pool.spawn("lan-dl-r\(i)") { Streams.tcpRead(fd: fd, stop: self.stop, recv: self.recvCounter) }
                case .bidirectional:
                    pool.spawn("lan-bi-w\(i)") { Streams.tcpWrite(fd: fd, block: self.config.blockSize, stop: self.stop, sent: self.sentCounter) }
                    pool.spawn("lan-bi-r\(i)") { Streams.tcpRead(fd: fd, stop: self.stop, recv: self.recvCounter) }
                }
            }
        } else {
            if dir == .download {
                pool.spawn("lan-udp-dl-r") { Streams.udpReceive(fd: self.udpFd, stop: self.stop, box: self.udpBox) }
            } else {
                pool.spawn("lan-udp-ul-w") {
                    Streams.udpBlast(fd: self.udpFd, dest: self.udpServerAddr,
                                     packetSize: self.config.udpPacketSize,
                                     bitsPerSecond: self.config.effectiveUDPRate,
                                     stop: self.stop, sent: self.sentCounter)
                }
            }
        }
    }

    func endTraffic() {
        stop.set()
        pool.join(timeout: 3)

        guard let ch = control else { return }
        try? ch.send(WireMessage(cmd: "stop"))

        // 上行方向本机只有发送计数，真实 goodput 必须由对端统计后回传
        if let res = ch.waitFor("result", timeout: 4) {
            if config.effectiveDirection == .upload || config.transport == .udp {
                if let rx = res.rxBytes, rx > 0 { authoritativeBytes = rx }
            }
            if config.transport == .udp, let lost = res.lost, let expected = res.expected {
                authoritativeUDP = UDPReport(received: max(0, expected - lost), expected: expected,
                                             lost: lost, jitterMs: res.jitterMs ?? 0)
            }
        }
    }

    func measureRTT(samples: Int) async -> [Double]? {
        guard let ch = control else { return nil }
        return await withCheckedContinuation { (cont: CheckedContinuation<[Double]?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                var out: [Double] = []
                for _ in 0..<max(1, samples) {
                    let t0 = MonoClock.now()
                    var ping = WireMessage(cmd: "ping")
                    ping.t = Double(t0) / 1_000_000
                    guard (try? ch.send(ping)) != nil else { break }

                    var got = false
                    let deadline = Date().addingTimeInterval(2)
                    while Date() < deadline {
                        guard let m = ch.recv(timeout: 0.4) else { continue }
                        if m.cmd == "pong" { got = true; break }
                    }
                    if !got { break }
                    out.append(MonoClock.delta(from: t0, to: MonoClock.now()) * 1000)
                }
                cont.resume(returning: out.isEmpty ? nil : out)
            }
        }
    }

    func cleanup() {
        stop.set()
        pool.join(timeout: 1)
        for fd in dataFds where fd >= 0 { close(fd) }
        dataFds.removeAll()
        if udpFd >= 0 { close(udpFd); udpFd = -1 }
        if let ch = control { close(ch.fd) }
        control = nil
    }
}
