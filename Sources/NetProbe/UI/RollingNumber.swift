import SwiftUI

/// 大号读数：数字变化时按方向上下滚动，并带轻微动态模糊。
///
/// 滚动用的是系统接口 `ContentTransition.numericText(value:)`（iOS 17+），
/// 它按新旧值之差自行决定向上还是向下滚，不需要手写补间。
///
/// 模糊没有对应的系统接口：苹果在 iOS 18 才给出逐字形渲染的 `TextRenderer`
/// （可在 `GraphicsContext` 上 `addFilter(.blur)`，逐个 run slice 处理）。
/// 本项目最低支持 iOS 17，所以这里用「随变化幅度衰减的外层模糊」近似动感，
/// 幅度控制得很小，避免读数在稳态时糊成一片。
struct RollingNumber: View {
    /// 已换算成显示单位（Mbps）的数值。
    var value: Double
    var size: CGFloat = 56

    @State private var blur: CGFloat = 0

    /// 小于 100 保留一位小数，大于等于 100 取整，避免四位数挤破圆环。
    private var decimals: Int { value < 100 ? 1 : 0 }

    private var text: String {
        String(format: "%.\(decimals)f", value)
    }

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentTransition(.numericText(value: value))
            .animation(.smooth(duration: 0.32), value: value)
            .blur(radius: blur)
            .onChange(of: value) { oldValue, newValue in
                pulseBlur(oldValue: oldValue, newValue: newValue)
            }
            .accessibilityLabel(text)
    }

    private func pulseBlur(oldValue: Double, newValue: Double) {
        let relative = abs(newValue - oldValue) / max(abs(newValue), 1)
        guard relative > 0.01 else { return }
        blur = min(2.4, 0.5 + relative * 8)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(70))
            withAnimation(.easeOut(duration: 0.30)) { blur = 0 }
        }
    }
}

/// 读数背后的同心圆环与呼吸脉冲，只在测试进行时扩散。
struct DialBackdrop: View {
    var active: Bool
    var diameter: CGFloat = 240

    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(
                    colors: [Color.accentColor.opacity(0.22), Color.accentColor.opacity(0.02)],
                    center: .center,
                    startRadius: 4,
                    endRadius: diameter / 2
                ))

            ForEach(0..<4, id: \.self) { i in
                Circle()
                    .stroke(Color.accentColor.opacity(0.11 - Double(i) * 0.022), lineWidth: 0.7)
                    .frame(width: inner * (1 + CGFloat(i) * 0.12))
            }

            Circle()
                .stroke(Color.accentColor.opacity(0.30), lineWidth: 1)
                .frame(width: inner)
                .scaleEffect(pulse ? 1.9 : 1)
                .opacity(pulse ? 0 : 1)
                .animation(
                    active ? .easeOut(duration: 2.2).repeatForever(autoreverses: false) : .default,
                    value: pulse
                )

            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: inner)
                .overlay {
                    Circle().stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                }
        }
        .frame(width: diameter, height: diameter)
        .onAppear { pulse = active }
        .onChange(of: active) { _, running in
            pulse = false
            if running {
                // 触发一次即可让 repeatForever 持续扩散
                DispatchQueue.main.async { pulse = true }
            }
        }
        .allowsHitTesting(false)
    }

    /// 内圈直径，随整体尺寸等比缩放。
    private var inner: CGFloat { diameter * 0.74 }
}
