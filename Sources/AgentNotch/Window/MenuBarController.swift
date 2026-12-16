import AgentNotchCore
import AppKit

@MainActor
final class MenuBarController: NSObject {
    private let coordinator: UsageCoordinator
    private let windowController: NotchWindowController
    private var statusItem: NSStatusItem?

    init(coordinator: UsageCoordinator, windowController: NotchWindowController) {
        self.coordinator = coordinator
        self.windowController = windowController
        super.init()
        syncVisibilityAndTitle()
    }

    var buttonScreenFrame: CGRect? {
        guard let button = statusItem?.button, let win = button.window else {
            return nil
        }
        return win.convertToScreen(button.convert(button.bounds, to: nil))
    }

    func syncVisibilityAndTitle() {
        let mustShow = coordinator.preferences.showMenuBarIcon || !NotchWindowController.hasAnyPhysicalNotchScreen()

        if mustShow {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                if let button = item.button {
                    button.target = self
                    button.action = #selector(handleStatusButtonClick(_:))
                    button.sendAction(on: [.leftMouseDown, .rightMouseUp])
                    button.imagePosition = .imageLeading
                }
                statusItem = item
            }
            updateStatusButtonDisplay()
        } else if let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
            statusItem = nil
        }
    }

    private func updateStatusButtonDisplay() {
        guard let button = statusItem?.button else { return }

        let symbolName: String
        let tooltipSuffix: String
        if let active = coordinator.activeNotchActivity {
            switch active.activity.phase {
            case .waitingApproval:
                symbolName = "exclamationmark.shield.fill"
                tooltipSuffix = " — \(active.kind.shortName): Onay bekliyor"
            case .askingQuestion:
                symbolName = "questionmark.bubble.fill"
                tooltipSuffix = " — \(active.kind.shortName): Soru soruyor"
            case .thinking, .usingTool:
                symbolName = "ellipsis.bubble.fill"
                tooltipSuffix = " — \(active.kind.shortName): \(active.activity.label)"
            case .completed:
                symbolName = "checkmark.circle.fill"
                tooltipSuffix = " — \(active.kind.shortName): Cevapladı"
            case .idle:
                symbolName = "gauge.with.dots.needle.67percent"
                tooltipSuffix = ""
            }
        } else {
            symbolName = "gauge.with.dots.needle.67percent"
            tooltipSuffix = ""
        }

        let symbol = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: "AgentNotch"
        )
        symbol?.isTemplate = true
        button.image = symbol

        let badge = coordinator.summaryBadgeText
        button.title = badge == "—" ? "" : " \(badge)"
        if coordinator.preferences.privacyModeEnabled {
            button.toolTip = "AgentNotch — Gizlilik / Sunum Modu Aktif"
        } else {
            button.toolTip = "AgentNotch — Yapay Zeka Kota Monitörü\(tooltipSuffix)"
        }
    }

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        let eventType = NSApp.currentEvent?.type
        if eventType == .rightMouseUp {
            showContextMenu()
        } else {
            windowController.toggleExpanded(fromMenuBar: true)
        }
    }

    private func showContextMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()

        let toggleTitle = windowController.isExpanded ? "HUD'u Gizle" : "HUD'u Aç"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleHUD), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let refreshItem = NSMenuItem(title: "Şimdi Yenile", action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let pinTitle = windowController.isPinned ? "Sabitlemeyi Kaldır" : "Açık Tut (Sabitle)"
        let pinItem = NSMenuItem(title: pinTitle, action: #selector(menuTogglePin), keyEquivalent: "")
        pinItem.target = self
        menu.addItem(pinItem)

        let privacyItem = NSMenuItem(title: "Gizlilik / Sunum Modu", action: #selector(menuTogglePrivacy), keyEquivalent: "")
        privacyItem.target = self
        privacyItem.state = coordinator.preferences.privacyModeEnabled ? .on : .off
        menu.addItem(privacyItem)

        let settingsItem = NSMenuItem(title: "Ayarlar...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Çıkış", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggleHUD() {
        windowController.toggleExpanded(fromMenuBar: true)
    }

    @objc private func menuRefresh() {
        Task { await coordinator.refreshAll() }
    }

    @objc private func menuTogglePin() {
        windowController.togglePin()
    }

    @objc private func menuTogglePrivacy() {
        coordinator.preferences.privacyModeEnabled.toggle()
        syncVisibilityAndTitle()
    }

    @objc private func menuOpenSettings() {
        windowController.openSettings()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
