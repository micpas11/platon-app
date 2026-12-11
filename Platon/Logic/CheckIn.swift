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
/// rate = lastWeekMedian - priorWeekMedian (negative means losing weight).
/// When either median is missing the verdict is .notEnoughData.
/// When the observed rate is within 0.2 lb/week of the target rate the
/// verdict is .keep. Otherwise, when the rate is below target - 0.2
/// (losing faster than target, or gaining slower than target) the
/// verdict is .increaseCalories; in all remaining cases it is
/// .decreaseCalories. The same rule serves fat-loss and lean-bulk
/// targets because the sign of the target rate carries the direction.
public func checkInVerdict(
    lastWeekMedian: Double?,
    priorWeekMedian: Double?,
    targetRateLbsPerWeek: Double
) -> CheckInVerdict {
    guard let lastWeekMedian = lastWeekMedian, let priorWeekMedian = priorWeekMedian else { return .notEnoughData }
    let rate = lastWeekMedian - priorWeekMedian
    if abs(rate - targetRateLbsPerWeek) <= 0.2 {
        return .keep
    }
    if rate < targetRateLbsPerWeek - 0.2 {
        return .increaseCalories
    }
    return .decreaseCalories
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
