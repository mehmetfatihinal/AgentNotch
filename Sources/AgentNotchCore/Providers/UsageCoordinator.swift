import Foundation
import Observation

/// Active agent question waiting for the user's answer in a terminal/editor.
public struct AgentQuestionPrompt: Equatable, Sendable {
    public let agent: AgentKind
    public let projectName: String?
    public let question: String?
    public let questionCount: Int?
    public let updatedAt: Date
    public let isBlocking: Bool

    public init(
        agent: AgentKind,
        projectName: String? = nil,
        question: String? = nil,
        questionCount: Int? = nil,
        updatedAt: Date = Date(),
        isBlocking: Bool = true
    ) {
        self.agent = agent
        self.projectName = projectName
        self.question = question
        self.questionCount = questionCount
        self.updatedAt = updatedAt
        self.isBlocking = isBlocking
    }
}

/// Central main-actor state coordinator polling all AI agent usage providers and local hook caches.
@MainActor
@Observable
public final class UsageCoordinator {
    public private(set) var providers: [AgentKind: ProviderState]
    public private(set) var burnRates: [AgentKind: BurnRateEstimate] = [:]
    public private(set) var devServers: [LocalDevServer] = []
    public private(set) var sessions: [AgentSessionInfo] = []
    public private(set) var sessionGitStatuses: [String: SessionGitStatus] = [:]
    public private(set) var analytics: UsageAnalyticsSummary? = nil
    public private(set) var isScanningAnalytics: Bool = false
    public private(set) var pendingApprovals: [ToolApprovalRequest] = []
    public private(set) var activeQuestion: AgentQuestionPrompt? = nil
    public private(set) var isScanningServers: Bool = false
    public private(set) var isRefreshing: Bool = false
    public private(set) var lastUpdated: Date?
    public var selectedFilter: AgentKind? = nil

    public private(set) var isClaudeBridgeInstalled: Bool = false
    public private(set) var isAntigravityBridgeInstalled: Bool = false

    public var onHotkeyPreferenceChanged: ((GlobalHotkeyPreset) -> Void)?
    public var onAlertEvent: ((AgentAlertEvent) -> Void)?
    public var onAgentStartedThinking: ((AgentKind) -> Void)?
    public var onApprovalRequested: ((ToolApprovalRequest) -> Void)?
    public var onPendingApprovalsChanged: (() -> Void)?
    public var onActiveQuestionChanged: (() -> Void)?

    public var preferences: AppPreferences {
        didSet {
            savePreferences()
            if let filter = selectedFilter, !preferences.isEnabled(filter) {
                selectedFilter = nil
            }
            if oldValue.refreshIntervalSeconds != preferences.refreshIntervalSeconds {
                restartAutoRefreshTimer()
            }
            if oldValue.hotkeyPreset != preferences.hotkeyPreset {
                onHotkeyPreferenceChanged?(preferences.hotkeyPreset)
            }
            if isApprovalServerRunning && (
                oldValue.notchApprovalEnabled != preferences.notchApprovalEnabled ||
                oldValue.approvalWatchCommands != preferences.approvalWatchCommands ||
                oldValue.approvalWatchFileEdits != preferences.approvalWatchFileEdits ||
                oldValue.approvalWatchSubagentsAndBrowser != preferences.approvalWatchSubagentsAndBrowser
            ) {
                approvalServer.writeApprovalConfig(preferences: preferences, active: true)
            }
            if oldValue.enabledAgents != preferences.enabledAgents || oldValue.notifyAgentQuestions != preferences.notifyAgentQuestions {
                refreshSessionsOnly()
                syncActiveQuestion()
            }
        }
    }

    private let providerInstances: [any UsageProvider]
    private let keychainStore: KeychainStore
    private let bridgeManager: HookBridgeManager
    private let historyStore: QuotaHistoryStore
    private let approvalServer: ApprovalServer
    private let defaults: UserDefaults
    private var isApprovalServerRunning: Bool = false
    private var refreshLoopTask: Task<Void, Never>?
    private var cacheWatchTask: Task<Void, Never>?
    private var lastObservedCacheMtime: Date?
    private var alertEvaluator = AlertEvaluator()
    private var lastThinkingNotifiedAt: [AgentKind: Date] = [:]
    private var dismissedQuestionTimestamps: [AgentKind: Date] = [:]
    private var lastGitCheckByCwd: [String: Date] = [:]
    private let startupDate = Date()

