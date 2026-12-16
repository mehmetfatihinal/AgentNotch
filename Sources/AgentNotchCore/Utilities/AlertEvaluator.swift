import Foundation

/// Actionable notification event emitted by `AlertEvaluator`.
public struct AgentAlertEvent: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case quotaLow20(remainingPercent: Int)
        case quotaCritical10(remainingPercent: Int)
        case quotaRefreshed(remainingPercent: Int)
        case questionAsked(question: String?, questionCount: Int?)
        case turnCompleted(tokens: Int?, durationSeconds: Int?)
    }

    public let agent: AgentKind
    public let kind: Kind
    public let title: String
    public let body: String

    public init(agent: AgentKind, kind: Kind, title: String, body: String) {
        self.agent = agent
        self.kind = kind
        self.title = title
        self.body = body
    }
}

/// Stateful, anti-spam evaluator for quota threshold crossings, quota resets, and completed agent turns.
public struct AlertEvaluator: Sendable {
    private enum QuotaTier: Int, Sendable {
        case normal = 2      // > 20%
        case warning20 = 1   // 11...20%
        case critical10 = 0  // 0...10%
    }

    private let startupDate: Date
    private var lastTier: [AgentKind: QuotaTier] = [:]
    private var lastRemaining: [AgentKind: Double] = [:]
    private var lastPhase: [AgentKind: ActivityPhase] = [:]
    private var lastNotifiedStopTimestamp: [AgentKind: Date] = [:]
    private var lastNotifiedQuestionTimestamp: [AgentKind: Date] = [:]

    public init(startupDate: Date = Date()) {
        self.startupDate = startupDate
    }

    public mutating func evaluateQuota(
        for state: ProviderState,
        enabled: Bool,
        warningThreshold: Int = 20,
        criticalThreshold: Int = 10
    ) -> [AgentAlertEvent] {
        guard let window = state.primaryQuotaWindow else { return [] }
        let remaining = window.remainingPercent
        let newTier = tier(for: remaining, warning: warningThreshold, critical: criticalThreshold)
        let prevTier = lastTier[state.kind]
        let prevRemaining = lastRemaining[state.kind]

        lastTier[state.kind] = newTier
        lastRemaining[state.kind] = remaining

        guard enabled, let prevTier, let prevRemaining else {
            // Establish baseline silently on first observation
            return []
        }

        let rounded = Int(remaining.rounded())
        var events: [AgentAlertEvent] = []

        // Downward threshold crossing
        if newTier.rawValue < prevTier.rawValue {
            if newTier == .critical10 {
                events.append(
                    AgentAlertEvent(
                        agent: state.kind,
                        kind: .quotaCritical10(remainingPercent: rounded),
                        title: "\(state.kind.shortName) Kotası Kritik",
                        body: "\(window.label) kullanım hakkınız %\(rounded) seviyesine düştü."
                    )
                )
            } else if newTier == .warning20 {
                events.append(
                    AgentAlertEvent(
                        agent: state.kind,
                        kind: .quotaLow20(remainingPercent: rounded),
                        title: "\(state.kind.shortName) Kotası Azalıyor",
                        body: "\(window.label) kullanım hakkınız %\(rounded) kaldı."
                    )
                )
            }
        }

        // Window reset / recovery alert (was < 50% and jumped to >= 95%)
        if prevRemaining < 50.0 && remaining >= 95.0 {
            events.append(
                AgentAlertEvent(
                    agent: state.kind,
                    kind: .quotaRefreshed(remainingPercent: rounded),
                    title: "\(state.kind.shortName) Kotası Yenilendi",
                    body: "\(window.label) kullanım hakkınız tekrar %\(rounded) oldu."
                )
            )
        }

        return events
    }

    public mutating func evaluateActivity(
        for kind: AgentKind,
        activity: LiveActivity?,
        enabled: Bool,
        notifyQuestions: Bool = true,
        minDurationSeconds: Int = 0
    ) -> AgentAlertEvent? {
        let newPhase = activity?.phase ?? .idle
        let prevPhase = lastPhase[kind]
        lastPhase[kind] = newPhase

        guard let activity else {
            return nil
        }

        // Ignore historical events that happened before AgentNotch launched
        if activity.updatedAt <= startupDate {
            return nil
        }

        // 1. Mid-turn interactive question (ask_question / AskUserQuestion)
        if newPhase == .askingQuestion {
            guard notifyQuestions else { return nil }
            if let lastQ = lastNotifiedQuestionTimestamp[kind], activity.updatedAt <= lastQ {
                return nil
            }
            lastNotifiedQuestionTimestamp[kind] = activity.updatedAt
            let preview = activity.questionText?.trimmingCharacters(in: .whitespacesAndNewlines)
            let body: String
            if let preview, !preview.isEmpty {
                body = preview
            } else {
                body = "Devam etmek için yanıtınızı bekliyor — terminale dönmek için tıklayın."
            }
            return AgentAlertEvent(
                agent: kind,
                kind: .questionAsked(question: preview, questionCount: activity.questionCount),
                title: "\(kind.shortName) Soru Soruyor",
                body: body
            )
        }

        // 2. Turn completed (Stop)
        guard enabled, newPhase == .completed else {
            return nil
        }

        // Deduplicate by Stop timestamp so a single completed turn fires at most once
        if let lastNotified = lastNotifiedStopTimestamp[kind], activity.updatedAt <= lastNotified {
            return nil
        }

        // Fire when transitioning from active phase OR when a fresh Stop event arrives after launch
        let transitionedFromActive = (
            prevPhase == .thinking ||
            prevPhase == .usingTool ||
            prevPhase == .waitingApproval ||
            prevPhase == .askingQuestion
        )
        let isFreshPostStartupStop = (prevPhase != .completed)
        guard transitionedFromActive || isFreshPostStartupStop else {
            return nil
        }

        lastNotifiedStopTimestamp[kind] = activity.updatedAt

        // If the agent ended its turn with a direct plain-text question, surface it as a question alert
        if notifyQuestions,
           let trailingQ = activity.questionText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trailingQ.isEmpty {
            return AgentAlertEvent(
                agent: kind,
                kind: .questionAsked(question: trailingQ, questionCount: 1),
                title: "\(kind.shortName) Soru Soruyor",
                body: trailingQ
            )
        }

        if minDurationSeconds > 0, let dur = activity.lastTurnDurationSeconds, dur < minDurationSeconds {
            return nil
        }

        let tokens = activity.lastTurnTokens
        let duration = activity.lastTurnDurationSeconds
        var metricsParts: [String] = []
        if let tokens, tokens > 0 {
            metricsParts.append("\(TurkishFormatters.formatTokenCount(tokens)) token")
        }
        if let duration, duration > 0 {
            metricsParts.append("\(duration) sn")
        }
        let body: String
        if metricsParts.isEmpty {
            body = "Yanıt hazır — terminal veya editöre dönmek için tıklayın."
        } else {
            body = "\(metricsParts.joined(separator: " · ")) — dönmek için tıklayın."
        }
        return AgentAlertEvent(
            agent: kind,
            kind: .turnCompleted(tokens: tokens, durationSeconds: duration),
            title: "\(kind.shortName) Cevapladı",
            body: body
        )
    }

    private func tier(for remaining: Double, warning: Int, critical: Int) -> QuotaTier {
        if remaining <= Double(critical) { return .critical10 }
        if remaining <= Double(warning) { return .warning20 }
        return .normal
    }
}
