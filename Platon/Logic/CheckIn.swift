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

// MARK: - Computed step + weighted intake (Patch 255, rec 4)
//
// The fixed ±150 step is replaced by a rate-error-derived step
// (review rec 4/5, user-approved Dec 15, 2026): a 1 lb/week rate
// error is ~500 kcal/day of energy imbalance (3500 kcal/lb ÷ 7),
// so step = (targetRate − observedRate) × 500. Losing faster
// than target (rate below target) yields a positive step
// (eat more); losing slower yields a negative step. Bounds:
// magnitude clamped to 50...300 kcal/day — below 50 the change
// is noise inside the ±0.2 lb/week keep band, above 300 a
// single week's median noise must not swing the target — then
// rounded to the nearest 10 like the centre itself. Advisory
// only: the user confirms every change; nothing auto-applies.

/// Signed kcal/day step for an adjustment verdict, or 0 inside
/// the keep band. Pure function of the two rates.
public func checkInComputedStepKcal(ratePerWeek: Double, targetRateLbsPerWeek: Double) -> Int {
    guard ratePerWeek.isFinite, targetRateLbsPerWeek.isFinite else { return 0 }
    let error = targetRateLbsPerWeek - ratePerWeek
    guard abs(error) > 0.2 else { return 0 }
    // Patch 343: only the error OUTSIDE the keep band is priced.
    // Before, error 0.20 stepped 0 and 0.21 stepped ~110, and
    // the documented 50-90 steps could never occur.
    let raw = (abs(error) - 0.2) * 500
    let clamped = min(max(raw, 50), 300) * (error < 0 ? -1 : 1)
    return Int((clamped / 10).rounded()) * 10
}

/// Patch 343: what the check-in may recommend once intake data
/// is considered. The verdict alone assumed the target was
/// eaten; guidance now checks that assumption.
public enum CheckInGuidance: Equatable {
    /// Fewer than 4 food-log days in the window: no adjustment
    /// is recommended and nothing records — the check-in stays
    /// due until intake data exists to guide from.
    case needFoodLog(days: Int)
    /// Average intake already sits well past the centre in the
    /// direction the step would move it: the lever is adherence
    /// to the current target, not a new target.
    case adherenceHold
    /// Recommend as the verdict/step say.
    case proceed
}

public func checkInGuidance(
    verdict: CheckInVerdict,
    loggedFoodDays: Int,
    averageIntake: Double?,
    currentCentre: Double?
) -> CheckInGuidance {
    guard verdict == .increaseCalories || verdict == .decreaseCalories else { return .proceed }
    guard loggedFoodDays >= 4 else { return .needFoodLog(days: loggedFoodDays) }
    if let averageIntake, let currentCentre,
       averageIntake.isFinite, currentCentre.isFinite {
        if verdict == .decreaseCalories, averageIntake > currentCentre + 150 {
            return .adherenceHold
        }
        if verdict == .increaseCalories, averageIntake < currentCentre - 150 {
            return .adherenceHold
        }
    }
    return .proceed
}

/// 80%-day weighted average intake (review rec 4): a logged day
/// at or above 80% of the lower end of the calorie range
/// (centre − 50) counts at full weight; a day below that —
/// almost always a partial log, not a real low day — counts at
/// weight kcal / (80% threshold), so it still informs the
/// average without dragging it down as if fully logged. With no
/// target centre there is no threshold, so the plain mean over
/// logged days is returned. Nil when nothing was logged.
public func checkInWeightedIntake(dailyKcal: [Double], calorieCenter: Double?) -> Double? {
    let logged = dailyKcal.filter { $0 > 0 }
    guard !logged.isEmpty else { return nil }
    guard let calorieCenter, calorieCenter > 50 else {
        return logged.reduce(0, +) / Double(logged.count)
    }
    let threshold = 0.8 * (calorieCenter - 50)
    var weightedSum = 0.0
    var weightTotal = 0.0
    for kcal in logged {
        let weight = min(1, kcal / threshold)
        weightedSum += kcal * weight
        weightTotal += weight
    }
    guard weightTotal > 0 else { return nil }
    return weightedSum / weightTotal
}

// MARK: - Due gating (Patch 255, rec 3)
//
// A missed check-in is NOT gated to the check-in weekday: it is
// due on the check-in day and every day after, until recorded
// for that week (user-confirmed Dec 15, 2026). The due week is
// the week containing the most recent check-in weekday on or
// before today, so missing the day — even across a week
// rollover — keeps the row until that week's check-in records.

/// Start of the week a currently-due check-in belongs to: the
/// week containing the most recent `checkInWeekday` (1 = Sunday
/// ... 7 = Saturday, Calendar convention) on or before `today`.
public func checkInDueWeekStart(today: Date, checkInWeekday: Int, weekStart: WeekStart) -> Date {
    let calendar = Calendar(identifier: .gregorian)
    let todayStart = calendar.startOfDay(for: today)
    let todayWeekday = calendar.component(.weekday, from: todayStart)
    let daysBack = (todayWeekday - checkInWeekday + 7) % 7
    let dueDate = calendar.date(byAdding: .day, value: -daysBack, to: todayStart) ?? todayStart
    var weekCalendar = calendar
    weekCalendar.firstWeekday = (weekStart == .sunday) ? 1 : 2
    let components = weekCalendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: dueDate)
    return weekCalendar.date(from: components) ?? dueDate
}

