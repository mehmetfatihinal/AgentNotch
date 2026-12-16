import Foundation

/// Contract implemented by each AI coding agent usage provider.
public protocol UsageProvider: Sendable {
    var kind: AgentKind { get }
    func fetch(preferences: AppPreferences, apiKey: String?) async -> ProviderState
}

/// Shared networking and date parsing utilities for providers.
public enum ProviderHelpers {
    public static func makeSession(timeout: TimeInterval = 15.0) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    public static func parseISO8601Date(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: string) {
            return d
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    public static func expandHome(_ path: String) -> URL {
        if path.hasPrefix("~/") {
            let suffix = String(path.dropFirst(2))
            return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(suffix)
        }
        return URL(fileURLWithPath: path)
    }
}
