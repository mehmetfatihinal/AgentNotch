import AgentNotchCore
import SwiftUI

extension AgentKind {
    var accentColor: Color {
        switch self {
        case .claude:
            return Color(red: 0.90, green: 0.49, blue: 0.34) // Terracotta coral
        case .codex:
            return Color(red: 0.24, green: 0.80, blue: 0.56) // Emerald mint
        case .gemini:
            return Color(red: 0.19, green: 0.53, blue: 1.00) // Google Antigravity blue (#3186FF)
        }
    }
}

/// Official Google Antigravity arch glyph (`24x24` coordinate space) rendered as a pure SwiftUI vector Shape.
struct AntigravityLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        path.move(to: pt(21.751, 22.607))
        path.addCurve(to: pt(23.259, 21.099), control1: pt(23.091, 23.612), control2: pt(25.101, 22.942))
        path.addCurve(to: pt(12.037, 1.0), control1: pt(17.73, 15.74), control2: pt(18.904, 1.0))
        path.addCurve(to: pt(0.815, 21.1), control1: pt(5.17, 1.0), control2: pt(6.342, 15.74))
        path.addCurve(to: pt(2.322, 22.606), control1: pt(-1.195, 23.109), control2: pt(0.982, 23.611))
        path.addCurve(to: pt(12.037, 12.892), control1: pt(7.514, 19.089), control2: pt(7.179, 12.892))
        path.addCurve(to: pt(21.751, 22.607), control1: pt(16.894, 12.892), control2: pt(16.559, 19.089))
        path.closeSubpath()
        return path
    }
}

/// Full-color Google Antigravity logo with its signature 4-color glowing mesh gradient.
struct AntigravityLogoView: View {
    var size: CGFloat = 15

    var body: some View {
        ZStack {
            // Core Google Blue base (#3186FF)
            Color(red: 0.192, green: 0.525, blue: 1.0)

            // Left-lower Google Green glow (#00B95C)
            RadialGradient(
                colors: [
                    Color(red: 0.0, green: 0.725, blue: 0.361),
                    Color(red: 0.0, green: 0.725, blue: 0.361).opacity(0.0)
                ],
                center: UnitPoint(x: 0.12, y: 0.45),
                startRadius: 0,
                endRadius: size * 0.62
            )

            // Top-left Google Yellow/Amber glow (#FBBC04 / #FFE432)
            RadialGradient(
                colors: [
                    Color(red: 1.0, green: 0.894, blue: 0.196),
                    Color(red: 0.984, green: 0.737, blue: 0.016).opacity(0.75),
                    Color.clear
                ],
                center: UnitPoint(x: 0.32, y: 0.10),
                startRadius: 0,
                endRadius: size * 0.56
            )

            // Top-right Google Red glow (#FC413D)
            RadialGradient(
                colors: [
                    Color(red: 0.988, green: 0.255, blue: 0.239),
                    Color(red: 0.988, green: 0.255, blue: 0.239).opacity(0.0)
                ],
                center: UnitPoint(x: 0.82, y: 0.26),
                startRadius: 0,
                endRadius: size * 0.58
            )

            // Right-lower bright blue highlight (#749BFF)
            RadialGradient(
                colors: [
                    Color(red: 0.455, green: 0.608, blue: 1.0),
                    Color.clear
                ],
                center: UnitPoint(x: 0.84, y: 0.76),
                startRadius: 0,
                endRadius: size * 0.52
            )
        }
        .frame(width: size, height: size)
        .clipShape(AntigravityLogoShape())
    }
}

/// Brand icon view for each supported agent (uses the authentic Antigravity vector logo for `.gemini`).
struct AgentBrandIconView: View {
    let kind: AgentKind
    var size: CGFloat = 14

    var body: some View {
        switch kind {
        case .gemini:
            AntigravityLogoView(size: size)
        case .claude, .codex:
            Image(systemName: kind.symbolName)
                .font(.system(size: size * 0.86, weight: .semibold))
                .foregroundStyle(kind.accentColor)
        }
    }
}

enum HealthTone {
    static func color(forRemainingPercent remaining: Double) -> Color {
        if remaining >= 40 {
            return Color(red: 0.25, green: 0.84, blue: 0.55)
        } else if remaining >= 15 {
            return Color(red: 0.98, green: 0.69, blue: 0.24)
        } else {
            return Color(red: 0.96, green: 0.34, blue: 0.36)
        }
    }
}

/// Top-anchored notch contour using G2-smooth cubic Bézier concave shoulders and continuous squircle bottom corners.
struct NotchShellShape: Shape {
    var topEarRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topEarRadius, bottomCornerRadius) }
        set {
            topEarRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let topEar = max(0, min(topEarRadius, rect.width * 0.14, rect.height * 0.38))
        let earDrop = topEar * 1.15
        let leftWall = rect.minX + topEar
        let rightWall = rect.maxX - topEar
        let innerWidth = max(0, rightWall - leftWall)
        let remainingHeight = max(0, rect.height - earDrop)

        let bottomR = max(0, min(bottomCornerRadius, innerWidth * 0.48, remainingHeight))
        let cornerShoulder = min(bottomR * 1.24, remainingHeight * 0.95, innerWidth * 0.48)
        let k = bottomR * 0.44

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))

        // Top-right concave shoulder: horizontal bezel tangent -> smooth vertical wall tangent
        if topEar > 0.1 {
            path.addCurve(
                to: CGPoint(x: rightWall, y: rect.minY + earDrop),
                control1: CGPoint(x: rect.maxX - topEar * 0.62, y: rect.minY),
                control2: CGPoint(x: rightWall, y: rect.minY + earDrop * 0.32)
            )
        }

        // Right vertical wall down to bottom-right continuous squircle shoulder
        path.addLine(to: CGPoint(x: rightWall, y: rect.maxY - cornerShoulder))
        path.addCurve(
            to: CGPoint(x: rightWall - cornerShoulder, y: rect.maxY),
            control1: CGPoint(x: rightWall, y: rect.maxY - k),
            control2: CGPoint(x: rightWall - k, y: rect.maxY)
        )

        // Bottom edge
        path.addLine(to: CGPoint(x: leftWall + cornerShoulder, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: leftWall, y: rect.maxY - cornerShoulder),
            control1: CGPoint(x: leftWall + k, y: rect.maxY),
            control2: CGPoint(x: leftWall, y: rect.maxY - k)
        )

        // Left vertical wall up to top-left concave shoulder
        path.addLine(to: CGPoint(x: leftWall, y: rect.minY + earDrop))
        if topEar > 0.1 {
            path.addCurve(
                to: CGPoint(x: rect.minX, y: rect.minY),
                control1: CGPoint(x: leftWall, y: rect.minY + earDrop * 0.32),
                control2: CGPoint(x: rect.minX + topEar * 0.62, y: rect.minY)
            )
        }

        path.closeSubpath()
        return path
    }
}
