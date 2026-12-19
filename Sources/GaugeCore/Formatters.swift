import Foundation

/// Formats quota reset timestamps for display in the menu bar panel and rows.
public enum ResetFormatter {
    private static let oneDaySeconds: TimeInterval = 24 * 3600

    /// Formats a relative reset countdown such as `"in 2h 20m"`, `"in 6d 22h"`, or `"now"`.
    /// Returns `nil` when `date` is `nil`, and `"now"` when `date` is at or before `now`
    /// (or less than a minute away) so negative durations are never displayed.
    public static func relative(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }

        let seconds = date.timeIntervalSince(now)
        guard seconds > 0 else { return "now" }

        let totalMinutes = Int(seconds / 60)
        guard totalMinutes > 0 else { return "now" }

        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return hours > 0 ? "in \(days)d \(hours)h" : "in \(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "in \(hours)h \(minutes)m" : "in \(hours)h"
        }
        return "in \(minutes)m"
    }

    /// Formats an absolute reset timestamp: time-of-day (e.g. `"1:10 AM"`) when within 24 hours,
    /// or abbreviated month and day (e.g. `"Dec 25"`) when further away. Returns `nil` when `date` is `nil`.
    public static func absolute(_ date: Date?) -> String? {
        absolute(date, now: .now, locale: .current, timeZone: .current)
    }

    static func absolute(
        _ date: Date?,
        now: Date,
        locale: Locale,
        timeZone: TimeZone
    ) -> String? {
        guard let date else { return nil }

        var calendar = Calendar.current
        calendar.locale = locale
        calendar.timeZone = timeZone

        let style: Date.FormatStyle
        if abs(date.timeIntervalSince(now)) < oneDaySeconds {
            style = Date.FormatStyle(date: .none, time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone)
        } else {
            style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone)
                .month(.abbreviated)
                .day()
        }

        // Normalize ICU narrow/non-breaking spaces before AM/PM to regular ASCII spaces.
        return date.formatted(style)
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}
