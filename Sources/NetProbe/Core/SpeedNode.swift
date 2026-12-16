import Foundation

/// 节点所属区域。分组的顺序即是界面里的展示顺序。
enum NodeRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case mainland
    case carrier
    case hkmo
    case asia
    case europe
    case america
    case global
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mainland: return "中国大陆"
        case .carrier: return "运营商（实验）"
        case .hkmo: return "中国港澳台"
        case .asia: return "亚太其他"
        case .europe: return "欧洲"
        case .america: return "美洲"
        case .global: return "全球（Anycast）"
        case .custom: return "自定义"
        }
    }

    var order: Int {
        switch self {
        case .mainland: return 0
        case .carrier: return 1
        case .hkmo: return 2
        case .asia: return 3
        case .europe: return 4
        case .america: return 5
        case .global: return 6
        case .custom: return 7
        }
    }
}

/// 统一请求头。
///
/// 内置镜像站与 Ookla 节点都按 UA 做过过滤：给个普通浏览器 UA 最省事，
/// 用 URLSession 的默认值（NetProbe/1.0 CFNetwork/…）容易被当成爬虫拒掉。
enum HTTPHeaders {
    static let browserUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
}

/// 一个可测速的端点。
///
/// 下载地址支持两种取数方式：
/// - URL 里含 `{bytes}` 占位符（Cloudflare 这种按参数返回定长数据）；
/// - 不含占位符时改用 HTTP `Range` 请求，读满指定字节即断开，
///   这样任意大文件都能当测速源，不必真的把 40 MB 传完。
struct SpeedNode: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var region: NodeRegion
    /// 运营方或 ISP 名称，界面上作为副标题
    var carrier: String
    var downloadURL: String
    /// 上传端点；为空表示该节点只能测下行
    var uploadURL: String?
    /// 延迟探测地址，通常是一个极小的响应
    var latencyURL: String
    var note: String?
    var builtin: Bool = false

    var supportsUpload: Bool {
        guard let u = uploadURL else { return false }
        return !u.isEmpty
    }

    /// 把模板里的 `{bytes}` 换成实际字节数。
    func downloadRequestURL(bytes: Int) -> URL? {
        Self.makeURL(downloadURL, bytes: bytes)
    }

    func uploadRequestURL() -> URL? {
        guard let u = uploadURL, !u.isEmpty else { return nil }
        return Self.makeURL(u, bytes: 0)
    }

    var latencyRequestURL: URL? {
        Self.makeURL(latencyURL, bytes: 1)
    }

    /// 下载地址是否为参数式（而非 Range 式）。
    var usesByteParameter: Bool { downloadURL.contains("{bytes}") }

    /// 节点目录入库前的轻量校验。
    ///
    /// `{bytes}` 只替换为 0 后再交给 URL 校验，避免占位符让合法地址被误判。
    var hasValidEndpoints: Bool {
        guard hasValidHTTPURL(downloadURL) else { return false }
        if let uploadURL, !uploadURL.isEmpty {
            guard hasValidHTTPURL(uploadURL) else { return false }
        }
        if !latencyURL.isEmpty {
            guard hasValidHTTPURL(latencyURL) else { return false }
        }
        return true
    }

    private static func makeURL(_ template: String, bytes: Int) -> URL? {
        let s = template.replacingOccurrences(of: "{bytes}", with: String(max(0, bytes)))
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return u
    }

    private func hasValidHTTPURL(_ template: String) -> Bool {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let u = Self.makeURL(trimmed, bytes: 0),
              let host = u.host, !host.isEmpty else { return false }
        return true
    }
}

/// 内置节点清单。
/// 选点原则：只用**路径长期稳定**的公开资源，避免把某个版本号写死导致几个月后全变死链。
/// 镜像站统一用 Ubuntu 仓库的标准索引文件 `ls-lR.gz`（约 40 MB，多年不变），
/// 通过 Range 请求读固定字节，既快又能反映真实带宽。
extension SpeedNode {
    enum CodingKeys: String, CodingKey {
        case id, name, region, carrier
        case downloadURL, uploadURL, latencyURL
        case note, builtin
    }

    /// 手写解码：导入模板里通常不写 `builtin` 与 `region`，
    /// 用合成解码会因缺键直接失败；这里全部按「缺失即默认」处理。
    /// `region` 遇到无法识别的值时退回 `.custom`，不因为一个字段写错就让整批导入失败。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        region = (try? c.decode(NodeRegion.self, forKey: .region)) ?? .custom
        carrier = try c.decodeIfPresent(String.self, forKey: .carrier) ?? ""
        downloadURL = try c.decodeIfPresent(String.self, forKey: .downloadURL) ?? ""
        uploadURL = try c.decodeIfPresent(String.self, forKey: .uploadURL)
        latencyURL = try c.decodeIfPresent(String.self, forKey: .latencyURL) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note)
        builtin = try c.decodeIfPresent(Bool.self, forKey: .builtin) ?? false
    }
}

