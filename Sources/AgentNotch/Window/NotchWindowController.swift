import AgentNotchCore
import AppKit
import SwiftUI

@MainActor
final class NotchWindowController {
    private static let canvasHeight: CGFloat = 640
    private static let canvasWidth: CGFloat = 496

    private let coordinator: UsageCoordinator
    private let uiState: NotchUIState
    private let panel: NotchPanel
    private let containerView: NotchTrackingContainerView
    private var hostingView: FirstMouseHostingView<NotchRootView>?

    private var currentScreen: NSScreen?
    private var lastHoverInside: Bool = false

    private var hoverOpenTask: Task<Void, Never>?
    private var hoverCloseTask: Task<Void, Never>?
    private var peekDismissTask: Task<Void, Never>?

    private var globalMouseMovedMonitor: Any?
    private var localMouseMovedMonitor: Any?
    private var globalMouseDownMonitor: Any?
    private var localMouseDownMonitor: Any?
    private var localKeyMonitor: Any?
    private var screenObserver: NSObjectProtocol?

    var onStateChanged: (() -> Void)?
    var statusItemScreenFrameProvider: (() -> CGRect?)?
    var onFocusClientApp: ((AgentKind) -> Void)?
    var onTestNotification: ((NotificationSoundPreset, Double) -> Void)?

    var isExpanded: Bool { uiState.isExpanded }
    var isPinned: Bool { uiState.isPinned }
    var isSettingsOpen: Bool { uiState.isSettingsOpen }
    var isShowingApproval: Bool { !coordinator.pendingApprovals.isEmpty && !uiState.isExpanded }
    var isShowingQuestion: Bool { !isShowingApproval && coordinator.activeQuestion != nil && !uiState.isExpanded }
    var hasCompactBanner: Bool { isShowingApproval || isShowingQuestion }

    init(coordinator: UsageCoordinator) {
        self.coordinator = coordinator
        let initialScreen = Self.preferredIdleScreen()
        let initialMetrics = Self.metrics(for: initialScreen)
        self.currentScreen = initialScreen
        self.uiState = NotchUIState(metrics: initialMetrics)

        let canvasFrame = initialMetrics.expandedFrame(height: Self.canvasHeight, width: Self.canvasWidth)
        let panel = NotchPanel(contentRect: canvasFrame)
        panel.ignoresMouseEvents = true
        self.panel = panel

        let container = NotchTrackingContainerView(frame: NSRect(origin: .zero, size: canvasFrame.size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.autoresizingMask = [.width, .height]
        self.containerView = container

        panel.contentView = container

        container.onMouseDown = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.uiState.isExpanded && !self.hasCompactBanner {
                    self.expand()
                } else {
                    self.panel.makeKeyAndOrderFront(nil)
                }
            }
        }

        setupHostingView()
        syncInteractionGeometry()
        setupObservers()
        installPersistentMonitors()
        panel.orderFrontRegardless()
    }

    func toggleExpanded(fromMenuBar: Bool = false) {
        if uiState.isExpanded {
            collapse(force: true)
        } else {
            if fromMenuBar, let activeScreen = Self.screenContainingCursor() ?? NSScreen.main {
                switchToScreen(activeScreen)
            }
            expand()
        }
    }

    func openSettings() {
        uiState.isSettingsOpen = true
        if !uiState.isExpanded {
            expand()
        } else {
            syncInteractionGeometry()
        }
        activateForSettingsTyping()
        onStateChanged?()
    }

    func togglePin() {
        uiState.isPinned.toggle()
        onStateChanged?()
    }

    func toggleSettings() {
        uiState.isSettingsOpen.toggle()
        syncInteractionGeometry()
        if uiState.isSettingsOpen {
            activateForSettingsTyping()
        }
        onStateChanged?()
    }

    func syncForBannerChange() {
        hoverOpenTask?.cancel()
        if hasCompactBanner {
            peekDismissTask?.cancel()
            uiState.activePeek = nil
            syncInteractionGeometry()
            panel.makeKeyAndOrderFront(nil)
        } else {
            syncInteractionGeometry()
        }
        onStateChanged?()
    }

