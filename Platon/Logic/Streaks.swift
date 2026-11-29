import Foundation

// MARK: - Streaks
//
// Consecutive-day streaks over a set of logged days. Foundation only:
// no SwiftUI, no SwiftData, no persistence, no user data.
//
// Calendar: a Gregorian calendar is used for all day math. Dates are
// normalised with startOfDay and stepped with date(byAdding: .day),
// so no raw time-interval division is used anywhere in this file.
// A Date carrying any time of day counts for its calendar day.

private let streakCalendar = Calendar(identifier: .gregorian)

/// Length of the current streak of consecutive logged days.
///
/// The streak ends today when today is logged. When today is not
/// logged but yesterday is, the streak counts through yesterday
/// (the streak is still alive). When neither today nor yesterday is
/// logged, the result is 0. An empty set returns 0.
public func currentStreak(loggedDays: Set<Date>, today: Date) -> Int {
    let normalized = Set(loggedDays.map { streakCalendar.startOfDay(for: $0) })
    let todayStart = streakCalendar.startOfDay(for: today)
    var cursor = todayStart
    if !normalized.contains(cursor) {
        guard let yesterday = streakCalendar.date(byAdding: .day, value: -1, to: cursor),
              normalized.contains(yesterday)
        else {
            return 0
        }
        cursor = yesterday
    }
    var count = 0
    var day = cursor
    while normalized.contains(day) {
        count += 1
        guard let previous = streakCalendar.date(byAdding: .day, value: -1, to: day) else { break }
        day = previous
    }
    return count
}

/// Longest run of consecutive logged days in the set, or 0 when empty.
public func bestStreak(loggedDays: Set<Date>) -> Int {
    let normalized = Set(loggedDays.map { streakCalendar.startOfDay(for: $0) })
    let sorted = normalized.sorted()
    var best = 0
    var run = 0
    var previousDay: Date?
    for day in sorted {
        if let previousDay = previousDay {
            let gap = streakCalendar.dateComponents([.day], from: previousDay, to: day).day ?? 0
            if gap == 1 {
                run += 1
            } else {
                run = 1
            }
        } else {
            run = 1
        }
        best = max(best, run)
        previousDay = day
    }
    return best
}
