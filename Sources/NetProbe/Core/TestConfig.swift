import Foundation

enum TestMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case loopback
    case lanClient
    case lanServer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .loopback: return "本机回环"
        case .lanClient: return "局域网（本机作客户端）"
        case .lanServer: return "局域网（本机作服务端）"
        }
    }

    var short: String {
        switch self {
        case .loopback: return "回环"
        case .lanClient: return "LAN 客户端"
        case .lanServer: return "LAN 服务端"
        }
    }

    var detail: String {
        switch self {
        case .loopback:
            return "流量走 127.0.0.1，不经过无线芯片。测的是用户态拷贝与协议栈上限，属于基线对照，不能当作网络性能。"
        case .lanClient:
            return "向对端（PC 上的 peer_server.py 或另一台运行本 App 的设备）发起连接并打流，结果反映真实链路能力。"
        case .lanServer:
            return "本机监听端口，由对端连入打流。适合用另一台设备把流量压向这台机器。"
        }
    }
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
    var mode: TestMode = .loopback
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

    var host: String = "192.168.1.10"
    var port: UInt16 = 5201

    /// UDP 不支持双向：两端同时打流会让丢包与抖动归因失效。
    /// 这里统一收敛为上行，并在 UI 里注明。
    var effectiveDirection: Direction {
        if transport == .udp && direction == .bidirectional { return .upload }
        return direction
    }

    var effectiveUDPRate: Double {
        udpUnlimited ? 0 : udpTargetBitsPerSecond
    }

    /// 服务端模式下，实际吞吐只能由自己收到的字节算出；下行方向需要来回传导，
    /// 协议里已支持，但测量口径不同，UI 会提示。
    var receiverIsLocal: Bool {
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
