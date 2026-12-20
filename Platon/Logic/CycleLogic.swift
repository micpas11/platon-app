import Foundation

// MARK: - Cycle logic
//
// Menstrual-cycle phase prediction from logged period starts.
// Foundation only: no SwiftUI, no SwiftData, no persistence, no
// user data. This is an opt-in, estimates-only feature: phases are
// predictions from logged starts and an average cycle length, never
// medical advice.
//
// Calendar: a Gregorian calendar is used for all day math. Dates are
// normalised with startOfDay and moved with date(byAdding: .day), so
// no raw time-interval division is used anywhere in this file.
//
// Phase boundaries (spec): cycle day 1-5 is the period; the follicular
// phase runs after the period until ovulation; ovulation is the
// ovulation day (cycle length - 14) plus or minus 1 day; the rest is
// the luteal phase.
//
// ASSUMPTIONS (flagged):
// - When averageCycleLengthDays is nil, a 28-day cycle is assumed.
//   The spec made the parameter optional without stating a fallback.
// - A cycle day beyond the average length is reported as luteal
//   (awaiting the next logged start); days do not wrap into a new
//   predicted cycle without a logged start.
// - When the period window and the ovulation window would overlap
//   (very short cycles), the period window wins for days 1-5.
// - phaseForCycle returns nil when `today` is before
//   `lastPeriodStart`, or when a provided average length is not
//   positive. The "no start logged" nil case from the spec cannot
//   arise through this signature (the start is non-optional), so it
//   is the caller's job to pass nil through when no start is logged.
// - isPeriodDay uses LOGGED starts only: the predicted window from
//   predictedNextStart is deliberately not counted, and the
//   averageLength parameter is accepted for signature compatibility
//   but intentionally unused.

/// Cycle phase. Named CyclePhase2 to avoid colliding with the
/// mesocycle CyclePhase in Mesocycle.swift.
public enum CyclePhase2: String, Equatable, Codable {
    case period
    case follicular
    case ovulation
    case luteal
}

private let cycleCalendar = Calendar(identifier: .gregorian)

private func cycleDaysBetween(_ from: Date, _ to: Date) -> Int {
    let start = cycleCalendar.startOfDay(for: from)
    let end = cycleCalendar.startOfDay(for: to)
    return cycleCalendar.dateComponents([.day], from: start, to: end).day ?? 0
}

/// The cycle phase on `today` for a cycle whose last period started
/// on `lastPeriodStart`. cycleDay is 1 on the start day itself.
/// Returns nil when today is before the start, or when a provided
/// average cycle length is not positive.
public func phaseForCycle(
    lastPeriodStart: Date,
    averageCycleLengthDays: Int?,
    today: Date
) -> (phase: CyclePhase2, cycleDay: Int)? {
    let length = averageCycleLengthDays ?? 28
    guard length > 0 else { return nil }
    let cycleDay = cycleDaysBetween(lastPeriodStart, today) + 1
    guard cycleDay >= 1 else { return nil }
    let ovulationDay = length - 14
    if cycleDay <= 5 {
        return (phase: .period, cycleDay: cycleDay)
    }
    if cycleDay >= ovulationDay - 1, cycleDay <= ovulationDay + 1 {
        return (phase: .ovulation, cycleDay: cycleDay)
    }
    if cycleDay < ovulationDay - 1 {
        return (phase: .follicular, cycleDay: cycleDay)
    }
    return (phase: .luteal, cycleDay: cycleDay)
}

/// Average cycle length in whole days: the mean interval between
/// consecutive logged starts, rounded. Nil with fewer than 2
/// starts (Patch 206, F197): a stored average must never outlive
/// the starts it came from, so callers clear/ignore it below 2.
public func averageCycleLengthDays(starts: [Date]) -> Int? {
    guard starts.count >= 2 else { return nil }
    let sorted = starts.map { cycleCalendar.startOfDay(for: $0) }.sorted()
    var intervals: [Int] = []
    for index in 1..<sorted.count {
        intervals.append(cycleDaysBetween(sorted[index - 1], sorted[index]))
    }
    guard !intervals.isEmpty else { return nil }
    let average = Double(intervals.reduce(0, +)) / Double(intervals.count)
    let roundedDays = Int(average.rounded())
    return roundedDays > 0 ? roundedDays : nil
}

/// Predicted next period start: the average interval added to the
/// latest logged start, rolled forward by whole average cycles
/// until it is today or later (Patch 206, F197) — a prediction
/// must never sit stale in the past when a start went unlogged.
/// Needs at least 2 starts; returns nil otherwise. Starts need
/// not be sorted. `today` is injectable for tests.
public func predictedNextStart(starts: [Date], today: Date = Date()) -> Date? {
    guard let roundedDays = averageCycleLengthDays(starts: starts),
          let latest = starts.map({ cycleCalendar.startOfDay(for: $0) }).max() else { return nil }
    let todayStart = cycleCalendar.startOfDay(for: today)
    var predicted = cycleCalendar.date(byAdding: .day, value: roundedDays, to: latest)
    while let current = predicted, current < todayStart {
        predicted = cycleCalendar.date(byAdding: .day, value: roundedDays, to: current)
    }
    return predicted
}

