import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(NodeCatalog.self) private var catalog

    @State private var showImport = false
    @State private var showAdd = false
    @State private var message: String?
    @State private var showingMessage = false

    private let docsBase = "https://github.com/dkx8x4m5sb-art/netprobe-ios/blob/main"

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    NodeManagerView()
                } label: {
                    LabeledContent("自定义节点", value: "\(catalog.customNodes.count)")
                }
                Button {
                    showAdd = true
                } label: {
                    Label("添加节点", systemImage: "plus.circle")
                }
                Button {
                    showImport = true
                } label: {
                    Label("从 JSON 导入", systemImage: "square.and.arrow.down")
                }
                if !catalog.customNodes.isEmpty {
                    ShareLink(item: exportText) {
                        Label("导出为 JSON", systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text("节点管理")
            } footer: {
                Text("内置节点的地址是公开镜像源，只测下行。需要测上传、或想指定运营商节点时，在这里添加自己的端点。")
            }

            carrierSection
            rulesSection
            metricsSection
            docsSection

            Section {
                LabeledContent("国际内置节点", value: "\(BuiltinNodes.all.count) 个")
                LabeledContent("运营商节点", value: "\(catalog.carrierNodes.count) 个")
                LabeledContent("自定义节点", value: "\(catalog.customNodes.count) 个")
                LabeledContent("版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
            } header: {
                Text("关于")
            }
        }
        .navigationTitle("设置")
        .fileImporter(isPresented: $showImport,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                AddNodeView()
                    .environment(catalog)
            }
        }
        .alert("提示", isPresented: $showingMessage) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: - 运营商节点

    private var carrierSection: some View {
        Section {
            LabeledContent("已缓存", value: "\(catalog.carrierNodes.count) 个")
            if let updated = catalog.carrierUpdatedAt {
                LabeledContent("上次刷新", value: updated.formatted(date: .abbreviated, time: .shortened))
            }
            Button {
                Task { await catalog.refreshCarriers() }
            } label: {
                HStack {
                    Label("刷新运营商节点", systemImage: "arrow.clockwise")
                    Spacer()
                    if catalog.carrierLoading { ProgressView() }
                }
            }
            .disabled(catalog.carrierLoading)

            if !catalog.carrierNodes.isEmpty {
                Button(role: .destructive) {
                    catalog.clearCarriers()
                } label: {
                    Text("清空运营商节点")
                }
            }

            if let err = catalog.carrierError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("运营商节点（实验）")
        } footer: {
            Text("数据来自 speedtest.net 网页端自用的服务器列表，取离你最近的一批，按 电信/联通/移动/广电/教育网 归类。它不是公开 API：没有文档、随时可能失效，节点也由第三方运营，质量参差。拉取失败会保留上一次的缓存，不会影响内置节点。")
        }
    }

    // MARK: - 规则说明

    private var rulesSection: some View {
        Section {
            RuleBlock(
                title: "自动选点",
                lines: [
                    "开始测速时，对全部节点并发发一个 `Range: bytes=0-0` 的请求，只取 1 字节。",
                    "按首字节时间升序排列，取最快的一个；不做带内打流，避免选点本身吃掉流量。",
                    "方向为上行或双向时，只在提供上传端点的节点里挑，否则选了也跑不起来。",
                    "探测超时 4 秒即判为不可用，直接排除，不会重试。"
                ])

            RuleBlock(
                title: "手动锁定",
                lines: [
                    "在节点列表里点选任意节点后，「自动选择」自动关闭，后续测速固定用它。",
                    "想恢复自动，回到节点列表重新打开开关即可。",
                    "选中的节点如果不支持上传，界面上会标「仅下行」，此时跑上行会直接报错而不是静默降级。"
                ])

            RuleBlock(
                title: "节点失效",
                lines: [
                    "内置节点用的是公开镜像源，长期可用，但个别地区或时段可能被限速、拒绝。",
                    "这类情况表现为吞吐异常低或探测失败，换一个节点即可判断是节点问题还是本地网络问题。",
                    "镜像站返回 403 通常是对方按 UA 或地区限流，不代表你的网络有问题。"
                ])
        } header: {
            Text("选点规则")
        } footer: {
            Text("规则是固定的，没有可调参数。这样同一个节点在不同时间测出的数字才有可比性。")
        }
    }

    private var metricsSection: some View {
        Section {
            RuleBlock(
                title: "吞吐怎么算",
                lines: [
                    "下行：`URLSession` 每收到一段数据就累加，数的是真正落地的字节。",
                    "上行：按 `didSendBodyData` 的增量累加，可能含少量尚在发送缓冲中的数据，会略微偏高。",
                    "请求一律带 `Accept-Encoding: identity`，避免解开 gzip 后把解压大小当成链路流量。",
                    "剔除预热段后取稳态均值，同时给出中位数、P95 和峰值，不用峰值当成绩。"
                ])

            RuleBlock(
                title: "建连耗时",
                lines: [
                    "取自 `URLSessionTaskMetrics` 里 `connectStartDate` 到 `connectEndDate` 的间隔，是 TCP 握手加 TLS 协商的时间，不含 DNS。",
                    "数值偏大通常意味着节点路由绕行或链路拥塞，和带宽高低是两回事。"
                ])

            RuleBlock(
                title: "「探测失败」是什么",
                lines: [
                    "测速结束后串行发 20 个 1 字节请求，统计超时或被拒的比例。",
                    "HTTP 跑在 TCP 上，真实丢包会被重传补掉，所以这个数字**低于**物理丢包率。",
                    "它能用来横向比较节点稳定性，但不能当成线路丢包率写进报告。"
                ])
        } header: {
            Text("测量口径")
        } footer: {
            Text("口径说明的完整版在 docs/METRICS.md，下面的文档链接可以直接打开。")
        }
    }

    private var docsSection: some View {
        Section {
            Link(destination: URL(string: "\(docsBase)/docs/NODES.md")!) {
                Label("节点说明与自定义方法", systemImage: "doc.text")
            }
            Link(destination: URL(string: "\(docsBase)/docs/METRICS.md")!) {
                Label("指标口径与判读", systemImage: "chart.bar.doc.horizontal")
            }
            Link(destination: URL(string: "\(docsBase)/docs/TESTING.md")!) {
                Label("验证步骤与常见问题", systemImage: "checklist")
            }
            Link(destination: URL(string: docsBase + "/README.md")!) {
                Label("项目说明", systemImage: "book")
            }
        } header: {
            Text("文档")
        } footer: {
            Text("文档在仓库里随代码更新，这里只是快捷入口。")
        }
    }

    // MARK: - 导入导出

    private var exportText: String {
        guard let data = try? catalog.exportJSON(),
              let s = String(data: data, encoding: .utf8) else { return "[]" }
        return s
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let n = try catalog.importJSON(data)
                message = "已导入 \(n) 个节点"
            } catch {
                message = error.localizedDescription
            }
            showingMessage = true
        case .failure(let error):
            message = error.localizedDescription
            showingMessage = true
        }
    }
}

