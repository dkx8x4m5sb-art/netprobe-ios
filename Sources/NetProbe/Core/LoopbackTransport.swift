import Foundation
import Darwin

/// 回环模式：在同一进程内起 server 与 client，流量真实走 127.0.0.1:port。
/// 接收侧计数与业务同进程，因此读到的就是内核真正交付的字节，不需要控制通道回传。
final class LoopbackTransport: TrafficTransport {
    private let config: TestConfig
    private let recvCounter = Counter()
    private let sentCounter = Counter()
    private let stop = StopToken()
    private let rttStop = StopToken()
    private let pool = WorkerPool()
    private let rttPool = WorkerPool()
    private let udpBox = UDPReportBox()

    private var listenFd: Int32 = -1
    private var clientFds: [Int32] = []
    private var serverFds: [Int32] = []
    private var udpClientFd: Int32 = -1
    private var udpServerFd: Int32 = -1
    private var udpClientAddr = sockaddr_in()
    private var udpServerAddr = sockaddr_in()

    private var rttListenFd: Int32 = -1
    private var rttClientFd: Int32 = -1
    private var rttEchoFd: Int32 = -1

    init(config: TestConfig) {
        self.config = config
    }

    var liveBytes: Int { recvCounter.value }
    var finalBytes: Int { recvCounter.value }
    var udpReport: UDPReport? {
        config.transport == .udp ? udpBox.snapshot : nil
    }

    func prepare() async throws {
        try await onBackground { try self.prepareSync() }
    }

    private func prepareSync() throws {
        if config.transport == .tcp {
            let listener = try Sock.listen(host: "127.0.0.1", port: 0)
            listenFd = listener.fd
            for _ in 0..<max(1, config.streams) {
                let client = try Sock.connect(host: "127.0.0.1", port: listener.port, timeoutMs: 2000)
                Sock.setNoDelay(client, config.tcpNoDelay)
                Sock.setBuffers(client, send: config.sendBufferBytes, recv: config.recvBufferBytes)
                Sock.setRecvTimeout(client, ms: 100)

                guard let accepted = Sock.accept(listenFd, timeoutMs: 2000) else {
                    close(client)
                    throw ProbeError.timeout("回环 accept 超时")
                }
                let server = accepted.fd
                Sock.setNoDelay(server, config.tcpNoDelay)
                Sock.setBuffers(server, send: config.sendBufferBytes, recv: config.recvBufferBytes)
                Sock.setRecvTimeout(server, ms: 100)

                clientFds.append(client)
                serverFds.append(server)
            }
        } else {
            let server = try Sock.udpSocket(host: "127.0.0.1", port: 0,
                                            send: config.sendBufferBytes, recv: config.recvBufferBytes)
            udpServerFd = server.fd
            udpServerAddr = Sock.makeAddr(host: "127.0.0.1", port: server.port)!

            let client = try Sock.udpSocket(host: "127.0.0.1", port: 0,
                                            send: config.sendBufferBytes, recv: config.recvBufferBytes)
            udpClientFd = client.fd
            udpClientAddr = Sock.makeAddr(host: "127.0.0.1", port: client.port)!
            Sock.setRecvTimeout(udpServerFd, ms: 100)
            Sock.setRecvTimeout(udpClientFd, ms: 100)
        }

        // 时延探针单独用一条 TCP 连接，避免和吞吐流互相干扰
        let echo = try Sock.listen(host: "127.0.0.1", port: 0)
        rttListenFd = echo.fd
        rttClientFd = try Sock.connect(host: "127.0.0.1", port: echo.port, timeoutMs: 2000)
        Sock.setNoDelay(rttClientFd, true)
        Sock.setRecvTimeout(rttClientFd, ms: 2000)
        guard let acc = Sock.accept(rttListenFd, timeoutMs: 2000) else {
            throw ProbeError.timeout("时延探针握手超时")
        }
        rttEchoFd = acc.fd
        Sock.setRecvTimeout(rttEchoFd, ms: 200)
    }

