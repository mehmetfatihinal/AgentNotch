import Foundation

/// Supported AI coding agents monitored by AgentNotch.
public enum AgentKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case claude
    case codex
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "OpenAI Codex"
        case .gemini: return "Antigravity / Gemini"
        }
    }

    public var shortName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Antigravity"
        }
    }

    public var symbolName: String {
        switch self {
        case .claude: return "sparkle"
        case .codex: return "terminal"
        case .gemini: return "diamond.fill"
        }
    }

    public var apiKeyLabel: String {
        switch self {
        case .claude: return "Anthropic API Anahtarı"
        case .codex: return "OpenAI API Anahtarı"
        case .gemini: return "Gemini API Anahtarı"
        }
    }

    public var keychainAccount: String {
        switch self {
        case .claude: return "anthropic"
        case .codex: return "openai"
        case .gemini: return "gemini"
        }
    }
}

/// A single rate-limit or quota window (e.g., 5-hour or 7-day).
public struct QuotaWindow: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let usedPercent: Double
    public let resetsAt: Date?
    public let windowMinutes: Int?

    public init(
        id: String,
        label: String,
        usedPercent: Double,
        resetsAt: Date? = nil,
        windowMinutes: Int? = nil
    ) {
        self.id = id
        self.label = label
        self.usedPercent = max(0, min(100, usedPercent))
        self.resetsAt = resetsAt
        self.windowMinutes = windowMinutes
    }

    public var remainingPercent: Double {
        max(0, min(100, 100 - usedPercent))
    }

    public var isExpired: Bool {
        guard let resetsAt else { return false }
        return resetsAt <= Date()
    }
}

/// Aggregated local token usage summary.
public struct TokenSummary: Codable, Sendable, Equatable {
    public let inputTokens: Int
    public let outputTokens: Int
    public let cachedTokens: Int
    public let totalTokens: Int
    public let activeModel: String?
    public let sessionCount: Int?
    public let windowLabel: String?

    public init(
        inputTokens: Int,
        outputTokens: Int,
        cachedTokens: Int = 0,
        totalTokens: Int? = nil,
        activeModel: String? = nil,
        sessionCount: Int? = nil,
        windowLabel: String? = nil
    ) {
        self.inputTokens = max(0, inputTokens)
        self.outputTokens = max(0, outputTokens)
        self.cachedTokens = max(0, cachedTokens)
        self.totalTokens = max(0, totalTokens ?? (inputTokens + outputTokens))
        self.activeModel = activeModel
        self.sessionCount = sessionCount
        self.windowLabel = windowLabel
    }
}

/// Lightweight Git repository status attached to an active session directory.
public struct SessionGitStatus: Codable, Sendable, Equatable {
    public let branch: String
    public let changedFiles: Int

    public init(branch: String, changedFiles: Int) {
        self.branch = branch
        self.changedFiles = max(0, changedFiles)
    }
}

/// Live turn lifecycle phase reported by CLI hooks.
public enum ActivityPhase: String, Codable, Sendable, Equatable {
    case idle
    case thinking
    case usingTool
    case waitingApproval
    case askingQuestion
    case completed
}

/// Represents a single active or recent CLI agent session (supports multiple concurrent terminals).
public struct AgentSessionInfo: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let agent: AgentKind
    public let sessionId: String
    public let projectName: String
    public let cwd: String?
    public let model: String?
    public let phase: ActivityPhase
    public let toolName: String?
    public let questionText: String?
    public let turnStartedAt: Date?
    public let lastTurnTokens: Int?
    public let lastTurnDurationSeconds: Int?
    public let updatedAt: Date

    public init(
        id: String,
        agent: AgentKind,
        sessionId: String,
        projectName: String,
        cwd: String? = nil,
        model: String? = nil,
        phase: ActivityPhase,
        toolName: String? = nil,
        questionText: String? = nil,
        turnStartedAt: Date? = nil,
        lastTurnTokens: Int? = nil,
        lastTurnDurationSeconds: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.agent = agent
        self.sessionId = sessionId
        self.projectName = projectName
        self.cwd = cwd
        self.model = model
        self.phase = phase
        self.toolName = toolName
        self.questionText = questionText
        self.turnStartedAt = turnStartedAt
        self.lastTurnTokens = lastTurnTokens
        self.lastTurnDurationSeconds = lastTurnDurationSeconds
        self.updatedAt = updatedAt
    }

    public var isRunning: Bool {
        phase == .thinking || phase == .usingTool || phase == .waitingApproval
    }

    public var needsUserAttention: Bool {
        phase == .waitingApproval || phase == .askingQuestion
    }
}

