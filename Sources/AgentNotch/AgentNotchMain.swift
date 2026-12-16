import AgentNotchCore
import AppKit
import Foundation

@main
@MainActor
enum AgentNotchEntry {
    static func main() {
        if CommandLine.arguments.contains("--install-bridges") {
            runInstallBridges()
            return
        }
        if CommandLine.arguments.contains("--probe-only") {
            let semaphore = DispatchSemaphore(value: 0)
            Task.detached {
                await runProbeOnly()
                semaphore.signal()
            }
            semaphore.wait()
            return
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    /// Installs official Claude Code statusLine/hooks and Antigravity named hook group safely.
    private static func runInstallBridges() {
        let manager = HookBridgeManager.shared
        do {
            try manager.installClaudeBridge()
            try manager.installAntigravityHooks()
            let report: [String: Any] = [
                "bridgeScript": manager.bridgeScriptURL.path,
                "claudeInstalled": manager.isClaudeBridgeInstalled(),
                "antigravityInstalled": manager.isAntigravityBridgeInstalled()
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } catch {
            fputs("Bridge install failed: \(error)\n", stderr)
            exit(1)
        }
    }

    /// Runs all providers once and prints a sanitized diagnostic summary (zero secrets).
    private static func runProbeOnly() async {
        let prefs = AppPreferences()
        let providers: [any UsageProvider] = [
            ClaudeProvider(),
            CodexProvider(),
            GeminiProvider()
        ]
        let store = KeychainStore.shared

        let states = await withTaskGroup(of: ProviderState.self) { group in
            for provider in providers {
                let key = store.loadAPIKey(for: provider.kind)
                group.addTask {
                    await provider.fetch(preferences: prefs, apiKey: key)
                }
            }
            var list: [ProviderState] = []
            for await s in group {
                list.append(s)
            }
            return list.sorted { $0.kind.rawValue < $1.kind.rawValue }
        }

        let summary = states.map { state -> [String: Any] in
            var dict: [String: Any] = [
                "agent": state.kind.rawValue,
                "name": state.kind.displayName,
                "source": state.source.title,
                "healthy": state.status.isHealthy,
                "canAuthorizeKeychain": state.canAuthorizeKeychain
            ]
            if let plan = state.planName { dict["plan"] = plan }
            if let account = state.accountLabel { dict["account"] = account }
            if let note = state.note { dict["note"] = note }
            if let credits = state.creditsLabel { dict["credits"] = credits }
            if let tokens = state.tokens {
                dict["tokens"] = [
                    "total": tokens.totalTokens,
                    "model": tokens.activeModel ?? "",
                    "window": tokens.windowLabel ?? ""
                ]
            }
            if let activity = state.liveActivity {
                dict["liveActivity"] = [
                    "running": activity.isRunning,
                    "label": activity.label
                ]
            }
            dict["quotas"] = state.quotas.map { q in
                [
                    "label": q.label,
                    "usedPercent": Int(q.usedPercent.rounded()),
                    "remainingPercent": Int(q.remainingPercent.rounded()),
                    "resetsIn": TurkishFormatters.formatResetCountdown(to: q.resetsAt)
                ]
            }
            return dict
        }

        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]),
           let jsonString = String(data: data, encoding: .utf8) {
            print(jsonString)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: UsageCoordinator?
    private var windowController: NotchWindowController?
    private var menuBarController: MenuBarController?
    private var hotkeyManager: GlobalHotkeyManager?
    private var notificationManager: NotificationManager?
    private var syncTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let coordinator = UsageCoordinator()
        let notificationManager = NotificationManager()
        let windowController = NotchWindowController(coordinator: coordinator)
        let menuBarController = MenuBarController(coordinator: coordinator, windowController: windowController)
        let hotkeyManager = GlobalHotkeyManager { [weak windowController] in
            windowController?.toggleExpanded(fromMenuBar: true)
        }

        self.coordinator = coordinator
        self.notificationManager = notificationManager
        self.windowController = windowController
        self.menuBarController = menuBarController
        self.hotkeyManager = hotkeyManager

        windowController.onStateChanged = { [weak menuBarController] in
            menuBarController?.syncVisibilityAndTitle()
        }
        windowController.statusItemScreenFrameProvider = { [weak menuBarController] in
            menuBarController?.buttonScreenFrame
        }
        windowController.onFocusClientApp = { [weak notificationManager] kind in
            notificationManager?.focusClientApp(for: kind)
        }
        windowController.onTestNotification = { [weak notificationManager] sound, vol in
            notificationManager?.sendTestAlert(sound: sound, volume: vol)
        }
        coordinator.onHotkeyPreferenceChanged = { [weak hotkeyManager] preset in
            hotkeyManager?.apply(preset: preset)
        }
        coordinator.onAgentStartedThinking = { [weak notificationManager] kind in
            notificationManager?.rememberActiveClientApp(for: kind)
        }
        let syncBannerHotkeys: @MainActor () -> Void = { [weak coordinator, weak hotkeyManager] in
            guard let coordinator, let hotkeyManager else { return }
            if !coordinator.pendingApprovals.isEmpty {
                hotkeyManager.setBannerHotkeys(mode: .approval)
            } else if coordinator.activeQuestion != nil {
                hotkeyManager.setBannerHotkeys(mode: .question)
            } else {
                hotkeyManager.setBannerHotkeys(mode: .none)
            }
        }

        hotkeyManager.onBannerAction = { [weak coordinator, weak notificationManager] action in
            guard let coordinator else { return }
            switch action {
            case .allowOnce:
                if let req = coordinator.pendingApprovals.first {
                    coordinator.resolveApproval(req, decision: .allow, allowForSession: false)
                }
            case .allowForSession:
                if let req = coordinator.pendingApprovals.first {
                    coordinator.resolveApproval(req, decision: .allow, allowForSession: true)
                }
            case .deny:
                if let req = coordinator.pendingApprovals.first {
                    coordinator.resolveApproval(req, decision: .deny, allowForSession: false)
                }
            case .askInTerminal:
                if let req = coordinator.pendingApprovals.first {
                    coordinator.resolveApproval(req, decision: .ask, allowForSession: false)
                }
            case .replyQuestion:
                if let prompt = coordinator.activeQuestion {
                    notificationManager?.focusClientApp(for: prompt.agent)
                    if !prompt.isBlocking {
                        coordinator.dismissActiveQuestion()
                    }
                }
            }
        }

        coordinator.onApprovalRequested = { [weak notificationManager, weak coordinator, weak windowController] _ in
            if let prefs = coordinator?.preferences, !prefs.privacyModeEnabled, prefs.completionSound != .none {
                notificationManager?.playSound(.pop, volume: prefs.soundVolume)
            }
            windowController?.syncForBannerChange()
            syncBannerHotkeys()
        }
        coordinator.onPendingApprovalsChanged = { [weak windowController, weak menuBarController] in
            windowController?.syncForBannerChange()
            menuBarController?.syncVisibilityAndTitle()
            syncBannerHotkeys()
        }
        coordinator.onActiveQuestionChanged = { [weak windowController, weak menuBarController] in
            windowController?.syncForBannerChange()
            menuBarController?.syncVisibilityAndTitle()
            syncBannerHotkeys()
        }
        coordinator.onAlertEvent = { [weak notificationManager, weak coordinator, weak windowController] event in
            guard let coordinator else { return }
            switch event.kind {
            case .turnCompleted(let tokens, let duration):
                if coordinator.preferences.showCompletionPeek {
                    windowController?.showCompletionPeek(agent: event.agent, tokens: tokens, durationSeconds: duration)
                }
                if coordinator.preferences.notifyTurnCompleted {
                    notificationManager?.handle(event: event, preferences: coordinator.preferences)
                }
            case .questionAsked:
                if coordinator.preferences.notifyAgentQuestions {
                    notificationManager?.handle(event: event, preferences: coordinator.preferences)
                }
            default:
                notificationManager?.handle(event: event, preferences: coordinator.preferences)
            }
        }
        hotkeyManager.apply(preset: coordinator.preferences.hotkeyPreset)

        coordinator.startApprovalServer()
        coordinator.startAutoRefresh()

        // Keep menu bar icon & title responsive to live thinking/completed phases
        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.menuBarController?.syncVisibilityAndTitle()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        syncTask?.cancel()
        hotkeyManager?.shutdown()
        coordinator?.stopApprovalServer()
        coordinator?.stopAutoRefresh()
    }
}
