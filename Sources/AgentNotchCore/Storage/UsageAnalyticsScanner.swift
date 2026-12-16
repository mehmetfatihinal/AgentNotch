import Foundation

/// Single token-usage record extracted from a local Antigravity, Claude, or Codex session transcript.
public struct AnalyticsTokenRecord: Sendable, Equatable {
    public let timestamp: Date
    public let agent: AgentKind
    public let model: String
    public let inputTokens: Int
    public let outputTokens: Int
    public let cachedTokens: Int

    public init(
        timestamp: Date,
        agent: AgentKind,
        model: String,
        inputTokens: Int,
        outputTokens: Int,
        cachedTokens: Int = 0
    ) {
        self.timestamp = timestamp
        self.agent = agent
        self.model = model
        self.inputTokens = max(0, inputTokens)
        self.outputTokens = max(0, outputTokens)
        self.cachedTokens = max(0, cachedTokens)
    }

    public var totalTokens: Int {
        inputTokens + outputTokens
    }
}

/// Aggregated token usage for a single calendar day.
public struct DailyTokenBucket: Identifiable, Sendable, Equatable {
    public let id: String
    public let dayLabel: String
    public let isToday: Bool
    public let totalTokens: Int
    public let inputTokens: Int
    public let outputTokens: Int
    public let estimatedCostUSD: Double
    public let byAgent: [AgentKind: Int]

    public init(
        id: String,
        dayLabel: String,
        isToday: Bool,
        totalTokens: Int,
        inputTokens: Int,
        outputTokens: Int,
        estimatedCostUSD: Double,
        byAgent: [AgentKind: Int]
    ) {
        self.id = id
        self.dayLabel = dayLabel
        self.isToday = isToday
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.estimatedCostUSD = estimatedCostUSD
        self.byAgent = byAgent
    }
}

/// Aggregated weekly usage for one model name.
public struct ModelUsageSummary: Identifiable, Sendable, Equatable {
    public let id: String
    public let model: String
    public let agent: AgentKind
    public let tokens: Int
    public let estimatedCostUSD: Double

    public init(id: String, model: String, agent: AgentKind, tokens: Int, estimatedCostUSD: Double) {
        self.id = id
        self.model = model
        self.agent = agent
        self.tokens = tokens
        self.estimatedCostUSD = estimatedCostUSD
    }
}

/// Complete 7-day local usage and estimated cost analytics summary.
public struct UsageAnalyticsSummary: Sendable, Equatable {
    public let days: [DailyTokenBucket]
    public let todayTokens: Int
    public let weekTokens: Int
    public let estimatedTodayCostUSD: Double
    public let estimatedWeekCostUSD: Double
    public let topModels: [ModelUsageSummary]
    public let scannedFilesCount: Int
    public let scannedAt: Date

    public init(
        days: [DailyTokenBucket],
        todayTokens: Int,
        weekTokens: Int,
        estimatedTodayCostUSD: Double,
        estimatedWeekCostUSD: Double,
        topModels: [ModelUsageSummary],
        scannedFilesCount: Int,
        scannedAt: Date = Date()
    ) {
        self.days = days
        self.todayTokens = todayTokens
        self.weekTokens = weekTokens
        self.estimatedTodayCostUSD = estimatedTodayCostUSD
        self.estimatedWeekCostUSD = estimatedWeekCostUSD
        self.topModels = topModels
        self.scannedFilesCount = scannedFilesCount
        self.scannedAt = scannedAt
    }
}