/// Pending tool execution approval request received from a PreToolUse CLI hook.
public struct ToolApprovalRequest: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let agent: AgentKind
    public let sessionId: String
    public let projectName: String
    public let toolName: String
    public let summary: String
    public let createdAt: Date

    public init(
        id: String,
        agent: AgentKind,
        sessionId: String,
        projectName: String,
        toolName: String,
        summary: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.agent = agent
        self.sessionId = sessionId
        self.projectName = projectName
        self.toolName = toolName
        self.summary = summary
        self.createdAt = createdAt
    }
}

/// Decision sent back to the waiting CLI PreToolUse hook.
public enum ToolApprovalDecision: String, Codable, Sendable, Equatable {
    case allow
    case deny
    case ask
}

/// Live activity captured from official CLI hooks, statusLine, or recent session logs.
public struct LiveActivity: Codable, Sendable, Equatable {
    public let phase: ActivityPhase
    public let isRunning: Bool
    public let label: String
    public let toolName: String?
    public let questionText: String?
    public let questionCount: Int?
    public let contextUsedPercent: Double?
    public let costUSD: Double?
    public let lastTurnTokens: Int?
    public let lastTurnInputTokens: Int?
    public let lastTurnOutputTokens: Int?
    public let lastTurnCacheReadTokens: Int?
    public let lastTurnDurationSeconds: Int?
    public let updatedAt: Date

    public init(
        phase: ActivityPhase = .idle,
        isRunning: Bool,
        label: String,
        toolName: String? = nil,
        questionText: String? = nil,
        questionCount: Int? = nil,
        contextUsedPercent: Double? = nil,
        costUSD: Double? = nil,
        lastTurnTokens: Int? = nil,
        lastTurnInputTokens: Int? = nil,
        lastTurnOutputTokens: Int? = nil,
        lastTurnCacheReadTokens: Int? = nil,
        lastTurnDurationSeconds: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.phase = phase
        self.isRunning = isRunning
        self.label = label
        self.toolName = toolName
        self.questionText = questionText
        self.questionCount = questionCount
        self.contextUsedPercent = contextUsedPercent
        self.costUSD = costUSD
        self.lastTurnTokens = lastTurnTokens
        self.lastTurnInputTokens = lastTurnInputTokens
        self.lastTurnOutputTokens = lastTurnOutputTokens
        self.lastTurnCacheReadTokens = lastTurnCacheReadTokens
        self.lastTurnDurationSeconds = lastTurnDurationSeconds
        self.updatedAt = updatedAt
    }
}

/// Origin of the usage metrics shown for a provider.
public enum DataSourceBadge: String, Codable, Sendable, Equatable {
    case cli
    case statusLine
    case oauth
    case localLogs
    case apiKey
    case unavailable

    public var title: String {
        switch self {
        case .cli: return "CLI"
        case .statusLine: return "Canlı Hook"
        case .oauth: return "OAuth"
        case .localLogs: return "Yerel Log"
        case .apiKey: return "API Anahtarı"
        case .unavailable: return "Bağlı Değil"
        }
    }
}

/// Complete runtime usage snapshot for one AI agent provider.
public struct ProviderState: Codable, Sendable, Equatable, Identifiable {
    public enum Status: Codable, Sendable, Equatable {
        case connected
        case needsAuth
        case expired
        case error(String)
        case loading

        public var isHealthy: Bool {
            if case .connected = self { return true }
            return false
        }
    }

