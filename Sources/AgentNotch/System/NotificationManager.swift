import AgentNotchCore
import AppKit
import Foundation
import UserNotifications

/// Delivers native macOS notifications, plays completion sounds, and jumps back to the user's terminal/editor.
@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    private var lastClientBundleIDs: [AgentKind: String] = [:]
    private let hasAppBundle: Bool

    private static let fallbackTerminalBundleIDs: [String] = [
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.apple.Terminal",
        "com.google.antigravity",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.microsoft.VSCode"
    ]

    override init() {
        self.hasAppBundle = Bundle.main.bundleURL.pathExtension == "app"
        super.init()
        if hasAppBundle {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func rememberActiveClientApp(for kind: AgentKind) {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bundleID = front.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier else {
            return
        }
        lastClientBundleIDs[kind] = bundleID
    }

    func focusClientApp(for kind: AgentKind?) {
        if let kind, let remembered = lastClientBundleIDs[kind], activateRunningApp(bundleID: remembered) {
            return
        }
        for candidate in Self.fallbackTerminalBundleIDs {
            if activateRunningApp(bundleID: candidate) {
                return
            }
        }
    }

    func handle(event: AgentAlertEvent, preferences: AppPreferences) {
        // Silence banners and audio alerts during Presentation / Privacy Mode
        if preferences.privacyModeEnabled {
            return
        }

        // If user opted into background-only alerts, skip turn completion & question alerts when client app is already focused
        let isBackgroundFilterable: Bool
        switch event.kind {
        case .turnCompleted, .questionAsked:
            isBackgroundFilterable = true
        default:
            isBackgroundFilterable = false
        }
        if preferences.notifyOnlyInBackground, isBackgroundFilterable {
            if let remembered = lastClientBundleIDs[event.agent],
               NSWorkspace.shared.frontmostApplication?.bundleIdentifier == remembered {
                return
            }
        }

        let soundPreset: NotificationSoundPreset
        if case .questionAsked = event.kind, preferences.completionSound != .none {
            soundPreset = .ping
        } else {
            soundPreset = preferences.completionSound
        }
        playSound(soundPreset, volume: preferences.soundVolume)
        postBanner(
            identifier: "agentnotch.\(event.agent.rawValue).\(UUID().uuidString)",
            title: event.title,
            body: event.body,
            agentKind: event.agent
        )
    }

    func sendTestAlert(sound: NotificationSoundPreset, volume: Double = 0.85) {
        playSound(sound, volume: volume)
        postBanner(
            identifier: "agentnotch.test.\(UUID().uuidString)",
            title: "AgentNotch Bildirim Testi",
            body: "Bildirimler ve \(sound.label) sesi hazır.",
            agentKind: nil
        )
    }

    func playSound(_ preset: NotificationSoundPreset, volume: Double = 0.85) {
        guard let name = preset.systemSoundName else { return }
        if let sound = NSSound(named: NSSound.Name(name)) {
            sound.stop()
            sound.volume = Float(max(0.05, min(1.0, volume)))
            sound.play()
        }
    }

    private func postBanner(
        identifier: String,
        title: String,
        body: String,
        agentKind: AgentKind?
    ) {
        guard hasAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let agentKind {
            content.userInfo = ["agent": agentKind.rawValue]
        }
        // Sound is played directly via NSSound so the user's chosen preset works cleanly
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    private func activateRunningApp(bundleID: String) -> Bool {
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard let app = matches.first else { return false }
        return app.activate(options: [.activateAllWindows])
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let rawAgent = response.notification.request.content.userInfo["agent"] as? String
        let kind = rawAgent.flatMap(AgentKind.init(rawValue:))
        Task { @MainActor [weak self] in
            self?.focusClientApp(for: kind)
        }
        completionHandler()
    }
}
