import SwiftUI

struct Sparkline: View {
    let samples: [Sample]
    var showGrid: Bool = true

    var body: some View {
        Canvas { ctx, size in
            let maxV = max(samples.map(\.bps).max() ?? 1, 1)

            if showGrid {
                var grid = Path()
                for i in 1...3 {
                    let y = size.height * CGFloat(i) / 4
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(grid, with: .color(Color.secondary.opacity(0.15)), lineWidth: 0.5)
            }

            guard samples.count > 1 else { return }

            var line = Path()
            for (i, s) in samples.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(samples.count - 1)
                let y = size.height * (1 - CGFloat(s.bps / maxV))
                if i == 0 { line.move(to: CGPoint(x: x, y: y)) }
                else { line.addLine(to: CGPoint(x: x, y: y)) }
            }

            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()

            ctx.fill(area, with: .linearGradient(
                Gradient(colors: [Color.accentColor.opacity(0.30), Color.accentColor.opacity(0.02)]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)
            ))
            ctx.stroke(line, with: .color(Color.accentColor), lineWidth: 1.8)
        }
        .drawingGroup()
    }
}

struct StatCell: View {
    let title: String
    let value: String
    var accent: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.subheadline, design: .rounded).weight(.medium))
                .monospacedDigit()
                .foregroundStyle(accent ? Color.accentColor : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
