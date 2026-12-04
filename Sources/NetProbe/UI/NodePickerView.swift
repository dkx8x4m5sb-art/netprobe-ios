import SwiftUI

struct NodePickerView: View {
    @Environment(NodeCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    @Binding var selectedID: String?
    @Binding var autoSelect: Bool

    @State private var ranking: [NodeSelector.Ranked] = []
    @State private var testing = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                Toggle("自动选择最优节点", isOn: $autoSelect)
                    .tint(.accentColor)

                Button {
                    runRanking()
                } label: {
                    HStack {
                        Label("测试全部节点延迟", systemImage: "antenna.radiowaves.left.and.right")
                            .foregroundStyle(.primary)
                        Spacer()
                        if testing {
                            ProgressView()
                        } else if let best = ranking.first {
                            Text(MetricFormat.ms(best.latencyMs))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(testing)
            } footer: {
                Text("这里只做一次轻量探测（每个节点一个 1 字节请求），用来排序，不产生流量消耗。自动模式下每次开始测速都会重新探测。")
            }

            if !ranking.isEmpty {
                Section("延迟排序") {
                    ForEach(Array(ranking.enumerated()), id: \.element.id) { index, r in
                        row(r.node, latency: r.latencyMs, rank: index + 1)
                    }
                }
            }

            ForEach(catalog.grouped) { group in
                Section {
                    ForEach(group.nodes) { n in
                        row(n, latency: latency(for: n.id), rank: nil)
                    }
                } header: {
                    Text("\(group.region.title) · \(group.nodes.count)")
                } footer: {
                    if group.region == .carrier {
                        Text("来自 Ookla 公共列表，由第三方运营，质量参差，只适合横向比较。可在「设置 → 运营商节点」刷新或清空。")
                    } else if group.region == .custom && group.nodes.isEmpty {
                        Text("还没有自定义节点。到「设置 → 节点管理」里添加，或导入 JSON。")
                    }
                }
            }
        }
        .navigationTitle("测速节点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
        .alert("探测失败", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("好", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    private func latency(for id: String) -> Double? {
        ranking.first { $0.node.id == id }?.latencyMs
    }

    @ViewBuilder
    private func row(_ node: SpeedNode, latency: Double?, rank: Int?) -> some View {
        Button {
            autoSelect = false
            selectedID = node.id
        } label: {
            HStack(spacing: 10) {
                if let rank {
                    Text("\(rank)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 18, alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(node.name)
                            .foregroundStyle(.primary)
                        if node.supportsUpload {
                            Text("↑↓")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(node.carrier)
                        if let latency {
                            Text("·")
                            Text(MetricFormat.ms(latency))
                        } else if let n = node.note {
                            Text("·")
                            Text(n)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if let latency {
                    Text(String(format: "%.0f", latency))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(latencyColor(latency))
                }

                if !autoSelect && selectedID == node.id {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func latencyColor(_ ms: Double) -> Color {
        if ms < 80 { return .green }
        if ms < 200 { return .orange }
        return .red
    }

    private func runRanking() {
        testing = true
        Task { @MainActor in
            let result = await NodeSelector.rank(catalog.allNodes, needUpload: false)
            testing = false
            ranking = result
            if result.isEmpty {
                errorText = "所有节点都没有响应。请检查网络，或换一批节点再试。"
            }
        }
    }
}
