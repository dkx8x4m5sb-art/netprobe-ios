import Foundation
import Darwin

/// LAN 服务端模式：本机监听，等待对端连入。
/// 上行方向由本机统计收到的字节，因此这里的数字是权威口径；
/// 下行方向本机只在发送，无法知道对端实际收到多少，会标记为发送侧参考。
final class LANServerTransport: TrafficTransport {
    private let config: TestConfig
    private let recvCounter = Counter()
    private let sentCounter = Counter()
    private let stop = StopToken()
    private let pool = WorkerPool()
    private let ctlPool = WorkerPool()
    private let udpBox = UDPReportBox()
    private let peerBox = PeerBox()

    private var controlFd: Int32 = -1
    private var control: ControlChannel?
    private var controlListenFd: Int32 = -1
    private var dataListenFd: Int32 = -1
    private var dataFds: [Int32] = []
    private var udpFd: Int32 = -1

    private var peerStreams = 1
    private var peerBlock = 64 * 1024
    private var peerDirection: Direction = .upload
    private var peerTransport: Transport = .tcp
    private var peerUDPRate: Double = 0
    private var peerUDPPacket = 1200

    init(config: TestConfig) {
        self.config = config
    }

    var liveBytes: Int {
        peerDirection == .upload ? recvCounter.value : sentCounter.value
    }

    var finalBytes: Int { liveBytes }

    var liveIsSenderSide: Bool { peerDirection != .upload }

    var udpReport: UDPReport? {
        peerTransport == .udp && peerDirection == .upload ? udpBox.snapshot : nil
    }

    func prepare() async throws {
        try await onBackground { try self.prepareSync() }
    }

    private func prepareSync() throws {
        let ctl = try Sock.listen(host: "0.0.0.0", port: config.port)
        controlListenFd = ctl.fd
        let data = try Sock.listen(host: "0.0.0.0", port: 0)
        dataListenFd = data.fd
        let udp = try Sock.udpSocket(host: "0.0.0.0", port: 0,
                                     send: config.sendBufferBytes, recv: config.recvBufferBytes)
        udpFd = udp.fd
        Sock.setRecvTimeout(udpFd, ms: 100)

        guard let accepted = Sock.accept(controlListenFd, timeoutMs: 60_000) else {
            throw ProbeError.timeout("60 秒内没有对端连入 \(config.port) 端口")
        }
        controlFd = accepted.fd
        let ch = ControlChannel(fd: controlFd)
        control = ch

        guard let hello = ch.waitFor("hello", timeout: 8) else {
            throw ProbeError.protocolViolation("对端未发送 hello")
        }
        _ = hello

        var ready = WireMessage(cmd: "ready")
        ready.dataPort = data.port
        ready.udpPort = udp.port
        try ch.send(ready)

        guard let cfg = ch.waitFor("config", timeout: 8) else {
            throw ProbeError.protocolViolation("对端未发送 config")
        }
        peerStreams = max(1, cfg.streams ?? 1)
        peerBlock = max(1024, cfg.block ?? 65536)
        peerDirection = Direction(rawValue: cfg.direction ?? "upload") ?? .upload
        peerTransport = Transport(rawValue: cfg.transport ?? "tcp") ?? .tcp
        peerUDPRate = cfg.udpRateBps ?? 0
        peerUDPPacket = max(64, cfg.udpPacket ?? 1200)

        if peerDirection == .bidirectional && peerTransport == .udp {
            var nack = WireMessage(cmd: "ok")
            nack.ok = false
            nack.message = "UDP 不支持双向"
            try? ch.send(nack)
            throw ProbeError.unsupported("UDP 不支持双向测试")
        }

        try ch.send(WireMessage(cmd: "ok", ok: true))

        if peerTransport == .tcp {
            while dataFds.count < peerStreams {
                guard let conn = Sock.accept(dataListenFd, timeoutMs: 15_000) else { break }
                Sock.setNoDelay(conn.fd, cfg.tcpNoDelay ?? true)
                Sock.setBuffers(conn.fd, send: cfg.sndBuf ?? 0, recv: cfg.rcvBuf ?? 0)
                Sock.setRecvTimeout(conn.fd, ms: 100)
                dataFds.append(conn.fd)
            }
            guard !dataFds.isEmpty else {
                throw ProbeError.timeout("对端未建立数据连接")
            }
        }

        guard ch.waitFor("start", timeout: 20) != nil else {
            throw ProbeError.timeout("等待对端开始测试超时")
        }

        if peerTransport == .udp {
            learnPeerAddress()
        }
    }

