import Foundation

/// Usage provider for Google Antigravity (`agy usage --json` + hooks) and Gemini CLI (OAuth + optional API key).
public struct GeminiProvider: UsageProvider {
    public let kind: AgentKind = .gemini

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
        let accountEmail = readActiveAccountEmail()
        let localTokens = scanLocalChats()
        let agyActivityText = scanAntigravityActivity()
        let liveActivity = bridgeManager.readActivity(for: "antigravity")

        // 1. Primary: Official documented Antigravity CLI `agy usage --json` (v1.5.22+)
        if let agyPath = Self.resolveAgyExecutable(homeDirectory: homeDirectory) {
            if let agyData = await Self.runAgyUsageJSON(executable: agyPath),
               let parsed = Self.parseAgyUsageJSON(data: agyData),
               !parsed.quotas.isEmpty {
                let note = agyActivityText.map { "Agy: \($0)" }
                return ProviderState(
                    kind: .gemini,
                    status: .connected,
                    source: .cli,
                    planName: "Antigravity",
                    accountLabel: accountEmail,
                    quotas: parsed.quotas,
                    tokens: localTokens,
                    note: note,
                    liveActivity: liveActivity
                )
            }
        }

        // 2. Fallback: Gemini CLI OAuth Cloud Code Assist quota
        let oauthURL = homeDirectory.appendingPathComponent(".gemini/oauth_creds.json")
        let agySuffix = agyActivityText.map { " · Agy: \($0)" } ?? ""

        if let oauthData = try? Data(contentsOf: oauthURL),
           let creds = Self.parseOAuthCreds(data: oauthData) {
            if let expiry = creds.expiryDate, expiry <= Date() {
                if let apiKey, !apiKey.isEmpty,
                   let apiState = await checkAPIKey(apiKey, accountEmail: accountEmail, localTokens: localTokens, liveActivity: liveActivity) {
                    return apiState
                }
                return ProviderState(
                    kind: .gemini,
                    status: .expired,
                    source: localTokens != nil ? .localLogs : .unavailable,
                    accountLabel: accountEmail,
                    tokens: localTokens,
                    note: "Gemini CLI OAuth süresi doldu — 'Gemini Aç' ile yenileyin\(agySuffix)",
                    liveActivity: liveActivity
                )
            }

            do {
                let assist = try await loadCodeAssist(accessToken: creds.accessToken)
                let quotaData = try await retrieveUserQuota(
                    accessToken: creds.accessToken,
                    projectId: assist.projectId
                )
                let quotas = Self.parseQuotaBuckets(data: quotaData)
                return ProviderState(
                    kind: .gemini,
                    status: .connected,
                    source: .oauth,
                    planName: assist.tierName,
                    accountLabel: accountEmail,
                    quotas: quotas,
                    tokens: localTokens,
                    note: agyActivityText.map { "Agy: \($0)" },
                    liveActivity: liveActivity
                )
            } catch let err as GeminiHTTPError where err.statusCode == 401 || err.statusCode == 403 {
                if let apiKey, !apiKey.isEmpty,
                   let apiState = await checkAPIKey(apiKey, accountEmail: accountEmail, localTokens: localTokens, liveActivity: liveActivity) {
                    return apiState
                }
                return ProviderState(
                    kind: .gemini,
                    status: .expired,
                    source: .unavailable,
                    accountLabel: accountEmail,
                    tokens: localTokens,
                    note: "Gemini CLI OAuth süresi doldu — 'Gemini Aç' ile yenileyin\(agySuffix)",
                    liveActivity: liveActivity
                )
            } catch {
                if let apiKey, !apiKey.isEmpty,
                   let apiState = await checkAPIKey(apiKey, accountEmail: accountEmail, localTokens: localTokens, liveActivity: liveActivity) {
                    return apiState
                }
                return ProviderState(
                    kind: .gemini,
                    status: .error("Kota sorgulanamadı"),
                    source: accountEmail != nil ? .localLogs : .unavailable,
                    accountLabel: accountEmail,
                    tokens: localTokens,
                    note: "Gemini servisine ulaşılamadı\(agySuffix)",
                    liveActivity: liveActivity
                )
            }
        }

