import AgentNotchCore
import SwiftUI

struct ProviderCardView: View {
    let state: ProviderState
    var burnRate: BurnRateEstimate? = nil
    var showSparkline: Bool = true
    var privacyMode: Bool = false
    var dotTheme: ThinkingDotTheme = .orange
    var dotSpeed: Double = 1.0
    var dotScale: Double = 1.0
    var isVisible: Bool = true
    let onAuthorizeClaudeKeychain: () -> Void
    var onOpenTerminalRefresh: (() -> Void)? = nil
    var onFocusClientApp: (() -> Void)? = nil

    private var accent: Color { state.kind.accentColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow

            if !state.quotas.isEmpty {
                VStack(spacing: 8) {
                    ForEach(state.quotas) { quota in
                        QuotaBarView(window: quota, accent: accent)
                    }
                }
            }

            if showSparkline, let burnRate, burnRate.samples.count >= 2 {
                QuotaSparklineView(estimate: burnRate, accent: accent)
            }

            footerRow
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(
            .regular.tint(accent.opacity(0.10)),
            in: .rect(cornerRadius: 16)
        )
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(state.kind == .gemini ? Color.white.opacity(0.10) : accent.opacity(0.18))
                    .frame(width: 26, height: 26)
                AgentBrandIconView(kind: state.kind, size: state.kind == .gemini ? 15 : 13.5)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(state.kind.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    if let plan = state.planName, !plan.isEmpty {
                        badgePill(plan, tint: accent.opacity(0.22), textColor: .primary)
                    }

                    badgePill(state.source.title, tint: .primary.opacity(0.09), textColor: .secondary)
                }

                if let account = state.accountLabel, !account.isEmpty {
                    Text(privacyMode ? "••••••" : account)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let activity = state.liveActivity {
                    liveActivityBadge(activity)
                }
            }

            Spacer(minLength: 6)

            trailingMetric
        }
    }

    @ViewBuilder
    private var trailingMetric: some View {
        if case .loading = state.status {
            ProgressView()
                .controlSize(.small)
        } else if let primary = state.primaryQuotaWindow {
            VStack(alignment: .trailing, spacing: 0) {
                Text(TurkishFormatters.formatPercent(primary.remainingPercent))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(HealthTone.color(forRemainingPercent: primary.remainingPercent))
                    .monospacedDigit()
                Text(primary.windowMinutes == 300 ? "5s kalan" : "kalan")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        } else {
            statusPill
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        switch state.status {
        case .connected:
            badgePill("Aktif", tint: Color.green.opacity(0.20), textColor: .green)
        case .expired:
            badgePill("Süresi Doldu", tint: Color.orange.opacity(0.24), textColor: .orange)
        case .needsAuth:
            badgePill("Bağlı Değil", tint: Color.secondary.opacity(0.18), textColor: .secondary)
        case .error:
            badgePill("Hata", tint: Color.red.opacity(0.22), textColor: .red)
        case .loading:
            EmptyView()
        }
    }

    @ViewBuilder
    private var footerRow: some View {
        let showGeminiAction = state.kind == .gemini && (state.status == .expired || state.status == .needsAuth) && onOpenTerminalRefresh != nil
        let showJumpAction = onFocusClientApp != nil && state.liveActivity != nil && state.liveActivity?.phase != .idle
        let hasFooterContent = state.tokens != nil || state.creditsLabel != nil || state.note != nil || state.canAuthorizeKeychain || showGeminiAction || showJumpAction

        if hasFooterContent {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if let tokens = state.tokens {
                        HStack(spacing: 4) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                            let label = tokens.windowLabel ?? "Token"
                            let modelSuffix = tokens.activeModel.map { " · \($0)" } ?? ""
                            Text("\(label): \(TurkishFormatters.formatTokenCount(tokens.totalTokens))\(modelSuffix)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }

                    if let credits = state.creditsLabel {
                        Text(credits)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    if let note = state.note {
                        Text(note)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary.opacity(0.95))
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 4)

                if state.canAuthorizeKeychain {
                    Button("OAuth Bağla") {
                        onAuthorizeClaudeKeychain()
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .buttonStyle(.glassProminent)
                    .tint(accent)
                    .controlSize(.mini)
                } else if showGeminiAction {
                    Button("Gemini Aç") {
                        onOpenTerminalRefresh?()
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .buttonStyle(.glassProminent)
                    .tint(accent)
                    .controlSize(.mini)
                    .help("Komutu panoya kopyalar ve Terminal'i açar")
                } else if showJumpAction {
                    Button {
                        onFocusClientApp?()
                    } label: {
                        Label(
                            state.liveActivity?.phase == .askingQuestion ? "Yanıtla" : "Dön",
                            systemImage: "arrow.up.forward.app"
                        )
                        .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                    .help("İlgili terminal / editör penceresine geç")
                }
            }
        }
    }

    private func liveActivityBadge(_ activity: LiveActivity) -> some View {
        HStack(spacing: 5) {
            switch activity.phase {
            case .waitingApproval:
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.orange)
            case .askingQuestion:
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(red: 0.56, green: 0.52, blue: 1.0))
            case .thinking, .usingTool:
                ThinkingDotsLottieView(
                    width: 20 * dotScale,
                    height: 8 * dotScale,
                    color: dotTheme.resolvedColor(agentAccent: accent),
                    speed: dotSpeed,
                    isAnimating: isVisible
                )
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.green)
                    .symbolEffect(.bounce, value: activity.updatedAt)
            case .idle:
                Circle()
                    .fill(Color.secondary.opacity(0.6))
                    .frame(width: 5.5, height: 5.5)
            }

            Text(activityText(activity))
                .font(.system(size: 9.5, weight: activity.phase == .idle ? .regular : .semibold))
                .foregroundStyle(activityLabelColor(activity.phase))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.top, 1)
    }

    private func activityLabelColor(_ phase: ActivityPhase) -> Color {
        switch phase {
        case .waitingApproval:
            return .orange
        case .askingQuestion:
            return Color(red: 0.56, green: 0.52, blue: 1.0)
        case .thinking, .usingTool:
            return accent
        case .completed:
            return .green
        case .idle:
            return .secondary
        }
    }

    private func activityText(_ activity: LiveActivity) -> String {
        if privacyMode {
            switch activity.phase {
            case .waitingApproval: return "Onay bekliyor"
            case .askingQuestion: return "Soru soruyor"
            case .thinking, .usingTool: return "Çalışıyor..."
            case .completed: return "Tamamlandı"
            case .idle: return "Hazır"
            }
        }
        var parts = [activity.label]
        if let ctx = activity.contextUsedPercent {
            parts.append("Bağlam \(TurkishFormatters.formatPercent(ctx))")
        }
        if let cost = activity.costUSD, cost > 0 {
            parts.append(String(format: "$%.2f", cost))
        }
        return parts.joined(separator: " · ")
    }

    private func badgePill(_ text: String, tint: Color, textColor: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(textColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint, in: Capsule(style: .continuous))
    }
}