    private static let preferencesKey = "com.fatihsmac.AgentNotch.preferences"

    public init(
        providers: [any UsageProvider] = [
            ClaudeProvider(),
            CodexProvider(),
            GeminiProvider()
        ],
        keychainStore: KeychainStore = .shared,
        bridgeManager: HookBridgeManager = .shared,
        historyStore: QuotaHistoryStore = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.providerInstances = providers
        self.keychainStore = keychainStore
        self.bridgeManager = bridgeManager
        self.historyStore = historyStore
        self.approvalServer = ApprovalServer(cacheDirectory: bridgeManager.cacheDirectory)
        self.defaults = defaults
        let loadedPrefs = Self.loadPreferences(from: defaults)
        self.preferences = loadedPrefs
        self.providers = Dictionary(
            uniqueKeysWithValues: AgentKind.allCases.map { ($0, ProviderState.initialLoading(for: $0)) }
        )
        let savedHistory = historyStore.loadAll()
        for (kind, samples) in savedHistory {
            self.burnRates[kind] = QuotaHistoryStore.computeBurnRate(samples: samples)
        }
        self.sessions = bridgeManager
            .readSessions(completedHoldSeconds: TimeInterval(loadedPrefs.checkmarkDurationSeconds))
            .filter { loadedPrefs.isEnabled($0.agent) }
        refreshBridgeStatusFlags()
    }

    public var enabledKinds: [AgentKind] {
        AgentKind.allCases.filter { preferences.isEnabled($0) }
    }

    public var orderedStates: [ProviderState] {
        let all = enabledKinds.compactMap { providers[$0] }
        if let selectedFilter {
            return all.filter { $0.kind == selectedFilter }
        }
        return all
    }

    /// Active summary quota window across enabled providers matching `preferences.rightEarMode`.
    public var summaryQuotaWindow: QuotaWindow? {
        let mode = preferences.rightEarMode
        let windows = enabledKinds.compactMap { providers[$0]?.quotaWindow(for: mode) }
        switch mode {
        case .fiveHour, .weekly, .hidden:
            return windows.min(by: { $0.remainingPercent < $1.remainingPercent })
        case .resetCountdown:
            return windows
                .filter { $0.resetsAt != nil }
                .min(by: { ($0.resetsAt ?? .distantFuture) < ($1.resetsAt ?? .distantFuture) })
                ?? windows.first
        }
    }

    /// Remaining percentage for coloring the collapsed right notch ear.
    public var lowestRemainingPercent: Double? {
        summaryQuotaWindow?.remainingPercent
    }

    public func setAgentEnabled(_ kind: AgentKind, enabled: Bool) {
        var next = preferences.enabledAgents
        if enabled {
            next.insert(kind)
        } else if next.count > 1 {
            next.remove(kind)
        }
        guard next != preferences.enabledAgents else { return }
        preferences.enabledAgents = next
        if enabled {
            Task { [weak self] in
                await self?.refreshAll()
            }
        }
    }

    public var summaryBadgeText: String {
        if preferences.rightEarMode == .hidden {
            return ""
        }
        guard let window = summaryQuotaWindow else {
            return "—"
        }
        switch preferences.rightEarMode {
        case .fiveHour, .weekly:
            return TurkishFormatters.formatPercent(window.remainingPercent)
        case .resetCountdown:
            return TurkishFormatters.formatCompactCountdown(to: window.resetsAt)
        case .hidden:
            return ""
        }
    }

    public func resetPreferencesToDefaults() {
        let keptAgents = preferences.enabledAgents
        let keptKeychain = preferences.claudeKeychainEnabled
        var fresh = AppPreferences()
        fresh.enabledAgents = keptAgents
        fresh.claudeKeychainEnabled = keptKeychain
        preferences = fresh
    }

    public func refreshDevServers() async {
        guard !isScanningServers else { return }
        isScanningServers = true
        devServers = await DevServerScanner.scan()
        isScanningServers = false
    }