/// Whether `date` falls on a period day: within cycle days 1-5 of any
/// logged start (the start day itself through 4 days after it).
/// Logged starts only; the predicted window is not counted (see the
/// file-header note). `averageLength` is intentionally unused.
public func isPeriodDay(date: Date, starts: [Date], averageLength: Int?) -> Bool {
    _ = averageLength
    let target = cycleCalendar.startOfDay(for: date)
    for start in starts {
        let offset = cycleDaysBetween(start, target)
        if offset >= 0, offset <= 4 {
            return true
        }
    }
    return false
}

// MARK: - Patch 286: cycle trend + prediction window
//
// Plain arithmetic on logged starts only. The window is the
// shortest-to-longest logged interval added to the latest start
// (rolled forward whole average cycles when stale, matching
// predictedNextStart) — a range from the user's own history,
// never a medical claim. Nil below 2 starts.

public struct CycleTrend: Equatable {
    public var intervalsDays: [Int]
    public var averageDays: Int
    public var shortestDays: Int
    public var longestDays: Int
    public var predictedEarliest: Date
    public var predictedLatest: Date

    public init(intervalsDays: [Int], averageDays: Int, shortestDays: Int,
                longestDays: Int, predictedEarliest: Date, predictedLatest: Date) {
        self.intervalsDays = intervalsDays
        self.averageDays = averageDays
        self.shortestDays = shortestDays
        self.longestDays = longestDays
        self.predictedEarliest = predictedEarliest
        self.predictedLatest = predictedLatest
    }
}

public func cycleTrend(starts: [Date], today: Date = Date()) -> CycleTrend? {
    guard starts.count >= 2,
          let average = averageCycleLengthDays(starts: starts),
          let latest = starts.map({ cycleCalendar.startOfDay(for: $0) }).max()
    else { return nil }
    let sorted = starts.map { cycleCalendar.startOfDay(for: $0) }.sorted()
    var intervals: [Int] = []
    for index in 1..<sorted.count {
        intervals.append(cycleDaysBetween(sorted[index - 1], sorted[index]))
    }
    guard let shortest = intervals.min(), let longest = intervals.max(),
          shortest > 0 else { return nil }
    // Roll the whole window forward by average cycles until its
    // latest edge is today or later, so a missed log never leaves
    // the prediction sitting in the past.
    let todayStart = cycleCalendar.startOfDay(for: today)
    var base = latest
    while let edge = cycleCalendar.date(byAdding: .day, value: longest, to: base),
          edge < todayStart,
          let next = cycleCalendar.date(byAdding: .day, value: average, to: base) {
        base = next
    }
    guard let earliest = cycleCalendar.date(byAdding: .day, value: shortest, to: base),
          let latestEdge = cycleCalendar.date(byAdding: .day, value: longest, to: base)
    else { return nil }
    return CycleTrend(intervalsDays: intervals, averageDays: average,
                      shortestDays: shortest, longestDays: longest,
                      predictedEarliest: earliest, predictedLatest: latestEdge)
}

// MARK: - Patch 376: female-only gate, one place

/// Cycle tracking is offered only when the profile sex is
/// female (Michael, Dec 20 2026): every surface — Settings row
/// and detail page, Dashboard pill, weigh-in row, weight-chart
/// markers, export section, philosopher — asks this one helper,
/// so no caller can forget the gate and no menu shows for a
/// male or unset profile. Logged starts are never deleted by
/// the gate; they simply stay hidden until the profile is
/// female and tracking is switched on again.
public func cycleTrackingAvailable(sex: Sex?) -> Bool {
    sex == .female
}

/// Tracking actually running: available AND opted in. A stored
/// enabled flag on a non-female profile (sex changed, imported
/// profile) reads as off everywhere through this helper.
public func cycleTrackingActive(sex: Sex?, enabled: Bool) -> Bool {
    cycleTrackingAvailable(sex: sex) && enabled
}

/// Short phase name shared by the Dashboard pill, the Settings
/// subtitle, and the philosopher, so the three never drift.
public func cyclePhaseName(_ phase: CyclePhase2) -> String {
    switch phase {
    case .period: return "Your period"
    case .follicular: return "Follicular phase"
    case .ovulation: return "Ovulation window"
    case .luteal: return "Luteal phase"
    }
}

/// One-line scale context for phases where water retention can
/// move the morning number, nil where it cannot. Used by the
/// philosopher so a luteal/period weigh-in is read as water
/// first, matching the guidance copy — targets never change
/// by phase.
public func cycleScaleContextNote(_ phase: CyclePhase2) -> String? {
    switch phase {
    case .period, .luteal:
        return "Scale weight often runs a little higher in this phase from fluid retention — judge the trend, not one morning."
    case .follicular, .ovulation:
        return nil
    }
}
