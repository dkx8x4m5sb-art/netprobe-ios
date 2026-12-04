import Foundation
import Darwin

enum ProbeError: LocalizedError {
    case badAddress(String)
    case socket(String)
    case connect(String)
    case bind(String)
    case timeout(String)
    case protocolViolation(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .badAddress(let h): return "地址无法解析：\(h)"
        case .socket(let m): return "创建 socket 失败：\(m)"
        case .connect(let m): return "连接失败：\(m)"
        case .bind(let m): return "绑定端口失败：\(m)"
        case .timeout(let m): return "超时：\(m)"
        case .protocolViolation(let m): return "协议错误：\(m)"
        case .unsupported(let m): return "不支持：\(m)"
        }
    }
}

func errnoText(_ code: Int32 = errno) -> String {
    String(cString: strerror(code))
}

/// 线程安全计数器。接收侧按块累加，主线程每 100ms 读取一次。
final class Counter {
    private let lock = NSLock()
    private var v: Int = 0

    func add(_ n: Int) {
        guard n != 0 else { return }
        lock.lock(); v += n; lock.unlock()
    }

    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return v
    }

    func reset() {
        lock.lock(); v = 0; lock.unlock()
    }
}

final class StopToken {
    private let lock = NSLock()
    private var flag = false

    func set() { lock.lock(); flag = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

/// 把裸线程包成组，便于统一收束。
final class WorkerPool {
    private let group = DispatchGroup()

    func spawn(_ name: String, _ body: @escaping () -> Void) {
        group.enter()
        let thread = Thread { [group] in
            body()
            group.leave()
        }
        thread.name = name
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func join(timeout: TimeInterval = 6) {
        _ = group.wait(timeout: .now() + timeout)
    }
}

enum Sock {
    static func makeAddr(host: String, port: UInt16) -> sockaddr_in? {
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        if host.isEmpty || host == "0.0.0.0" || host == "*" {
            addr.sin_addr.s_addr = 0
            return addr
        }
        var ok = false
        ok = withUnsafeMutableBytes(of: &addr.sin_addr) { raw in
            inet_pton(AF_INET, host, raw.baseAddress) == 1
        }
        return ok ? addr : nil
    }

    @discardableResult
    static func setInt(_ fd: Int32, _ level: Int32, _ name: Int32, _ value: Int32) -> Bool {
        var v = value
        return setsockopt(fd, level, name, &v, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    /// 关键：不设这个，对端关闭连接时 write 会触发 SIGPIPE 直接杀掉进程。
    static func disableSigPipe(_ fd: Int32) {
        _ = setInt(fd, SOL_SOCKET, SO_NOSIGPIPE, 1)
    }

    static func setNoDelay(_ fd: Int32, _ on: Bool) {
        _ = setInt(fd, IPPROTO_TCP, TCP_NODELAY, on ? 1 : 0)
    }

    static func setBuffers(_ fd: Int32, send: Int, recv: Int) {
        if send > 0 { _ = setInt(fd, SOL_SOCKET, SO_SNDBUF, Int32(send)) }
        if recv > 0 { _ = setInt(fd, SOL_SOCKET, SO_RCVBUF, Int32(recv)) }
    }

    static func setRecvTimeout(_ fd: Int32, ms: Int) {
        var tv = timeval(tv_sec: ms / 1000, tv_usec: Int32((ms % 1000) * 1000))
        _ = withUnsafePointer(to: &tv) {
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    static func localPort(_ fd: Int32) -> UInt16 {
        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let rc = withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        return rc == 0 ? UInt16(bigEndian: addr.sin_port) : 0
    }

    static func peerDescription(_ addr: sockaddr_in) -> String {
        var a = addr
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var host = "?"
        _ = withUnsafeMutableBytes(of: &a.sin_addr) { raw in
            inet_ntop(AF_INET, raw.baseAddress, &buf, socklen_t(INET_ADDRSTRLEN))
        }
        if let cstr = String(validatingUTF8: buf) { host = cstr }
        return "\(host):\(UInt16(bigEndian: addr.sin_port))"
    }

    static func connect(host: String, port: UInt16, timeoutMs: Int32 = 5000) throws -> Int32 {
        guard var addr = makeAddr(host: host, port: port) else {
            throw ProbeError.badAddress(host)
        }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ProbeError.socket(errnoText()) }
        disableSigPipe(fd)

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let rc = withUnsafePointer(to: &addr) { p -> Int32 in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if rc != 0 {
            if errno != EINPROGRESS {
                let msg = errnoText()
                close(fd)
                throw ProbeError.connect(msg)
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let pr = poll(&pfd, 1, timeoutMs)
            if pr == 0 {
                close(fd)
                throw ProbeError.timeout("连接 \(host):\(port) 超过 \(timeoutMs)ms")
            }
            if pr < 0 {
                let msg = errnoText()
                close(fd)
                throw ProbeError.connect(msg)
            }
            var err: Int32 = 0
            var elen = socklen_t(MemoryLayout<Int32>.size)
            _ = getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &elen)
            if err != 0 {
                close(fd)
                throw ProbeError.connect(String(cString: strerror(err)))
            }
        }
        _ = fcntl(fd, F_SETFL, flags)
        return fd
    }

    static func listen(host: String = "0.0.0.0", port: UInt16, backlog: Int32 = 64) throws -> (fd: Int32, port: UInt16) {
        guard var addr = makeAddr(host: host, port: port) else {
            throw ProbeError.badAddress(host)
        }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ProbeError.socket(errnoText()) }
        disableSigPipe(fd)
        _ = setInt(fd, SOL_SOCKET, SO_REUSEADDR, 1)

        let brc = withUnsafePointer(to: &addr) { p -> Int32 in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard brc == 0 else {
            let msg = errnoText()
            close(fd)
            throw ProbeError.bind("\(host):\(port) \(msg)")
        }
        guard Darwin.listen(fd, backlog) == 0 else {
            let msg = errnoText()
            close(fd)
            throw ProbeError.bind(msg)
        }
        return (fd, localPort(fd))
    }

    static func accept(_ listenFd: Int32, timeoutMs: Int32) -> (fd: Int32, addr: sockaddr_in)? {
        var pfd = pollfd(fd: listenFd, events: Int16(POLLIN), revents: 0)
        let pr = poll(&pfd, 1, timeoutMs)
        guard pr > 0 else { return nil }

        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let c = withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.accept(listenFd, sa, &len)
            }
        }
        guard c >= 0 else { return nil }
        disableSigPipe(c)
        return (c, addr)
    }

    static func udpSocket(host: String = "0.0.0.0", port: UInt16 = 0,
                          send: Int = 0, recv: Int = 0) throws -> (fd: Int32, port: UInt16) {
        guard var addr = makeAddr(host: host, port: port) else {
            throw ProbeError.badAddress(host)
        }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw ProbeError.socket(errnoText()) }
        disableSigPipe(fd)
        setBuffers(fd, send: send, recv: recv)
        let brc = withUnsafePointer(to: &addr) { p -> Int32 in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard brc == 0 else {
            let msg = errnoText()
            close(fd)
            throw ProbeError.bind("\(host):\(port) \(msg)")
        }
        return (fd, localPort(fd))
    }

    static func sendTo(_ fd: Int32, buffer: UnsafeRawPointer, length: Int, dest: sockaddr_in) -> Int {
        var d = dest
        return withUnsafePointer(to: &d) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                sendto(fd, buffer, length, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    static func recvFrom(_ fd: Int32, buffer: UnsafeMutableRawPointer, length: Int,
                         from: inout sockaddr_in) -> Int {
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        return withUnsafeMutablePointer(to: &from) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                recvfrom(fd, buffer, length, 0, sa, &len)
            }
        }
    }
}

enum ProcessCPU {
    static func totalSeconds() -> Double {
        var info = task_thread_times_info()
        var count = mach_msg_type_number_t(MemoryLayout<task_thread_times_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_THREAD_TIMES_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let u = Double(info.user_time.seconds) + Double(info.user_time.microseconds) / 1_000_000
        let s = Double(info.system_time.seconds) + Double(info.system_time.microseconds) / 1_000_000
        return u + s
    }
}
