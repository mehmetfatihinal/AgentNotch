// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AgentNotch",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "AgentNotchCore",
            targets: ["AgentNotchCore"]
        ),
        .executable(
            name: "AgentNotch",
            targets: ["AgentNotch"]
        )
    ],
    targets: [
        .target(
            name: "AgentNotchCore",
            path: "Sources/AgentNotchCore",
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("Foundation"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "AgentNotch",
            dependencies: ["AgentNotchCore"],
            path: "Sources/AgentNotch",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "AgentNotchSelfTests",
            dependencies: ["AgentNotchCore"],
            path: "Sources/AgentNotchSelfTests"
        ),
        .testTarget(
            name: "AgentNotchTests",
            dependencies: ["AgentNotchCore"],
            path: "Tests/AgentNotchTests"
        )
    ]
)