    public var id: AgentKind { kind }
    public let kind: AgentKind
    public let status: Status
    public let source: DataSourceBadge
    public let planName: String?
    public let accountLabel: String?
    public let quotas: [QuotaWindow]
    public let tokens: TokenSummary?
    public let creditsLabel: String?
    public let note: String?
    public let updatedAt: Date
    public let canAuthorizeKeychain: Bool
    public let liveActivity: LiveActivity?

    public init(
        kind: AgentKind,
        status: Status,
        source: DataSourceBadge,
        planName: String? = nil,
        accountLabel: String? = nil,
        quotas: [QuotaWindow] = [],
        tokens: TokenSummary? = nil,
        creditsLabel: String? = nil,
        note: String? = nil,
        updatedAt: Date = Date(),
        canAuthorizeKeychain: Bool = false,
        liveActivity: LiveActivity? = nil
    ) {
        self.kind = kind
        self.status = status
        self.source = source
        self.planName = planName
        self.accountLabel = accountLabel
        self.quotas = quotas
        self.tokens = tokens
        self.creditsLabel = creditsLabel
        self.note = note
        self.updatedAt = updatedAt
        self.canAuthorizeKeychain = canAuthorizeKeychain
        self.liveActivity = liveActivity
    }

    /// Primary quota window shown in the collapsed notch ear, menu bar, and card headline.
    /// Prefers Antigravity Gemini 5-hour window (`agy-gemini-5h`), then any 5-hour window, then lowest remaining.
    public var primaryQuotaWindow: QuotaWindow? {
        if kind == .gemini {
            if let agyGemini5h = quotas.first(where: { $0.id == "agy-gemini-5h" }) {
                return agyGemini5h
            }
            if let gemini5h = quotas.first(where: { $0.windowMinutes == 300 && $0.id.lowercased().contains("gemini") }) {
                return gemini5h
            }
            if let any5h = quotas.first(where: { $0.windowMinutes == 300 }) {
                return any5h
            }
        } else if let fiveHour = quotas.first(where: { $0.windowMinutes == 300 }) {
            return fiveHour
        }
        return quotas.min(by: { $0.remainingPercent < $1.remainingPercent })
    }

    /// Quota window matching the chosen right-ear display mode.
    public func quotaWindow(for mode: RightEarMode) -> QuotaWindow? {
        switch mode {
        case .fiveHour:
            return primaryQuotaWindow
        case .weekly:
            if kind == .gemini {
                if let agyGeminiWeekly = quotas.first(where: { $0.id == "agy-gemini-weekly" }) {
                    return agyGeminiWeekly
                }
                if let geminiWeekly = quotas.first(where: { ($0.windowMinutes ?? 0) >= 10000 && $0.id.lowercased().contains("gemini") }) {
                    return geminiWeekly
                }
            }
            if let weekly = quotas.first(where: { ($0.windowMinutes ?? 0) >= 10000 }) {
                return weekly
            }
            return primaryQuotaWindow
        case .resetCountdown:
            if let primary = primaryQuotaWindow, primary.resetsAt != nil {
                return primary
            }
            return quotas.first(where: { $0.resetsAt != nil }) ?? primaryQuotaWindow
        case .hidden:
            return primaryQuotaWindow
        }
    }

    /// Headline remaining percentage for the collapsed notch ear, menu bar, and card summary.
    public var primaryRemainingPercent: Double? {
        primaryQuotaWindow?.remainingPercent
    }

    public static func initialLoading(for kind: AgentKind) -> ProviderState {
        ProviderState(
            kind: kind,
            status: .loading,
            source: .unavailable,
            note: "Kontrol ediliyor..."
        )
    }
}

/// Metric shown in the right collapsed notch ear and menu bar badge.
public enum RightEarMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case fiveHour
    case weekly
    case resetCountdown
    case hidden

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .fiveHour: return "5 Saatlik %"
        case .weekly: return "Haftalık %"
        case .resetCountdown: return "Sıfırlanma"
        case .hidden: return "Gizle"
        }
    }
}

