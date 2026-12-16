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
            return Color(red: 0.36, green: 0.64, blue: 0.98) // Sapphire blue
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