private struct RuleBlock: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 6) {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 节点列表管理

struct NodeManagerView: View {
    @Environment(NodeCatalog.self) private var catalog
    @State private var pendingDelete: SpeedNode?

    var body: some View {
        List {
            if catalog.customNodes.isEmpty {
                Section {
                    Text("还没有自定义节点。")
                        .foregroundStyle(.secondary)
                } footer: {
                    Text("在上一页点「添加节点」，或从 JSON 导入。模板可以在 docs/NODES.md 里找到。")
                }
            } else {
                Section("自定义") {
                    ForEach(catalog.customNodes) { n in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(n.name)
                            Text("\(n.carrier) · \(n.region.title)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(n.downloadURL)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                pendingDelete = n
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        catalog.removeAllCustom()
                    } label: {
                        Text("清空全部自定义节点")
                    }
                }
            }

            Section("内置") {
                ForEach(catalog.grouped.filter { $0.region != .custom }) { g in
                    ForEach(g.nodes) { n in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(n.name)
                            Text("\(n.carrier) · \(n.region.title)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("节点列表")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("删除这个节点？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { node in
            Button("删除 \(node.name)", role: .destructive) {
                catalog.removeCustom(id: node.id)
                pendingDelete = nil
            }
        }
    }
}

// MARK: - 添加节点

struct AddNodeView: View {
    @Environment(NodeCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var carrier = ""
    @State private var region: NodeRegion = .custom
    @State private var downloadURL = ""
    @State private var uploadURL = ""
    @State private var latencyURL = ""
    @State private var note = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section("基本信息") {
                TextField("名称，例如「家里宽带」", text: $name)
                TextField("运营方，例如「中国电信」", text: $carrier)
                Picker("区域", selection: $region) {
                    ForEach(NodeRegion.allCases) { r in
                        Text(r.title).tag(r)
                    }
                }
            }

            Section {
                TextField("下载地址", text: $downloadURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("上传地址（可留空）", text: $uploadURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("延迟探测地址（留空则用下载地址）", text: $latencyURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("端点")
            } footer: {
                Text("下载地址可以带 `{bytes}` 占位符；不带时改用 Range 请求，读满 16 MB 断开，所以任意大文件都能用。")
            }

            Section("备注") {
                TextField("可选", text: $note)
            }

            if let error {
                Section {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("添加节点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
            }
        }
    }

    private func save() {
        let node = SpeedNode(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: name,
            region: region,
            carrier: carrier.isEmpty ? "自定义" : carrier,
            downloadURL: downloadURL.trimmingCharacters(in: .whitespacesAndNewlines),
            uploadURL: uploadURL.isEmpty ? nil : uploadURL.trimmingCharacters(in: .whitespacesAndNewlines),
            latencyURL: latencyURL.isEmpty ? downloadURL : latencyURL,
            note: note.isEmpty ? nil : note,
            builtin: false)

        if catalog.addCustom(node) {
            dismiss()
        } else {
            error = catalog.lastError ?? "保存失败"
        }
    }
}
