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

/// Day-starts on which the user completed at least one daily
/// checklist task (Patch 79, D-02 — user decision Dec 1, 2026,
/// replacing the uniform active-day rule for the STREAK only;
/// Patch 100 — user decision Dec 6, 2026, replacing the Patch 79
/// activity rule): a weigh-in logged, a finished session, any
/// activity log date, food totalling more than 0 calories
/// that day, or a completed daily mesocycle check-in
/// (Patch 253 — a daily checklist row, so it counts like the
/// other daily rows). Any ActivityLog date counts
/// (`activityDates`), including bike/walk/accessory-only
/// days, which DO count now; a 0-calorie food day does not
/// count; a weigh-in-only day does. The Weekly check-in row
/// is weekly, not a daily task, so weekly check-in records
/// are not counted (proposed + flagged). The streak itself is still counted by
/// `currentStreak` over the set this returns; day bucketing
/// uses the same Gregorian calendar as `currentStreak`. The
/// 4-week Consistency metric keeps the uniform rule
/// (`uniformActiveDayStarts`) — a different concept, untouched.
public func taskCompletedDayStarts(
    weighInDates: [Date],
    sessionDates: [Date],
    fullWorkoutActivityDates: [Date],
    foodEntries: [(date: Date, calories: Double)],
    activityDates: [Date] = [],
    mesocycleCheckInDates: [Date] = []
) -> Set<Date> {
    var days: Set<Date> = []
    days.formUnion(weighInDates.map { streakCalendar.startOfDay(for: $0) })
    days.formUnion(sessionDates.map { streakCalendar.startOfDay(for: $0) })
    days.formUnion(fullWorkoutActivityDates.map { streakCalendar.startOfDay(for: $0) })
    days.formUnion(activityDates.map { streakCalendar.startOfDay(for: $0) })
    days.formUnion(mesocycleCheckInDates.map { streakCalendar.startOfDay(for: $0) })
    var caloriesByDay: [Date: Double] = [:]
    for entry in foodEntries {
        let day = streakCalendar.startOfDay(for: entry.date)
        caloriesByDay[day, default: 0] += entry.calories
    }
    for (day, total) in caloriesByDay where total > 0 {
        days.insert(day)
    }
    return days
}