/// Global keyboard shortcut preset for toggling the notch HUD from any app.
public enum GlobalHotkeyPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case optionShiftA
    case optionShiftN
    case controlOptionA
    case disabled

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .optionShiftA: return "⌥⇧A"
        case .optionShiftN: return "⌥⇧N"
        case .controlOptionA: return "⌃⌥A"
        case .disabled: return "Kapalı"
        }
    }
}

/// Expanded HUD width preset.
public enum HUDWidthPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case compact
    case standard
    case wide

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .compact: return "Kompakt"
        case .standard: return "Standart"
        case .wide: return "Geniş"
        }
    }

    public var points: Double {
        switch self {
        case .compact: return 392
        case .standard: return 432
        case .wide: return 484
        }
    }
}

/// Spring animation feel preset for notch morphing.
public enum AnimationStylePreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case snappy
    case balanced
    case fluid

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .snappy: return "Keskin"
        case .balanced: return "Dengeli"
        case .fluid: return "Akışkan"
        }
    }

    public var response: Double {
        switch self {
        case .snappy: return 0.24
        case .balanced: return 0.36
        case .fluid: return 0.48
        }
    }

    public var dampingFraction: Double {
        switch self {
        case .snappy: return 0.88
        case .balanced: return 0.82
        case .fluid: return 0.76
        }
    }
}

/// Color preset for the 3-dot thinking Lottie animation.
public enum ThinkingDotTheme: String, CaseIterable, Codable, Sendable, Identifiable {
    case orange
    case agent
    case blue
    case green
    case purple
    case white

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .orange: return "Turuncu"
        case .agent: return "Ajan Rengi"
        case .blue: return "Mavi"
        case .green: return "Yeşil"
        case .purple: return "Mor"
        case .white: return "Beyaz"
        }
    }
}

/// System sound preset played when an agent completes a response or hits an alert threshold.
public enum NotificationSoundPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case glass
    case pop
    case hero
    case tink
    case ping
    case purr
    case submarine
    case none

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .glass: return "Glass"
        case .pop: return "Pop"
        case .hero: return "Hero"
        case .tink: return "Tink"
        case .ping: return "Ping"
        case .purr: return "Purr"
        case .submarine: return "Submarine"
        case .none: return "Sessiz"
        }
    }

    public var systemSoundName: String? {
        switch self {
        case .glass: return "Glass"
        case .pop: return "Pop"
        case .hero: return "Hero"
        case .tink: return "Tink"
        case .ping: return "Ping"
        case .purr: return "Purr"
        case .submarine: return "Submarine"
        case .none: return nil
        }
    }
}

/// Persisted user settings for AgentNotch (backward-compatible decoding).
public struct AppPreferences: Codable, Sendable, Equatable {
    // Core & Agents
    public var refreshIntervalSeconds: Int
    public var hoverToExpand: Bool
    public var showMenuBarIcon: Bool
    public var claudeKeychainEnabled: Bool
    public var enabledAgents: Set<AgentKind>
    public var rightEarMode: RightEarMode
    public var hotkeyPreset: GlobalHotkeyPreset

    // Notifications & Sound
    public var notifyQuotaAlerts: Bool
    public var notifyTurnCompleted: Bool
    public var notifyAgentQuestions: Bool
    public var notifyOnlyInBackground: Bool
    public var showCompletionPeek: Bool
    public var completionSound: NotificationSoundPreset
    public var soundVolume: Double
    public var quotaWarningThreshold: Int
    public var quotaCriticalThreshold: Int
    public var minTurnDurationForAlertSeconds: Int

    // Appearance & Liquid Glass
    public var glassDarkness: Double
    public var topShoulderRadius: Double
    public var bottomCornerRadius: Double
    public var rimGlowOpacity: Double
    public var hudWidthPreset: HUDWidthPreset
    public var thinkingDotTheme: ThinkingDotTheme
    public var thinkingDotSpeed: Double
    public var thinkingDotScale: Double

    // Behavior & Timings
    public var hoverOpenDelayMs: Int
    public var hoverCloseDelayMs: Int
    public var animationStyle: AnimationStylePreset
    public var peekDurationSeconds: Double
    public var peekShowTokens: Bool
    public var peekShowDuration: Bool
    public var checkmarkDurationSeconds: Int

