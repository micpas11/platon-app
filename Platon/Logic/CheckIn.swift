import Foundation

// MARK: - Check-in verdict
//
// Weekly check-in verdict from two consecutive weekly weight medians.
// Foundation only: no SwiftUI, no SwiftData, no persistence, no
// user data.
//
// Shared contract type defined in this file: CheckInVerdict.
//
// The step size applied after a verdict (+/-150 kcal/day) is a UI
// constant owned by the presentation layer; it is noted here only so
// callers do not re-derive it from this file. This function returns
// the verdict alone and never adjusts a calorie target itself.

public enum CheckInVerdict: Equatable {
    case keep
    case increaseCalories
    case decreaseCalories
    case notEnoughData
}

/// Compares the observed weekly rate of change with the target rate.
///
/// rate = (lastWeekMedian - priorWeekMedian) scaled to a 7-day
/// rate by the actual separation of the two weeks' centres
/// (`separationDays`, Patch 206 F155): a partial current week
/// logged Mon–Wed centres ~5 days after the prior full week's
/// centre, and treating that difference as 7 days of change
/// manufactures a ±150 verdict from calendar geometry alone.
/// Negative means losing weight. When either median is missing
/// the verdict is .notEnoughData. When the observed rate is
/// within 0.2 lb/week of the target rate the verdict is .keep.
/// Otherwise, when the rate is below target - 0.2 (losing faster
/// than target, or gaining slower than target) the verdict is
/// .increaseCalories; in all remaining cases it is
/// .decreaseCalories. The same rule serves fat-loss and
/// lean-bulk targets because the sign of the target rate
/// carries the direction. Advisory only: applying the ±150 step
/// always needs the user's confirmation (standing contract).
public func checkInVerdict(
    lastWeekMedian: Double?,
    priorWeekMedian: Double?,
    targetRateLbsPerWeek: Double,
    separationDays: Double = 7
) -> CheckInVerdict {
    guard let lastWeekMedian = lastWeekMedian, let priorWeekMedian = priorWeekMedian else { return .notEnoughData }
    let rate = checkInWeeklyRate(
        lastWeekMedian: lastWeekMedian,
        priorWeekMedian: priorWeekMedian,
        separationDays: separationDays
    )
    if abs(rate - targetRateLbsPerWeek) <= 0.2 {
        return .keep
    }
    if rate < targetRateLbsPerWeek - 0.2 {
        return .increaseCalories
    }
    return .decreaseCalories
}

/// The centre-scaled weekly rate behind `checkInVerdict`, shared
/// so evidence text prints the same number the verdict used.
/// Separation is clamped to at least 1 day so degenerate centres
/// cannot explode the rate.
public func checkInWeeklyRate(
    lastWeekMedian: Double,
    priorWeekMedian: Double,
    separationDays: Double
) -> Double {
    (lastWeekMedian - priorWeekMedian) * 7 / max(separationDays, 1)
}

// MARK: - Shared guard evaluation (Patch 206, F155)
//
// One guard implementation for both check-in surfaces (the flow
// and the edit page previously duplicated theirs, and neither
// checked the prior week's completeness).

/// One compared week: its start, median, distinct logged days,
/// and centre date (mean logged day, from `datedWeeklyMedians`).
public struct CheckInWeek {
    public let weekStart: Date
    public let medianLbs: Double
    public let loggedDays: Int
    public let centreDate: Date

    public init(weekStart: Date, medianLbs: Double, loggedDays: Int, centreDate: Date) {
        self.weekStart = weekStart
        self.medianLbs = medianLbs
        self.loggedDays = loggedDays
        self.centreDate = centreDate
    }
}

/// Why no verdict can be computed, when blocked.
public enum CheckInBlock: Equatable {
    case notEnoughWeeks
    case gapWeek
    case stale
    case latestPartial(days: Int)
    case priorPartial(days: Int)
}

/// The evaluated check-in: verdict plus the evidence behind it.
public struct CheckInEvaluation {
    public let verdict: CheckInVerdict
    public let block: CheckInBlock?
    /// Centre-scaled lb/week rate; nil when blocked.
    public let ratePerWeek: Double?
    /// Days between the two weeks' centres; nil when blocked.
    public let separationDays: Double?
}

/// Evaluate the two most recent weighed weeks (oldest first in
/// `weeks`). Guards, in order: at least two weeks; the weeks are
/// adjacent (no unweighed week between); the latest week is the
/// current or prior week (not stale, not future); BOTH weeks
/// hold at least 3 logged days (Patch 206: the prior week was
/// previously unchecked, so one spike weigh-in steered the
/// verdict). The rate is scaled by the centres' actual
/// separation, so a partial current week compares like-for-like.
public func evaluateCheckIn(
    weeks: [CheckInWeek],
    currentWeekStart: Date,
    targetRateLbsPerWeek: Double?
) -> CheckInEvaluation {
    func blocked(_ block: CheckInBlock) -> CheckInEvaluation {
        CheckInEvaluation(verdict: .notEnoughData, block: block, ratePerWeek: nil, separationDays: nil)
    }
    guard weeks.count >= 2, let target = targetRateLbsPerWeek else {
        return blocked(.notEnoughWeeks)
    }
    let prior = weeks[weeks.count - 2]
    let latest = weeks[weeks.count - 1]
    guard areAdjacentWeeks(prior.weekStart, latest.weekStart) else {
        return blocked(.gapWeek)
    }
    let calendar = Calendar(identifier: .gregorian)
    let currentStart = calendar.startOfDay(for: currentWeekStart)
    let latestStart = calendar.startOfDay(for: latest.weekStart)
    guard let priorWeekStart = calendar.date(byAdding: .day, value: -7, to: currentStart),
          latestStart >= priorWeekStart, latestStart <= currentStart else {
        return blocked(.stale)
    }
    guard latest.loggedDays >= 3 else {
        return blocked(.latestPartial(days: latest.loggedDays))
    }
    guard prior.loggedDays >= 3 else {
        return blocked(.priorPartial(days: prior.loggedDays))
    }
    let separation = latest.centreDate.timeIntervalSince(prior.centreDate) / 86_400
    let rate = checkInWeeklyRate(
        lastWeekMedian: latest.medianLbs,
        priorWeekMedian: prior.medianLbs,
        separationDays: separation
    )
    return CheckInEvaluation(
        verdict: checkInVerdict(
            lastWeekMedian: latest.medianLbs,
            priorWeekMedian: prior.medianLbs,
            targetRateLbsPerWeek: target,
            separationDays: separation
        ),
        block: nil,
        ratePerWeek: rate,
        separationDays: separation
    )
}

/// Whether two week-start dates are consecutive weeks: the later
/// start is exactly 7 calendar days after the earlier one (day math
/// on start-of-day dates, so DST cannot fake or hide a gap). Used
/// with `datedWeeklyMedians`: listed weeks with no weigh-ins in
/// between are NOT adjacent, and their medians must not be
/// compared as a one-week rate.
public func areAdjacentWeeks(_ earlierWeekStart: Date, _ laterWeekStart: Date) -> Bool {
    let calendar = Calendar(identifier: .gregorian)
    let earlier = calendar.startOfDay(for: earlierWeekStart)
    let later = calendar.startOfDay(for: laterWeekStart)
    return calendar.dateComponents([.day], from: earlier, to: later).day == 7
}
