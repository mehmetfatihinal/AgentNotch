import AgentNotchCore
import SwiftUI

/// Compact Liquid Glass sparkline chart showing recent primary quota trend and burn-rate ETA.
struct QuotaSparklineView: View {
    let estimate: BurnRateEstimate
    let accent: Color

    var body: some View {
        let points = Array(estimate.samples.suffix(24))
        if points.count >= 2 {
            HStack(spacing: 8) {
                Canvas { context, size in
                    let minV = max(0, (points.map(\.remainingPercent).min() ?? 0) - 5)
                    let maxV = min(100, (points.map(\.remainingPercent).max() ?? 100) + 5)
                    let span = max(10, maxV - minV)

                    var linePath = Path()
                    for (idx, sample) in points.enumerated() {
                        let x = size.width * (CGFloat(idx) / CGFloat(max(1, points.count - 1)))
                        let norm = (sample.remainingPercent - minV) / span
                        let y = size.height * (1.0 - CGFloat(norm))
                        if idx == 0 {
                            linePath.move(to: CGPoint(x: x, y: y))
                        } else {
                            linePath.addLine(to: CGPoint(x: x, y: y))
                        }
                    }

                    var fillPath = linePath
                    fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
                    fillPath.addLine(to: CGPoint(x: 0, y: size.height))
                    fillPath.closeSubpath()

                    context.fill(
                        fillPath,
                        with: .linearGradient(
                            Gradient(colors: [accent.opacity(0.24), accent.opacity(0.0)]),
                            startPoint: .zero,
                            endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                    context.stroke(
                        linePath,
                        with: .color(accent.opacity(0.9)),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
                }
                .frame(height: 18)

                VStack(alignment: .trailing, spacing: 1) {
                    if let eta = estimate.formattedETA {
                        Text(eta)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                        Text(String(format: "-%.0f%%/sa", estimate.percentPerHour))
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        Text("Dengeli")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
            }
            .padding(.top, 2)
        }
    }
}