    // Extra Modules & Notch Tool Approvals
    public var showBurnRateSparkline: Bool
    public var showDevServersTab: Bool
    public var privacyModeEnabled: Bool
    public var notchApprovalEnabled: Bool
    public var approvalWatchCommands: Bool
    public var approvalWatchFileEdits: Bool
    public var approvalWatchSubagentsAndBrowser: Bool

    public init(
        refreshIntervalSeconds: Int = 300,
        hoverToExpand: Bool = true,
        showMenuBarIcon: Bool = true,
        claudeKeychainEnabled: Bool = false,
        enabledAgents: Set<AgentKind> = Set(AgentKind.allCases),
        rightEarMode: RightEarMode = .fiveHour,
        hotkeyPreset: GlobalHotkeyPreset = .optionShiftA,
        notifyQuotaAlerts: Bool = true,
        notifyTurnCompleted: Bool = true,
        notifyAgentQuestions: Bool = true,
        notifyOnlyInBackground: Bool = false,
        showCompletionPeek: Bool = true,
        completionSound: NotificationSoundPreset = .glass,
        soundVolume: Double = 0.85,
        quotaWarningThreshold: Int = 20,
        quotaCriticalThreshold: Int = 10,
        minTurnDurationForAlertSeconds: Int = 0,
        glassDarkness: Double = 0.56,
        topShoulderRadius: Double = 18,
        bottomCornerRadius: Double = 28,
        rimGlowOpacity: Double = 0.16,
        hudWidthPreset: HUDWidthPreset = .standard,
        thinkingDotTheme: ThinkingDotTheme = .orange,
        thinkingDotSpeed: Double = 1.0,
        thinkingDotScale: Double = 1.0,
        hoverOpenDelayMs: Int = 30,
        hoverCloseDelayMs: Int = 260,
        animationStyle: AnimationStylePreset = .balanced,
        peekDurationSeconds: Double = 4.5,
        peekShowTokens: Bool = true,
        peekShowDuration: Bool = true,
        checkmarkDurationSeconds: Int = 30,
        showBurnRateSparkline: Bool = true,
        showDevServersTab: Bool = true,
        privacyModeEnabled: Bool = false,
        notchApprovalEnabled: Bool = true,
        approvalWatchCommands: Bool = true,
        approvalWatchFileEdits: Bool = false,
        approvalWatchSubagentsAndBrowser: Bool = false
    ) {
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.hoverToExpand = hoverToExpand
        self.showMenuBarIcon = showMenuBarIcon
        self.claudeKeychainEnabled = claudeKeychainEnabled
        self.enabledAgents = enabledAgents.isEmpty ? Set(AgentKind.allCases) : enabledAgents
        self.rightEarMode = rightEarMode
        self.hotkeyPreset = hotkeyPreset
        self.notifyQuotaAlerts = notifyQuotaAlerts
        self.notifyTurnCompleted = notifyTurnCompleted
        self.notifyAgentQuestions = notifyAgentQuestions
        self.notifyOnlyInBackground = notifyOnlyInBackground
        self.showCompletionPeek = showCompletionPeek
        self.completionSound = completionSound
        self.soundVolume = max(0.1, min(1.0, soundVolume))
        self.quotaWarningThreshold = max(15, min(40, quotaWarningThreshold))
        self.quotaCriticalThreshold = max(5, min(min(20, self.quotaWarningThreshold - 5), quotaCriticalThreshold))
        self.minTurnDurationForAlertSeconds = max(0, min(30, minTurnDurationForAlertSeconds))
        self.glassDarkness = max(0.15, min(0.95, glassDarkness))
        self.topShoulderRadius = max(8, min(28, topShoulderRadius))
        self.bottomCornerRadius = max(14, min(36, bottomCornerRadius))
        self.rimGlowOpacity = max(0.0, min(0.45, rimGlowOpacity))
        self.hudWidthPreset = hudWidthPreset
        self.thinkingDotTheme = thinkingDotTheme
        self.thinkingDotSpeed = max(0.6, min(1.8, thinkingDotSpeed))
        self.thinkingDotScale = max(0.8, min(1.4, thinkingDotScale))
        self.hoverOpenDelayMs = max(0, min(300, hoverOpenDelayMs))
        self.hoverCloseDelayMs = max(100, min(800, hoverCloseDelayMs))
        self.animationStyle = animationStyle
        self.peekDurationSeconds = max(2.0, min(10.0, peekDurationSeconds))
        self.peekShowTokens = peekShowTokens
        self.peekShowDuration = peekShowDuration
        self.checkmarkDurationSeconds = max(5, min(60, checkmarkDurationSeconds))
        self.showBurnRateSparkline = showBurnRateSparkline
        self.showDevServersTab = showDevServersTab
        self.privacyModeEnabled = privacyModeEnabled
        self.notchApprovalEnabled = notchApprovalEnabled
        self.approvalWatchCommands = approvalWatchCommands
        self.approvalWatchFileEdits = approvalWatchFileEdits
        self.approvalWatchSubagentsAndBrowser = approvalWatchSubagentsAndBrowser
    }

