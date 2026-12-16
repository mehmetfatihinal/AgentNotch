import AgentNotchCore
import AppKit
import Observation
import SwiftUI

struct CompletionPeekInfo: Equatable {
    let agent: AgentKind
    let tokens: Int?
    let durationSeconds: Int?
    let timestamp: Date
}

enum HUDMainSection: String, CaseIterable, Identifiable {
    case quotas
    case analytics
    case servers

    var id: String { rawValue }

    var label: String {
        switch self {
        case .quotas: return "Kotalar"
        case .analytics: return "İstatistik"
        case .servers: return "Sunucular"
        }
    }
}

@MainActor
@Observable
final class NotchUIState {
    var metrics: NotchLayoutMetrics
    var isExpanded: Bool = false
    var isPinned: Bool = false
    var isSettingsOpen: Bool = false
    var activePeek: CompletionPeekInfo? = nil
    var mainSection: HUDMainSection = .quotas

    var isPeeking: Bool {
        activePeek != nil && !isExpanded
    }

    init(metrics: NotchLayoutMetrics) {
        self.metrics = metrics
    }
}

struct NotchRootView: View {
    @Bindable var coordinator: UsageCoordinator
    @Bindable var uiState: NotchUIState
    let onExpand: () -> Void
    let onCollapse: () -> Void
    let onTogglePin: () -> Void
    let onToggleSettings: () -> Void
    let onFocusClientApp: (AgentKind) -> Void
    let onTestNotification: (NotificationSoundPreset, Double) -> Void

    @Namespace private var glassNamespace

    private var prefs: AppPreferences { coordinator.preferences }

    static let approvalWidth: CGFloat = 424
    static let approvalExtraHeight: CGFloat = 136
    static let questionWidth: CGFloat = 408

    static func questionExtraHeight(for prompt: AgentQuestionPrompt) -> CGFloat {
        (prompt.question?.isEmpty == false) ? 118 : 74
    }

    static func computeExpandedHeight(coordinator: UsageCoordinator, uiState: NotchUIState) -> CGFloat {
        let prefs = coordinator.preferences
        if uiState.isSettingsOpen {
            return 580
        }
        if uiState.mainSection == .analytics {
            return 456
        }
        if uiState.mainSection == .servers && prefs.showDevServersTab {
            return 380
        }
        let base: CGFloat
        switch coordinator.enabledKinds.count {
        case 1: base = 320
        case 2: base = 420
        default: base = 480
        }
        var extra: CGFloat = 0
        if !coordinator.pendingApprovals.isEmpty {
            extra += 126
        }
        if let q = coordinator.activeQuestion {
            extra += questionExtraHeight(for: q)
        }
        if !coordinator.sessions.isEmpty {
            let shownCount = min(coordinator.sessions.count, 3)
            extra += 42 + CGFloat(shownCount) * 40
        }
        return min(604, base + extra)
    }

    private var expandedHeight: CGFloat {
        Self.computeExpandedHeight(coordinator: coordinator, uiState: uiState)
    }

    private var expandedWidth: CGFloat {
        uiState.metrics.expandedFrame(
            height: expandedHeight,
            width: CGFloat(prefs.hudWidthPreset.points)
        ).width
    }