/// Whether the weekly check-in is due: always true on/after the
/// check-in day until a record exists for the due week. (Before
/// the first-ever check-in day in a fresh install this still
/// reads due for the most recent weekday — the flow's
/// no-verdict state explains the missing data instead of
/// hiding the row.)
public func isCheckInDue(today: Date, checkInWeekday: Int, weekStart: WeekStart, recordedWeekStarts: [Date]) -> Bool {
    let calendar = Calendar(identifier: .gregorian)
    let dueWeek = checkInDueWeekStart(today: today, checkInWeekday: checkInWeekday, weekStart: weekStart)
    // Patch 331: changing check-in day/week-start shifted the
    // due week and re-dued an already-recorded check-in,
    // allowing a duplicate. A record whose week overlaps the
    // due week (starts within 6 days either side) satisfies it.
    return !recordedWeekStarts.contains {
        abs(calendar.startOfDay(for: $0).timeIntervalSince(dueWeek)) < 7 * 86_400
    }
}

// MARK: - Trailing 7-day windows (Patch 255.1)
//
// Patch 255 aligned the summary to the verdict's CALENDAR
// week — wrong (user, Dec 15, 2026): a Monday check-in then
// reads a week that is one day old ("2 of 7 days" on Tuesday)
// and can never have enough data. The check-in window is the
// trailing 7 days ENDING ON the due day; the comparison is
// the 7 days before that. A late check-in stays anchored to
// its due day (not the day it is recorded), so the verdict
// describes the week that was due and recording late cannot
// pull newer days into an old check-in. Due gating itself is
// unchanged (Patch 255, rec 3).

/// One trailing 7-day window: inclusive day range, median of
/// daily values (nil when unweighed), distinct logged days,
/// and centre date (mean logged day; nil when unweighed).
public struct CheckInWindow {
    public let start: Date
    public let end: Date
    public let medianLbs: Double?
    public let loggedDays: Int
    public let centreDate: Date?

    public init(start: Date, end: Date, medianLbs: Double?, loggedDays: Int, centreDate: Date?) {
        self.start = start
        self.end = end
        self.medianLbs = medianLbs
        self.loggedDays = loggedDays
        self.centreDate = centreDate
    }
}

/// Current + prior trailing windows ending on `endingOn`
/// (the due day): current is endingOn-6...endingOn, prior is
/// endingOn-13...endingOn-7. Multiple readings on one day are
/// averaged first (one value per day, same rule as
/// `datedWeeklyMedians`); readings after `endingOn` never
/// enter either window (due-day anchor).
public func checkInTrailingWindows(
    weighIns: [(date: Date, weightLbs: Double)],
    endingOn: Date
) -> (current: CheckInWindow, prior: CheckInWindow) {
    let calendar = Calendar(identifier: .gregorian)
    let end = calendar.startOfDay(for: endingOn)
    func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: end) ?? end
    }
    var readingsByDay: [Date: [Double]] = [:]
    for weighIn in weighIns {
        let loggedDay = calendar.startOfDay(for: weighIn.date)
        guard loggedDay >= day(-13), loggedDay <= end else { continue }
        readingsByDay[loggedDay, default: []].append(weighIn.weightLbs)
    }
    func window(startOffset: Int, endOffset: Int) -> CheckInWindow {
        let start = day(startOffset)
        let entries: [(day: Date, value: Double)] = (startOffset...endOffset).compactMap { offset in
            let loggedDay = day(offset)
            guard let readings = readingsByDay[loggedDay], !readings.isEmpty else { return nil }
            return (day: loggedDay, value: readings.reduce(0, +) / Double(readings.count))
        }
        let sorted = entries.map(\.value).sorted()
        let median: Double?
        if sorted.isEmpty {
            median = nil
        } else if sorted.count % 2 == 1 {
            median = sorted[sorted.count / 2]
        } else {
            median = (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        }
        let centre: Date? = entries.isEmpty ? nil : start.addingTimeInterval(
            entries.reduce(0.0) {
                $0 + Double(calendar.dateComponents([.day], from: start, to: $1.day).day ?? 0)
            } / Double(entries.count) * 86_400
        )
        return CheckInWindow(
            start: start,
            end: day(endOffset),
            medianLbs: median,
            loggedDays: entries.count,
            centreDate: centre
        )
    }
    return (current: window(startOffset: -6, endOffset: 0), prior: window(startOffset: -13, endOffset: -7))
}