enum BuiltinNodes {
    static let all: [SpeedNode] = mainland + asia + europe + america + global

    private static let mainland: [SpeedNode] = [
        SpeedNode(
            id: "aliyun-cn",
            name: "阿里云 · 北京",
            region: .mainland,
            carrier: "阿里云",
            downloadURL: "https://mirrors.aliyun.com/ubuntu/ls-lR.gz",
            uploadURL: nil,
            latencyURL: "https://mirrors.aliyun.com/ubuntu/ls-lR.gz",
            note: "公共镜像源，仅测下行",
            builtin: true),
        SpeedNode(
            id: "tencent-cn",
            name: "腾讯云 · 上海",
            region: .mainland,
            carrier: "腾讯云",
            downloadURL: "https://mirrors.cloud.tencent.com/ubuntu/ls-lR.gz",
            uploadURL: nil,
            latencyURL: "https://mirrors.cloud.tencent.com/ubuntu/ls-lR.gz",
            note: "公共镜像源，仅测下行",
            builtin: true),
        SpeedNode(
            id: "huawei-cn",
            name: "华为云 · 北京",
            region: .mainland,
            carrier: "华为云",
            downloadURL: "https://mirrors.huaweicloud.com/ubuntu/ls-lR.gz",
            uploadURL: nil,
            latencyURL: "https://mirrors.huaweicloud.com/ubuntu/ls-lR.gz",
            note: "公共镜像源，仅测下行",
            builtin: true),
    ]

    private static let asia: [SpeedNode] = [
        SpeedNode(
            id: "jaist-jp",
            name: "JAIST · 日本石川",
            region: .asia,
            carrier: "JAIST",
            downloadURL: "https://ftp.jaist.ac.jp/pub/Linux/ubuntu/ls-lR.gz",
            uploadURL: nil,
            latencyURL: "https://ftp.jaist.ac.jp/pub/Linux/ubuntu/ls-lR.gz",
            note: "公共镜像源，仅测下行",
            builtin: true),
        SpeedNode(
            id: "kaist-kr",
            name: "KAIST · 韩国大田",
            region: .asia,
            carrier: "KAIST",
            downloadURL: "https://ftp.kaist.ac.kr/ubuntu/ls-lR.gz",
            uploadURL: nil,
            latencyURL: "https://ftp.kaist.ac.kr/ubuntu/ls-lR.gz",
            note: "公共镜像源，仅测下行",
            builtin: true),
    ]

    private static let europe: [SpeedNode] = [
        SpeedNode(
            id: "fau-de",
            name: "FAU · 德国埃尔朗根",
            region: .europe,
            carrier: "Friedrich-Alexander-Universität",
            downloadURL: "https://ftp.fau.de/ubuntu/ls-lR.gz",
            uploadURL: nil,
            latencyURL: "https://ftp.fau.de/ubuntu/ls-lR.gz",
            note: "公共镜像源，仅测下行",
            builtin: true),
    ]

    private static let america: [SpeedNode] = [
        SpeedNode(
            id: "kernel-us",
            name: "Kernel.org · 美国",
            region: .america,
            carrier: "Kernel.org",
            downloadURL: "https://mirrors.kernel.org/ubuntu/ls-lR.gz",
            uploadURL: nil,
            latencyURL: "https://mirrors.kernel.org/ubuntu/ls-lR.gz",
            note: "公共镜像源，仅测下行",
            builtin: true),
    ]

    private static let global: [SpeedNode] = [
        SpeedNode(
            id: "cloudflare-anycast",
            name: "Cloudflare · 就近接入",
            region: .global,
            carrier: "Cloudflare",
            downloadURL: "https://speed.cloudflare.com/__down?bytes={bytes}",
            uploadURL: "https://speed.cloudflare.com/__up",
            latencyURL: "https://speed.cloudflare.com/__down?bytes=1",
            note: "Anycast，自动落到最近的边缘节点；支持上下行",
            builtin: true),
    ]

    /// 自定义节点导入模板，供文档和设置页展示。
    static let importTemplate = """
    [
      {
        "id": "my-node-1",
        "name": "我的 VPS",
        "region": "custom",
        "carrier": "自建",
        "downloadURL": "https://example.com/100mb.bin",
        "uploadURL": "https://example.com/upload",
        "latencyURL": "https://example.com/1kb.bin",
        "note": "自建节点"
      }
    ]
    """
}
