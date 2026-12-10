import Foundation

/// A weekly time window with its own charge limit. Times are wall-clock minutes of the day in the
/// calendar's time zone, so a rule keeps its local time across daylight-saving changes.
struct ChargeLimitRule: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    /// `Calendar` weekday numbers: 1 = Sunday ... 7 = Saturday. The weekday is the day the window starts.
    var weekdays: Set<Int>
    var startMinute: Int
    var endMinute: Int
    var limit: Int

    /// start == end is an empty window. start > end runs past midnight into the next day.
    func applies(weekday: Int, minute: Int) -> Bool {
        guard startMinute != endMinute else { return false }
        if startMinute < endMinute {
            return weekdays.contains(weekday) && minute >= startMinute && minute < endMinute
        }
        let previous = weekday == 1 ? 7 : weekday - 1
        return (weekdays.contains(weekday) && minute >= startMinute)
            || (weekdays.contains(previous) && minute < endMinute)
    }
}

struct ChargeLimitSchedule: Codable, Equatable, Sendable {
    var rules: [ChargeLimitRule] = []

    /// The limit to use now, or nil when no rule matches (keep the usual limit). Overlapping rules
    /// resolve to the higher limit, so a schedule can only relax the usual limit, never silently
    /// tighten it below another active rule.
    func limit(at date: Date, calendar: Calendar) -> Int? {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = parts.weekday, let hour = parts.hour, let minute = parts.minute else { return nil }
        let minuteOfDay = hour * 60 + minute
        return rules.filter { $0.applies(weekday: weekday, minute: minuteOfDay) }.map(\.limit).max()
    }
}

/// Persisted while a rule is engaged, so a relaunch (or a window that ended while the app was off)
/// still restores the usual limit.
struct ChargeLimitScheduleState: Codable, Equatable, Sendable {
    /// The limit in effect before the rule engaged.
    var restoreLimit: Int
    /// The limit the scheduler last applied.
    var appliedLimit: Int
    /// The user changed the limit during the window: leave it alone until the window ends.
    var suppressed = false
}
