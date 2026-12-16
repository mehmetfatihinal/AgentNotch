#!/usr/bin/env swift
import AppKit
import SwiftUI

/// Renders a crisp 1024x1024 macOS Tahoe Liquid Glass AppIcon for AgentNotch.
struct AgentNotchIconView: View {
    var body: some View {
        ZStack {
            // Standard macOS icon padding (~100px margin on 1024 canvas -> 824x824 squircle)
            let squircle = RoundedRectangle(cornerRadius: 186, style: .continuous)

            ZStack {
                // Deep obsidian-indigo Tahoe dark glass backdrop
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.05, green: 0.06, blue: 0.11), location: 0.0),
                        .init(color: Color(red: 0.07, green: 0.10, blue: 0.18), location: 0.55),
                        .init(color: Color(red: 0.04, green: 0.05, blue: 0.09), location: 1.0)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient sapphire & warm orange liquid glass glow orbs behind the gauge
                RadialGradient(
                    colors: [
                        Color(red: 0.20, green: 0.58, blue: 1.00).opacity(0.45),
                        Color(red: 0.20, green: 0.58, blue: 1.00).opacity(0.0)
                    ],
                    center: UnitPoint(x: 0.28, y: 0.38),
                    startRadius: 20,
                    endRadius: 360
                )

                RadialGradient(
                    colors: [
                        Color(red: 1.00, green: 0.54, blue: 0.22).opacity(0.32),
                        Color(red: 1.00, green: 0.54, blue: 0.22).opacity(0.0)
                    ],
                    center: UnitPoint(x: 0.78, y: 0.76),
                    startRadius: 10,
                    endRadius: 310
                )

                // Top specular glass highlight
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.18),
                        Color.white.opacity(0.04),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .center
                )

                // Hardware MacBook Notch bar anchored cleanly at top-center
                VStack(spacing: 0) {
                    ZStack {
                        UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 48,
                            bottomTrailingRadius: 48,
                            topTrailingRadius: 0,
                            style: .continuous
                        )
                        .fill(Color.black)
                        .frame(width: 470, height: 118)
                        .shadow(color: Color.black.opacity(0.55), radius: 22, y: 12)

                        // Glowing orange 3-dots thinking indicator inside left ear + green pill inside right ear
                        HStack {
                            HStack(spacing: 14) {
                                Circle()
                                    .fill(Color(red: 1.0, green: 0.58, blue: 0.20))
                                    .frame(width: 24, height: 24)
                                    .shadow(color: Color(red: 1.0, green: 0.58, blue: 0.20).opacity(0.75), radius: 10)
                                Circle()
                                    .fill(Color(red: 1.0, green: 0.58, blue: 0.20).opacity(0.72))
                                    .frame(width: 24, height: 24)
                                Circle()
                                    .fill(Color(red: 1.0, green: 0.58, blue: 0.20).opacity(0.42))
                                    .frame(width: 20, height: 20)
                            }

                            Spacer()

                            // Camera lens hint
                            Circle()
                                .fill(Color(red: 0.09, green: 0.12, blue: 0.20))
                                .frame(width: 28, height: 28)
                                .overlay(
                                    Circle()
                                        .fill(Color(red: 0.26, green: 0.45, blue: 0.85).opacity(0.55))
                                        .frame(width: 11, height: 11)
                                )

                            Spacer()

                            // Emerald status bar pill
                            Capsule(style: .continuous)
                                .fill(Color(red: 0.22, green: 0.88, blue: 0.55))
                                .frame(width: 68, height: 22)
                                .shadow(color: Color(red: 0.22, green: 0.88, blue: 0.55).opacity(0.65), radius: 10)
                        }
                        .padding(.horizontal, 44)
                        .frame(width: 470, height: 118)
                    }
                    Spacer()
                }

                // Center-lower Liquid Glass quota ring gauge
                ZStack {
                    // Frosted glass plate behind gauge
                    Circle()
                        .fill(Color.white.opacity(0.06))
                        .frame(width: 448, height: 448)
                        .overlay(
                            Circle()
                                .stroke(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.32), Color.white.opacity(0.05)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 4
                                )
                        )

                    // Background track ring
                    Circle()
                        .stroke(Color.white.opacity(0.11), style: StrokeStyle(lineWidth: 42, lineCap: .round))
                        .frame(width: 344, height: 344)

                    // Active luminous quota arc (78%)
                    Circle()
                        .trim(from: 0.0, to: 0.78)
                        .stroke(
                            LinearGradient(
                                stops: [
                                    .init(color: Color(red: 0.14, green: 0.88, blue: 1.00), location: 0.0),
                                    .init(color: Color(red: 0.28, green: 0.56, blue: 1.00), location: 0.52),
                                    .init(color: Color(red: 0.24, green: 0.88, blue: 0.56), location: 1.0)
                                ],
                                startPoint: .topTrailing,
                                endPoint: .bottomLeading
                            ),
                            style: StrokeStyle(lineWidth: 42, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 344, height: 344)
                        .shadow(color: Color(red: 0.20, green: 0.74, blue: 1.0).opacity(0.55), radius: 24)

                    // Central crisp AI sparkle mark
                    Image(systemName: "sparkles")
                        .font(.system(size: 138, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.white, Color(red: 0.72, green: 0.90, blue: 1.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .shadow(color: Color(red: 0.40, green: 0.80, blue: 1.0).opacity(0.55), radius: 18)
                }
                .offset(y: 66)
            }
            .frame(width: 824, height: 824)
            .clipShape(squircle)
            .overlay(
                squircle
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.42),
                                Color.white.opacity(0.12),
                                Color.white.opacity(0.04),
                                Color.white.opacity(0.20)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 6
                    )
                    .frame(width: 824, height: 824)
            )
            .shadow(color: Color.black.opacity(0.38), radius: 36, y: 24)
        }
        .frame(width: 1024, height: 1024)
    }
}

@MainActor
func generateIcon() {
    guard CommandLine.arguments.count >= 2 else {
        fputs("Usage: generate-icon.swift <output-png-path>\n", stderr)
        exit(1)
    }
    let outPath = CommandLine.arguments[1]
    let renderer = ImageRenderer(content: AgentNotchIconView())
    renderer.scale = 1.0
    guard let cgImage = renderer.cgImage else {
        fputs("Failed to render icon CGImage\n", stderr)
        exit(1)
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG\n", stderr)
        exit(1)
    }
    do {
        try data.write(to: URL(fileURLWithPath: outPath))
        print("Rendered 1024x1024 icon to \(outPath)")
    } catch {
        fputs("Write error: \(error)\n", stderr)
        exit(1)
    }
}

MainActor.assumeIsolated {
    generateIcon()
}