    func beginTraffic() throws {
        let dir = config.effectiveDirection

        if config.transport == .tcp {
            for (i, pair) in zip(clientFds, serverFds).enumerated() {
                let (client, server) = pair
                switch dir {
                case .download:
                    pool.spawn("lb-dl-w\(i)") { Streams.tcpWrite(fd: server, block: self.config.blockSize, stop: self.stop, sent: self.sentCounter) }
                    pool.spawn("lb-dl-r\(i)") { Streams.tcpRead(fd: client, stop: self.stop, recv: self.recvCounter) }
                case .upload:
                    pool.spawn("lb-ul-w\(i)") { Streams.tcpWrite(fd: client, block: self.config.blockSize, stop: self.stop, sent: self.sentCounter) }
                    pool.spawn("lb-ul-r\(i)") { Streams.tcpRead(fd: server, stop: self.stop, recv: self.recvCounter) }
                case .bidirectional:
                    pool.spawn("lb-bi-w\(i)") { Streams.tcpWrite(fd: client, block: self.config.blockSize, stop: self.stop, sent: self.sentCounter) }
                    pool.spawn("lb-bi-r\(i)") { Streams.tcpRead(fd: server, stop: self.stop, recv: self.recvCounter) }
                    pool.spawn("lb-bi-w2\(i)") { Streams.tcpWrite(fd: server, block: self.config.blockSize, stop: self.stop, sent: self.sentCounter) }
                    pool.spawn("lb-bi-r2\(i)") { Streams.tcpRead(fd: client, stop: self.stop, recv: self.recvCounter) }
                }
            }
        } else {
            switch dir {
            case .download:
                pool.spawn("lb-udp-dl-r") {
                    Streams.udpReceive(fd: self.udpClientFd, stop: self.stop, box: self.udpBox)
                }
                pool.spawn("lb-udp-dl-w") {
                    Streams.udpBlast(fd: self.udpServerFd, dest: self.udpClientAddr,
                                     packetSize: self.config.udpPacketSize,
                                     bitsPerSecond: self.config.effectiveUDPRate,
                                     stop: self.stop, sent: self.sentCounter)
                }
            case .upload, .bidirectional:
                pool.spawn("lb-udp-ul-r") {
                    Streams.udpReceive(fd: self.udpServerFd, stop: self.stop, box: self.udpBox)
                }
                pool.spawn("lb-udp-ul-w") {
                    Streams.udpBlast(fd: self.udpClientFd, dest: self.udpServerAddr,
                                     packetSize: self.config.udpPacketSize,
                                     bitsPerSecond: self.config.effectiveUDPRate,
                                     stop: self.stop, sent: self.sentCounter)
                }
            }
        }

        // 时延回声线程常驻
        if rttEchoFd >= 0 {
            rttPool.spawn("lb-rtt-echo") { Streams.tcpEchoServer(fd: self.rttEchoFd, stop: self.rttStop) }
        }
    }

    func endTraffic() {
        stop.set()
        pool.join(timeout: 3)
    }

    func measureRTT(samples: Int) async -> [Double]? {
        guard rttClientFd >= 0 else { return nil }
        return await withCheckedContinuation { (cont: CheckedContinuation<[Double]?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                var out: [Double] = []
                var payload = [UInt8](repeating: 0x5A, count: 8)
                var buf = [UInt8](repeating: 0, count: 8)
                for _ in 0..<max(1, samples) {
                    let t0 = MonoClock.now()
                    let w = payload.withUnsafeBytes { write(self.rttClientFd, $0.baseAddress, 8) }
                    if w != 8 { break }
                    var got = 0
                    while got < 8 {
                        let r = buf.withUnsafeMutableBytes { p -> Int in
                            read(self.rttClientFd, p.baseAddress! + got, 8 - got)
                        }
                        if r <= 0 { break }
                        got += r
                    }
                    if got < 8 { break }
                    out.append(MonoClock.delta(from: t0, to: MonoClock.now()) * 1000)
                }
                cont.resume(returning: out.isEmpty ? nil : out)
            }
        }
    }

    func cleanup() {
        rttStop.set()
        stop.set()
        rttPool.join(timeout: 1)
        for fd in clientFds + serverFds where fd >= 0 { close(fd) }
        clientFds.removeAll(); serverFds.removeAll()
        if listenFd >= 0 { close(listenFd); listenFd = -1 }
        if udpClientFd >= 0 { close(udpClientFd); udpClientFd = -1 }
        if udpServerFd >= 0 { close(udpServerFd); udpServerFd = -1 }
        if rttClientFd >= 0 { close(rttClientFd); rttClientFd = -1 }
        if rttEchoFd >= 0 { close(rttEchoFd); rttEchoFd = -1 }
        if rttListenFd >= 0 { close(rttListenFd); rttListenFd = -1 }
    }
}