    func showCompletionPeek(agent: AgentKind, tokens: Int?, durationSeconds: Int?) {
        guard !uiState.isExpanded,
              !hasCompactBanner,
              !coordinator.preferences.privacyModeEnabled,
              coordinator.preferences.showCompletionPeek else { return }
        peekDismissTask?.cancel()
        uiState.activePeek = CompletionPeekInfo(
            agent: agent,
            tokens: tokens,
            durationSeconds: durationSeconds,
            timestamp: Date()
        )
        panel.orderFrontRegardless()
        let peekMs = Int((coordinator.preferences.peekDurationSeconds * 1000.0).rounded())
        peekDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(max(1500, peekMs)))
            guard !Task.isCancelled else { return }
            self?.uiState.activePeek = nil
        }
    }

    func expand() {
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        peekDismissTask?.cancel()
        uiState.activePeek = nil
        guard !uiState.isExpanded else {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        uiState.isExpanded = true
        syncInteractionGeometry()
        panel.makeKeyAndOrderFront(nil)
        onStateChanged?()
    }

    func collapse(force: Bool = false) {
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        if !force && (uiState.isPinned || uiState.isSettingsOpen) {
            return
        }
        guard uiState.isExpanded else { return }
        uiState.isExpanded = false
        uiState.isSettingsOpen = false
        if panel.isKeyWindow {
            panel.resignKey()
        }
        syncInteractionGeometry()

        let idleScreen = Self.preferredIdleScreen()
        if let idleScreen, idleScreen != currentScreen {
            // Switch back to idle screen after collapse spring settles
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(360))
                guard let self, !self.uiState.isExpanded else { return }
                self.switchToScreen(idleScreen)
            }
        }
        onStateChanged?()
    }

    // MARK: - Active Geometry (No Window Resizing Needed)

    func expandedContentHeight() -> CGFloat {
        NotchRootView.computeExpandedHeight(coordinator: coordinator, uiState: uiState)
    }

    private func activeVisibleScreenRect() -> CGRect {
        if uiState.isExpanded {
            let targetWidth = CGFloat(coordinator.preferences.hudWidthPreset.points)
            return uiState.metrics.expandedFrame(height: expandedContentHeight(), width: targetWidth)
        }
        if isShowingApproval {
            let h = uiState.metrics.collapsedFrame.height + NotchRootView.approvalExtraHeight
            return uiState.metrics.expandedFrame(height: h, width: NotchRootView.approvalWidth)
        }
        if isShowingQuestion, let prompt = coordinator.activeQuestion {
            let h = uiState.metrics.collapsedFrame.height + NotchRootView.questionExtraHeight(for: prompt)
            return uiState.metrics.expandedFrame(height: h, width: NotchRootView.questionWidth)
        }
        return uiState.metrics.collapsedFrame
    }

    private func syncInteractionGeometry() {
        panel.ignoresMouseEvents = !(uiState.isExpanded || hasCompactBanner)
        let canvasBounds = containerView.bounds
        let visibleScreen = activeVisibleScreenRect()
        let activeW = min(canvasBounds.width, visibleScreen.width)
        let activeH = min(canvasBounds.height, visibleScreen.height)
        containerView.activeHitRect = CGRect(
            x: (canvasBounds.width - activeW) / 2.0,
            y: canvasBounds.height - activeH,
            width: activeW,
            height: activeH
        )
        panel.orderFrontRegardless()
    }

    // MARK: - Private Setup

    private func setupHostingView() {
        let root = NotchRootView(
            coordinator: coordinator,
            uiState: uiState,
            onExpand: { [weak self] in self?.expand() },
            onCollapse: { [weak self] in self?.collapse(force: true) },
            onTogglePin: { [weak self] in self?.togglePin() },
            onToggleSettings: { [weak self] in self?.toggleSettings() },
            onFocusClientApp: { [weak self] kind in self?.onFocusClientApp?(kind) },
            onTestNotification: { [weak self] sound, vol in self?.onTestNotification?(sound, vol) }
        )
        let hosting = FirstMouseHostingView(rootView: root)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.frame = containerView.bounds
        hosting.autoresizingMask = [.width, .height]
        containerView.addSubview(hosting)
        self.hostingView = hosting
    }

    private func activateForSettingsTyping() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    // MARK: - Persistent Hover & Click Monitors

    private func installPersistentMonitors() {
        globalMouseMovedMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluatePointerLocation()
            }
        }

        localMouseMovedMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.evaluatePointerLocation()
            }
            return event
        }

        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleGlobalMouseDown()
            }
        }

        localMouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            let eventWindow = event.window
            let shouldConsume = MainActor.assumeIsolated {
                guard let self, eventWindow === self.panel else { return false }
                if !self.uiState.isExpanded && !self.hasCompactBanner {
                    self.expand()
                    return true
                }
                self.syncInteractionGeometry()
                self.panel.makeKeyAndOrderFront(nil)
                return false
            }
            return shouldConsume ? nil : event
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            let shouldConsume = MainActor.assumeIsolated {
                guard let self, mods.isEmpty else { return false }

                // Never hijack typing inside Settings inputs
                if self.uiState.isSettingsOpen {
                    if keyCode == 53 { // ESC
                        self.collapse(force: true)
                        return true
                    }
                    return false
                }

                // Single-key approval actions when approval banner is active & panel is focused
                if let approval = self.coordinator.pendingApprovals.first {
                    switch keyCode {
                    case 36, 76, 16: // Return, KP Enter, Y
                        self.coordinator.resolveApproval(approval, decision: .allow, allowForSession: false)
                        return true
                    case 1: // S (Allow for session)
                        self.coordinator.resolveApproval(approval, decision: .allow, allowForSession: true)
                        return true
                    case 17: // T (Ask in terminal)
                        self.coordinator.resolveApproval(approval, decision: .ask, allowForSession: false)
                        return true
                    case 45, 53: // N, ESC (Deny)
                        self.coordinator.resolveApproval(approval, decision: .deny, allowForSession: false)
                        return true
                    default:
                        break
                    }
                }

                // Single-key question reply / dismiss
                if let prompt = self.coordinator.activeQuestion {
                    if keyCode == 36 || keyCode == 76 { // Return -> jump to terminal
                        self.onFocusClientApp?(prompt.agent)
                        if !prompt.isBlocking {
                            self.coordinator.dismissActiveQuestion()
                        }
                        return true
                    }
                    if keyCode == 53 && !self.uiState.isExpanded { // ESC -> dismiss compact question card
                        self.coordinator.dismissActiveQuestion()
                        return true
                    }
                }

                if keyCode == 53, self.uiState.isExpanded { // ESC
                    self.collapse(force: true)
                    return true
                }
                return false
            }
            return shouldConsume ? nil : event
        }
    }

    private func evaluatePointerLocation() {
        if uiState.isExpanded || hasCompactBanner {
            // Keep activeHitRect synced if sessions/approvals/questions/agents changed height
            syncInteractionGeometry()
        }
        let hitRect = activeVisibleScreenRect().insetBy(dx: -4, dy: -4)
        let inside = hitRect.contains(NSEvent.mouseLocation)
        guard inside != lastHoverInside else { return }
        lastHoverInside = inside
        handleHoverChanged(inside)
    }

    private func handleGlobalMouseDown() {
        let mouseLoc = NSEvent.mouseLocation
        let visibleRect = activeVisibleScreenRect()
        if !uiState.isExpanded {
            if !hasCompactBanner && visibleRect.insetBy(dx: -4, dy: -2).contains(mouseLoc) {
                expand()
            }
            return
        }

        if let statusFrame = statusItemScreenFrameProvider?(),
           statusFrame.insetBy(dx: -2, dy: -2).contains(mouseLoc) {
            return
        }

        if !uiState.isPinned, !visibleRect.contains(mouseLoc) {
            collapse(force: true)
        }
    }

    private func handleHoverChanged(_ hovering: Bool) {
        lastHoverInside = hovering
        if hovering {
            hoverCloseTask?.cancel()
            guard !uiState.isExpanded, !hasCompactBanner, coordinator.preferences.hoverToExpand else { return }
            hoverOpenTask?.cancel()
            let openMs = max(0, coordinator.preferences.hoverOpenDelayMs)
            hoverOpenTask = Task { [weak self] in
                if openMs > 0 {
                    try? await Task.sleep(for: .milliseconds(openMs))
                }
                guard !Task.isCancelled else { return }
                self?.expand()
            }
        } else {
            hoverOpenTask?.cancel()
            guard uiState.isExpanded, !uiState.isPinned, !uiState.isSettingsOpen else { return }
            hoverCloseTask?.cancel()
            let closeMs = max(100, coordinator.preferences.hoverCloseDelayMs)
            hoverCloseTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(closeMs))
                guard !Task.isCancelled, let self else { return }
                let hitRect = self.activeVisibleScreenRect().insetBy(dx: -6, dy: -6)
                if !hitRect.contains(NSEvent.mouseLocation) {
                    self.collapse(force: false)
                }
            }
        }
    }

    private func setupObservers() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recalculateScreenLayout()
            }
        }
    }

    private func recalculateScreenLayout() {
        let target = uiState.isExpanded ? (currentScreen ?? Self.preferredIdleScreen()) : Self.preferredIdleScreen()
        switchToScreen(target)
    }

    private func switchToScreen(_ screen: NSScreen?) {
        currentScreen = screen
        let newMetrics = Self.metrics(for: screen)
        uiState.metrics = newMetrics
        let canvasFrame = newMetrics.expandedFrame(height: Self.canvasHeight, width: Self.canvasWidth)
        panel.setFrame(canvasFrame, display: true)
        syncInteractionGeometry()
    }

    // MARK: - Screen Detection

    static func hasAnyPhysicalNotchScreen() -> Bool {
        NSScreen.screens.contains { $0.safeAreaInsets.top > 0 }
    }

    private static func preferredIdleScreen() -> NSScreen? {
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private static func screenContainingCursor() -> NSScreen? {
        let loc = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(loc) }
    }

    private static func metrics(for screen: NSScreen?) -> NotchLayoutMetrics {
        guard let screen else {
            return NotchGeometry.compute(
                from: ScreenGeometryInput(
                    frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                    safeAreaTop: 0
                )
            )
        }
        let input = ScreenGeometryInput(
            frame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxTopLeft: screen.auxiliaryTopLeftArea,
            auxTopRight: screen.auxiliaryTopRightArea
        )
        return NotchGeometry.compute(from: input)
    }
}
