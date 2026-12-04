import SwiftUI
import UIKit

struct RunView: View {
    let config: TestConfig
    let node: SpeedNode?

    @Environment(\.dismiss) private var dismiss
    @Environment(HistoryStore.self) private var history
    @State private var engine = ProbeEngine()
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Group {
                switch engine.phase {
                case .finished:
                    if let r = engine.result {
                        ScrollView {
                            ResultDetail(result: r)
                                .padding(16)
                        }
                    } else {
                        ProgressView()
                    }
                case .failed:
                    FailureBody(message: engine.errorText ?? "未知错误") {
                        dismiss()
                    }
                default:
                    LiveBody(engine: engine, config: config) {
                        engine.cancel()
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        engine.cancel()
                        engine.reset()
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if engine.phase == .finished {
                    HStack(spacing: 12) {
                        Button {
                            dismiss()
                        } label: {
                            Text("完成").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .background(.bar)
                }
            }
        }
        .interactiveDismissDisabled(engine.phase == .running || engine.phase == .preparing)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            engine.start(config, node: node)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            engine.cancel()
        }
        .onChange(of: engine.phase) { _, newValue in
            if newValue == .finished, !saved, let r = engine.result {
                history.add(r)
                saved = true
            }
        }
    }

    private var title: String {
        switch engine.phase {
        case .finished: return "测试结果"
        case .failed: return "测试失败"
        default:
            if config.mode.isOutbound {
                return node?.name ?? "外网测速"
            }
            return "\(config.mode.short) · \(config.transport.title)"
        }
    }
}

private struct LiveBody: View {
    let engine: ProbeEngine
    let config: TestConfig
    var onStop: () -> Void

    private var directionTitle: String {
        guard config.mode.isOutbound else { return "实时吞吐" }
        switch config.effectiveDirection {
        case .download: return "下载"
        case .upload: return "上传"
        case .bidirectional: return "双向"
        }
    }

    private var reading: ReadingValue { ReadingValue(bps: engine.currentBps) }

    private var directionSymbol: String {
        switch config.effectiveDirection {
        case .download: return "arrow.down"
        case .upload: return "arrow.up"
        case .bidirectional: return "arrow.up.arrow.down"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                DialBackdrop(active: engine.phase == .running, diameter: 228)

                VStack(spacing: 0) {
                    Text(directionTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .padding(.bottom, 4)

                    if engine.phase == .preparing {
                        Text("—")
                            .font(.system(size: 54, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .frame(width: 148, height: 62)
                    } else {
                        RollingNumber(reading: reading, size: 54, maxWidth: 148)
                            .frame(height: 62)
                    }

                    Text(reading.unit)
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)

                    Image(systemName: directionSymbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 28, height: 28)
                        .background {
                            Circle().stroke(Color.accentColor.opacity(0.40), lineWidth: 1.4)
                        }
                        .padding(.top, 9)
                }
            }
            .padding(.top, 2)

            Group {
                if engine.phase == .preparing {
                    Text(engine.statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if engine.liveIsSenderSide {
                    Text("发送侧参考值，最终结果以对端统计为准")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .frame(height: 16)
            .padding(.top, 6)

            Sparkline(samples: engine.samples)
                .frame(height: 112)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

            ProgressView(value: engine.progress)
                .tint(.accentColor)
                .padding(.horizontal, 16)

            HStack {
                Text(MetricFormat.seconds(engine.elapsed))
                Spacer()
                Text(MetricFormat.seconds(config.durationSeconds))
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.top, 4)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                StatCell(title: "已传输", value: MetricFormat.bytes(engine.totalBytes))
                StatCell(title: "峰值", value: MetricFormat.mbps(engine.peakBps))
                StatCell(title: "CPU", value: String(format: "%.0f%%", engine.cpuPercent))
                StatCell(title: "并发流", value: "\(config.streams)")
                StatCell(title: "块大小", value: MetricFormat.bytes(config.blockSize))
                if config.transport == .udp {
                    StatCell(title: "丢包", value: engine.liveLoss.map { MetricFormat.percent($0) } ?? "—")
                    StatCell(title: "抖动", value: engine.liveJitter.map { MetricFormat.ms($0) } ?? "—")
                } else {
                    StatCell(title: "方向", value: "\(config.effectiveDirection.arrow) \(config.effectiveDirection.title)")
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            Spacer(minLength: 10)

            Button(role: .destructive) {
                onStop()
            } label: {
                Text(engine.phase == .preparing ? "取消" : "停止")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }
}

private struct FailureBody: View {
    let message: String
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 42))
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Button("关闭", action: onClose)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
