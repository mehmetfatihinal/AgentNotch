import AgentNotchCore
import SwiftUI

extension ThinkingDotTheme {
    func resolvedColor(agentAccent: Color) -> Color {
        switch self {
        case .orange: return Color(red: 1.0, green: 0.5828, blue: 0.1976)
        case .agent: return agentAccent
        case .blue: return Color(red: 0.28, green: 0.68, blue: 1.0)
        case .green: return Color(red: 0.24, green: 0.86, blue: 0.54)
        case .purple: return Color(red: 0.72, green: 0.42, blue: 1.0)
        case .white: return .white
        }
    }
}

/// Exact 60fps native vector implementation of the user's "3Dots - Thinking" Lottie animation
/// (`OFDdohvN0J.lottie` — 80x80, 60fps, 75-frame seamless conveyor loop) with customizable color, speed, and scale.
struct ThinkingDotsLottieView: View {
    let width: CGFloat
    let height: CGFloat
    var color: Color = Color(red: 1.0, green: 0.5828, blue: 0.1976)
    var speed: Double = 1.0
    var isAnimating: Bool = true

    private static let baseCycleDuration: TimeInterval = 75.0 / 60.0 // 1.25s

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isAnimating)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let effectiveDuration = Self.baseCycleDuration / max(0.3, speed)
            let u = CGFloat(((t / effectiveDuration).truncatingRemainder(dividingBy: 1.0) + 1.0).truncatingRemainder(dividingBy: 1.0))
            let dotColor = color

            Canvas { context, size in
                let scale = min(size.width / 64.0, size.height / 16.0)
                let originX = (size.width - 64.0 * scale) * 0.5
                let centerY = size.height * 0.5

                func drawDot(lottieX: CGFloat, diameter: CGFloat, opacity: Double) {
                    guard opacity > 0.001, diameter > 0.1 else { return }
                    let r = (diameter * 0.5) * scale
                    let cx = originX + (lottieX - 8.0) * scale
                    let rect = CGRect(x: cx - r, y: centerY - r, width: r * 2, height: r * 2)
                    context.fill(
                        Path(ellipseIn: rect),
                        with: .color(dotColor.opacity(opacity))
                    )
                }

                // dot-4: spawns on left (x=16), diameter 2 -> 16, opacity 0.0 -> 1.0
                drawDot(lottieX: 16.0, diameter: 2.0 + 14.0 * u, opacity: Double(u))
                // dot-1: glides left -> center (x: 16 -> 40), diameter 16, opacity 1.0 -> 0.7
                drawDot(lottieX: 16.0 + 24.0 * u, diameter: 16.0, opacity: Double(1.0 - 0.3 * u))
                // dot-2: glides center -> right (x: 40 -> 64), diameter 16, opacity 0.7 -> 0.4
                drawDot(lottieX: 40.0 + 24.0 * u, diameter: 16.0, opacity: Double(0.7 - 0.3 * u))
                // dot-3: shrinks on right (x=64), diameter 16 -> 2, opacity 0.4 -> 0.0
                drawDot(lottieX: 64.0, diameter: 16.0 - 14.0 * u, opacity: Double(0.4 * (1.0 - u)))
            }
            .shadow(color: dotColor.opacity(0.45), radius: max(1.0, height * 0.22))
        }
        .frame(width: width, height: height)
        .accessibilityLabel("Düşünüyor")
    }
}
