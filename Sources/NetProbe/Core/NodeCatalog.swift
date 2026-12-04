import Foundation
import Observation

struct NodeGroup: Identifiable {
    let region: NodeRegion
    let nodes: [SpeedNode]
    var id: String { region.rawValue }
}

/// 节点目录：内置节点 + 用户自定义节点，负责持久化与导入导出。
@MainActor
@Observable
final class NodeCatalog {
    private(set) var customNodes: [SpeedNode] = []
    private(set) var lastError: String?

    private let storageKey = "netprobe.customNodes.v1"

    init() {
        load()
    }

    var allNodes: [SpeedNode] { BuiltinNodes.all + customNodes }

    var grouped: [NodeGroup] {
        Dictionary(grouping: allNodes, by: \.region)
            .map { NodeGroup(region: $0.key, nodes: $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.region.order < $1.region.order }
    }

    func node(id: String) -> SpeedNode? {
        allNodes.first { $0.id == id }
    }

    /// 默认选中：优先 Cloudflare（上下行都支持），否则取第一个内置节点。
    var defaultNode: SpeedNode? {
        allNodes.first { $0.supportsUpload } ?? allNodes.first
    }

    // MARK: - 自定义节点

    @discardableResult
    func addCustom(_ node: SpeedNode) -> Bool {
        let trimmed = node.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "节点名称不能为空"
            return false
        }
        guard let first = URL(string: node.downloadURL.replacingOccurrences(of: "{bytes}", with: "0")),
              let scheme = first.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            lastError = "下载地址必须是 http 或 https"
            return false
        }
        guard !allNodes.contains(where: { $0.id == node.id }) else {
            lastError = "节点 ID 已存在"
            return false
        }

        var n = node
        n.builtin = false
        customNodes.append(n)
        save()
        lastError = nil
        return true
    }

    func removeCustom(id: String) {
        customNodes.removeAll { $0.id == id && !$0.builtin }
        save()
    }

    func removeAllCustom() {
        customNodes.removeAll()
        save()
    }

    /// 导入 JSON 数组，返回成功条数。整批校验，任何一条不合法都不写入。
    func importJSON(_ data: Data) throws -> Int {
        let decoder = JSONDecoder()
        let raw: [SpeedNode]
        do {
            raw = try decoder.decode([SpeedNode].self, from: data)
        } catch {
            throw NodeImportError.invalidJSON(error.localizedDescription)
        }
        guard !raw.isEmpty else { throw NodeImportError.empty }

        var accepted: [SpeedNode] = []
        for var n in raw {
            let name = n.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            guard let u = URL(string: n.downloadURL.replacingOccurrences(of: "{bytes}", with: "0")),
                  let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http" else { continue }
            if n.id.isEmpty { n.id = "custom-\(UUID().uuidString.prefix(8))" }
            if allNodes.contains(where: { $0.id == n.id }) || accepted.contains(where: { $0.id == n.id }) { continue }
            if n.latencyURL.isEmpty { n.latencyURL = n.downloadURL }
            n.builtin = false
            accepted.append(n)
        }
        guard !accepted.isEmpty else { throw NodeImportError.nothingValid }

        customNodes.append(contentsOf: accepted)
        save()
        return accepted.count
    }

    func exportJSON() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(customNodes)
    }

    // MARK: - 持久化

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return }
        customNodes = (try? JSONDecoder().decode([SpeedNode].self, from: data)) ?? []
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(customNodes) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

enum NodeImportError: LocalizedError {
    case invalidJSON(String)
    case empty
    case nothingValid

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let s): return "JSON 格式不正确：\(s)"
        case .empty: return "文件里没有节点"
        case .nothingValid: return "没有可用的节点，请检查 name 与 downloadURL"
        }
    }
}
