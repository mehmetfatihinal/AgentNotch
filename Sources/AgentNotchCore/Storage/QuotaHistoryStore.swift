import Foundation

/// Single persisted quota observation for sparkline & burn-rate estimation.
public struct QuotaSample: Codable, Sendable, Equatable {
    public let timestamp: Date
    public let remainingPercent: Double

    public init(timestamp: Date, remainingPercent: Double) {
        self.timestamp = timestamp
        self.remainingPercent = max(0, min(100, remainingPercent))
    }
}

/// Burn-rate & trend summary computed from local quota history.
public struct BurnRateEstimate: Sendable, Equatable {
    public let samples: [QuotaSample]
    public let percentPerHour: Double
    public let estimatedHoursToEmpty: Double?

    public var formattedETA: String? {
        guard let hours = estimatedHoursToEmpty, hours > 0, hours < 48 else { return nil }
        let minutes = Int((hours * 60.0).rounded())
        if minutes < 60 {
            return "~\(max(1, minutes)) dk"
        }
        let h = minutes / 60
        let m = minutes % 60
        if m == 0 {
            return "~\(h) sa"
        }
        return "~\(h) sa \(m) dk"
    }
}

/// Lightweight local JSON store recording recent primary quota samples (last 24h) for sparklines & burn-rate.
public struct QuotaHistoryStore: Sendable {
    public static let shared = QuotaHistoryStore()

    public let fileURL: URL

    public init(cacheDirectory: URL = HookBridgeManager.shared.cacheDirectory) {
        self.fileURL = cacheDirectory.appendingPathComponent("quota-history.json")
    }

    public func loadAll() -> [AgentKind: [QuotaSample]] {
        guard let data = try? Data(contentsOf: fileURL),
              let raw = try? JSONDecoder().decode([String: [QuotaSample]].self, from: data) else {
            return [:]
        }
        var out: [AgentKind: [QuotaSample]] = [:]
        for (k, v) in raw {
            if let kind = AgentKind(rawValue: k) {
                out[kind] = v
            }
        }
        return out
    }

    @discardableResult
    public func record(kind: AgentKind, remainingPercent: Double, now: Date = Date()) -> [QuotaSample] {
        var all = loadAll()
        var list = all[kind] ?? []
        let cutoff = now.addingTimeInterval(-24 * 3600)
        list = list.filter { $0.timestamp >= cutoff }

        let shouldAppend: Bool
        if let last = list.last {
            let dt = now.timeIntervalSince(last.timestamp)
            let delta = abs(last.remainingPercent - remainingPercent)
            shouldAppend = (dt >= 120) || (delta >= 1.0 && dt >= 15)
        } else {
            shouldAppend = true
        }

        if shouldAppend {
            list.append(QuotaSample(timestamp: now, remainingPercent: remainingPercent))
            if list.count > 240 {
                list = Array(list.suffix(240))
            }
            all[kind] = list
            saveAll(all)
        }
        return list
    }

    public static func computeBurnRate(samples: [QuotaSample], now: Date = Date()) -> BurnRateEstimate {
        let recent = samples.filter { now.timeIntervalSince($0.timestamp) <= 6 * 3600 }
        guard recent.count >= 2, let latest = recent.last else {
            return BurnRateEstimate(samples: samples, percentPerHour: 0, estimatedHoursToEmpty: nil)
        }

        // Find the start of the current descending segment (ignore prior window resets where remaining jumped up >= 15%)
        var segmentStartIndex = 0
        for idx in stride(from: recent.count - 1, through: 1, by: -1) {
            if recent[idx].remainingPercent - recent[idx - 1].remainingPercent >= 15.0 {
                segmentStartIndex = idx
                break
            }
        }

        let start = recent[segmentStartIndex]
        let hoursElapsed = latest.timestamp.timeIntervalSince(start.timestamp) / 3600.0
        let drop = start.remainingPercent - latest.remainingPercent
        guard hoursElapsed >= (3.0 / 60.0), drop >= 1.5 else {
            return BurnRateEstimate(samples: samples, percentPerHour: 0, estimatedHoursToEmpty: nil)
        }

        let rate = drop / hoursElapsed
        let eta: Double? = (rate > 0.5 && latest.remainingPercent > 0) ? (latest.remainingPercent / rate) : nil
        return BurnRateEstimate(samples: samples, percentPerHour: rate, estimatedHoursToEmpty: eta)
    }

    private func saveAll(_ map: [AgentKind: [QuotaSample]]) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var raw: [String: [QuotaSample]] = [:]
        for (k, v) in map {
            raw[k.rawValue] = v
        }
        if let data = try? JSONEncoder().encode(raw) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