        // 3. Optional Gemini Developer API Key
        if let apiKey, !apiKey.isEmpty {
            if let apiState = await checkAPIKey(apiKey, accountEmail: accountEmail, localTokens: localTokens, liveActivity: liveActivity) {
                return apiState
            }
        }

        if accountEmail != nil || localTokens != nil || agyActivityText != nil {
            return ProviderState(
                kind: .gemini,
                status: .needsAuth,
                source: .localLogs,
                accountLabel: accountEmail,
                tokens: localTokens,
                note: "OAuth bulunamadı — `agy` veya `gemini` ile giriş yapın\(agySuffix)",
                liveActivity: liveActivity
            )
        }

        return ProviderState(
            kind: .gemini,
            status: .needsAuth,
            source: .unavailable,
            note: "Antigravity / Gemini CLI oturumu bulunamadı",
            liveActivity: liveActivity
        )
    }

    // MARK: - Official Antigravity `agy usage --json`

    public struct AgyUsageResult: Sendable, Equatable {
        public let quotas: [QuotaWindow]
    }

    public static func resolveAgyExecutable(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let candidates = [
            homeDirectory.appendingPathComponent(".local/bin/agy"),
            URL(fileURLWithPath: "/opt/homebrew/bin/agy"),
            URL(fileURLWithPath: "/usr/local/bin/agy")
        ]
        let fm = FileManager.default
        for candidate in candidates {
            if fm.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private static func runAgyUsageJSON(executable: URL) async -> Data? {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = executable
            process.arguments = ["usage", "--json"]

            // Ensure standard PATH entries exist when launched from GUI .app bundle
            var env = ProcessInfo.processInfo.environment
            let existingPath = env["PATH"] ?? ""
            let extraPaths = [
                executable.deletingLastPathComponent().path,
                "/opt/homebrew/bin",
                "/usr/local/bin",
                "/usr/bin",
                "/bin"
            ]
            env["PATH"] = (extraPaths + [existingPath]).filter { !$0.isEmpty }.joined(separator: ":")
            process.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            process.standardInput = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                return nil
            }

            let timeoutTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timeoutTimer.schedule(deadline: .now() + .seconds(10))
            timeoutTimer.setEventHandler {
                if process.isRunning {
                    process.terminate()
                }
            }
            timeoutTimer.resume()

            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            timeoutTimer.cancel()

            guard process.terminationStatus == 0, !data.isEmpty else {
                return nil
            }
            return data
        }.value
    }

    public static func parseAgyUsageJSON(data: Data, now: Date = Date()) -> AgyUsageResult? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            return nil
        }

        var quotas: [QuotaWindow] = []

        for group in groups {
            let groupName = (group["name"] as? String) ?? ""
            let lowerGroup = groupName.lowercased()
            let groupPrefix: String
            if lowerGroup.contains("gemini") {
                groupPrefix = "Gemini"
            } else if lowerGroup.contains("claude") || lowerGroup.contains("gpt") {
                groupPrefix = "Claude/GPT"
            } else {
                groupPrefix = groupName.isEmpty ? "Model" : groupName
            }

            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }

            // Show 5h before weekly within each group for immediate scannability
            let sortedBuckets = buckets.sorted { lhs, rhs in
                let lw = (lhs["window"] as? String) ?? ""
                let rw = (rhs["window"] as? String) ?? ""
                if lw == rw { return false }
                return lw == "5h"
            }

            for bucket in sortedBuckets {
                let id = (bucket["id"] as? String) ?? UUID().uuidString
                let windowStr = ((bucket["window"] as? String) ?? "").lowercased()
                let remaining: Double
                if let d = bucket["remaining_fraction"] as? Double {
                    remaining = d
                } else if let i = bucket["remaining_fraction"] as? Int {
                    remaining = Double(i)
                } else {
                    continue
                }

                let resetDate = ProviderHelpers.parseISO8601Date(bucket["reset_time"] as? String)
                let windowLabel: String
                let windowMinutes: Int?
                if windowStr == "5h" {
                    windowLabel = "\(groupPrefix) (5 Saatlik)"
                    windowMinutes = 300
                } else if windowStr == "weekly" {
                    windowLabel = "\(groupPrefix) (Haftalık)"
                    windowMinutes = 10080
                } else {
                    windowLabel = "\(groupPrefix) (\(windowStr))"
                    windowMinutes = nil
                }

                let clampedRemaining = max(0.0, min(1.0, remaining))
                var usedPercent = (1.0 - clampedRemaining) * 100.0
                if let resetDate, resetDate <= now {
                    usedPercent = 0
                }

                quotas.append(
                    QuotaWindow(
                        id: "agy-\(id)",
                        label: windowLabel,
                        usedPercent: usedPercent,
                        resetsAt: resetDate,
                        windowMinutes: windowMinutes
                    )
                )
            }
        }

        return AgyUsageResult(quotas: quotas)
    }

    // MARK: - OAuth Credentials & Cloud Code Assist

    public struct OAuthCreds: Sendable, Equatable {
        public let accessToken: String
        public let expiryDate: Date?
    }

    public struct CodeAssistInfo: Sendable, Equatable {
        public let projectId: String?
        public let tierName: String?
    }

    private struct GeminiHTTPError: Error {
        let statusCode: Int
    }

    public static func parseOAuthCreds(data: Data) -> OAuthCreds? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = root["access_token"] as? String,
              !token.isEmpty else {
            return nil
        }
        var expiry: Date?
        if let ms = root["expiry_date"] as? Double {
            expiry = Date(timeIntervalSince1970: ms / 1000.0)
        } else if let msInt = root["expiry_date"] as? Int {
            expiry = Date(timeIntervalSince1970: Double(msInt) / 1000.0)
        }
        return OAuthCreds(accessToken: token, expiryDate: expiry)
    }

    private func loadCodeAssist(accessToken: String) async throws -> CodeAssistInfo {
        var request = URLRequest(url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "metadata": [
                "ideType": "GEMINI_CLI",
                "platform": "MACOS"
            ]
        ])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GeminiHTTPError(statusCode: -1)
        }
        guard (200...299).contains(http.statusCode) else {
            throw GeminiHTTPError(statusCode: http.statusCode)
        }
        return Self.parseLoadCodeAssistJSON(data: data)
    }

    public static func parseLoadCodeAssistJSON(data: Data) -> CodeAssistInfo {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return CodeAssistInfo(projectId: nil, tierName: nil)
        }
        let projectId = json["cloudaicompanionProject"] as? String
        let paidTier = (json["paidTier"] as? [String: Any])?["name"] as? String
        let currentTier = (json["currentTier"] as? [String: Any])?["name"] as? String
        let rawTier = paidTier ?? currentTier
        let cleanedTier = rawTier?.replacingOccurrences(of: "Gemini Code Assist ", with: "")
        return CodeAssistInfo(projectId: projectId, tierName: cleanedTier)
    }

    private func retrieveUserQuota(accessToken: String, projectId: String?) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [:]
        if let projectId, !projectId.isEmpty {
            body["project"] = projectId
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GeminiHTTPError(statusCode: -1)
        }
        guard (200...299).contains(http.statusCode) else {
            throw GeminiHTTPError(statusCode: http.statusCode)
        }
        return data
    }

    public static func parseQuotaBuckets(data: Data) -> [QuotaWindow] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let buckets = json["buckets"] as? [[String: Any]] else {
            return []
        }

        struct BucketEntry {
            let label: String
            let remainingFraction: Double
            let resetDate: Date?
        }

        var grouped: [String: BucketEntry] = [:]
        var order: [String] = []

        for bucket in buckets {
            guard let modelId = bucket["modelId"] as? String else { continue }
            let remaining: Double
            if let d = bucket["remainingFraction"] as? Double {
                remaining = d
            } else if let i = bucket["remainingFraction"] as? Int {
                remaining = Double(i)
            } else {
                continue
            }

            let resetDate = ProviderHelpers.parseISO8601Date(bucket["resetTime"] as? String)
            let familyKey: String
            let label: String
            let lower = modelId.lowercased()
            if lower.contains("flash") {
                familyKey = "flash"
                label = "Gemini Flash"
            } else if lower.contains("pro") {
                familyKey = "pro"
                label = "Gemini Pro"
            } else {
                familyKey = modelId
                label = modelId
            }

            if let existing = grouped[familyKey] {
                if remaining < existing.remainingFraction {
                    grouped[familyKey] = BucketEntry(label: label, remainingFraction: remaining, resetDate: resetDate ?? existing.resetDate)
                }
            } else {
                grouped[familyKey] = BucketEntry(label: label, remainingFraction: remaining, resetDate: resetDate)
                order.append(familyKey)
            }
        }

        return order.compactMap { key in
            guard let entry = grouped[key] else { return nil }
            let clampedRemaining = max(0.0, min(1.0, entry.remainingFraction))
            let usedPercent = (1.0 - clampedRemaining) * 100.0
            return QuotaWindow(
                id: "gemini-\(key)",
                label: entry.label,
                usedPercent: usedPercent,
                resetsAt: entry.resetDate,
                windowMinutes: 1440
            )
        }
    }

    // MARK: - Optional Gemini API Key

    private func checkAPIKey(
        _ apiKey: String,
        accountEmail: String?,
        localTokens: TokenSummary?,
        liveActivity: LiveActivity?
    ) async -> ProviderState? {
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1")!)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 400 || http.statusCode == 401 || http.statusCode == 403 {
                return ProviderState(
                    kind: .gemini,
                    status: .error("Gemini API anahtarı geçersiz"),
                    source: .apiKey,
                    accountLabel: accountEmail,
                    tokens: localTokens,
                    note: "Ayarlar'dan API anahtarını kontrol edin",
                    liveActivity: liveActivity
                )
            }
            guard (200...299).contains(http.statusCode) else { return nil }

            return ProviderState(
                kind: .gemini,
                status: .connected,
                source: .apiKey,
                planName: "API",
                accountLabel: accountEmail,
                tokens: localTokens,
                note: "Gemini Developer API bağlı (dakika/gün limiti)",
                liveActivity: liveActivity
            )
        } catch {
            return nil
        }
    }

    // MARK: - Local Account, Antigravity Activity & Chats

    private func readActiveAccountEmail() -> String? {
        let accountsURL = homeDirectory.appendingPathComponent(".gemini/google_accounts.json")
        guard let data = try? Data(contentsOf: accountsURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let active = json["active"] as? String,
              !active.isEmpty else {
            return nil
        }
        return active
    }

    private func scanAntigravityActivity() -> String? {
        let historyURL = homeDirectory.appendingPathComponent(".gemini/antigravity-cli/history.jsonl")
        guard FileManager.default.fileExists(atPath: historyURL.path),
              let data = try? Data(contentsOf: historyURL),
              !data.isEmpty else {
            return nil
        }
        let lineCount = data.reduce(0) { count, byte in
            byte == 0x0A ? count + 1 : count
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: historyURL.path)
        let modDate = attrs?[.modificationDate] as? Date
        let countText = "\(max(1, lineCount)) istem"
        if let modDate {
            return "\(countText) (\(TurkishFormatters.formatRelativeUpdate(from: modDate)))"
        }
        return countText
    }

    private func scanLocalChats() -> TokenSummary? {
        let tmpDir = homeDirectory.appendingPathComponent(".gemini/tmp")
        let fm = FileManager.default
        guard fm.fileExists(atPath: tmpDir.path) else { return nil }

        var totalInput = 0
        var totalOutput = 0
        var totalCached = 0
        var latestModel: String?
        var sessionCount = 0

        if let enumerator = fm.enumerator(
            at: tmpDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                guard url.pathExtension == "json", url.path.contains("/chats/") else { continue }
                guard let data = try? Data(contentsOf: url),
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let messages = root["messages"] as? [[String: Any]] else {
                    continue
                }
                sessionCount += 1
                for msg in messages {
                    if let model = msg["model"] as? String {
                        latestModel = model
                    }
                    if let tokens = msg["tokens"] as? [String: Any] {
                        totalInput += (tokens["input"] as? Int) ?? 0
                        totalOutput += (tokens["output"] as? Int) ?? 0
                        totalCached += (tokens["cached"] as? Int) ?? 0
                    }
                }
            }
        }

        guard totalInput + totalOutput > 0 else { return nil }
        return TokenSummary(
            inputTokens: totalInput,
            outputTokens: totalOutput,
            cachedTokens: totalCached,
            totalTokens: totalInput + totalOutput,
            activeModel: latestModel,
            sessionCount: sessionCount,
            windowLabel: "Sohbetler"
        )
    }
}
