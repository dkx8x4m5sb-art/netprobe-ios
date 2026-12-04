import SwiftUI

struct HistoryView: View {
    @Environment(HistoryStore.self) private var history

    var body: some View {
        List {
            ForEach(history.items) { r in
                NavigationLink {
                    ScrollView {
                        ResultDetail(result: r)
                            .padding(16)
                    }
                    .navigationTitle("记录详情")
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    row(r)
                }
            }
            .onDelete { offsets in
                let victims = offsets.map { history.items[$0] }
                for v in victims { history.delete(v) }
            }
        }
        .navigationTitle("历史")
        .toolbar {
            if !history.items.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("清空全部", role: .destructive) { history.clear() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .overlay {
            if history.items.isEmpty {
                ContentUnavailableView("还没有测试记录",
                                       systemImage: "chart.bar.xaxis",
                                       description: Text("完成一次测试后会自动保存在这里"))
            }
        }
    }

    private func row(_ r: RunResult) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(r.isOutbound ? "外网" : r.config.mode.short)
                        .font(.footnote.weight(.medium))
                    Text("·").foregroundStyle(.tertiary)
                    Text(r.isOutbound ? (r.nodeName ?? "—") : r.config.transport.title)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(r.config.effectiveDirection.arrow)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text(r.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(MetricFormat.mbps(r.summary.steadyBps))
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                if let loss = r.udp?.lossPercent, loss > 0 {
                    Text("丢包 \(MetricFormat.percent(loss))")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