/// Evaluate the trailing windows: BOTH need at least 3 logged
/// days (same guard as `evaluateCheckIn`); rate scaled by the
/// windows' centre separation. Blocks reuse `CheckInBlock`:
/// current short = .latestPartial, prior short =
/// .priorPartial, no target = .notEnoughWeeks.
public func evaluateTrailingCheckIn(
    current: CheckInWindow,
    prior: CheckInWindow,
    targetRateLbsPerWeek: Double?
) -> CheckInEvaluation {
    func blocked(_ block: CheckInBlock) -> CheckInEvaluation {
        CheckInEvaluation(verdict: .notEnoughData, block: block, ratePerWeek: nil, separationDays: nil)
    }
    guard let target = targetRateLbsPerWeek else { return blocked(.notEnoughWeeks) }
    guard current.loggedDays >= 3, let currentMedian = current.medianLbs, let currentCentre = current.centreDate else {
        return blocked(.latestPartial(days: current.loggedDays))
    }
    guard prior.loggedDays >= 3, let priorMedian = prior.medianLbs, let priorCentre = prior.centreDate else {
        return blocked(.priorPartial(days: prior.loggedDays))
    }
    let separation = currentCentre.timeIntervalSince(priorCentre) / 86_400
    return CheckInEvaluation(
        verdict: checkInVerdict(
            lastWeekMedian: currentMedian,
            priorWeekMedian: priorMedian,
            targetRateLbsPerWeek: target,
            separationDays: separation
        ),
        block: nil,
        ratePerWeek: checkInWeeklyRate(
            lastWeekMedian: currentMedian,
            priorWeekMedian: priorMedian,
            separationDays: separation
        ),
        separationDays: separation
    )
}

/// The due DAY itself: most recent `checkInWeekday` on or
/// before `today`. The trailing window ends here, even when
/// the check-in is recorded days later (Patch 255.1).
public func checkInDueDate(today: Date, checkInWeekday: Int) -> Date {
    let calendar = Calendar(identifier: .gregorian)
    let todayStart = calendar.startOfDay(for: today)
    let daysBack = (calendar.component(.weekday, from: todayStart) - checkInWeekday + 7) % 7
    return calendar.date(byAdding: .day, value: -daysBack, to: todayStart) ?? todayStart
}

// MARK: - Recommendation floor (Patch 259)
//
// Never recommend a target centre below the user's actual
// weighted average intake when that intake is already below
// the current target: Dec 15, 2026 video — average intake
// 1487 kcal/day, current centre ~1770, computed step hit the
// -300 cap and recommended 1420-1520, i.e. eat less than the
// already-below-target amount being eaten. The step is capped
// so the new centre floors at weighted average intake
// (rounded UP to the nearest 10, so centre >= intake).
// Increases and at/above-target intake are untouched.
public func checkInRecommendedCentre(currentCentre: Double, step: Int, weightedAvgIntake: Double?) -> Int {
    let proposed = Int(((currentCentre + Double(step)) / 10).rounded()) * 10
    guard step < 0, let intake = weightedAvgIntake, intake < currentCentre else { return proposed }
    let floorCentre = Int((intake / 10).rounded(.up)) * 10
    // Patch 280 (D2): floor never raises above current centre.
    // Patch 343: and never below the recommendation floor.
    return min(max(proposed, floorCentre, recommendedCalorieFloor), Int(currentCentre.rounded()))
}

// MARK: - Visual check-in (Patch 284)
//
// Adoption item (BWS logic/flow only, own code): a weekly
// Front/Side/Back photo set tied to the weekly check-in.
// Due when no photo set falls in the trailing 7 days ending
// on the check-in due day — the same window the verdict
// reads (Patch 255.1) — so one set per check-in week
// satisfies it and a late check-in stays anchored to its
// due day. Advisory only: the prompt never blocks recording
// the check-in, and nothing is inferred from the photos.

/// Whether a visual check-in is due for the window ending
/// on `windowEnd`: no set dated in [windowEnd-6, windowEnd].
/// Sets after the window (taken early for next week) do not
/// satisfy this week; sets before it are last week's.
public func visualCheckInDue(photoSetDates: [Date], windowEnd: Date) -> Bool {
    let calendar = Calendar(identifier: .gregorian)
    let end = calendar.startOfDay(for: windowEnd)
    guard let start = calendar.date(byAdding: .day, value: -6, to: end) else { return true }
    return !photoSetDates.contains { date in
        let day = calendar.startOfDay(for: date)
        return day >= start && day <= end
    }
}

/// The stored filename for one Front/Side/Back slot, or nil
/// when the set has no photo in that slot. `slotsRaw` is
/// Patch 275's comma-joined slot names aligned with
/// `filenames`; empty (legacy sets) means filenames are in
/// Front/Side/Back order. A named slot wins over position,
/// so a Side-only set never shows its photo as Front.
public func progressPhotoFilename(
    slot: String,
    filenames: [String],
    slotsRaw: String
) -> String? {
    let slots = slotsRaw.split(separator: ",").map { String($0) }
    if slots.count == filenames.count, !slots.isEmpty {
        guard let index = slots.firstIndex(of: slot) else { return nil }
        return filenames[index]
    }
    let order = ["Front", "Side", "Back"]
    guard let index = order.firstIndex(of: slot), index < filenames.count else { return nil }
    return filenames[index]
}

