import CoreGraphics
import Foundation

/// Screen metrics extracted from NSScreen in AppKit global coordinates (origin bottom-left).
public struct ScreenGeometryInput: Sendable, Equatable {
    public let frame: CGRect
    public let safeAreaTop: CGFloat
    public let auxTopLeft: CGRect?
    public let auxTopRight: CGRect?

    public init(
        frame: CGRect,
        safeAreaTop: CGFloat,
        auxTopLeft: CGRect? = nil,
        auxTopRight: CGRect? = nil
    ) {
        self.frame = frame
        self.safeAreaTop = safeAreaTop
        self.auxTopLeft = auxTopLeft
        self.auxTopRight = auxTopRight
    }
}

/// Computed window frames for collapsed and expanded HUD states.
public struct NotchLayoutMetrics: Sendable, Equatable {
    public let hasPhysicalNotch: Bool
    public let notchRect: CGRect
    public let collapsedFrame: CGRect
    public let screenFrame: CGRect

    public var notchWidth: CGFloat { notchRect.width }
    public var notchHeight: CGFloat { notchRect.height }

    public func expandedFrame(height: CGFloat, width: CGFloat = 432) -> CGRect {
        let targetWidth: CGFloat = min(width, max(280, screenFrame.width - 24))
        let targetHeight = max(notchHeight + 80, height)
        let centeredX = notchRect.midX - (targetWidth / 2.0)
        let minX = screenFrame.minX + 12
        let maxX = screenFrame.maxX - targetWidth - 12
        let clampedX = min(max(centeredX, minX), max(minX, maxX))

        return CGRect(
            x: clampedX.rounded(),
            y: (screenFrame.maxY - targetHeight).rounded(),
            width: targetWidth.rounded(),
            height: targetHeight.rounded()
        )
    }
}

/// Pure geometry calculator for physical MacBook notches and external non-notch screens.
public enum NotchGeometry {
    public static let defaultCollapsedWingSpan: CGFloat = 116
    public static let syntheticNotchWidth: CGFloat = 180
    public static let syntheticNotchHeight: CGFloat = 32

    public static func compute(from input: ScreenGeometryInput) -> NotchLayoutMetrics {
        let frame = input.frame
        let hasNotch = input.safeAreaTop > 0

        let notchRect: CGRect
        if hasNotch,
           let left = input.auxTopLeft,
           let right = input.auxTopRight,
           right.minX > left.maxX {
            let width = max(120, right.minX - left.maxX)
            let height = max(24, input.safeAreaTop)
            notchRect = CGRect(
                x: left.maxX,
                y: frame.maxY - height,
                width: width,
                height: height
            )
        } else if hasNotch {
            let width = syntheticNotchWidth
            let height = max(24, input.safeAreaTop)
            notchRect = CGRect(
                x: frame.midX - (width / 2.0),
                y: frame.maxY - height,
                width: width,
                height: height
            )
        } else {
            let width = syntheticNotchWidth
            let height = syntheticNotchHeight
            notchRect = CGRect(
                x: frame.midX - (width / 2.0),
                y: frame.maxY - height,
                width: width,
                height: height
            )
        }

        let collapsedWidth = min(frame.width - 24, notchRect.width + defaultCollapsedWingSpan)
        let collapsedHeight = hasNotch ? max(notchRect.height, 34) : 34
        let rawCollapsedX = notchRect.midX - (collapsedWidth / 2.0)
        let minX = frame.minX + 12
        let maxX = frame.maxX - collapsedWidth - 12
        let collapsedX = min(max(rawCollapsedX, minX), max(minX, maxX))

        let collapsedFrame = CGRect(
            x: collapsedX.rounded(),
            y: (frame.maxY - collapsedHeight).rounded(),
            width: collapsedWidth.rounded(),
            height: collapsedHeight.rounded()
        )

        return NotchLayoutMetrics(
            hasPhysicalNotch: hasNotch,
            notchRect: notchRect,
            collapsedFrame: collapsedFrame,
            screenFrame: frame
        )
    }
}