    public func isEnabled(_ kind: AgentKind) -> Bool {
        enabledAgents.contains(kind)
    }

    public var watchedApprovalTools: [String] {
        var tools: [String] = []
        if approvalWatchCommands {
            tools.append(contentsOf: ["run_command", "Bash", "bash"])
        }
        if approvalWatchFileEdits {
            tools.append(contentsOf: ["write_file", "edit_file", "Write", "Edit", "MultiEdit", "delete_file"])
        }
        if approvalWatchSubagentsAndBrowser {
            tools.append(contentsOf: ["invoke_subagent", "browser_navigate", "browser_click", "browser_type", "browser_action"])
        }
        return tools
    }

    private enum CodingKeys: String, CodingKey {
        case refreshIntervalSeconds, hoverToExpand, showMenuBarIcon, claudeKeychainEnabled
        case enabledAgents, rightEarMode, hotkeyPreset
        case notifyQuotaAlerts, notifyTurnCompleted, notifyAgentQuestions, notifyOnlyInBackground, showCompletionPeek
        case completionSound, soundVolume, quotaWarningThreshold, quotaCriticalThreshold, minTurnDurationForAlertSeconds
        case glassDarkness, topShoulderRadius, bottomCornerRadius, rimGlowOpacity, hudWidthPreset
        case thinkingDotTheme, thinkingDotSpeed, thinkingDotScale
        case hoverOpenDelayMs, hoverCloseDelayMs, animationStyle
        case peekDurationSeconds, peekShowTokens, peekShowDuration, checkmarkDurationSeconds
        case showBurnRateSparkline, showDevServersTab, privacyModeEnabled
        case notchApprovalEnabled, approvalWatchCommands, approvalWatchFileEdits, approvalWatchSubagentsAndBrowser
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedAgents = try c.decodeIfPresent(Set<AgentKind>.self, forKey: .enabledAgents)
        self.init(
            refreshIntervalSeconds: try c.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds) ?? 300,
            hoverToExpand: try c.decodeIfPresent(Bool.self, forKey: .hoverToExpand) ?? true,
            showMenuBarIcon: try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true,
            claudeKeychainEnabled: try c.decodeIfPresent(Bool.self, forKey: .claudeKeychainEnabled) ?? false,
            enabledAgents: (decodedAgents?.isEmpty == false) ? decodedAgents! : Set(AgentKind.allCases),
            rightEarMode: try c.decodeIfPresent(RightEarMode.self, forKey: .rightEarMode) ?? .fiveHour,
            hotkeyPreset: try c.decodeIfPresent(GlobalHotkeyPreset.self, forKey: .hotkeyPreset) ?? .optionShiftA,
            notifyQuotaAlerts: try c.decodeIfPresent(Bool.self, forKey: .notifyQuotaAlerts) ?? true,
            notifyTurnCompleted: try c.decodeIfPresent(Bool.self, forKey: .notifyTurnCompleted) ?? true,
            notifyAgentQuestions: try c.decodeIfPresent(Bool.self, forKey: .notifyAgentQuestions) ?? true,
            notifyOnlyInBackground: try c.decodeIfPresent(Bool.self, forKey: .notifyOnlyInBackground) ?? false,
            showCompletionPeek: try c.decodeIfPresent(Bool.self, forKey: .showCompletionPeek) ?? true,
            completionSound: try c.decodeIfPresent(NotificationSoundPreset.self, forKey: .completionSound) ?? .glass,
            soundVolume: try c.decodeIfPresent(Double.self, forKey: .soundVolume) ?? 0.85,
            quotaWarningThreshold: try c.decodeIfPresent(Int.self, forKey: .quotaWarningThreshold) ?? 20,
            quotaCriticalThreshold: try c.decodeIfPresent(Int.self, forKey: .quotaCriticalThreshold) ?? 10,
            minTurnDurationForAlertSeconds: try c.decodeIfPresent(Int.self, forKey: .minTurnDurationForAlertSeconds) ?? 0,
            glassDarkness: try c.decodeIfPresent(Double.self, forKey: .glassDarkness) ?? 0.56,
            topShoulderRadius: try c.decodeIfPresent(Double.self, forKey: .topShoulderRadius) ?? 18,
            bottomCornerRadius: try c.decodeIfPresent(Double.self, forKey: .bottomCornerRadius) ?? 28,
            rimGlowOpacity: try c.decodeIfPresent(Double.self, forKey: .rimGlowOpacity) ?? 0.16,
            hudWidthPreset: try c.decodeIfPresent(HUDWidthPreset.self, forKey: .hudWidthPreset) ?? .standard,
            thinkingDotTheme: try c.decodeIfPresent(ThinkingDotTheme.self, forKey: .thinkingDotTheme) ?? .orange,
            thinkingDotSpeed: try c.decodeIfPresent(Double.self, forKey: .thinkingDotSpeed) ?? 1.0,
            thinkingDotScale: try c.decodeIfPresent(Double.self, forKey: .thinkingDotScale) ?? 1.0,
            hoverOpenDelayMs: try c.decodeIfPresent(Int.self, forKey: .hoverOpenDelayMs) ?? 30,
            hoverCloseDelayMs: try c.decodeIfPresent(Int.self, forKey: .hoverCloseDelayMs) ?? 260,
            animationStyle: try c.decodeIfPresent(AnimationStylePreset.self, forKey: .animationStyle) ?? .balanced,
            peekDurationSeconds: try c.decodeIfPresent(Double.self, forKey: .peekDurationSeconds) ?? 4.5,
            peekShowTokens: try c.decodeIfPresent(Bool.self, forKey: .peekShowTokens) ?? true,
            peekShowDuration: try c.decodeIfPresent(Bool.self, forKey: .peekShowDuration) ?? true,
            checkmarkDurationSeconds: try c.decodeIfPresent(Int.self, forKey: .checkmarkDurationSeconds) ?? 30,
            showBurnRateSparkline: try c.decodeIfPresent(Bool.self, forKey: .showBurnRateSparkline) ?? true,
            showDevServersTab: try c.decodeIfPresent(Bool.self, forKey: .showDevServersTab) ?? true,
            privacyModeEnabled: try c.decodeIfPresent(Bool.self, forKey: .privacyModeEnabled) ?? false,
            notchApprovalEnabled: try c.decodeIfPresent(Bool.self, forKey: .notchApprovalEnabled) ?? true,
            approvalWatchCommands: try c.decodeIfPresent(Bool.self, forKey: .approvalWatchCommands) ?? true,
            approvalWatchFileEdits: try c.decodeIfPresent(Bool.self, forKey: .approvalWatchFileEdits) ?? false,
            approvalWatchSubagentsAndBrowser: try c.decodeIfPresent(Bool.self, forKey: .approvalWatchSubagentsAndBrowser) ?? false
        )
    }

    public static let refreshOptions: [(label: String, seconds: Int)] = [
        ("1 dk", 60),
        ("5 dk", 300),
        ("15 dk", 900),
        ("Manuel", 0)
    ]
}
