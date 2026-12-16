import Foundation

/// Usage provider for OpenAI Codex CLI (ChatGPT wham/usage OAuth endpoint + local session rollouts + optional API key).
public struct CodexProvider: UsageProvider {
    public let kind: AgentKind = .codex

    private let homeDirectory: URL
    private let session: URLSession

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        session: URLSession = ProviderHelpers.makeSession(timeout: 15.0)
    ) {
        self.homeDirectory = homeDirectory
        self.session = session
    }

    public func fetch(preferences: AppPreferences, apiKey: String?) async -> ProviderState {
        let localResult = scanLatestRolloutWithActivity()
        let localSnapshot = localResult.snapshot
        let liveActivity = localResult.activity
        let authURL = homeDirectory.appendingPathComponent(".codex/auth.json")

        if let authData = try? Data(contentsOf: authURL),
           let auth = Self.parseAuthJSON(data: authData) {
            do {
                let remote = try await fetchWhamUsage(accessToken: auth.accessToken, accountId: auth.accountId)
                return ProviderState(
                    kind: .codex,
                    status: .connected,
                    source: .oauth,
                    planName: remote.planName ?? localSnapshot?.planName,
                    quotas: remote.quotas,
                    tokens: localSnapshot?.tokens,
                    creditsLabel: remote.creditsLabel ?? localSnapshot?.creditsLabel,
                    note: remote.note,
                    liveActivity: liveActivity
                )
            } catch let err as CodexHTTPError where err.statusCode == 401 || err.statusCode == 403 {
                if let local = localSnapshot {
                    return ProviderState(
                        kind: .codex,
                        status: .expired,
                        source: .localLogs,
                        planName: local.planName,
                        quotas: local.quotas,
                        tokens: local.tokens,
                        creditsLabel: local.creditsLabel,
                        note: "OAuth süresi dolmuş — terminalde `codex` ile giriş yapın",
                        liveActivity: liveActivity
                    )
                }
                return ProviderState(
                    kind: .codex,
                    status: .expired,
                    source: .unavailable,
                    note: "OAuth süresi dolmuş — terminalde `codex` ile giriş yapın",
                    liveActivity: liveActivity
                )
            } catch {
                if let local = localSnapshot {
                    return ProviderState(
                        kind: .codex,
                        status: .connected,
                        source: .localLogs,
                        planName: local.planName,
                        quotas: local.quotas,
                        tokens: local.tokens,
                        creditsLabel: local.creditsLabel,
                        note: local.note ?? "Canlı API zaman aşımı — son oturum verisi",
                        liveActivity: liveActivity
                    )
                }
            }
        }

        if let local = localSnapshot {
            return ProviderState(
                kind: .codex,
                status: .connected,
                source: .localLogs,
                planName: local.planName,
                quotas: local.quotas,
                tokens: local.tokens,
                creditsLabel: local.creditsLabel,
                note: local.note,
                liveActivity: liveActivity
            )
        }

        if let apiKey, !apiKey.isEmpty {
            if let apiState = await checkOpenAIKey(apiKey) {
                return apiState
            }
        }

        return ProviderState(
            kind: .codex,
            status: .needsAuth,
            source: .unavailable,
            note: "Codex oturumu bulunamadı — `codex` çalıştırın"
        )
    }

    // MARK: - Auth & OAuth Endpoint

    public struct CodexAuth: Sendable, Equatable {
        public let accessToken: String
        public let accountId: String?
    }

    public struct CodexUsageSnapshot: Sendable, Equatable {
        public let quotas: [QuotaWindow]
        public let planName: String?
        public let creditsLabel: String?
        public let tokens: TokenSummary?
        public let note: String?
    }

    private struct CodexHTTPError: Error {
        let statusCode: Int
    }

    public static func parseAuthJSON(data: Data) -> CodexAuth? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String,
              !access.isEmpty else {
            return nil
        }
        let accountId = tokens["account_id"] as? String
        return CodexAuth(accessToken: access, accountId: accountId)
    }

    private func fetchWhamUsage(accessToken: String, accountId: String?) async throws -> CodexUsageSnapshot {
        var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let accountId, !accountId.isEmpty {
            request.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("codex-cli", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CodexHTTPError(statusCode: -1)
        }
        guard (200...299).contains(http.statusCode) else {
            throw CodexHTTPError(statusCode: http.statusCode)
        }
        return Self.parseWhamUsageJSON(data: data)
    }

    public static func parseWhamUsageJSON(data: Data, now: Date = Date()) -> CodexUsageSnapshot {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return CodexUsageSnapshot(quotas: [], planName: nil, creditsLabel: nil, tokens: nil, note: nil)
        }

        let planRaw = json["plan_type"] as? String
        let planName = planRaw.map { $0.capitalized }

        var quotas: [QuotaWindow] = []
        var note: String?

        if let rateLimit = json["rate_limit"] as? [String: Any] {
            if let primary = rateLimit["primary_window"] as? [String: Any] {
                let windowSec = (primary["limit_window_seconds"] as? Int) ?? 18000
                let resetEpoch = primary["reset_at"] as? Double ?? (primary["reset_at"] as? Int).map(Double.init)
                let resetDate = resetEpoch.map { Date(timeIntervalSince1970: $0) }
                var used = (primary["used_percent"] as? Double) ?? Double((primary["used_percent"] as? Int) ?? 0)
                if let resetDate, resetDate <= now {
                    used = 0
                    note = "Pencere sıfırlandı — yeni oturum bekleniyor"
                } else if used >= 100, note == nil {
                    note = "Dönemlik limit doldu (canlı OAuth)"
                }
                quotas.append(
                    QuotaWindow(
                        id: "codex-primary",
                        label: windowLabel(forMinutes: max(1, windowSec / 60)),
                        usedPercent: used,
                        resetsAt: resetDate,
                        windowMinutes: windowSec / 60
                    )
                )
            }
            if let secondary = rateLimit["secondary_window"] as? [String: Any] {
                let windowSec = (secondary["limit_window_seconds"] as? Int) ?? 604800
                let resetEpoch = secondary["reset_at"] as? Double ?? (secondary["reset_at"] as? Int).map(Double.init)
                let resetDate = resetEpoch.map { Date(timeIntervalSince1970: $0) }
                var used = (secondary["used_percent"] as? Double) ?? Double((secondary["used_percent"] as? Int) ?? 0)
                if let resetDate, resetDate <= now {
                    used = 0
                }
                quotas.append(
                    QuotaWindow(
                        id: "codex-secondary",
                        label: windowLabel(forMinutes: max(1, windowSec / 60)),
                        usedPercent: used,
                        resetsAt: resetDate,
                        windowMinutes: windowSec / 60
                    )
                )
            }
        }

        let creditsLabel = formatCredits(json["credits"] as? [String: Any])
        return CodexUsageSnapshot(
            quotas: quotas,
            planName: planName,
            creditsLabel: creditsLabel,
            tokens: nil,
            note: note
        )
    }

    // MARK: - Local Rollout Scanner

    public func scanLatestRollout(now: Date = Date()) -> CodexUsageSnapshot? {
        scanLatestRolloutWithActivity(now: now).snapshot
    }

    public func scanLatestRolloutWithActivity(now: Date = Date()) -> (snapshot: CodexUsageSnapshot?, activity: LiveActivity?) {
        let sessionsDir = homeDirectory.appendingPathComponent(".codex/sessions")
        let fm = FileManager.default
        guard fm.fileExists(atPath: sessionsDir.path) else { return (nil, nil) }

        var candidates: [(url: URL, mtime: Date)] = []
        if let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                guard url.pathExtension == "jsonl" else { continue }
                let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard vals?.isRegularFile == true else { continue }
                candidates.append((url, vals?.contentModificationDate ?? .distantPast))
            }
        }

        candidates.sort { $0.mtime > $1.mtime }
        var liveActivity: LiveActivity?
        if let newest = candidates.first, now.timeIntervalSince(newest.mtime) <= 90 {
            liveActivity = LiveActivity(phase: .thinking, isRunning: true, label: "Düşünüyor...", updatedAt: newest.mtime)
        }

        for candidate in candidates.prefix(5) {
            if let data = try? Data(contentsOf: candidate.url),
               let parsed = Self.parseRolloutJSONL(data: data, now: now) {
                return (parsed, liveActivity)
            }
        }
        return (nil, liveActivity)
    }

    public static func parseRolloutJSONL(data: Data, now: Date = Date()) -> CodexUsageSnapshot? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)

        var latestPayload: [String: Any]?
        var modelName: String?

        for line in lines.reversed() {
            if latestPayload == nil, line.contains("\"token_count\""),
               let lineData = line.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
               let payload = obj["payload"] as? [String: Any],
               (payload["type"] as? String) == "token_count" {
                latestPayload = payload
            }
            if modelName == nil, line.contains("\"turn_context\""),
               let lineData = line.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
               let payload = obj["payload"] as? [String: Any],
               let model = payload["model"] as? String {
                modelName = model
            }
            if latestPayload != nil && modelName != nil {
                break
            }
        }

        guard let payload = latestPayload else { return nil }

        var tokenSummary: TokenSummary?
        if let info = payload["info"] as? [String: Any],
           let total = info["total_token_usage"] as? [String: Any] {
            let inp = (total["input_tokens"] as? Int) ?? 0
            let out = (total["output_tokens"] as? Int) ?? 0
            let cached = (total["cached_input_tokens"] as? Int) ?? 0
            let sum = (total["total_tokens"] as? Int) ?? (inp + out)
            tokenSummary = TokenSummary(
                inputTokens: inp,
                outputTokens: out,
                cachedTokens: cached,
                totalTokens: sum,
                activeModel: modelName,
                windowLabel: "Son oturum"
            )
        }

        var quotas: [QuotaWindow] = []
        var planName: String?
        var creditsLabel: String?
        var note: String?

        if let limits = payload["rate_limits"] as? [String: Any] {
            if let planRaw = limits["plan_type"] as? String {
                planName = planRaw.capitalized
            }
            creditsLabel = formatCredits(limits["credits"] as? [String: Any])

            if let primary = limits["primary"] as? [String: Any] {
                let mins = (primary["window_minutes"] as? Int) ?? 300
                let resetEpoch = primary["resets_at"] as? Double ?? (primary["resets_at"] as? Int).map(Double.init)
                let resetDate = resetEpoch.map { Date(timeIntervalSince1970: $0) }
                var used = (primary["used_percent"] as? Double) ?? Double((primary["used_percent"] as? Int) ?? 0)
                if let resetDate, resetDate <= now {
                    used = 0
                    note = "Pencere sıfırlandı — yeni oturum bekleniyor"
                } else if used >= 100, note == nil {
                    note = "Dönemlik limit doldu (canlı OAuth)"
                }
                quotas.append(
                    QuotaWindow(
                        id: "codex-primary",
                        label: windowLabel(forMinutes: mins),
                        usedPercent: used,
                        resetsAt: resetDate,
                        windowMinutes: mins
                    )
                )
            }

            if let secondary = limits["secondary"] as? [String: Any] {
                let mins = (secondary["window_minutes"] as? Int) ?? 10080
                let resetEpoch = secondary["resets_at"] as? Double ?? (secondary["resets_at"] as? Int).map(Double.init)
                let resetDate = resetEpoch.map { Date(timeIntervalSince1970: $0) }
                var used = (secondary["used_percent"] as? Double) ?? Double((secondary["used_percent"] as? Int) ?? 0)
                if let resetDate, resetDate <= now {
                    used = 0
                }
                quotas.append(
                    QuotaWindow(
                        id: "codex-secondary",
                        label: windowLabel(forMinutes: mins),
                        usedPercent: used,
                        resetsAt: resetDate,
                        windowMinutes: mins
                    )
                )
            }
        }

        return CodexUsageSnapshot(
            quotas: quotas,
            planName: planName,
            creditsLabel: creditsLabel,
            tokens: tokenSummary,
            note: note
        )
    }

    // MARK: - Optional OpenAI API Key

    private func checkOpenAIKey(_ apiKey: String) async -> ProviderState? {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 401 || http.statusCode == 403 {
                return ProviderState(
                    kind: .codex,
                    status: .error("OpenAI API anahtarı geçersiz"),
                    source: .apiKey,
                    note: "Ayarlar'dan API anahtarını kontrol edin"
                )
            }
            guard (200...299).contains(http.statusCode) else { return nil }

            var quotas: [QuotaWindow] = []
            if let remStr = http.value(forHTTPHeaderField: "x-ratelimit-remaining-requests"),
               let limStr = http.value(forHTTPHeaderField: "x-ratelimit-limit-requests"),
               let rem = Double(remStr), let lim = Double(limStr), lim > 0 {
                let used = ((lim - rem) / lim) * 100.0
                quotas.append(QuotaWindow(id: "openai-rpm", label: "API İstek", usedPercent: used))
            }

            return ProviderState(
                kind: .codex,
                status: .connected,
                source: .apiKey,
                planName: "API",
                quotas: quotas,
                note: quotas.isEmpty ? "OpenAI API bağlı" : nil
            )
        } catch {
            return nil
        }
    }

    // MARK: - Formatting Helpers

    private static func windowLabel(forMinutes minutes: Int) -> String {
        if minutes >= 40000 {
            return "30 Günlük"
        }
        if minutes >= 9000 {
            return "7 Günlük"
        }
        if minutes >= 1400 {
            return "\(minutes / 1440) Günlük"
        }
        if minutes >= 60 {
            return "\(minutes / 60) Saatlik"
        }
        return "\(minutes) Dakikalık"
    }

    private static func formatCredits(_ credits: [String: Any]?) -> String? {
        guard let credits else { return nil }
        if (credits["unlimited"] as? Bool) == true {
            return "Sınırsız kredi"
        }
        if (credits["has_credits"] as? Bool) == true,
           let bal = credits["balance"] as? Double {
            return String(format: "Bakiye: $%.2f", bal)
        }
        return nil
    }
}