/// Scans local CLI transcripts (Antigravity, Claude Code, Codex) for 7-day token & estimated cost analytics.
public enum UsageAnalyticsScanner {
    public static func scan(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: Date = Date()
    ) async -> UsageAnalyticsSummary {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let cutoff = now.addingTimeInterval(-8 * 86400)
                var records: [AnalyticsTokenRecord] = []
                var fileCount = 0

                let (agyRecs, agyFiles) = scanAntigravityTranscripts(home: homeDirectory, cutoff: cutoff)
                records.append(contentsOf: agyRecs)
                fileCount += agyFiles

                let (claudeRecs, claudeFiles) = scanClaudeJSONL(home: homeDirectory, cutoff: cutoff)
                records.append(contentsOf: claudeRecs)
                fileCount += claudeFiles

                let (codexRecs, codexFiles) = scanCodexRollouts(home: homeDirectory, cutoff: cutoff)
                records.append(contentsOf: codexRecs)
                fileCount += codexFiles

                let summary = aggregate(records: records, scannedFilesCount: fileCount, now: now)
                continuation.resume(returning: summary)
            }
        }
    }

    /// Pure deterministic aggregator for 7-day daily buckets, top models, and blended cost estimates.
    public static func aggregate(
        records: [AnalyticsTokenRecord],
        scannedFilesCount: Int = 0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> UsageAnalyticsSummary {
        let startOfToday = calendar.startOfDay(for: now)
        let weekdayTR = ["Paz", "Pzt", "Sal", "Çar", "Per", "Cum", "Cmt"]
        let dayKeyFmt = DateFormatter()
        dayKeyFmt.calendar = calendar
        dayKeyFmt.dateFormat = "yyyy-MM-dd"

        var dayKeys: [String] = []
        var dayLabels: [String: String] = [:]
        var dayTotals: [String: (input: Int, output: Int, cost: Double, byAgent: [AgentKind: Int])] = [:]

        for offset in stride(from: -6, through: 0, by: 1) {
            if let date = calendar.date(byAdding: .day, value: offset, to: startOfToday) {
                let key = dayKeyFmt.string(from: date)
                dayKeys.append(key)
                let wd = calendar.component(.weekday, from: date) - 1
                dayLabels[key] = (wd >= 0 && wd < weekdayTR.count) ? weekdayTR[wd] : "?"
                dayTotals[key] = (0, 0, 0.0, [:])
            }
        }

        let todayKey = dayKeys.last ?? dayKeyFmt.string(from: startOfToday)
        let dayKeySet = Set(dayKeys)

        var modelMap: [String: (model: String, agent: AgentKind, tokens: Int, cost: Double)] = [:]

        for rec in records {
            let key = dayKeyFmt.string(from: rec.timestamp)
            guard dayKeySet.contains(key) else { continue }
            let cost = estimateCostUSD(
                model: rec.model,
                inputTokens: rec.inputTokens,
                outputTokens: rec.outputTokens,
                cachedTokens: rec.cachedTokens
            )
            var bucket = dayTotals[key] ?? (0, 0, 0.0, [:])
            bucket.input += rec.inputTokens
            bucket.output += rec.outputTokens
            bucket.cost += cost
            bucket.byAgent[rec.agent, default: 0] += rec.totalTokens
            dayTotals[key] = bucket

            let cleanedModel = normalizeModelName(rec.model, fallbackAgent: rec.agent)
            let mKey = "\(rec.agent.rawValue)::\(cleanedModel)"
            var mEntry = modelMap[mKey] ?? (cleanedModel, rec.agent, 0, 0.0)
            mEntry.tokens += rec.totalTokens
            mEntry.cost += cost
            modelMap[mKey] = mEntry
        }

        let buckets: [DailyTokenBucket] = dayKeys.map { key in
            let b = dayTotals[key] ?? (0, 0, 0.0, [:])
            return DailyTokenBucket(
                id: key,
                dayLabel: dayLabels[key] ?? "",
                isToday: key == todayKey,
                totalTokens: b.input + b.output,
                inputTokens: b.input,
                outputTokens: b.output,
                estimatedCostUSD: b.cost,
                byAgent: b.byAgent
            )
        }

        let todayBucket = buckets.last
        let weekTokens = buckets.reduce(0) { $0 + $1.totalTokens }
        let weekCost = buckets.reduce(0.0) { $0 + $1.estimatedCostUSD }

        let topModels = modelMap.values
            .sorted { $0.tokens > $1.tokens }
            .prefix(4)
            .map {
                ModelUsageSummary(
                    id: "\($0.agent.rawValue)::\($0.model)",
                    model: $0.model,
                    agent: $0.agent,
                    tokens: $0.tokens,
                    estimatedCostUSD: $0.cost
                )
            }

        return UsageAnalyticsSummary(
            days: buckets,
            todayTokens: todayBucket?.totalTokens ?? 0,
            weekTokens: weekTokens,
            estimatedTodayCostUSD: todayBucket?.estimatedCostUSD ?? 0.0,
            estimatedWeekCostUSD: weekCost,
            topModels: topModels,
            scannedFilesCount: scannedFilesCount,
            scannedAt: now
        )
    }

    /// Heuristic blended USD cost estimate per 1M tokens (informational local estimate).
    public static func estimateCostUSD(
        model: String,
        inputTokens: Int,
        outputTokens: Int,
        cachedTokens: Int
    ) -> Double {
        let lower = model.lowercased()
        let inRate: Double
        let outRate: Double
        let cacheRate: Double

        if lower.contains("opus") {
            inRate = 15.0; outRate = 75.0; cacheRate = 1.5
        } else if lower.contains("sonnet") {
            inRate = 3.0; outRate = 15.0; cacheRate = 0.3
        } else if lower.contains("haiku") || lower.contains("flash") || lower.contains("mini") {
            inRate = 0.35; outRate = 1.5; cacheRate = 0.05
        } else if lower.contains("codex") || lower.contains("gpt") {
            inRate = 2.5; outRate = 10.0; cacheRate = 0.25
        } else {
            // Gemini Pro / Antigravity default tier
            inRate = 1.25; outRate = 10.0; cacheRate = 0.15
        }

        let m = 1_000_000.0
        return (Double(inputTokens) * inRate + Double(outputTokens) * outRate + Double(cachedTokens) * cacheRate) / m
    }

    private static func normalizeModelName(_ raw: String, fallbackAgent: AgentKind) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "models/", with: "")
        if trimmed.isEmpty {
            return fallbackAgent.shortName
        }
        return trimmed
    }

    // MARK: - Local Transcript Scanners

    private static func scanAntigravityTranscripts(home: URL, cutoff: Date) -> ([AnalyticsTokenRecord], Int) {
        let brainDir = home.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true)
        let fm = FileManager.default
        guard let subdirs = try? fm.contentsOfDirectory(
            at: brainDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], 0)
        }

        var records: [AnalyticsTokenRecord] = []
        var files = 0

        for dir in subdirs {
            let logURL = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
            guard let mtime = modificationDate(of: logURL), mtime >= cutoff else { continue }
            files += 1
            guard let content = readCappedUTF8(at: logURL, maxBytes: 4_000_000) else { continue }

            for line in content.split(separator: "\n") {
                guard line.contains("PLANNER_RESPONSE"),
                      let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (obj["type"] as? String) == "PLANNER_RESPONSE" else {
                    continue
                }
                guard let tsStr = obj["created_at"] as? String,
                      let ts = ProviderHelpers.parseISO8601Date(tsStr),
                      ts >= cutoff else {
                    continue
                }
                let inp = intValue(obj["input_tokens"])
                let out = intValue(obj["output_tokens"])
                let cache = intValue(obj["cache_read_tokens"])
                guard inp > 0 || out > 0 else { continue }
                let model = (obj["model"] as? String) ?? "gemini"
                records.append(AnalyticsTokenRecord(
                    timestamp: ts,
                    agent: .gemini,
                    model: model,
                    inputTokens: inp,
                    outputTokens: out,
                    cachedTokens: cache
                ))
            }
        }
        return (records, files)
    }

    private static func scanClaudeJSONL(home: URL, cutoff: Date) -> ([AnalyticsTokenRecord], Int) {
        let projectsDir = home.appendingPathComponent(".claude/projects", isDirectory: true)
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: projectsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], 0)
        }

        var records: [AnalyticsTokenRecord] = []
        var files = 0

        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl",
                  let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  vals.isRegularFile == true,
                  let mtime = vals.contentModificationDate,
                  mtime >= cutoff else {
                continue
            }
            files += 1
            guard let content = readCappedUTF8(at: url, maxBytes: 4_000_000) else { continue }

            for line in content.split(separator: "\n") {
                guard line.contains("\"usage\""),
                      let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tsStr = obj["timestamp"] as? String,
                      let ts = ProviderHelpers.parseISO8601Date(tsStr),
                      ts >= cutoff,
                      let msg = obj["message"] as? [String: Any],
                      let usage = msg["usage"] as? [String: Any] else {
                    continue
                }
                let inp = intValue(usage["input_tokens"]) + intValue(usage["cache_creation_input_tokens"])
                let out = intValue(usage["output_tokens"])
                let cache = intValue(usage["cache_read_input_tokens"])
                guard inp > 0 || out > 0 else { continue }
                let model = (msg["model"] as? String) ?? "claude"
                records.append(AnalyticsTokenRecord(
                    timestamp: ts,
                    agent: .claude,
                    model: model,
                    inputTokens: inp,
                    outputTokens: out,
                    cachedTokens: cache
                ))
            }
        }
        return (records, files)
    }

    private static func scanCodexRollouts(home: URL, cutoff: Date) -> ([AnalyticsTokenRecord], Int) {
        let sessionsDir = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], 0)
        }

        var records: [AnalyticsTokenRecord] = []
        var files = 0

        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl",
                  let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  vals.isRegularFile == true,
                  let mtime = vals.contentModificationDate,
                  mtime >= cutoff else {
                continue
            }
            files += 1
            guard let content = readCappedUTF8(at: url, maxBytes: 4_000_000) else { continue }

            var currentModel = "codex"
            var prevTotalIn = 0
            var prevTotalOut = 0
            var prevTotalCache = 0

            for line in content.split(separator: "\n") {
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }
                let type = obj["type"] as? String
                if type == "turn_context",
                   let payload = obj["payload"] as? [String: Any],
                   let m = payload["model"] as? String, !m.isEmpty {
                    currentModel = m
                    continue
                }
                guard type == "event_msg",
                      let payload = obj["payload"] as? [String: Any],
                      (payload["type"] as? String) == "token_count",
                      let info = payload["info"] as? [String: Any] else {
                    continue
                }
                let ts: Date
                if let tsStr = obj["timestamp"] as? String, let parsed = ProviderHelpers.parseISO8601Date(tsStr) {
                    ts = parsed
                } else {
                    ts = mtime
                }
                guard ts >= cutoff else { continue }

                if let last = info["last_token_usage"] as? [String: Any] {
                    let inp = intValue(last["input_tokens"])
                    let out = intValue(last["output_tokens"])
                    let cache = intValue(last["cached_input_tokens"])
                    if inp > 0 || out > 0 {
                        records.append(AnalyticsTokenRecord(
                            timestamp: ts,
                            agent: .codex,
                            model: currentModel,
                            inputTokens: inp,
                            outputTokens: out,
                            cachedTokens: cache
                        ))
                    }
                } else if let total = info["total_token_usage"] as? [String: Any] {
                    let tIn = intValue(total["input_tokens"])
                    let tOut = intValue(total["output_tokens"])
                    let tCache = intValue(total["cached_input_tokens"])
                    let dIn = max(0, tIn - prevTotalIn)
                    let dOut = max(0, tOut - prevTotalOut)
                    let dCache = max(0, tCache - prevTotalCache)
                    prevTotalIn = max(prevTotalIn, tIn)
                    prevTotalOut = max(prevTotalOut, tOut)
                    prevTotalCache = max(prevTotalCache, tCache)
                    if dIn > 0 || dOut > 0 {
                        records.append(AnalyticsTokenRecord(
                            timestamp: ts,
                            agent: .codex,
                            model: currentModel,
                            inputTokens: dIn,
                            outputTokens: dOut,
                            cachedTokens: dCache
                        ))
                    }
                }
            }
        }
        return (records, files)
    }

    private static func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private static func readCappedUTF8(at url: URL, maxBytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if fileSize > maxBytes {
            try? handle.seek(toOffset: UInt64(fileSize - maxBytes))
        }
        guard let data = try? handle.readToEnd() else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let v = raw as? Int { return v }
        if let v = raw as? Double { return Int(v) }
        return 0
    }
}
