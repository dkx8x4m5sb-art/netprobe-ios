import Foundation

enum TestMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case outbound
    case loopback
    case lanClient
    case lanServer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .outbound: return "外网测速"
        case .loopback: return "本机回环（基线）"
        case .lanClient: return "局域网（本机作客户端）"
        case .lanServer: return "局域网（本机作服务端）"
        }
    }

    var short: String {
        switch self {
        case .outbound: return "外网"
        case .loopback: return "回环"
        case .lanClient: return "LAN 客户端"
        case .lanServer: return "LAN 服务端"
        }
    }

    var detail: String {
        switch self {
        case .outbound:
            return "对互联网上的测速节点打流，结果反映宽带到该节点的实际能力。数字受节点、路由、时段共同影响，同一个宽带换节点会有差异。"
        case .loopback:
            return "流量走 127.0.0.1，不经过无线芯片。测的是用户态拷贝与协议栈上限，属于基线对照，不能当作网络性能。"
        case .lanClient:
            return "向对端（PC 上的 peer_server.py 或另一台运行本 App 的设备）发起连接并打流，结果反映真实局域网链路能力。"
        case .lanServer:
            return "本机监听端口，由对端连入打流。适合用另一台设备把流量压向这台机器。"
        }
    }

    /// 外网模式走 HTTP，不区分 TCP/UDP，也没有对端地址。
    var isOutbound: Bool { self == .outbound }

    var isLAN: Bool { self == .lanClient || self == .lanServer }
}

enum Transport: String, CaseIterable, Codable, Identifiable, Sendable {
    case tcp
    case udp

    var id: String { rawValue }
    var title: String { self == .tcp ? "TCP" : "UDP" }

    var detail: String {
        switch self {
        case .tcp: return "有拥塞控制与重传，测稳定吞吐。"
        case .udp: return "无重传，测丢包率与抖动，更能暴露链路真实状况。"
        }
    }
}

enum Direction: String, CaseIterable, Codable, Identifiable, Sendable {
    case download
    case upload
    case bidirectional

    var id: String { rawValue }

    var title: String {
        switch self {
        case .download: return "下行"
        case .upload: return "上行"
        case .bidirectional: return "双向"
        }
    }

    var arrow: String {
        switch self {
        case .download: return "↓"
        case .upload: return "↑"
        case .bidirectional: return "↕"
        }
    }
}

struct TestConfig: Codable, Equatable, Sendable {
    var mode: TestMode = .outbound
    var transport: Transport = .tcp
    var direction: Direction = .download

    var durationSeconds: Double = 10
    var streams: Int = 4
    var blockSize: Int = 64 * 1024

    var tcpNoDelay: Bool = true
    var sendBufferBytes: Int = 0
    var recvBufferBytes: Int = 0

    var udpTargetBitsPerSecond: Double = 100_000_000
    var udpPacketSize: Int = 1200
    var udpUnlimited: Bool = false

    var warmupSeconds: Double = 2

    /// 实时读数的刷新间隔（毫秒）。采样仍固定 100 ms，只影响数字与曲线的推送频率。
    var displayIntervalMs: Int = 250

    var host: String = "192.168.1.10"
    var port: UInt16 = 5201

    // MARK: - 外网节点

    /// 选中的节点 ID；为空表示按规则自动分配。
    var nodeID: String?
    /// 为空时是否自动挑最优节点。用户手动选过之后置为 false。
    var autoSelectNode: Bool = true

    /// UDP 不支持双向：两端同时打流会让丢包与抖动归因失效。
    /// 这里统一收敛为上行，并在 UI 里注明。
    var effectiveDirection: Direction {
        if transport == .udp && direction == .bidirectional && !mode.isOutbound {
            return .upload
        }
        return direction
    }

    var effectiveUDPRate: Double {
        udpUnlimited ? 0 : udpTargetBitsPerSecond
    }

    /// 服务端模式下，实际吞吐只能由自己收到的字节算出；下行方向需要来回传导，
    /// 协议里已支持，但测量口径不同，UI 会提示。
    var receiverIsLocal: Bool {
        if mode.isOutbound {
            // 下行时收到的字节由本机统计；上行时只有 URLSession 报的已发送量，
            // 仍可能停在发送缓冲里，按发送端口径标注。
            return effectiveDirection == .download
        }
        switch effectiveDirection {
        case .upload: return mode == .lanServer || mode == .loopback
        case .download: return mode == .lanClient || mode == .loopback
        case .bidirectional: return true
        }
    }

    static func clampBlockSize(_ v: Double) -> Int {
        let e = min(max(v.rounded(), 10), 22)
        return Int(pow(2.0, e))
    }
}

extension TestConfig {
    enum CodingKeys: String, CodingKey {
        case mode, transport, direction
        case durationSeconds, streams, blockSize
        case tcpNoDelay, sendBufferBytes, recvBufferBytes
        case udpTargetBitsPerSecond, udpPacketSize, udpUnlimited
        case warmupSeconds, host, port, displayIntervalMs
        case nodeID, autoSelectNode
    }

    /// 手写解码只为一件事：旧版本存下的历史记录里没有 `autoSelectNode` 等新字段，
    /// 合成解码遇到缺失的键会直接抛错，导致整份历史被清空。
    /// 这里对每个字段都给了缺省值，老记录能继续读出来。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(TestMode.self, forKey: .mode) ?? .outbound
        transport = try c.decodeIfPresent(Transport.self, forKey: .transport) ?? .tcp
        direction = try c.decodeIfPresent(Direction.self, forKey: .direction) ?? .download
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 10
        streams = try c.decodeIfPresent(Int.self, forKey: .streams) ?? 4
        blockSize = try c.decodeIfPresent(Int.self, forKey: .blockSize) ?? 64 * 1024
        tcpNoDelay = try c.decodeIfPresent(Bool.self, forKey: .tcpNoDelay) ?? true
        sendBufferBytes = try c.decodeIfPresent(Int.self, forKey: .sendBufferBytes) ?? 0
        recvBufferBytes = try c.decodeIfPresent(Int.self, forKey: .recvBufferBytes) ?? 0
        udpTargetBitsPerSecond = try c.decodeIfPresent(Double.self, forKey: .udpTargetBitsPerSecond) ?? 100_000_000
        udpPacketSize = try c.decodeIfPresent(Int.self, forKey: .udpPacketSize) ?? 1200
        udpUnlimited = try c.decodeIfPresent(Bool.self, forKey: .udpUnlimited) ?? false
        warmupSeconds = try c.decodeIfPresent(Double.self, forKey: .warmupSeconds) ?? 2
        displayIntervalMs = try c.decodeIfPresent(Int.self, forKey: .displayIntervalMs) ?? 250
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? "192.168.1.10"
        port = try c.decodeIfPresent(UInt16.self, forKey: .port) ?? 5201
        nodeID = try c.decodeIfPresent(String.self, forKey: .nodeID)
        autoSelectNode = try c.decodeIfPresent(Bool.self, forKey: .autoSelectNode) ?? true
    }
}
