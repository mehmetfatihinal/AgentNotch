import AgentNotchCore
import SwiftUI

struct QuotaBarView: View {
    let window: QuotaWindow
    let accent: Color

    private var remaining: Double { window.remainingPercent }
    private var barColor: Color { HealthTone.color(forRemainingPercent: remaining) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(window.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.86))

                Spacer()

                if let resetsAt = window.resetsAt {
                    Text(TurkishFormatters.formatResetCountdown(to: resetsAt))
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Text(TurkishFormatters.formatPercent(remaining))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(barColor)
                    .monospacedDigit()
            }

            GeometryReader { proxy in
                let fraction = max(0, min(1, remaining / 100.0))
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(.primary.opacity(0.10))

                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(0.85), barColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(fraction > 0 ? 6 : 0, proxy.size.width * fraction))
                        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: fraction)
                }
            }
            .frame(height: 6)
        }
    }
}
