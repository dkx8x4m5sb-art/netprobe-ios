import Foundation
import Darwin

/// 收发循环。全部在裸线程上跑，靠 `StopToken` 退出，
/// 读端一律设置 SO_RCVTIMEO，否则阻塞在 read 上无法响应停止。
enum Streams {
    static func tcpWrite(fd: Int32, block: Int, stop: StopToken, sent: Counter) {
        let size = max(block, 1024)
        let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { buf.deallocate() }
        memset(buf, 0x5A, size)

        while !stop.isSet {
            var off = 0
            while off < size {
                let n = write(fd, buf + off, size - off)
                if n > 0 {
                    off += n
                } else if n == 0 {
                    return
                } else {
                    let e = errno
                    if e == EAGAIN || e == EWOULDBLOCK || e == EINTR { continue }
                    return
                }
            }
            sent.add(size)
        }
    }

    static func tcpRead(fd: Int32, stop: StopToken, recv: Counter) {
        let cap = 256 * 1024
        let buf = UnsafeMutableRawPointer.allocate(byteCount: cap, alignment: 16)
        defer { buf.deallocate() }

        while !stop.isSet {
            let n = read(fd, buf, cap)
            if n > 0 {
                recv.add(n)
            } else if n == 0 {
                return
            } else {
                let e = errno
                if e == EAGAIN || e == EWOULDBLOCK || e == EINTR { continue }
                return
            }
        }
    }

    static func udpBlast(fd: Int32, dest: sockaddr_in, packetSize: Int,
                         bitsPerSecond: Double, stop: StopToken, sent: Counter) {
        let size = max(packetSize, UDPFrame.headerSize + 8)
        let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { buf.deallocate() }
        memset(buf, 0x5A, size)

        var seq: UInt32 = 0

        if bitsPerSecond <= 0 {
            while !stop.isSet {
                UDPFrame.encode(seq: seq, tsMicros: MonoClock.nowMicros32(), into: buf)
                let n = Sock.sendTo(fd, buffer: buf, length: size, dest: dest)
                if n > 0 { sent.add(n) }
                seq &+= 1
            }
            return
        }

        // 令牌桶：按 1ms 粒度结算，突发上限限制在 64 个包，避免长时间停顿后一次性倾泻
        let bytesPerSecond = bitsPerSecond / 8
        let capBurst = Double(size) * 64
        var budget: Double = 0
        var last = MonoClock.now()

        while !stop.isSet {
            let now = MonoClock.now()
            let dt = Double(now &- last) / 1_000_000_000
            if dt < 0.001 {
                usleep(400)
                continue
            }
            last = now
            budget = min(budget + bytesPerSecond * dt, capBurst)

            var sentCount = 0
            while budget >= Double(size) && !stop.isSet && sentCount < 4000 {
                UDPFrame.encode(seq: seq, tsMicros: MonoClock.nowMicros32(), into: buf)
                let n = Sock.sendTo(fd, buffer: buf, length: size, dest: dest)
                if n > 0 { sent.add(n) }
                budget -= Double(size)
                seq &+= 1
                sentCount += 1
            }
        }
    }

    static func udpReceive(fd: Int32, stop: StopToken, box: UDPReportBox,
                           peer: PeerBox? = nil, echoTo: Int32? = nil) {
        let cap = 65536
        let buf = UnsafeMutableRawPointer.allocate(byteCount: cap, alignment: 16)
        defer { buf.deallocate() }

        while !stop.isSet {
            var from = sockaddr_in()
            let n = Sock.recvFrom(fd, buffer: buf, length: cap, from: &from)
            if n >= UDPFrame.headerSize {
                let header = UDPFrame.decode(buf)
                box.record(seq: header.seq, tsMicros: header.tsMicros,
                           recvMicros: MonoClock.nowMicros32(), payloadBytes: n)
                peer?.set(from)
                if let echo = echoTo {
                    _ = Sock.sendTo(echo, buffer: buf, length: n, dest: from)
                }
            } else if n < 0 {
                let e = errno
                if e == EAGAIN || e == EWOULDBLOCK || e == EINTR { continue }
                if e == ECONNREFUSED { continue }
                return
            }
        }
    }

    /// TCP 回环时延探针：8 字节读写往返。
    static func tcpEchoServer(fd: Int32, stop: StopToken) {
        let cap = 4096
        let buf = UnsafeMutableRawPointer.allocate(byteCount: cap, alignment: 16)
        defer { buf.deallocate() }
        while !stop.isSet {
            let n = read(fd, buf, cap)
            if n > 0 {
                var off = 0
                while off < n {
                    let w = write(fd, buf + off, n - off)
                    if w <= 0 { return }
                    off += w
                }
            } else if n == 0 {
                return
            } else {
                let e = errno
                if e == EAGAIN || e == EWOULDBLOCK || e == EINTR { continue }
                return
            }
        }
    }
}

/// 记录上次收到数据报的对端地址（UDP 下行时需要它才知道往哪打）。
final class PeerBox {
    private let lock = NSLock()
    private var addr: sockaddr_in?

    func set(_ a: sockaddr_in) {
        lock.lock(); addr = a; lock.unlock()
    }

    var value: sockaddr_in? {
        lock.lock(); defer { lock.unlock() }
        return addr
    }
}

/// 只有外网模式才有的一组质量指标。
///
/// `failures` 是延迟探测里超时或被拒的次数占比，属于**应用层**观测：
/// HTTP 跑在 TCP 上，真丢包会被重传掩盖，所以这里的数字比链路丢包率偏低，
/// 用来横向比较节点质量可以，不能当成物理层丢包。
struct ProbeQuality: Sendable {
    let attempts: Int
    let failures: Int
    let connectMs: Double?

    var lossPercent: Double {
        guard attempts > 0 else { return 0 }
        return Double(failures) / Double(attempts) * 100
    }
}

protocol TrafficTransport: AnyObject {
    /// 运行中可读的最佳估计（回环与接收侧准确；发送侧含未上链路的缓冲）
    var liveBytes: Int { get }
    /// 结束后可读的权威字节数（接收端口径）
    var finalBytes: Int { get }
    var liveIsSenderSide: Bool { get }
    var udpReport: UDPReport? { get }
    var quality: ProbeQuality? { get }

    func prepare() async throws
    func beginTraffic() throws
    func endTraffic()
    func measureRTT(samples: Int) async -> [Double]?
    func cleanup()
}

extension TrafficTransport {
    var liveIsSenderSide: Bool { false }
    var udpReport: UDPReport? { nil }
    var quality: ProbeQuality? { nil }
}

/// 把阻塞式准备工作挪到后台线程，避免卡住主线程（LAN 连接最长等 5s）。
func onBackground<T>(_ body: @escaping () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { cont in
        DispatchQueue.global(qos: .userInitiated).async {
            do { cont.resume(returning: try body()) }
            catch { cont.resume(throwing: error) }
        }
    }
}