    public func stopDevServer(_ server: LocalDevServer) {
        DevServerScanner.terminate(pid: server.pid)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            await self?.refreshDevServers()
        }
    }

    public func refreshAnalytics() async {
        guard !isScanningAnalytics else { return }
        isScanningAnalytics = true
        analytics = await UsageAnalyticsScanner.scan()
        isScanningAnalytics = false
    }

    public func fetchSessionDiffStat(cwd: String) async -> String? {
        await GitStatusInspector.fetchDiffStat(cwd: cwd)
    }

    private func refreshSessionGitStatuses(force: Bool = false) {
        let now = Date()
        let uniqueCwds = Array(Set(sessions.compactMap { $0.cwd }.filter { !$0.isEmpty }))
        let staleCwds = uniqueCwds.filter { cwd in
            if force { return true }
            guard let last = lastGitCheckByCwd[cwd] else { return true }
            return now.timeIntervalSince(last) >= 8.0
        }
        guard !staleCwds.isEmpty else { return }
        for cwd in staleCwds {
            lastGitCheckByCwd[cwd] = now
        }
        Task { [weak self] in
            var results: [String: SessionGitStatus] = [:]
            await withTaskGroup(of: (String, SessionGitStatus?).self) { group in
                for cwd in staleCwds {
                    group.addTask {
                        let status = await GitStatusInspector.inspect(cwd: cwd)
                        return (cwd, status)
                    }
                }
                for await (cwd, status) in group {
                    if let status {
                        results[cwd] = status
                    }
                }
            }
            guard let self else { return }
            for cwd in staleCwds {
                if let st = results[cwd] {
                    self.sessionGitStatuses[cwd] = st
                } else {
                    self.sessionGitStatuses.removeValue(forKey: cwd)
                }
            }
        }
    }

    // MARK: - Notch Tool Approval Server

    public func startApprovalServer() {
        guard !isApprovalServerRunning else { return }
        isApprovalServerRunning = true
        approvalServer.writeApprovalConfig(preferences: preferences, active: true)
        approvalServer.start(
            onRequest: { [weak self] request in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if !self.pendingApprovals.contains(where: { $0.id == request.id }) {
                        self.pendingApprovals.append(request)
                        self.onApprovalRequested?(request)
                        self.onPendingApprovalsChanged?()
                    }
                }
            },
            onExpired: { [weak self] requestID in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let before = self.pendingApprovals.count
                    self.pendingApprovals.removeAll { $0.id == requestID }
                    if self.pendingApprovals.count != before {
                        self.onPendingApprovalsChanged?()
                    }
                }
            }
        )
    }

    public func stopApprovalServer() {
        guard isApprovalServerRunning else { return }
        isApprovalServerRunning = false
        approvalServer.shutdown()
        if !pendingApprovals.isEmpty {
            pendingApprovals.removeAll()
            onPendingApprovalsChanged?()
        }
    }

    public func resolveApproval(
        _ request: ToolApprovalRequest,
        decision: ToolApprovalDecision,
        allowForSession: Bool = false
    ) {
        let sessionKey = allowForSession
            ? "\(request.agent.rawValue):\(request.sessionId):\(request.toolName)"
            : nil
        approvalServer.resolve(requestID: request.id, decision: decision, allowSessionKey: sessionKey)
        pendingApprovals.removeAll { $0.id == request.id }
        onPendingApprovalsChanged?()
    }

    public func dismissActiveQuestion() {
        guard let q = activeQuestion else { return }
        dismissedQuestionTimestamps[q.agent] = q.updatedAt
        activeQuestion = nil
        onActiveQuestionChanged?()
    }

    public var activeRunningSessionCount: Int {
        sessions.filter { $0.isRunning }.count
    }

    /// Highest-priority active turn state across enabled agents (waitingApproval > askingQuestion > thinking/usingTool > completed).
    public var activeNotchActivity: (kind: AgentKind, activity: LiveActivity)? {
        if let pending = pendingApprovals.first {
            let act = LiveActivity(
                phase: .waitingApproval,
                isRunning: true,
                label: "Onay bekliyor · \(pending.toolName)",
                toolName: pending.toolName,
                updatedAt: pending.createdAt
            )
            return (pending.agent, act)
        }
        let enabledActivities: [(AgentKind, LiveActivity)] = enabledKinds.compactMap { kind in
            guard let act = providers[kind]?.liveActivity else { return nil }
            return (kind, act)
        }
        if let waiting = enabledActivities
            .filter({ $0.1.phase == .waitingApproval })
            .sorted(by: { $0.1.updatedAt > $1.1.updatedAt })
            .first {
            return waiting
        }
        if let asking = enabledActivities
            .filter({ $0.1.phase == .askingQuestion })
            .sorted(by: { $0.1.updatedAt > $1.1.updatedAt })
            .first {
            return asking
        }
        if let askingSession = sessions.first(where: { $0.phase == .askingQuestion }) {
            let label = askingSession.questionText.map { "Soru soruyor · \($0)" } ?? "Soru soruyor"
            let synthetic = LiveActivity(
                phase: .askingQuestion,
                isRunning: false,
                label: label,
                questionText: askingSession.questionText,
                updatedAt: askingSession.updatedAt
            )
            return (askingSession.agent, synthetic)
        }
        if let active = enabledActivities
            .filter({ $0.1.phase == .thinking || $0.1.phase == .usingTool })
            .sorted(by: { $0.1.updatedAt > $1.1.updatedAt })
            .first {
            return active
        }
        if let runningSession = sessions.first(where: { $0.phase == .thinking || $0.phase == .usingTool }) {
            let label = runningSession.toolName.map { "Çalışıyor · \($0)" } ?? "Düşünüyor..."
            let synthetic = LiveActivity(
                phase: runningSession.phase,
                isRunning: true,
                label: label,
                toolName: runningSession.toolName,
                updatedAt: runningSession.updatedAt
            )
            return (runningSession.agent, synthetic)
        }
        if let done = enabledActivities
            .filter({ $0.1.phase == .completed })
            .sorted(by: { $0.1.updatedAt > $1.1.updatedAt })
            .first {
            return done
        }
        return nil
    }

    public func startAutoRefresh() {
        restartAutoRefreshTimer()
        startCacheWatcher()
        Task { [weak self] in
            await self?.refreshAll()
        }
    }

    public func stopAutoRefresh() {
        refreshLoopTask?.cancel()
        refreshLoopTask = nil
        cacheWatchTask?.cancel()
        cacheWatchTask = nil
    }

    public func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        let currentPrefs = preferences
        let store = keychainStore
        let activeInstances = providerInstances.filter { currentPrefs.isEnabled($0.kind) }

        await withTaskGroup(of: (AgentKind, ProviderState).self) { group in
            for provider in activeInstances {
                let key = store.loadAPIKey(for: provider.kind)
                group.addTask {
                    let state = await provider.fetch(preferences: currentPrefs, apiKey: key)
                    return (provider.kind, state)
                }
            }
            for await (kind, state) in group {
                providers[kind] = state
                if let remaining = state.primaryRemainingPercent {
                    let updatedSamples = historyStore.record(kind: kind, remainingPercent: remaining)
                    burnRates[kind] = QuotaHistoryStore.computeBurnRate(samples: updatedSamples)
                }
                emitAlertsIfNeeded(for: state)
            }
        }

        lastUpdated = Date()
        refreshSessionsOnly(now: lastUpdated ?? Date())
        refreshSessionGitStatuses(force: true)
        syncActiveQuestion(now: lastUpdated ?? Date())
        refreshBridgeStatusFlags()
        writeSanitizedHeartbeat()
        lastObservedCacheMtime = bridgeManager.latestCacheModificationDate()
        isRefreshing = false
    }

    private func emitAlertsIfNeeded(for state: ProviderState) {
        guard preferences.isEnabled(state.kind) else { return }
        let quotaEvents = alertEvaluator.evaluateQuota(
            for: state,
            enabled: preferences.notifyQuotaAlerts,
            warningThreshold: preferences.quotaWarningThreshold,
            criticalThreshold: preferences.quotaCriticalThreshold
        )
        for event in quotaEvents {
            onAlertEvent?(event)
        }
        emitActivityAlertIfNeeded(kind: state.kind, activity: state.liveActivity)
    }

    private func emitActivityAlertIfNeeded(kind: AgentKind, activity: LiveActivity?) {
        guard preferences.isEnabled(kind) else { return }
        if let act = activity, (act.phase == .thinking || act.phase == .usingTool) {
            let prev = lastThinkingNotifiedAt[kind]
            if prev == nil || act.updatedAt > prev! {
                lastThinkingNotifiedAt[kind] = act.updatedAt
                onAgentStartedThinking?(kind)
            }
        }
        if let event = alertEvaluator.evaluateActivity(
            for: kind,
            activity: activity,
            enabled: preferences.notifyTurnCompleted || preferences.showCompletionPeek,
            notifyQuestions: preferences.notifyAgentQuestions,
            minDurationSeconds: preferences.minTurnDurationForAlertSeconds
        ) {
            onAlertEvent?(event)
        }
    }

    private func writeSanitizedHeartbeat() {
        let fm = FileManager.default
        let dir = bridgeManager.cacheDirectory
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var statesSummary: [String: Any] = [:]
        for kind in enabledKinds {
            if let st = providers[kind] {
                statesSummary[kind.rawValue] = [
                    "healthy": st.status.isHealthy,
                    "source": st.source.title,
                    "quotaCount": st.quotas.count
                ]
            }
        }
        let payload: [String: Any] = [
            "updatedAt": Date().timeIntervalSince1970,
            "providers": statesSummary
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("gui-heartbeat.json"), options: .atomic)
        }
    }

    /// Fast local-only refresh of hook/statusLine activity and active multi-terminal sessions.
    public func refreshLocalActivityOnly() {
        let now = Date()
        let hold = TimeInterval(preferences.checkmarkDurationSeconds)
        refreshSessionsOnly(now: now)

        // Update Antigravity live activity badge in-place
        if let current = providers[.gemini] {
            let newAct = bridgeManager.readActivity(for: "antigravity", now: now, completedHoldSeconds: hold)
            if current.liveActivity != newAct {
                let updated = ProviderState(
                    kind: current.kind,
                    status: current.status,
                    source: current.source,
                    planName: current.planName,
                    accountLabel: current.accountLabel,
                    quotas: current.quotas,
                    tokens: current.tokens,
                    creditsLabel: current.creditsLabel,
                    note: current.note,
                    updatedAt: current.updatedAt,
                    canAuthorizeKeychain: current.canAuthorizeKeychain,
                    liveActivity: newAct
                )
                providers[.gemini] = updated
                emitActivityAlertIfNeeded(kind: .gemini, activity: newAct)
            }
        }

        // Update Claude statusLine + activity in-place
        if let current = providers[.claude] {
            let hookAct = bridgeManager.readActivity(for: "claude", now: now, completedHoldSeconds: hold)
            let slData = try? Data(contentsOf: bridgeManager.claudeStatusCacheURL)
            let sl = slData.flatMap { ClaudeProvider.parseStatusLineJSON(data: $0, now: now) }

            let mergedActivity: LiveActivity?
            if let hookAct {
                mergedActivity = LiveActivity(
                    phase: hookAct.phase,
                    isRunning: hookAct.isRunning,
                    label: hookAct.label,
                    toolName: hookAct.toolName,
                    questionText: hookAct.questionText,
                    questionCount: hookAct.questionCount,
                    contextUsedPercent: sl?.contextUsedPercent,
                    costUSD: sl?.costUSD,
                    lastTurnTokens: hookAct.lastTurnTokens,
                    lastTurnInputTokens: hookAct.lastTurnInputTokens,
                    lastTurnOutputTokens: hookAct.lastTurnOutputTokens,
                    lastTurnCacheReadTokens: hookAct.lastTurnCacheReadTokens,
                    lastTurnDurationSeconds: hookAct.lastTurnDurationSeconds,
                    updatedAt: hookAct.updatedAt
                )
            } else {
                mergedActivity = current.liveActivity
            }

            let newQuotas = (sl?.quotas.isEmpty == false) ? (sl?.quotas ?? current.quotas) : current.quotas
            let newSource: DataSourceBadge = (sl?.quotas.isEmpty == false) ? .statusLine : current.source
            let newCredits = sl?.creditsLabel ?? current.creditsLabel
            let newNote = (sl?.quotas.isEmpty == false) ? sl?.note : current.note

            if current.liveActivity != mergedActivity || current.quotas != newQuotas || current.source != newSource {
                let updated = ProviderState(
                    kind: current.kind,
                    status: .connected,
                    source: newSource,
                    planName: current.planName,
                    accountLabel: current.accountLabel,
                    quotas: newQuotas,
                    tokens: current.tokens,
                    creditsLabel: newCredits,
                    note: newNote,
                    updatedAt: now,
                    canAuthorizeKeychain: newSource == .statusLine ? false : current.canAuthorizeKeychain,
                    liveActivity: mergedActivity
                )
                providers[.claude] = updated
                emitAlertsIfNeeded(for: updated)
            }
        }

        syncActiveQuestion(now: now)
    }

    private func syncActiveQuestion(now: Date = Date()) {
        guard preferences.notifyAgentQuestions else {
            if activeQuestion != nil {
                activeQuestion = nil
                onActiveQuestionChanged?()
            }
            return
        }

        var candidate: AgentQuestionPrompt?

        // 1. Mid-turn blocking interactive question (ask_question / AskUserQuestion)
        if let askingSession = sessions.first(where: { $0.phase == .askingQuestion }) {
            let act = providers[askingSession.agent]?.liveActivity
            let updatedAt = act?.phase == .askingQuestion ? max(askingSession.updatedAt, act!.updatedAt) : askingSession.updatedAt
            if dismissedQuestionTimestamps[askingSession.agent] != updatedAt {
                candidate = AgentQuestionPrompt(
                    agent: askingSession.agent,
                    projectName: askingSession.projectName,
                    question: askingSession.questionText ?? act?.questionText,
                    questionCount: act?.questionCount,
                    updatedAt: updatedAt,
                    isBlocking: true
                )
            }
        } else {
            let askingActs: [(AgentKind, LiveActivity)] = enabledKinds.compactMap { kind in
                guard let act = providers[kind]?.liveActivity, act.phase == .askingQuestion else { return nil }
                return (kind, act)
            }.sorted { $0.1.updatedAt > $1.1.updatedAt }

            if let (kind, act) = askingActs.first, dismissedQuestionTimestamps[kind] != act.updatedAt {
                let proj = sessions.first(where: { $0.agent == kind })?.projectName
                candidate = AgentQuestionPrompt(
                    agent: kind,
                    projectName: proj,
                    question: act.questionText,
                    questionCount: act.questionCount,
                    updatedAt: act.updatedAt,
                    isBlocking: true
                )
            }
        }

        // 2. End-of-turn plain-text question (Stop where final assistant sentence ends with '?')
        if candidate == nil {
            let questionStops: [(AgentKind, LiveActivity)] = enabledKinds.compactMap { kind in
                guard let act = providers[kind]?.liveActivity,
                      act.phase == .completed,
                      act.updatedAt > startupDate,
                      let q = act.questionText, !q.isEmpty else { return nil }
                return (kind, act)
            }.sorted { $0.1.updatedAt > $1.1.updatedAt }

            if let (kind, act) = questionStops.first,
               dismissedQuestionTimestamps[kind] != act.updatedAt,
               now.timeIntervalSince(act.updatedAt) <= max(15, TimeInterval(preferences.checkmarkDurationSeconds)) {
                let proj = sessions.first(where: { $0.agent == kind })?.projectName
                candidate = AgentQuestionPrompt(
                    agent: kind,
                    projectName: proj,
                    question: act.questionText,
                    questionCount: 1,
                    updatedAt: act.updatedAt,
                    isBlocking: false
                )
            }
        }

        if activeQuestion != candidate {
            activeQuestion = candidate
            onActiveQuestionChanged?()
        }
    }

    private func refreshSessionsOnly(now: Date = Date()) {
        let hold = TimeInterval(preferences.checkmarkDurationSeconds)
        let updated = bridgeManager
            .readSessions(now: now, completedHoldSeconds: hold)
            .filter { preferences.isEnabled($0.agent) }
        if sessions != updated {
            sessions = updated
            refreshSessionGitStatuses(force: false)
        }
    }

    // MARK: - Hook Bridge Management

    public func refreshBridgeStatusFlags() {
        isClaudeBridgeInstalled = bridgeManager.isClaudeBridgeInstalled()
        isAntigravityBridgeInstalled = bridgeManager.isAntigravityBridgeInstalled()
    }

    @discardableResult
    public func installClaudeBridge() -> String {
        do {
            try bridgeManager.installClaudeBridge()
            refreshBridgeStatusFlags()
            Task { [weak self] in await self?.refreshAll() }
            return "Claude Hook & StatusLine kuruldu"
        } catch {
            return "Kurulum hatası: \(error.localizedDescription)"
        }
    }

    @discardableResult
    public func uninstallClaudeBridge() -> String {
        do {
            try bridgeManager.uninstallClaudeBridge()
            refreshBridgeStatusFlags()
            Task { [weak self] in await self?.refreshAll() }
            return "Claude köprüsü kaldırıldı"
        } catch {
            return "Kaldırma hatası: \(error.localizedDescription)"
        }
    }

    @discardableResult
    public func installAntigravityHooks() -> String {
        do {
            try bridgeManager.installAntigravityHooks()
            refreshBridgeStatusFlags()
            Task { [weak self] in await self?.refreshAll() }
            return "Antigravity Hook grubu kuruldu"
        } catch {
            return "Kurulum hatası: \(error.localizedDescription)"
        }
    }

    @discardableResult
    public func uninstallAntigravityHooks() -> String {
        do {
            try bridgeManager.uninstallAntigravityHooks()
            refreshBridgeStatusFlags()
            Task { [weak self] in await self?.refreshAll() }
            return "Antigravity Hook grubu kaldırıldı"
        } catch {
            return "Kaldırma hatası: \(error.localizedDescription)"
        }
    }

    // MARK: - Auth & Keychain

    public func enableClaudeKeychainAndRefresh() {
        preferences.claudeKeychainEnabled = true
        Task { [weak self] in
            await self?.refreshAll()
        }
    }

    public func hasAPIKey(for kind: AgentKind) -> Bool {
        keychainStore.hasAPIKey(for: kind)
    }

    @discardableResult
    public func saveAPIKey(_ key: String, for kind: AgentKind) -> Bool {
        let ok = keychainStore.saveAPIKey(key, for: kind)
        if ok {
            Task { [weak self] in
                await self?.refreshAll()
            }
        }
        return ok
    }

    @discardableResult
    public func deleteAPIKey(for kind: AgentKind) -> Bool {
        let ok = keychainStore.deleteAPIKey(for: kind)
        if ok {
            Task { [weak self] in
                await self?.refreshAll()
            }
        }
        return ok
    }

    // MARK: - Timers & Persistence

    private func startCacheWatcher() {
        cacheWatchTask?.cancel()
        cacheWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { break }
                let latest = self.bridgeManager.latestCacheModificationDate()
                let hasTransientPhase = self.providers.values.contains {
                    guard let phase = $0.liveActivity?.phase else { return false }
                    return phase != .idle
                } || self.sessions.contains { $0.phase != .idle }
                if latest != self.lastObservedCacheMtime || hasTransientPhase {
                    self.lastObservedCacheMtime = latest
                    self.refreshLocalActivityOnly()
                }
            }
        }
    }

    private func restartAutoRefreshTimer() {
        refreshLoopTask?.cancel()
        refreshLoopTask = nil
        let seconds = preferences.refreshIntervalSeconds
        guard seconds > 0 else { return }

        refreshLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { break }
                await self?.refreshAll()
            }
        }
    }

    private static func loadPreferences(from defaults: UserDefaults) -> AppPreferences {
        guard let data = defaults.data(forKey: preferencesKey),
              let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data) else {
            return AppPreferences()
        }
        return decoded
    }

    private func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            defaults.set(data, forKey: Self.preferencesKey)
        }
    }
}
