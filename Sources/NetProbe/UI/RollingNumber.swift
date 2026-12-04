import SwiftUI

/// 把 bps 换算成「最多 4 位整数 + 1~2 位小数」的显示量，保证读数永远装得进圆环。
struct ReadingValue: Equatable {
    var value: Double
    var unit: String
    var decimals: Int

    init(bps: Double) {
        let m = max(0, bps / 1_000_000)
        if m >= 1000 {
            let g = m / 1000
            value = g
            unit = "Gbps"
            decimals = g >= 100 ? 1 : 2
        } else {
            value = m
            unit = "Mbps"
            decimals = m < 100 ? 1 : 0
        }
    }

    var text: String {
        String(format: "%.\(decimals)f", value)
    }
}

/// 大号读数：数字变化时按方向上下滚动，并带轻微动态模糊。
///
/// 滚动用的是系统接口 `ContentTransition.numericText(value:)`（iOS 17+），
/// 它按新旧值之差自行决定向上还是向下滚，不需要手写补间。
///
/// 模糊没有对应的系统接口：苹果在 iOS 18 才给出逐字形渲染的 `TextRenderer`
/// （可在 `GraphicsContext` 上 `addFilter(.blur)`，逐个 run slice 处理）。
/// 本项目最低支持 iOS 17，所以这里用随变化幅度衰减的外层模糊近似动感。
/// 幅度上限压得很低（1.6 pt），并且只在变化超过 2% 时触发，
/// 否则 10 Hz 刷新下每一帧都在重新起动画，读数会糊成一团。
struct RollingNumber: View {
    var reading: ReadingValue
    var size: CGFloat = 54
    /// 可用宽度，超出时自动缩字号，保证不越出圆环。
    var maxWidth: CGFloat = 150

    @State private var blur: CGFloat = 0

    var body: some View {
        Text(reading.text)
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(width: maxWidth)
            .contentTransition(.numericText(value: reading.value))
            .animation(.smooth(duration: 0.30), value: reading.value)
            .blur(radius: blur)
            .onChange(of: reading.value) { oldValue, newValue in
                pulseBlur(oldValue: oldValue, newValue: newValue)
            }
            .accessibilityLabel("\(reading.text) \(reading.unit)")
    }

    private func pulseBlur(oldValue: Double, newValue: Double) {
        let relative = abs(newValue - oldValue) / max(abs(newValue), 1)
        guard relative > 0.02 else { return }
        blur = min(1.6, 0.4 + relative * 5)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            withAnimation(.easeOut(duration: 0.26)) { blur = 0 }
        }
    }
}

/// 读数背后的同心圆环与呼吸脉冲，只在测试进行时扩散。
struct DialBackdrop: View {
    var active: Bool
    var diameter: CGFloat = 228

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
    var inner: CGFloat { diameter * 0.74 }
}
