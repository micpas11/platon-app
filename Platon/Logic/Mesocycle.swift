import Foundation

// MARK: - Mesocycle
//
// Mesocycle phase math, deload rep targets, and the fatigue rule.
// Foundation only: no SwiftUI, no SwiftData, no persistence, no
// user data.
//
// Calendar: a Gregorian calendar is used for all day math. Phase
// boundaries are computed from Calendar day differences between
// startOfDay dates, never from raw time intervals, so the short day
// at a daylight-saving transition cannot shift a week boundary.
//
// ASSUMPTION (flagged): a cycle does not repeat automatically. Once
// the deload week has passed, phase returns .off until a new cycle
// is started with a new startDate. The spec defined the total cycle
// as hardWeeks + 1 deload week with the last hard week as the peak
// week, but did not state a repeat behaviour.

public enum CyclePhase: Equatable {
    case build(week: Int)
    case peak
    case deload
    case off
}

public enum FatigueSuggestion: String, Equatable, Codable {
    case extendDeload
    case bringDeloadForward
}

private let mesocycleCalendar = Calendar(identifier: .gregorian)

private func mesocycleDaysBetween(_ from: Date, _ to: Date) -> Int {
    let start = mesocycleCalendar.startOfDay(for: from)
    let end = mesocycleCalendar.startOfDay(for: to)
    return mesocycleCalendar.dateComponents([.day], from: start, to: end).day ?? 0
}

/// The mesocycle phase on `today` for a cycle starting on `startDate`.
///
/// The total cycle is `hardWeeks` hard weeks plus 1 deload week. Weeks
/// are 7 calendar days starting on `startDate`: weeks 1 through
/// hardWeeks - 1 are build weeks, the last hard week is the peak week,
/// the following week is the deload week, and any day after the cycle
/// (or before `startDate`, or when hardWeeks is below 1) is .off.
///
/// `extraDeloadWeeks` extends the deload: each fatigue check-in that
/// applies "extend deload" adds one week to the deload span, so the
/// cycle's deload runs for 1 + extraDeloadWeeks weeks before .off.
public func phase(startDate: Date, today: Date, hardWeeks: Int, extraDeloadWeeks: Int = 0) -> CyclePhase {
    guard hardWeeks >= 1 else { return .off }
    let offset = mesocycleDaysBetween(startDate, today)
    guard offset >= 0 else { return .off }
    let weekIndex = offset / 7
    if weekIndex < hardWeeks - 1 {
        return .build(week: weekIndex + 1)
    }
    if weekIndex == hardWeeks - 1 {
        return .peak
    }
    if weekIndex <= hardWeeks + max(0, extraDeloadWeeks) {
        return .deload
    }
    return .off
}

/// Deload rep range: each bound of `repRange` scaled by `repsPct`
/// (for example 0.6) and rounded to the nearest whole rep. The lower
/// bound is at least 1, and the upper bound is at least the lower
/// bound, so a very small percentage can never invert the range.
public func deloadReps(repRange: ClosedRange<Int>, repsPct: Double) -> ClosedRange<Int> {
    let lower = max(1, Int((Double(repRange.lowerBound) * repsPct).rounded()))
    let upper = max(lower, Int((Double(repRange.upperBound) * repsPct).rounded()))
    return lower...upper
}

/// Fatigue rule. Soreness is on the app's soreness scale, where 4 and
/// above counts as high soreness (the threshold fixed by the spec).
/// High soreness combined with poor sleep extends a deload week that
/// is already under way, or brings the deload forward when the user
/// is not yet in one. Any other combination returns nil.
public func fatigueSuggestion(soreness: Int, sleepPoor: Bool, inDeloadWeek: Bool) -> FatigueSuggestion? {
    guard soreness >= 4, sleepPoor else { return nil }
    if inDeloadWeek {
        return .extendDeload
    }
    return .bringDeloadForward
}
