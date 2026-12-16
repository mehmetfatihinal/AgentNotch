import Foundation

/// In-memory session cache for Claude Keychain OAuth credentials to avoid repeated OS prompts.
actor ClaudeSessionTokenCache {
    static let shared = ClaudeSessionTokenCache()
    private var cachedCredentials: ClaudeProvider.OAuthCredentials?

    func get() -> ClaudeProvider.OAuthCredentials? {
        cachedCredentials
    }

    func set(_ credentials: ClaudeProvider.OAuthCredentials?) {
        cachedCredentials = credentials
    }

    func clear() {
        cachedCredentials = nil
    }
}

/// Usage provider for Anthropic Claude Code (official statusLine cache + hooks, Keychain OAuth, local JSONL stats, ~/.claude.json, optional API key).
public struct ClaudeProvider: UsageProvider {
    public let kind: AgentKind = .claude

    private let homeDirectory: URL
    private let session: URLSession
    private let bridgeManager: HookBridgeManager

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        session: URLSession = ProviderHelpers.makeSession(timeout: 15.0)
    ) {
        self.homeDirectory = homeDirectory
        self.session = session
        self.bridgeManager = HookBridgeManager(homeDirectory: homeDirectory)
    }

    public func fetch(preferences: AppPreferences, apiKey: String?) async -> ProviderState {
        let localScan = scanLocalUsage()
        let accountInfo = Self.readLocalAccountInfo(homeDirectory: homeDirectory)
        let hookActivity = bridgeManager.readActivity(for: "claude")

        // 1. Primary: Official Claude Code `statusLine` JSON cache (zero Keychain prompt!)
        let statusLineSnapshot = readStatusLineCache()
        let enrichedActivity = mergeActivity(hookActivity: hookActivity, statusLine: statusLineSnapshot)

        if let sl = statusLineSnapshot, !sl.quotas.isEmpty {
            let summaryWithModel = mergeModel(into: localScan.summary, preferredModel: sl.modelDisplayName)
            return ProviderState(
                kind: .claude,
                status: .connected,
                source: .statusLine,
                planName: accountInfo?.planName,
                accountLabel: accountInfo?.email,
                quotas: sl.quotas,
                tokens: summaryWithModel,
                creditsLabel: sl.creditsLabel,
                note: sl.note,
                canAuthorizeKeychain: false,
                liveActivity: enrichedActivity
            )
        }

        // 2. OAuth Quota Fetch (.credentials.json or opted-in Keychain)
        let claudeDir = homeDirectory.appendingPathComponent(".claude")
        let credentialsFile = claudeDir.appendingPathComponent(".credentials.json")
        let keychainService = "Claude Code-credentials"

        var resolvedCredentials: OAuthCredentials?
        var keychainFailureNote: String?
        var keychainCanAuthorize = false

        if !preferences.claudeKeychainEnabled {
            await ClaudeSessionTokenCache.shared.clear()
        }

        if FileManager.default.fileExists(atPath: credentialsFile.path),
           let data = try? Data(contentsOf: credentialsFile) {
            resolvedCredentials = Self.parseOAuthCredentials(from: data)
        } else if preferences.claudeKeychainEnabled {
            if let cached = await ClaudeSessionTokenCache.shared.get() {
                resolvedCredentials = cached
            } else {
                switch KeychainStore.readExternalKeychainPassword(service: keychainService) {
                case .found(let data):
                    if let parsed = Self.parseOAuthCredentials(from: data) {
                        resolvedCredentials = parsed
                        await ClaudeSessionTokenCache.shared.set(parsed)
                    } else {
                        keychainFailureNote = "Keychain verisi okunamadı — yerel loglar gösteriliyor"
                    }
                case .denied:
                    keychainCanAuthorize = true
                    keychainFailureNote = "Keychain izni reddedildi — tekrar denemek için OAuth Bağla'ya basın"
                case .notFound:
                    keychainFailureNote = "Keychain'de Claude OAuth kaydı bulunamadı"
                case .error(let code):
                    keychainCanAuthorize = true
                    keychainFailureNote = "Keychain erişim hatası (\(code)) — yerel loglar gösteriliyor"
                }
            }
        }

        if let credentials = resolvedCredentials {
            let planHint = credentials.planLabel ?? accountInfo?.planName
            do {
                let oauthResult = try await fetchOAuthUsage(
                    token: credentials.accessToken,
                    planHint: planHint
                )
                return ProviderState(
                    kind: .claude,
                    status: .connected,
                    source: .oauth,
                    planName: oauthResult.planName ?? planHint,
                    accountLabel: accountInfo?.email,
                    quotas: oauthResult.quotas,
                    tokens: localScan.summary,
                    creditsLabel: oauthResult.creditsLabel,
                    note: localScan.note,
                    canAuthorizeKeychain: false,
                    liveActivity: enrichedActivity
                )
            } catch let err as ProviderHTTPError where err.statusCode == 401 || err.statusCode == 403 {
                await ClaudeSessionTokenCache.shared.clear()
                return ProviderState(
                    kind: .claude,
                    status: .expired,
                    source: .localLogs,
                    planName: planHint,
                    accountLabel: accountInfo?.email,
                    tokens: localScan.summary,
                    note: "Claude OAuth süresi doldu — terminalde `claude` çalıştırın",
                    canAuthorizeKeychain: false,
                    liveActivity: enrichedActivity
                )
            } catch let err as ProviderHTTPError {
                return ProviderState(
                    kind: .claude,
                    status: localScan.summary != nil ? .connected : .error("HTTP \(err.statusCode)"),
                    source: localScan.summary != nil ? .localLogs : .unavailable,
                    planName: planHint,
                    accountLabel: accountInfo?.email,
                    tokens: localScan.summary,
                    note: "Claude OAuth HTTP \(err.statusCode) — yerel loglar gösteriliyor",
                    canAuthorizeKeychain: false,
                    liveActivity: enrichedActivity
                )
            } catch {
                return ProviderState(
                    kind: .claude,
                    status: localScan.summary != nil ? .connected : .error("Bağlantı hatası"),
                    source: localScan.summary != nil ? .localLogs : .unavailable,
                    planName: planHint,
                    accountLabel: accountInfo?.email,
                    tokens: localScan.summary,
                    note: "Claude OAuth erişilemedi — yerel loglar gösteriliyor",
                    canAuthorizeKeychain: false,
                    liveActivity: enrichedActivity
                )
            }
        }

        // 3. Optional Anthropic API key fallback
        if let apiKey, !apiKey.isEmpty {
            if let apiState = await checkAPIKey(apiKey, localSummary: localScan.summary, accountInfo: accountInfo, liveActivity: enrichedActivity) {
                return apiState
            }
        }

        let hasKeychainItem = KeychainStore.externalItemExists(service: keychainService)
        let hasLocalClaude = FileManager.default.fileExists(atPath: claudeDir.path)
        let bridgeInstalled = bridgeManager.isClaudeBridgeInstalled()

        if let keychainFailureNote {
            return ProviderState(
                kind: .claude,
                status: .connected,
                source: .localLogs,
                planName: accountInfo?.planName,
                accountLabel: accountInfo?.email,
                tokens: localScan.summary,
                note: keychainFailureNote,
                canAuthorizeKeychain: keychainCanAuthorize,
                liveActivity: enrichedActivity
            )
        }

        if localScan.summary != nil || hasLocalClaude || accountInfo != nil {
            let needsPrompt = hasKeychainItem && !preferences.claudeKeychainEnabled
            let note: String
            if bridgeInstalled {
                note = "Canlı Hook kurulu — Claude oturumunda ilk yanıttan sonra % dolacak"
            } else if needsPrompt {
                note = "Canlı % kotası için OAuth veya Hook bağlayın"
            } else {
                note = localScan.note ?? "Yerel Claude oturum logları"
            }
            return ProviderState(
                kind: .claude,
                status: .connected,
                source: bridgeInstalled ? .statusLine : .localLogs,
                planName: accountInfo?.planName,
                accountLabel: accountInfo?.email,
                tokens: localScan.summary,
                note: note,
                canAuthorizeKeychain: needsPrompt,
                liveActivity: enrichedActivity
            )
        }

        return ProviderState(
            kind: .claude,
            status: .needsAuth,
            source: .unavailable,
            note: "Claude Code oturumu bulunamadı",
            liveActivity: enrichedActivity
        )
    }

    // MARK: - Official Claude Code `statusLine` Cache Parsing

    public struct StatusLineSnapshot: Sendable, Equatable {
        public let quotas: [QuotaWindow]
        public let modelDisplayName: String?
        public let contextUsedPercent: Double?
        public let costUSD: Double?
        public let creditsLabel: String?
        public let note: String?
        public let capturedAt: Date?
    }

    private func readStatusLineCache(now: Date = Date()) -> StatusLineSnapshot? {
        let url = bridgeManager.claudeStatusCacheURL
        guard let data = try? Data(contentsOf: url) else { return nil }
        return Self.parseStatusLineJSON(data: data, now: now)
    }

    public static func parseStatusLineJSON(data: Data, now: Date = Date()) -> StatusLineSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let capturedAt: Date?
        if let epoch = root["_capturedAt"] as? Double {
            capturedAt = Date(timeIntervalSince1970: epoch)
        } else if let epochInt = root["_capturedAt"] as? Int {
            capturedAt = Date(timeIntervalSince1970: Double(epochInt))
        } else {
            capturedAt = nil
        }

        let modelDisplayName: String?
        if let modelObj = root["model"] as? [String: Any] {
            modelDisplayName = (modelObj["display_name"] as? String) ?? (modelObj["id"] as? String)
        } else {
            modelDisplayName = root["model"] as? String
        }

        let ctxObj = root["context_window"] as? [String: Any]
        let contextUsedPercent = (ctxObj?["used_percentage"] as? Double)
            ?? (ctxObj?["used_percentage"] as? Int).map(Double.init)

        let costObj = root["cost"] as? [String: Any]
        let costUSD = (costObj?["total_cost_usd"] as? Double)
            ?? (costObj?["total_cost_usd"] as? Int).map(Double.init)

        var quotas: [QuotaWindow] = []
        var creditsLabel: String?
        var note: String?

        if let rl = root["rate_limits"] as? [String: Any] {
            func parseWindow(_ key: String, id: String, label: String, minutes: Int) {
                guard let block = rl[key] as? [String: Any] else { return }
                let rawUsed = (block["used_percentage"] as? Double)
                    ?? (block["used_percentage"] as? Int).map(Double.init)
                guard var used = rawUsed else { return }

                let resetEpoch = (block["resets_at"] as? Double)
                    ?? (block["resets_at"] as? Int).map(Double.init)
                let resetDate = resetEpoch.map { Date(timeIntervalSince1970: $0) }
                if let resetDate, resetDate <= now {
                    used = 0
                    note = "Pencere sıfırlandı — yeni Claude yanıtı bekleniyor"
                }
                quotas.append(
                    QuotaWindow(
                        id: id,
                        label: label,
                        usedPercent: used,
                        resetsAt: resetDate,
                        windowMinutes: minutes
                    )
                )
            }

            parseWindow("five_hour", id: "claude-sl-5h", label: "5 Saatlik", minutes: 300)
            parseWindow("seven_day", id: "claude-sl-7d", label: "7 Günlük", minutes: 10080)

            if let spend = rl["spend_limit"] as? [String: Any],
               let usedUSD = (spend["used_usd"] as? Double) ?? (spend["used_usd"] as? Int).map(Double.init),
               let limitUSD = (spend["limit_usd"] as? Double) ?? (spend["limit_usd"] as? Int).map(Double.init),
               limitUSD > 0 {
                creditsLabel = String(format: "Limit: $%.2f / $%.0f", usedUSD, limitUSD)
            }
        }

        return StatusLineSnapshot(
            quotas: quotas,
            modelDisplayName: modelDisplayName,
            contextUsedPercent: contextUsedPercent,
            costUSD: costUSD,
            creditsLabel: creditsLabel,
            note: note,
            capturedAt: capturedAt
        )
    }

    private func mergeActivity(hookActivity: LiveActivity?, statusLine: StatusLineSnapshot?) -> LiveActivity? {
        let isStatusRecent: Bool
        if let cap = statusLine?.capturedAt {
            isStatusRecent = Date().timeIntervalSince(cap) <= 1800
        } else {
            isStatusRecent = false
        }
        let ctx = isStatusRecent ? statusLine?.contextUsedPercent : nil
        let cost = isStatusRecent ? statusLine?.costUSD : nil

        if let hook = hookActivity {
            return LiveActivity(
                phase: hook.phase,
                isRunning: hook.isRunning,
                label: hook.label,
                toolName: hook.toolName,
                contextUsedPercent: ctx,
                costUSD: cost,
                lastTurnTokens: hook.lastTurnTokens,
                lastTurnInputTokens: hook.lastTurnInputTokens,
                lastTurnOutputTokens: hook.lastTurnOutputTokens,
                lastTurnCacheReadTokens: hook.lastTurnCacheReadTokens,
                lastTurnDurationSeconds: hook.lastTurnDurationSeconds,
                updatedAt: hook.updatedAt
            )
        }
        if ctx != nil || (cost ?? 0) > 0, let cap = statusLine?.capturedAt {
            return LiveActivity(
                phase: .idle,
                isRunning: false,
                label: "Son oturum",
                contextUsedPercent: ctx,
                costUSD: cost,
                updatedAt: cap
            )
        }
        return nil
    }

    private func mergeModel(into summary: TokenSummary?, preferredModel: String?) -> TokenSummary? {
        guard let summary else { return nil }
        guard let preferredModel, !preferredModel.isEmpty else { return summary }
        return TokenSummary(
            inputTokens: summary.inputTokens,
            outputTokens: summary.outputTokens,
            cachedTokens: summary.cachedTokens,
            totalTokens: summary.totalTokens,
            activeModel: preferredModel,
            sessionCount: summary.sessionCount,
            windowLabel: summary.windowLabel
        )
    }

    // MARK: - Local Account Info (~/.claude.json)

    public struct LocalAccountInfo: Sendable, Equatable {
        public let email: String?
        public let planName: String?
    }

    public static func readLocalAccountInfo(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> LocalAccountInfo? {
        let claudeJSON = homeDirectory.appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: claudeJSON) else { return nil }
        return parseLocalAccountInfo(data: data)
    }

    public static func parseLocalAccountInfo(data: Data) -> LocalAccountInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauthAccount = root["oauthAccount"] as? [String: Any] else {
            return nil
        }

        let email = (oauthAccount["emailAddress"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let orgType = (oauthAccount["organizationType"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let planName: String?
        switch orgType {
        case "claude_pro": planName = "Pro"
        case "claude_max": planName = "Max"
        case "claude_team": planName = "Team"
        case "claude_enterprise": planName = "Enterprise"
        case .some(let other) where !other.isEmpty:
            planName = other.replacingOccurrences(of: "claude_", with: "").capitalized
        default:
            planName = nil
        }

        if (email?.isEmpty ?? true) && planName == nil {
            return nil
        }
        return LocalAccountInfo(
            email: (email?.isEmpty == false) ? email : nil,
            planName: planName
        )
    }

    // MARK: - OAuth Network

    public struct OAuthCredentials: Sendable, Equatable {
        public let accessToken: String
        public let planLabel: String?
    }

    public struct OAuthUsageResult: Sendable, Equatable {
        public let quotas: [QuotaWindow]
        public let planName: String?
        public let creditsLabel: String?
    }

    private struct ProviderHTTPError: Error {
        let statusCode: Int
    }

    public static func parseOAuthCredentials(from data: Data) -> OAuthCredentials? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let oauthObj = (root["claudeAiOauth"] as? [String: Any]) ?? root
        guard let token = oauthObj["accessToken"] as? String, !token.isEmpty else {
            return nil
        }
        let sub = (oauthObj["subscriptionType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let planLabel: String?
        if let sub, !sub.isEmpty {
            planLabel = sub.capitalized
        } else {
            planLabel = nil
        }
        return OAuthCredentials(accessToken: token, planLabel: planLabel)
    }

    private func fetchOAuthUsage(token: String, planHint: String?) async throws -> OAuthUsageResult {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("AgentNotch/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderHTTPError(statusCode: -1)
        }
        guard (200...299).contains(http.statusCode) else {
            throw ProviderHTTPError(statusCode: http.statusCode)
        }
        return Self.parseOAuthUsageJSON(data: data, planHint: planHint)
    }

    public static func parseOAuthUsageJSON(data: Data, planHint: String? = nil) -> OAuthUsageResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return OAuthUsageResult(quotas: [], planName: planHint, creditsLabel: nil)
        }

        var quotas: [QuotaWindow] = []

        func extractWindow(_ key: String, id: String, label: String, minutes: Int) {
            guard let block = json[key] as? [String: Any],
                  let util = block["utilization"] as? Double else {
                return
            }
            let resetsAt = ProviderHelpers.parseISO8601Date(block["resets_at"] as? String)
            quotas.append(
                QuotaWindow(
                    id: id,
                    label: label,
                    usedPercent: util,
                    resetsAt: resetsAt,
                    windowMinutes: minutes
                )
            )
        }

        extractWindow("five_hour", id: "claude-5h", label: "5 Saatlik", minutes: 300)
        extractWindow("seven_day", id: "claude-7d", label: "7 Günlük", minutes: 10080)
        extractWindow("seven_day_sonnet", id: "claude-7d-sonnet", label: "Sonnet (7g)", minutes: 10080)
        extractWindow("seven_day_opus", id: "claude-7d-opus", label: "Opus (7g)", minutes: 10080)

        var creditsLabel: String?
        if let extra = json["extra_usage"] as? [String: Any],
           let isEnabled = extra["is_enabled"] as? Bool,
           isEnabled {
            if let used = extra["used_credits"] as? Double,
               let limit = extra["monthly_limit"] as? Double,
               limit > 0 {
                creditsLabel = String(format: "Ek: $%.2f / $%.0f", used / 100.0, limit / 100.0)
            } else {
                creditsLabel = "Ek kullanım açık"
            }
        }

        return OAuthUsageResult(quotas: quotas, planName: planHint, creditsLabel: creditsLabel)
    }

    // MARK: - Optional API Key

    private func checkAPIKey(
        _ apiKey: String,
        localSummary: TokenSummary?,
        accountInfo: LocalAccountInfo?,
        liveActivity: LiveActivity?
    ) async -> ProviderState? {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models")!)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 401 || http.statusCode == 403 {
                return ProviderState(
                    kind: .claude,
                    status: .error("Anthropic API anahtarı geçersiz"),
                    source: .apiKey,
                    planName: accountInfo?.planName,
                    accountLabel: accountInfo?.email,
                    tokens: localSummary,
                    note: "Ayarlar'dan API anahtarını kontrol edin",
                    liveActivity: liveActivity
                )
            }
            guard (200...299).contains(http.statusCode) else { return nil }

            var quotas: [QuotaWindow] = []
            if let reqRemStr = http.value(forHTTPHeaderField: "anthropic-ratelimit-requests-remaining"),
               let reqLimStr = http.value(forHTTPHeaderField: "anthropic-ratelimit-requests-limit"),
               let rem = Double(reqRemStr), let lim = Double(reqLimStr), lim > 0 {
                let usedPct = ((lim - rem) / lim) * 100.0
                let resetDate = ProviderHelpers.parseISO8601Date(
                    http.value(forHTTPHeaderField: "anthropic-ratelimit-requests-reset")
                )
                quotas.append(QuotaWindow(id: "anthropic-rpm", label: "API İstek", usedPercent: usedPct, resetsAt: resetDate))
            }

            if let tokRemStr = http.value(forHTTPHeaderField: "anthropic-ratelimit-tokens-remaining"),
               let tokLimStr = http.value(forHTTPHeaderField: "anthropic-ratelimit-tokens-limit"),
               let rem = Double(tokRemStr), let lim = Double(tokLimStr), lim > 0 {
                let usedPct = ((lim - rem) / lim) * 100.0
                let resetDate = ProviderHelpers.parseISO8601Date(
                    http.value(forHTTPHeaderField: "anthropic-ratelimit-tokens-reset")
                )
                quotas.append(QuotaWindow(id: "anthropic-tpm", label: "API Token", usedPercent: usedPct, resetsAt: resetDate))
            }

            return ProviderState(
                kind: .claude,
                status: .connected,
                source: .apiKey,
                planName: "API",
                accountLabel: accountInfo?.email,
                quotas: quotas,
                tokens: localSummary,
                note: quotas.isEmpty ? "Anthropic API bağlı (kullandıkça öde)" : nil,
                liveActivity: liveActivity
            )
        } catch {
            return nil
        }
    }

    // MARK: - Local JSONL & stats-cache Scanner

    public struct LocalScanResult: Sendable {
        public let summary: TokenSummary?
        public let note: String?
    }

    public func scanLocalUsage(now: Date = Date()) -> LocalScanResult {
        let claudeDir = homeDirectory.appendingPathComponent(".claude")
        let projectsDir = claudeDir.appendingPathComponent("projects")
        let fm = FileManager.default

        var input5h = 0
        var output5h = 0
        var cached5h = 0
        var total24h = 0
        var total7d = 0
        var latestModel: String?
        var latestDate: Date = .distantPast
        var activeSessions = 0

        let cutoff7d = now.addingTimeInterval(-7 * 24 * 3600)
        let cutoff24h = now.addingTimeInterval(-24 * 3600)
        let cutoff5h = now.addingTimeInterval(-5 * 3600)

        if let enumerator = fm.enumerator(
            at: projectsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension == "jsonl" else { continue }
                let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard values?.isRegularFile == true else { continue }
                if let mtime = values?.contentModificationDate, mtime < cutoff7d {
                    continue
                }
                activeSessions += 1
                Self.accumulateJSONLFile(
                    at: fileURL,
                    cutoff5h: cutoff5h,
                    cutoff24h: cutoff24h,
                    cutoff7d: cutoff7d,
                    input5h: &input5h,
                    output5h: &output5h,
                    cached5h: &cached5h,
                    total24h: &total24h,
                    total7d: &total7d,
                    latestModel: &latestModel,
                    latestDate: &latestDate
                )
            }
        }

        if total24h > 0 || (input5h + output5h + cached5h) > 0 {
            let summary = TokenSummary(
                inputTokens: input5h,
                outputTokens: output5h,
                cachedTokens: cached5h,
                totalTokens: total24h > 0 ? total24h : (input5h + output5h + cached5h),
                activeModel: latestModel,
                sessionCount: activeSessions,
                windowLabel: total24h > 0 ? "24s" : "5s"
            )
            return LocalScanResult(summary: summary, note: nil)
        }

        if total7d > 0 {
            let summary = TokenSummary(
                inputTokens: 0,
                outputTokens: 0,
                cachedTokens: 0,
                totalTokens: total7d,
                activeModel: latestModel,
                sessionCount: activeSessions,
                windowLabel: "7 gün"
            )
            return LocalScanResult(summary: summary, note: nil)
        }

        let statsURL = claudeDir.appendingPathComponent("stats-cache.json")
        if let data = try? Data(contentsOf: statsURL),
           let fallback = Self.parseStatsCache(data: data) {
            return LocalScanResult(summary: fallback, note: "Önbellek istatistikleri")
        }

        return LocalScanResult(summary: nil, note: nil)
    }

    public static func accumulateJSONLFile(
        at url: URL,
        cutoff5h: Date,
        cutoff24h: Date,
        cutoff7d: Date? = nil,
        input5h: inout Int,
        output5h: inout Int,
        cached5h: inout Int,
        total24h: inout Int,
        total7d: inout Int,
        latestModel: inout String?,
        latestDate: inout Date
    ) {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return }
        let effective7d = cutoff7d ?? cutoff24h.addingTimeInterval(-6 * 24 * 3600)

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard line.contains("\"usage\""),
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let message = obj["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else {
                continue
            }

            let ts = ProviderHelpers.parseISO8601Date(obj["timestamp"] as? String) ?? .distantPast
            let inp = (usage["input_tokens"] as? Int) ?? 0
            let out = (usage["output_tokens"] as? Int) ?? 0
            let cacheRead = (usage["cache_read_input_tokens"] as? Int) ?? 0
            let cacheCreate = (usage["cache_creation_input_tokens"] as? Int) ?? 0
            let lineTotal = inp + out + cacheRead + cacheCreate

            if ts >= effective7d {
                total7d += lineTotal
            }
            if ts >= cutoff24h {
                total24h += lineTotal
            }
            if ts >= cutoff5h {
                input5h += inp
                output5h += out
                cached5h += cacheRead + cacheCreate
            }
            if ts > latestDate, let model = message["model"] as? String, !model.isEmpty {
                latestDate = ts
                latestModel = model
            }
        }
    }

    public static func parseStatsCache(data: Data) -> TokenSummary? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let modelUsage = json["modelUsage"] as? [String: Any] else {
            return nil
        }

        var inp = 0
        var out = 0
        var cached = 0
        var topModel: String?
        var topModelSum = -1

        for (model, rawVal) in modelUsage {
            guard let stats = rawVal as? [String: Any] else { continue }
            let mIn = (stats["inputTokens"] as? Int) ?? 0
            let mOut = (stats["outputTokens"] as? Int) ?? 0
            let mCache = ((stats["cacheReadInputTokens"] as? Int) ?? 0) + ((stats["cacheCreationInputTokens"] as? Int) ?? 0)
            inp += mIn
            out += mOut
            cached += mCache
            if (mIn + mOut) > topModelSum {
                topModelSum = mIn + mOut
                topModel = model
            }
        }

        let sessions = json["totalSessions"] as? Int
        return TokenSummary(
            inputTokens: inp,
            outputTokens: out,
            cachedTokens: cached,
            totalTokens: inp + out + cached,
            activeModel: topModel,
            sessionCount: sessions,
            windowLabel: "Toplam"
        )
    }
}
