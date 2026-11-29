import Foundation

// MARK: - DEXA logic
//
// Countdown to a DEXA scan date. Foundation only: no SwiftUI, no
// SwiftData, no persistence, no user data.
//
// Calendar: a Gregorian calendar is used. The difference is the
// Calendar day difference between the two startOfDay dates, never a
// raw time-interval division, so daylight-saving transitions cannot
// shift the count.

private let dexaCalendar = Calendar(identifier: .gregorian)

/// Whole calendar days from `from` to `to`. Negative when `to` is in
/// the past relative to `from`; 0 when both fall on the same day.
public func daysUntil(from: Date, to: Date) -> Int {
    let start = dexaCalendar.startOfDay(for: from)
    let end = dexaCalendar.startOfDay(for: to)
    return dexaCalendar.dateComponents([.day], from: start, to: end).day ?? 0
}
