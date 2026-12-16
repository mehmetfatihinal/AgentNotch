import Foundation

/// Turkish localization formatters for reset countdowns, relative timestamps, and token counts.
public enum TurkishFormatters {
    public static func formatResetCountdown(to date: Date?, now: Date = Date()) -> String {
        guard let date else { return "Bilinmiyor" }
        let interval = date.timeIntervalSince(now)
        if interval <= 0 {
            return "Yenileniyor"
        }

        let totalMinutes = Int(ceil(interval / 60.0))
        if totalMinutes < 60 {
            return "\(max(1, totalMinutes)) dk sonra"
        }

        let totalHours = totalMinutes / 60
        let remainingMinutes = totalMinutes % 60
        if totalHours < 24 {
            if remainingMinutes == 0 {
                return "\(totalHours) sa sonra"
            }
            return "\(totalHours) sa \(remainingMinutes) dk sonra"
        }

        let days = totalHours / 24
        let remainingHours = totalHours % 24
        if remainingHours == 0 {
            return "\(days) gün sonra"
        }
        return "\(days) gün \(remainingHours) sa sonra"
    }

    /// Ultra-compact countdown string sized for the collapsed right notch ear (e.g., "3s 42d", "25d", "4g").
    public static func formatCompactCountdown(to date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        let interval = date.timeIntervalSince(now)
        if interval <= 0 {
            return "0d"
        }
        let totalMinutes = Int(ceil(interval / 60.0))
        if totalMinutes < 60 {
            return "\(max(1, totalMinutes))d"
        }
        let totalHours = totalMinutes / 60
        let remainingMinutes = totalMinutes % 60
        if totalHours < 24 {
            if remainingMinutes == 0 {
                return "\(totalHours)s"
            }
            return "\(totalHours)s\(remainingMinutes)d"
        }
        let days = totalHours / 24
        let remainingHours = totalHours % 24
        if remainingHours == 0 {
            return "\(days)g"
        }
        return "\(days)g\(remainingHours)s"
    }

    public static func formatRelativeUpdate(from date: Date, now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 45 {
            return "az önce"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes) dk önce"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours) sa önce"
        }
        let days = hours / 24
        return "\(days) gün önce"
    }

    public static func formatTokenCount(_ count: Int) -> String {
        let clamped = max(0, count)
        if clamped >= 1_000_000_000 {
            return String(format: "%.1fB", Double(clamped) / 1_000_000_000.0)
        }
        if clamped >= 1_000_000 {
            return String(format: "%.1fM", Double(clamped) / 1_000_000.0)
        }
        if clamped >= 1_000 {
            return String(format: "%.1fK", Double(clamped) / 1_000.0)
        }
        return "\(clamped)"
    }

    public static func formatPercent(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return "%\(max(0, min(100, rounded)))"
    }
}
