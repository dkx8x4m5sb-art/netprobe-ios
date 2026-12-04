import Foundation
import Darwin

/// 行分隔 JSON（NDJSON）。控制通道只走控制信令，数据一律走独立连接，
/// 避免控制消息和流量在同一条流上互相阻塞。
struct WireMessage: Codable {
    var cmd: String
    var v: Int = 1

    var transport: String?
    var direction: String?
    var streams: Int?
    var block: Int?
    var durationMs: Int?
    var udpRateBps: Double?
    var udpPacket: Int?
    var tcpNoDelay: Bool?
    var sndBuf: Int?
    var rcvBuf: Int?
    var warmupMs: Int?

    var dataPort: UInt16?
    var udpPort: UInt16?
    var t: Double?
    var ok: Bool?
    var message: String?

    var rxBytes: Int?
    var txBytes: Int?
    var lost: Int?
    var expected: Int?
    var jitterMs: Double?
    var elapsedMs: Double?
}

final class ControlChannel {
    let fd: Int32
    private var buffer: [UInt8] = []
    private let lock = NSLock()
    private let encoder = JSONEncoder()

    init(fd: Int32) {
        self.fd = fd
        Sock.setRecvTimeout(fd, ms: 100)
    }

    func send(_ m: WireMessage) throws {
        guard var data = try? encoder.encode(m) else {
            throw ProbeError.protocolViolation("消息编码失败")
        }
        data.append(0x0A)
        try data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 {
                    let e = errno
                    if e == EAGAIN || e == EINTR { continue }
                    throw ProbeError.connect("控制通道写入失败：\(errnoText(e))")
                }
                off += n
            }
        }
    }

    func recv(timeout: TimeInterval) -> WireMessage? {
        lock.lock()
        defer { lock.unlock() }

        let deadline = Date().addingTimeInterval(timeout)
        let chunkSize = 8192
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        while true {
            if let idx = buffer.firstIndex(of: 0x0A) {
                let line = Array(buffer[..<idx])
                buffer.removeFirst(idx + 1)
                if line.isEmpty { continue }
                if let m = try? JSONDecoder().decode(WireMessage.self, from: Data(line)) {
                    return m
                }
                continue
            }

            let n = read(fd, &chunk, chunkSize)
            if n > 0 {
                buffer.append(contentsOf: chunk[0..<n])
            } else if n == 0 {
                return nil
            } else {
                let e = errno
                if e == EAGAIN || e == EWOULDBLOCK || e == EINTR {
                    if Date() > deadline { return nil }
                    continue
                }
                return nil
            }
        }
    }

    func waitFor(_ cmd: String, timeout: TimeInterval) -> WireMessage? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            guard let m = recv(timeout: max(0.05, deadline.timeIntervalSinceNow)) else { return nil }
            if m.cmd == cmd { return m }
        }
        return nil
    }
}
