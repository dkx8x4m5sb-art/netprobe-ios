import SwiftUI

struct ActiveRun: Identifiable {
    let id = UUID()
    let config: TestConfig
    let node: SpeedNode?
}

/// 主界面：外网测速。
/// 局域网与回环收进二级页面，作为对照手段而不是主角。
struct ConfigView: View {
    @Environment(HistoryStore.self) private var history
    @Environment(NodeCatalog.self) private var catalog

    @State private var config = TestConfig()
    @State private var active: ActiveRun?
    @State private var showPicker = false
    @State private var preparing = false
    @State private var errorText: String?

    private var selectedNode: SpeedNode? {
        if let id = config.nodeID, let n = catalog.node(id: id) { return n }
        return catalog.defaultNode
    }

    private var durationValue: Binding<Double> {
        Binding(get: { config.durationSeconds },
                set: { config.durationSeconds = $0.rounded() })
    }

    private var streamsValue: Binding<Double> {
        Binding(get: { Double(config.streams) },
                set: { config.streams = Int($0.rounded()) })
    }

    var body: some View {
        Form {
            nodeSection
            directionSection
            paramsSection
            advancedSection
            startSection
        }
        .navigationTitle("NetProbe")
        .sheet(isPresented: $showPicker) {
            NavigationStack {
                NodePickerView(selectedID: $config.nodeID, autoSelect: $config.autoSelectNode)
                    .environment(catalog)
            }
        }
        .fullScreenCover(item: $active) { item in
            RunView(config: item.config, node: item.node)
                .environment(history)
        }
        .overlay {
            if preparing { PreparingOverlay() }
        }
        .alert("无法开始", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("好", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    // MARK: - 分区

    private var nodeSection: some View {
        Section {
            Button {
                showPicker = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(config.autoSelectNode ? "自动选择最优节点" : (selectedNode?.name ?? "未选择"))
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            if !config.autoSelectNode, let n = selectedNode, n.supportsUpload == false {
                                Text("仅下行")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text(nodeSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        } header: {
            Text("测速节点")
        } footer: {
            Text("自动模式会在开始时并发探测各节点延迟，挑最快的一个；手动选中某个节点后不再自动切换。上行测试只会选支持上传的节点。")
        }
    }

    private var nodeSubtitle: String {
        if config.autoSelectNode {
            return "共 \(catalog.allNodes.count) 个节点 · 按延迟择优"
        }
        guard let n = selectedNode else { return "点此选择节点" }
        return "\(n.carrier) · \(n.region.title)"
    }

    private var directionSection: some View {
        Section {
            Picker("方向", selection: $config.direction) {
                ForEach(Direction.allCases) { d in
                    Text("\(d.arrow) \(d.title)").tag(d)
                }
            }
            .pickerStyle(.segmented)

            Text(directionNote)
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("测试方向")
        }
    }

    private var directionNote: String {
        switch config.direction {
        case .download:
            return "从节点下载。字节数由本机统计，口径最可信。"
        case .upload:
            return "向节点上传。只有提供上传端点的节点支持（内置里是 Cloudflare）。"
        case .bidirectional:
            return "两个方向同时打流，总吞吐为两者之和，单向上限会因此降低。"
        }
    }

    private var paramsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("时长")
                    Spacer()
                    Text("\(Int(config.durationSeconds)) s")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: durationValue, in: 5...60, step: 5)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("并发连接")
                    Spacer()
                    Text("\(config.streams)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: streamsValue, in: 1...8, step: 1)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("预热")
                    Spacer()
                    Text("\(Int(config.warmupSeconds)) s")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $config.warmupSeconds, in: 0...10, step: 1)
            }

            Picker("读数刷新", selection: $config.displayIntervalMs) {
                Text("100 ms").tag(100)
                Text("250 ms").tag(250)
                Text("500 ms").tag(500)
                Text("1 s").tag(1000)
            }
        } footer: {
            Text("读数刷新只影响实时数字与曲线的推送频率，采样与统计仍按 100 ms 进行。数字变化太快时滚动动画会互相打断，看起来就是一片糊影。")
        }
    }

    private var advancedSection: some View {
        Section {
            NavigationLink {
                LegacyTestView()
                    .environment(history)
            } label: {
                Label("局域网与回环测速", systemImage: "wrench.and.screwdriver")
            }
        } footer: {
            Text("回环测的是本机协议栈上限，只作基线；局域网需要另一台设备运行对端脚本。这两项都不反映宽带能力。")
        }
    }

    private var startSection: some View {
        Section {
            Button {
                startRun()
            } label: {
                HStack {
                    Spacer()
                    Label("开始测速", systemImage: "bolt.fill")
                        .font(.headline)
                    Spacer()
                }
            }
            .listRowBackground(Color.accentColor)
            .foregroundStyle(.white)
            .disabled(preparing)
        }
    }

    // MARK: - 启动

    private func startRun() {
        var cfg = config
        cfg.mode = .outbound

        preparing = true
        Task { @MainActor in
            let needUpload = cfg.effectiveDirection != .download
            var node: SpeedNode?

            if cfg.autoSelectNode {
                node = await NodeSelector.best(in: catalog.allNodes, needUpload: needUpload)
            } else if let id = cfg.nodeID {
                node = catalog.node(id: id)
            }
            if node == nil {
                node = catalog.allNodes.first { !needUpload || $0.supportsUpload }
            }

            preparing = false
            guard let picked = node else {
                errorText = needUpload
                    ? "没有支持上行测试的节点。请选择 Cloudflare，或在设置里添加带上传端点的自定义节点。"
                    : "没有可用的节点。请检查网络，或在设置里添加自定义节点。"
                return
            }
            cfg.nodeID = picked.id
            active = ActiveRun(config: cfg, node: picked)
        }
    }
}

private struct PreparingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.15).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text("正在探测节点延迟…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

// MARK: - 局域网与回环

struct LegacyTestView: View {
    @Environment(HistoryStore.self) private var history

    @State private var config = TestConfig(mode: .loopback)
    @State private var active: ActiveRun?

    private var blockExponent: Binding<Double> {
        Binding(get: { log2(Double(config.blockSize)) },
                set: { config.blockSize = TestConfig.clampBlockSize($0) })
    }

    private var streamsValue: Binding<Double> {
        Binding(get: { Double(config.streams) },
                set: { config.streams = Int($0.rounded()) })
    }

    private var durationValue: Binding<Double> {
        Binding(get: { config.durationSeconds },
                set: { config.durationSeconds = $0.rounded() })
    }

    private var modes: [TestMode] { TestMode.allCases.filter { !$0.isOutbound } }

    var body: some View {
        Form {
            Section {
                Picker("模式", selection: $config.mode) {
                    ForEach(modes) { m in
                        Text(m.title).tag(m)
                    }
                }
                Text(config.mode.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("测试模式")
            }

            if config.mode.isLAN {
                Section {
                    TextField("对端地址", text: $config.host)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    HStack {
                        Text("端口")
                        Spacer()
                        TextField("5201", value: Binding(
                            get: { Int(config.port) },
                            set: { config.port = UInt16(clamping: max(1, min(65535, $0))) }
                        ), format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    }
                    if config.mode == .lanServer {
                        Text("本机监听该端口，请让对端在 60 秒内连入。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("对端")
                } footer: {
                    Text(config.mode == .lanServer
                         ? "若对端用 peer_server.py，请反过来在手机上点开始，再执行 --connect 参数指向本机。"
                         : "对端可运行仓库内 tools/peer_server.py，或另一台设备切到「LAN 服务端」模式。")
                }
            }

            Section("传输") {
                Picker("协议", selection: $config.transport) {
                    ForEach(Transport.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
                .pickerStyle(.segmented)

                Picker("方向", selection: $config.direction) {
                    ForEach(Direction.allCases) { d in
                        Text("\(d.arrow) \(d.title)").tag(d)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(config.transport == .udp)

                Text(directionNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("流量参数") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("并发流")
                        Spacer()
                        Text("\(config.streams)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: streamsValue, in: 1...8, step: 1)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("块大小")
                        Spacer()
                        Text(MetricFormat.bytes(config.blockSize)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: blockExponent, in: 10...22, step: 1)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("时长")
                        Spacer()
                        Text("\(Int(config.durationSeconds)) s").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: durationValue, in: 5...120, step: 5)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("预热")
                        Spacer()
                        Text("\(Int(config.warmupSeconds)) s").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $config.warmupSeconds, in: 0...10, step: 1)
                }
            }

            if config.transport == .udp {
                Section {
                    Toggle("不限速打流", isOn: $config.udpUnlimited)

                    if !config.udpUnlimited {
                        Picker("目标速率", selection: $config.udpTargetBitsPerSecond) {
                            Text("10 Mbps").tag(10_000_000.0)
                            Text("50 Mbps").tag(50_000_000.0)
                            Text("100 Mbps").tag(100_000_000.0)
                            Text("200 Mbps").tag(200_000_000.0)
                            Text("500 Mbps").tag(500_000_000.0)
                            Text("1 Gbps").tag(1_000_000_000.0)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("包长")
                            Spacer()
                            Text("\(config.udpPacketSize) B").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(
                            get: { Double(config.udpPacketSize) },
                            set: { config.udpPacketSize = Int($0) }
                        ), in: 200...1400, step: 20)
                    }
                } header: {
                    Text("UDP 参数")
                } footer: {
                    Text(config.udpUnlimited
                         ? "不限速会直接压满链路，丢包率反映缓冲区溢出，不代表链路质量。"
                         : "限速才能测出稳定的抖动与丢包。建议不超过链路上限的 80%。")
                }
            }

            Section("系统调用") {
                Toggle("TCP_NODELAY", isOn: $config.tcpNoDelay)

                Picker("发送缓冲", selection: $config.sendBufferBytes) {
                    Text("系统默认").tag(0)
                    Text("256 KB").tag(262_144)
                    Text("1 MB").tag(1_048_576)
                    Text("4 MB").tag(4_194_304)
                }

                Picker("接收缓冲", selection: $config.recvBufferBytes) {
                    Text("系统默认").tag(0)
                    Text("256 KB").tag(262_144)
                    Text("1 MB").tag(1_048_576)
                    Text("4 MB").tag(4_194_304)
                }
            }

            Section {
                Button {
                    active = ActiveRun(config: config, node: nil)
                } label: {
                    HStack {
                        Spacer()
                        Label("开始测试", systemImage: "play.fill")
                            .font(.headline)
                        Spacer()
                    }
                }
                .listRowBackground(Color.accentColor)
                .foregroundStyle(.white)
            }
        }
        .navigationTitle("局域网与回环")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $active) { item in
            RunView(config: item.config, node: nil)
                .environment(history)
        }
    }

    private var directionNote: String {
        if config.transport == .udp {
            return "UDP 仅支持单向上行或下行：双向同时打流时，丢包无法归因到某一方向。"
        }
        switch config.direction {
        case .download:
            return "对端发、本机收。本机统计到的就是真正落地的字节。"
        case .upload:
            return "本机发、对端收。最终数字由对端回传，本机曲线仅为发送侧参考。"
        case .bidirectional:
            return "双向同时打流，总吞吐为两个方向之和。"
        }
    }
}