    /// 客户端在 prepare 阶段会先发一个 1 字节探测包（小于帧头长度，不参与统计），
    /// 这里用裸 recvfrom 拿到它的地址，下行时才知道往哪打。
    private func learnPeerAddress() {
        let buf = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
        defer { buf.deallocate() }
        for _ in 0..<30 {
            if peerBox.value != nil { return }
            var from = sockaddr_in()
            let n = Sock.recvFrom(udpFd, buffer: buf, length: 64, from: &from)
            if n >= 0 && from.sin_port != 0 {
                peerBox.set(from)
                return
            }
        }
    }

    func beginTraffic() throws {
        if peerTransport == .tcp {
            for (i, fd) in dataFds.enumerated() {
                switch peerDirection {
                case .upload:
                    pool.spawn("srv-ul-r\(i)") { Streams.tcpRead(fd: fd, stop: self.stop, recv: self.recvCounter) }
                case .download:
                    pool.spawn("srv-dl-w\(i)") { Streams.tcpWrite(fd: fd, block: self.peerBlock, stop: self.stop, sent: self.sentCounter) }
                case .bidirectional:
                    pool.spawn("srv-bi-w\(i)") { Streams.tcpWrite(fd: fd, block: self.peerBlock, stop: self.stop, sent: self.sentCounter) }
                    pool.spawn("srv-bi-r\(i)") { Streams.tcpRead(fd: fd, stop: self.stop, recv: self.recvCounter) }
                }
            }
        } else {
            switch peerDirection {
            case .upload:
                pool.spawn("srv-udp-r") {
                    Streams.udpReceive(fd: self.udpFd, stop: self.stop, box: self.udpBox, peer: self.peerBox)
                }
            case .download:
                guard let dest = peerBox.value else { return }
                pool.spawn("srv-udp-w") {
                    Streams.udpBlast(fd: self.udpFd, dest: dest,
                                     packetSize: self.peerUDPPacket,
                                     bitsPerSecond: self.peerUDPRate,
                                     stop: self.stop, sent: self.sentCounter)
                }
            case .bidirectional:
                break
            }
        }

        if let ch = control {
            ctlPool.spawn("srv-ctl") {
                while !self.stop.isSet {
                    guard let m = ch.recv(timeout: 0.5) else { continue }
                    if m.cmd == "ping" {
                        var pong = WireMessage(cmd: "pong")
                        pong.t = m.t
                        try? ch.send(pong)
                    }
                }
            }
        }
    }

    func endTraffic() {
        stop.set()
        pool.join(timeout: 3)
        ctlPool.join(timeout: 1)

        guard let ch = control else { return }
        let snap = udpBox.snapshot
        var res = WireMessage(cmd: "result")
        res.rxBytes = recvCounter.value
        res.txBytes = sentCounter.value
        res.lost = snap.lost
        res.expected = snap.expected
        res.jitterMs = snap.jitterMs
        res.elapsedMs = config.durationSeconds * 1000
        try? ch.send(res)
        usleep(120_000) // 留一点时间把最后一个包刷出去
    }

    func measureRTT(samples: Int) async -> [Double]? {
        // 服务端只被动应答 ping，自身不发起测量
        nil
    }

    func cleanup() {
        stop.set()
        if controlFd >= 0 { close(controlFd); controlFd = -1 }
        for fd in dataFds where fd >= 0 { close(fd) }
        dataFds.removeAll()
        if controlListenFd >= 0 { close(controlListenFd); controlListenFd = -1 }
        if dataListenFd >= 0 { close(dataListenFd); dataListenFd = -1 }
        if udpFd >= 0 { close(udpFd); udpFd = -1 }
        control = nil
    }
}
