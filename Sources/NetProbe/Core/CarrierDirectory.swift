import Foundation

/// Ookla 公共服务器列表里的一个条目。
///
/// 这份列表是 speedtest.net 网页版自己用的数据接口，不是公开 API：
/// 没有文档、没有 SLA、随时可能改字段或封 UA。因此这里只做「尽力而为」：
/// 拉取失败就保留上一次缓存，缓存也没有就留空，不影响内置节点使用。
struct OoklaServer {
    var id: String
    var city: String
    var sponsor: String
    var country: String
    var cc: String
    var host: String
    var https: Bool

    /// 旧版 HTTP 测速协议：`/speedtest/download?size=N`、`/speedtest/upload.php`、`/speedtest/latency.txt`。
    /// 这套接口没有鉴权，也不需要 token，正好能塞进现有的 `{bytes}` 模板。
    func toNode() -> SpeedNode? {
        guard !host.isEmpty else { return nil }
        let scheme = https ? "https" : "http"
        let base = "\(scheme)://\(host)/speedtest"
        let kind = CarrierKind.classify("\(sponsor) \(city)")
        return SpeedNode(
            id: "ookla-\(id)",
            name: "\(city) · \(kind.title)",
            region: .carrier,
            carrier: sponsor,
            downloadURL: "\(base)/download?size={bytes}",
            uploadURL: "\(base)/upload.php",
            latencyURL: "\(base)/latency.txt",
            note: "Ookla 公共列表 · \(cc)",
            builtin: false
        )
    }
}

/// 运营商归类，只用于命名与分组，不影响测速行为。
enum CarrierKind: String, CaseIterable {
    case telecom
    case unicom
    case mobile
    case broadcast
    case education
    case overseas
    case other

    var title: String {
        switch self {
        case .telecom: return "电信"
        case .unicom: return "联通"
        case .mobile: return "移动"
        case .broadcast: return "广电"
        case .education: return "教育网"
        case .overseas: return "海外"
        case .other: return "其他"
        }
    }

    static func classify(_ raw: String) -> CarrierKind {
        let s = raw.lowercased()
        if s.contains("telecom") || s.contains("chinanet") || raw.contains("电信") { return .telecom }
        if s.contains("unicom") || raw.contains("联通") { return .unicom }
        if s.contains("mobile") || s.contains("cmcc") || raw.contains("移动") { return .mobile }
        if s.contains("broadcast") || s.contains("cbn") || raw.contains("广电") { return .broadcast }
        if s.contains("education") || s.contains("university") || s.contains("cernet") || s.contains("edu.cn") { return .education }
        if s.contains("taiwan") || s.contains("korea") || s.contains("japan") || s.contains("singapore") || s.contains("seednet") { return .overseas }
        return .other
    }
}

/// 两种列表格式的解析。都不依赖第三方库。
enum OoklaListParser {

    // MARK: - JSON（/api/js/servers）

    static func servers(fromJSON data: Data) -> [OoklaServer] {
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }
        return arr.compactMap { item in
            let url = item["url"] as? String ?? ""
            guard let host = (item["host"] as? String) ?? hostPart(url), !host.isEmpty else { return nil }
            let id: String
            if let n = item["id"] as? Int { id = String(n) }
            else if let s = item["id"] as? String { id = s }
            else { id = host }
            return OoklaServer(
                id: id,
                city: item["name"] as? String ?? host,
                sponsor: item["sponsor"] as? String ?? "Ookla",
                country: item["country"] as? String ?? "",
                cc: item["cc"] as? String ?? "",
                host: host,
                https: url.hasPrefix("https")
            )
        }
    }

    // MARK: - XML（speedtest-servers-static.php）

    static func servers(fromXML text: String) -> [OoklaServer] {
        var out: [OoklaServer] = []
        var cursor = text.startIndex
        while let open = text.range(of: "<server ", range: cursor..<text.endIndex),
              let close = text.range(of: ">", range: open.upperBound..<text.endIndex) {
            let body = String(text[open.upperBound..<close.lowerBound])
            cursor = close.upperBound

            let a = attributes(body)
            let url = a["url"] ?? ""
            guard let host = a["host"] ?? hostPart(url), !host.isEmpty else { continue }
            out.append(OoklaServer(
                id: a["id"] ?? host,
                city: a["name"] ?? host,
                sponsor: a["sponsor"] ?? "Ookla",
                country: a["country"] ?? "",
                cc: a["cc"] ?? "",
                host: host,
                https: url.hasPrefix("https")
            ))
        }
        return out
    }

    // MARK: - 辅助

    /// 从 `http://host:8080/speedtest/upload.php` 里取 `host:8080`。
    private static func hostPart(_ url: String) -> String? {
        guard let schemeEnd = url.range(of: "://") else { return nil }
        let rest = url[schemeEnd.upperBound...]
        let host = rest.prefix { $0 != "/" }
        return host.isEmpty ? nil : String(host)
    }

    /// 极简属性扫描：只处理 `key="value"`，够用且不会引入 XML 依赖。
    private static func attributes(_ s: String) -> [String: String] {
        var result: [String: String] = [:]
        var i = s.startIndex
        while i < s.endIndex {
            guard let eq = s[i...].firstIndex(of: "=") else { break }
            let key = String(s[i..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
            var j = s.index(after: eq)
            guard j < s.endIndex, s[j] == "\"" else {
                i = j
                continue
            }
            j = s.index(after: j)
            guard let end = s[j...].firstIndex(of: "\"") else { break }
            if !key.isEmpty { result[key] = String(s[j..<end]) }
            i = s.index(after: end)
        }
        return result
    }
}

/// 拉取 Ookla 公共列表。两个入口互为备份：
/// - JSON 接口数据更全（含 host 与 distance），但缺少 Referer 会被 403；
/// - 静态 XML 不需要额外请求头，但只给最近 10 台。
enum OoklaList {

    static func fetchJSON(limit: Int = 20) async throws -> [OoklaServer] {
        guard let url = URL(string: "https://www.speedtest.net/api/js/servers?engine=js&limit=\(limit)") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("https://www.speedtest.net/", forHTTPHeaderField: "Referer")
        req.setValue("https://www.speedtest.net", forHTTPHeaderField: "Origin")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return OoklaListParser.servers(fromJSON: data)
    }

    static func fetchXML() async throws -> [OoklaServer] {
        guard let url = URL(string: "https://c.speedtest.net/speedtest-servers-static.php") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                     forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return OoklaListParser.servers(fromXML: String(decoding: data, as: UTF8.self))
    }

    /// 先 JSON 后 XML，任一成功即返回；都失败则抛出最后一个错误。
    static func fetchNearest() async throws -> [OoklaServer] {
        do {
            let s = try await fetchJSON()
            if !s.isEmpty { return s }
        } catch {
            // 落到 XML
        }
        return try await fetchXML()
    }
}