    var body: some View {
        let metrics = uiState.metrics
        let isExpanded = uiState.isExpanded
        let pendingApproval = coordinator.pendingApprovals.first
        let isShowingApproval = (pendingApproval != nil && !isExpanded)
        let activeQuestion = coordinator.activeQuestion
        let isShowingQuestion = (!isShowingApproval && activeQuestion != nil && !isExpanded)
        let hasCompactBanner = isShowingApproval || isShowingQuestion
        let isPeeking = uiState.isPeeking && !hasCompactBanner
        let anim = prefs.animationStyle

        let approvalWidth = min(Self.approvalWidth, metrics.expandedFrame(height: metrics.collapsedFrame.height + Self.approvalExtraHeight, width: Self.approvalWidth).width)
        let approvalHeight = metrics.collapsedFrame.height + Self.approvalExtraHeight

        let qExtra = activeQuestion.map { Self.questionExtraHeight(for: $0) } ?? 108
        let questionWidth = min(Self.questionWidth, metrics.expandedFrame(height: metrics.collapsedFrame.height + qExtra, width: Self.questionWidth).width)
        let questionHeight = metrics.collapsedFrame.height + qExtra

        let targetWidth = isExpanded
            ? expandedWidth
            : (isShowingApproval ? approvalWidth : (isShowingQuestion ? questionWidth : metrics.collapsedFrame.width))
        let targetHeight = isExpanded
            ? expandedHeight
            : (isShowingApproval ? approvalHeight : (isShowingQuestion ? questionHeight : metrics.collapsedFrame.height))
        let topEar: CGFloat = (isExpanded || hasCompactBanner)
            ? (metrics.hasPhysicalNotch ? CGFloat(prefs.topShoulderRadius) : 0)
            : (metrics.hasPhysicalNotch ? 12 : 0)
        let bottomRadius: CGFloat = isExpanded ? CGFloat(prefs.bottomCornerRadius) : (hasCompactBanner ? 24 : 16)
        let shell = NotchShellShape(topEarRadius: topEar, bottomCornerRadius: bottomRadius)

        // Scale the black-to-glass fade dynamically from `prefs.glassDarkness`
        let midDark = prefs.glassDarkness
        let lowerDark = max(0.02, midDark * 0.48)
        let bottomDark = max(0.01, midDark * 0.08)

        ZStack(alignment: .top) {
            // Compact liquid-glass tongue emerging directly out of the bottom edge of the black notch (zero gap)
            if !hasCompactBanner, let peek = uiState.activePeek, shouldShowPeek(peek) {
                peekTongueContent(peek: peek)
                    .offset(y: isPeeking ? metrics.collapsedFrame.height - 1 : max(0, metrics.collapsedFrame.height - 34))
                    .opacity(isPeeking ? 1.0 : 0.0)
                    .scaleEffect(x: isPeeking ? 1.0 : 0.88, y: isPeeking ? 1.0 : 0.65, anchor: .top)
                    .allowsHitTesting(false)
                    .zIndex(0)
            }

            ZStack(alignment: .top) {
                // Background layer 1: Pure hardware black when collapsed (and no active banner)
                Color.black
                    .opacity((!isExpanded && !hasCompactBanner && metrics.hasPhysicalNotch) ? 1.0 : 0.0)
                    .allowsHitTesting(false)

                // Background layer 2: Multi-stop velvet black-at-top melting smoothly into clear Liquid Glass downward
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(1.00), location: 0.00),
                        .init(color: Color.black.opacity(0.97), location: 0.10),
                        .init(color: Color.black.opacity(min(0.95, midDark + 0.28)), location: 0.21),
                        .init(color: Color.black.opacity(midDark), location: 0.38),
                        .init(color: Color.black.opacity(lowerDark), location: 0.62),
                        .init(color: Color.black.opacity(bottomDark), location: 1.00)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .opacity((isExpanded || hasCompactBanner) ? 1.0 : (metrics.hasPhysicalNotch ? 0.0 : 0.88))
                .allowsHitTesting(false)

                // Collapsed notch ears (stay anchored at top; also remain visible above compact banners)
                collapsedContent(metrics: metrics)
                    .opacity(isExpanded ? 0.0 : 1.0)
                    .scaleEffect(isExpanded ? 0.96 : 1.0, anchor: .top)
                    .allowsHitTesting(!isExpanded)

                // Compact notch tool approval prompt emerging directly below physical notch
                if isShowingApproval, let approval = pendingApproval {
                    let hPad = metrics.hasPhysicalNotch ? max(18, CGFloat(prefs.topShoulderRadius) + 6) : 12
                    ApprovalBannerView(
                        request: approval,
                        queueCount: coordinator.pendingApprovals.count,
                        compact: true,
                        privacyMode: prefs.privacyModeEnabled,
                        onDecision: { decision, allowForSession in
                            coordinator.resolveApproval(approval, decision: decision, allowForSession: allowForSession)
                        }
                    )
                    .padding(.horizontal, hPad)
                    .frame(width: approvalWidth, alignment: .top)
                    .padding(.top, metrics.collapsedFrame.height + 2)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Compact notch agent-question banner emerging directly below physical notch
                if isShowingQuestion, let prompt = activeQuestion {
                    let hPad = metrics.hasPhysicalNotch ? max(18, CGFloat(prefs.topShoulderRadius) + 6) : 12
                    QuestionBannerView(
                        prompt: prompt,
                        compact: true,
                        privacyMode: prefs.privacyModeEnabled,
                        onReply: {
                            onFocusClientApp(prompt.agent)
                            if !prompt.isBlocking {
                                coordinator.dismissActiveQuestion()
                            }
                        },
                        onDismiss: {
                            coordinator.dismissActiveQuestion()
                        }
                    )
                    .padding(.horizontal, hPad)
                    .frame(width: questionWidth, alignment: .top)
                    .padding(.top, metrics.collapsedFrame.height + 2)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Expanded HUD content (fixed target width so text never squishes during morph)
                expandedContent(metrics: metrics)
                    .frame(width: expandedWidth, height: expandedHeight, alignment: .top)
                    .opacity(isExpanded ? 1.0 : 0.0)
                    .scaleEffect(isExpanded ? 1.0 : 0.94, anchor: .top)
                    .offset(y: isExpanded ? 0 : -14)
                    .blur(radius: isExpanded ? 0 : 3.5)
                    .allowsHitTesting(isExpanded)
            }
            .frame(width: targetWidth, height: targetHeight, alignment: .top)
            .clipShape(shell)
            .glassEffect(
                (isExpanded || hasCompactBanner || !metrics.hasPhysicalNotch) ? .clear : .identity,
                in: shell
            )
            .overlay {
                let effectiveRim = hasCompactBanner ? max(0.32, prefs.rimGlowOpacity) : prefs.rimGlowOpacity
                let rimColor: Color = isShowingApproval
                    ? .orange
                    : (isShowingQuestion ? Color(red: 0.56, green: 0.52, blue: 1.0) : .white)
                if effectiveRim > 0.005 {
                    shell
                        .stroke(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.00),
                                    .init(color: .clear, location: 0.24),
                                    .init(color: rimColor.opacity(effectiveRim * 0.55), location: 0.62),
                                    .init(color: rimColor.opacity(effectiveRim), location: 1.00)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: hasCompactBanner ? 0.85 : 0.5
                        )
                        .opacity((isExpanded || hasCompactBanner) ? 1.0 : 0.0)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shell)
            .zIndex(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: anim.response, dampingFraction: anim.dampingFraction, blendDuration: 0.12), value: uiState.isExpanded)
        .animation(.spring(response: anim.response, dampingFraction: anim.dampingFraction, blendDuration: 0.10), value: uiState.activePeek)
        .animation(.spring(response: anim.response, dampingFraction: anim.dampingFraction, blendDuration: 0.10), value: coordinator.pendingApprovals.first?.id)
        .animation(.spring(response: anim.response, dampingFraction: anim.dampingFraction, blendDuration: 0.10), value: coordinator.activeQuestion?.updatedAt)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: uiState.isSettingsOpen)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: prefs.hudWidthPreset)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: uiState.mainSection)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: coordinator.enabledKinds.count)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: coordinator.sessions.count)
    }

    private func shouldShowPeek(_ peek: CompletionPeekInfo) -> Bool {
        let hasTok = prefs.peekShowTokens && (peek.tokens ?? 0) > 0
        let hasDur = prefs.peekShowDuration && (peek.durationSeconds ?? 0) > 0
        return hasTok || hasDur
    }

    private func peekTongueContent(peek: CompletionPeekInfo) -> some View {
        let tongue = NotchShellShape(topEarRadius: 11, bottomCornerRadius: 13)

        return HStack(spacing: 9) {
            if prefs.peekShowTokens, let tokens = peek.tokens, tokens > 0 {
                HStack(spacing: 3.5) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.58, blue: 0.20))
                    Text(TurkishFormatters.formatTokenCount(tokens))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                }
            }

            if prefs.peekShowDuration, let duration = peek.durationSeconds, duration > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.60))
                    Text("\(duration)s")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 5)
        .padding(.bottom, 7)
        .background {
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(1.00), location: 0.00),
                    .init(color: Color.black.opacity(0.92), location: 0.26),
                    .init(color: Color.black.opacity(0.64), location: 0.65),
                    .init(color: Color.black.opacity(0.38), location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .clipShape(tongue)
        .glassEffect(.clear, in: tongue)
        .overlay {
            if prefs.rimGlowOpacity > 0.005 {
                tongue
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.00),
                                .init(color: .clear, location: 0.35),
                                .init(color: .white.opacity(prefs.rimGlowOpacity), location: 1.00)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
            }
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Collapsed Notch Ears

    private func collapsedContent(metrics: NotchLayoutMetrics) -> some View {
        let earInset: CGFloat = metrics.hasPhysicalNotch ? 12 : 0
        let wingWidth = max(36, (metrics.collapsedFrame.width - metrics.notchWidth - earInset * 2) / 2.0)

        return HStack(spacing: 0) {
            leftNotchEar
                .frame(width: wingWidth, height: metrics.collapsedFrame.height)

            Group {
                if metrics.hasPhysicalNotch {
                    Color.clear
                        .frame(width: metrics.notchWidth, height: metrics.collapsedFrame.height)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "cpu")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("AgentNotch")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary.opacity(0.9))
                    }
                    .frame(width: metrics.notchWidth, height: metrics.collapsedFrame.height)
                }
            }

            HStack(spacing: 3) {
                if prefs.rightEarMode == .hidden {
                    EmptyView()
                } else if coordinator.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                } else {
                    Text(coordinator.summaryBadgeText)
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .foregroundStyle(summaryTextColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .frame(width: wingWidth, height: metrics.collapsedFrame.height)
        }
        .padding(.horizontal, earInset)
        .frame(width: metrics.collapsedFrame.width, height: metrics.collapsedFrame.height)
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
        .onTapGesture {
            onExpand()
        }
    }

    // MARK: - Expanded Liquid Glass Content

    private func expandedContent(metrics: NotchLayoutMetrics) -> some View {
        let topSafeHeight = metrics.hasPhysicalNotch ? max(metrics.notchHeight, 32) : 14
        let hPad = metrics.hasPhysicalNotch ? max(22, CGFloat(prefs.topShoulderRadius) + 10) : 14

        return VStack(spacing: 0) {
            Color.clear
                .frame(height: topSafeHeight)

            VStack(spacing: 10) {
                hudHeader
                    .environment(\.colorScheme, .dark)

                if uiState.isSettingsOpen {
                    SettingsView(
                        coordinator: coordinator,
                        onClose: onToggleSettings,
                        onTestNotification: onTestNotification
                    )
                } else if uiState.mainSection == .analytics {
                    AnalyticsView(coordinator: coordinator, privacyMode: prefs.privacyModeEnabled)
                } else if uiState.mainSection == .servers && prefs.showDevServersTab {
                    DevServersView(coordinator: coordinator)
                } else {
                    if let pending = coordinator.pendingApprovals.first {
                        ApprovalBannerView(
                            request: pending,
                            queueCount: coordinator.pendingApprovals.count,
                            compact: false,
                            privacyMode: prefs.privacyModeEnabled,
                            onDecision: { decision, allowForSession in
                                coordinator.resolveApproval(pending, decision: decision, allowForSession: allowForSession)
                            }
                        )
                    }
                    if let prompt = coordinator.activeQuestion {
                        QuestionBannerView(
                            prompt: prompt,
                            compact: false,
                            privacyMode: prefs.privacyModeEnabled,
                            onReply: {
                                onFocusClientApp(prompt.agent)
                                if !prompt.isBlocking {
                                    coordinator.dismissActiveQuestion()
                                }
                            },
                            onDismiss: {
                                coordinator.dismissActiveQuestion()
                            }
                        )
                    }
                    if coordinator.enabledKinds.count > 1 {
                        filterBar
                    }
                    providerList
                }
            }
            .padding(.horizontal, hPad)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var hudHeader: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: prefs.privacyModeEnabled ? "eye.slash.fill" : "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(prefs.privacyModeEnabled ? .purple : .primary)
                Text("AgentNotch")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                if !prefs.privacyModeEnabled, let updated = coordinator.lastUpdated {
                    Text("· \(TurkishFormatters.formatRelativeUpdate(from: updated))")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            GlassEffectContainer(spacing: 4) {
                HStack(spacing: 4) {
                    if !uiState.isSettingsOpen {
                        Button {
                            coordinator.preferences.privacyModeEnabled.toggle()
                        } label: {
                            Image(systemName: prefs.privacyModeEnabled ? "eye.slash.fill" : "eye")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(prefs.privacyModeEnabled ? .purple : .secondary)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.glass)
                        .help(prefs.privacyModeEnabled ? "Gizlilik / Sunum Modu: Açık" : "Gizlilik / Sunum Modu: Kapalı")

                        Button {
                            coordinator.preferences.notchApprovalEnabled.toggle()
                        } label: {
                            Image(systemName: prefs.notchApprovalEnabled ? "checkmark.shield.fill" : "shield.slash")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(prefs.notchApprovalEnabled ? .orange : .secondary)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.glass)
                        .help(prefs.notchApprovalEnabled ? "Notch İzin Onayı: Açık" : "Notch İzin Onayı: Kapalı")

                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                uiState.mainSection = (uiState.mainSection == .analytics) ? .quotas : .analytics
                            }
                        } label: {
                            Image(systemName: uiState.mainSection == .analytics ? "gauge.with.dots.needle.67percent" : "chart.bar.xaxis")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(uiState.mainSection == .analytics ? .blue : .primary)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.glass)
                        .help(uiState.mainSection == .analytics ? "Kotalara Dön" : "7 Günlük Kullanım & Maliyet")
                    }

                    if prefs.showDevServersTab && !uiState.isSettingsOpen {
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                uiState.mainSection = (uiState.mainSection == .servers) ? .quotas : .servers
                            }
                        } label: {
                            Image(systemName: uiState.mainSection == .servers ? "gauge.with.dots.needle.67percent" : "network")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(uiState.mainSection == .servers ? .green : .primary)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.glass)
                        .help(uiState.mainSection == .servers ? "Kotalara Dön" : "Yerel Dev Sunucuları")
                    }

                    Button {
                        Task {
                            if uiState.mainSection == .analytics {
                                await coordinator.refreshAnalytics()
                            } else if uiState.mainSection == .servers && prefs.showDevServersTab {
                                await coordinator.refreshDevServers()
                            } else {
                                await coordinator.refreshAll()
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .rotationEffect(.degrees(coordinator.isRefreshing ? 360 : 0))
                            .animation(
                                coordinator.isRefreshing
                                    ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                                    : .default,
                                value: coordinator.isRefreshing
                            )
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .help("Şimdi Yenile")

                    Button(action: onTogglePin) {
                        Image(systemName: uiState.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(uiState.isPinned ? .orange : .primary)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .help(uiState.isPinned ? "Sabitlemeyi Kaldır" : "Açık Tut (Sabitle)")

                    Button(action: onToggleSettings) {
                        Image(systemName: uiState.isSettingsOpen ? "xmark" : "gearshape")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .help("Ayarlar")
                }
            }
        }
    }

    private var filterBar: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                filterChip(title: "Tümü", filter: nil, tint: .primary)
                ForEach(coordinator.enabledKinds) { kind in
                    filterChip(title: kind.shortName, filter: kind, tint: kind.accentColor)
                }
                Spacer()
            }
        }
    }

    private func filterChip(title: String, filter: AgentKind?, tint: Color) -> some View {
        let isSelected = coordinator.selectedFilter == filter
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                coordinator.selectedFilter = filter
            }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .glassEffect(
            isSelected
                ? .regular.tint(tint.opacity(0.28)).interactive()
                : .regular.interactive(),
            in: .capsule
        )
        .glassEffectID(title, in: glassNamespace)
    }

    private var providerList: some View {
        ScrollView {
            GlassEffectContainer(spacing: 10) {
                VStack(spacing: 10) {
                    ForEach(coordinator.orderedStates) { state in
                        ProviderCardView(
                            state: state,
                            burnRate: coordinator.burnRates[state.kind],
                            showSparkline: prefs.showBurnRateSparkline,
                            privacyMode: prefs.privacyModeEnabled,
                            dotTheme: prefs.thinkingDotTheme,
                            dotSpeed: prefs.thinkingDotSpeed,
                            dotScale: prefs.thinkingDotScale,
                            isVisible: uiState.isExpanded,
                            onAuthorizeClaudeKeychain: {
                                NSApp.activate(ignoringOtherApps: true)
                                coordinator.enableClaudeKeychainAndRefresh()
                            },
                            onOpenTerminalRefresh: {
                                openTerminalWithGeminiCommand()
                            },
                            onFocusClientApp: {
                                onFocusClientApp(state.kind)
                            }
                        )
                    }

                    if !coordinator.sessions.isEmpty {
                        SessionsSectionView(
                            sessions: coordinator.sessions,
                            gitStatuses: coordinator.sessionGitStatuses,
                            privacyMode: prefs.privacyModeEnabled,
                            dotTheme: prefs.thinkingDotTheme,
                            dotSpeed: prefs.thinkingDotSpeed,
                            dotScale: prefs.thinkingDotScale,
                            isVisible: uiState.isExpanded,
                            onFocusClientApp: onFocusClientApp,
                            onFetchDiffStat: { cwd in
                                await coordinator.fetchSessionDiffStat(cwd: cwd)
                            }
                        )
                    }
                }
            }
            .padding(.bottom, 2)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Helpers

    @ViewBuilder
    private var leftNotchEar: some View {
        if let active = coordinator.activeNotchActivity {
            switch active.activity.phase {
            case .waitingApproval:
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.orange)
                    .symbolEffect(.pulse, isActive: !uiState.isExpanded)
                    .shadow(color: Color.orange.opacity(0.65), radius: 5)
                    .transition(.scale.combined(with: .opacity))
            case .askingQuestion:
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(Color(red: 0.56, green: 0.52, blue: 1.0))
                    .symbolEffect(.pulse, isActive: !uiState.isExpanded)
                    .shadow(color: Color(red: 0.56, green: 0.52, blue: 1.0).opacity(0.65), radius: 5)
                    .transition(.scale.combined(with: .opacity))
            case .thinking, .usingTool:
                HStack(spacing: 3) {
                    ThinkingDotsLottieView(
                        width: 26 * prefs.thinkingDotScale,
                        height: 10 * prefs.thinkingDotScale,
                        color: prefs.thinkingDotTheme.resolvedColor(agentAccent: active.kind.accentColor),
                        speed: prefs.thinkingDotSpeed,
                        isAnimating: !uiState.isExpanded
                    )
                    if coordinator.activeRunningSessionCount > 1 {
                        Text("\(coordinator.activeRunningSessionCount)")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                            .padding(.horizontal, 3.5)
                            .padding(.vertical, 0.5)
                            .background(Color.white.opacity(0.22), in: Capsule(style: .continuous))
                    }
                }
                .transition(.scale.combined(with: .opacity))
            case .completed:
                HStack(spacing: 4) {
                    if active.activity.questionText?.isEmpty == false {
                        Image(systemName: "questionmark.bubble.fill")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(Color(red: 0.56, green: 0.52, blue: 1.0))
                            .symbolEffect(.pulse, isActive: !uiState.isExpanded)
                            .shadow(color: Color(red: 0.56, green: 0.52, blue: 1.0).opacity(0.60), radius: 4)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(Color(red: 0.25, green: 0.86, blue: 0.52))
                            .symbolEffect(.bounce, value: active.activity.updatedAt)
                            .shadow(color: Color.green.opacity(0.55), radius: 4)
                    }
                }
                .transition(.scale.combined(with: .opacity))
            case .idle:
                idleDotsRow
            }
        } else {
            idleDotsRow
        }
    }

    private var idleDotsRow: some View {
        HStack(spacing: 5) {
            ForEach(coordinator.enabledKinds) { kind in
                let state = coordinator.providers[kind]
                Circle()
                    .fill(dotColor(for: kind, state: state))
                    .frame(width: 6.5, height: 6.5)
                    .shadow(
                        color: kind.accentColor.opacity(coordinator.isRefreshing ? 0.8 : 0.35),
                        radius: coordinator.isRefreshing ? 4 : 2
                    )
            }
        }
        .transition(.opacity)
    }

    private func dotColor(for kind: AgentKind, state: ProviderState?) -> Color {
        guard let state else { return .secondary.opacity(0.4) }
        switch state.status {
        case .connected:
            return kind.accentColor
        case .expired:
            return .orange
        case .error:
            return .red
        case .needsAuth, .loading:
            return .secondary.opacity(0.45)
        }
    }

    private var summaryTextColor: Color {
        guard let lowest = coordinator.lowestRemainingPercent else {
            return .secondary
        }
        return HealthTone.color(forRemainingPercent: lowest)
    }

    private func openTerminalWithGeminiCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("gemini", forType: .string)
        let terminalURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: terminalURL, configuration: config)
    }
}
