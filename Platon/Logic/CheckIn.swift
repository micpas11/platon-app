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
    separationDays: Double = 7,
    keepBandLbsPerWeek: Double = 0.2
) -> CheckInVerdict {
    guard let lastWeekMedian = lastWeekMedian, let priorWeekMedian = priorWeekMedian else { return .notEnoughData }
    let rate = checkInWeeklyRate(
        lastWeekMedian: lastWeekMedian,
        priorWeekMedian: priorWeekMedian,
        separationDays: separationDays
    )
    // Patch 420: keep band is noise-scaled by the caller
    // (daily weight SD ~0.53% BW; two-median rate SE
    // 0.38-0.75 lb/week even at 7-vs-7 days, so a fixed
    // +/-0.2 band false-triggered 59-86% on target).
    let band = keepBandLbsPerWeek.isFinite ? max(0.2, keepBandLbsPerWeek) : 0.2
    if abs(rate - targetRateLbsPerWeek) <= band {
        return .keep
    }
    if rate < targetRateLbsPerWeek - band {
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
    // Patch 420: minimum 5-day centre separation. Clustered
    // weigh-ins (prior window late, current early) put centres
    // 1-3 days apart and a 0.5 lb median difference read as
    // up to 3.5 lb/week; clamping shrinks that geometry
    // artefact instead of pricing it at full strength.
    (lastWeekMedian - priorWeekMedian) * 7 / max(separationDays, 5)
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
public func checkInComputedStepKcal(
    ratePerWeek: Double, targetRateLbsPerWeek: Double,
    keepBandLbsPerWeek: Double = 0.2, weighInDaysPerWindow: Int = 7
) -> Int {
    guard ratePerWeek.isFinite, targetRateLbsPerWeek.isFinite else { return 0 }
    let band = keepBandLbsPerWeek.isFinite ? max(0.2, keepBandLbsPerWeek) : 0.2
    let error = targetRateLbsPerWeek - ratePerWeek
    guard abs(error) > band else { return 0 }
    // Patch 343: only the error OUTSIDE the keep band is priced.
    // Patch 420: no 50-Cal floor (it reintroduced a cliff at
    // the band edge), the step is shrunk by data density
    // (sparse weigh-ins = noisier rate = smaller move), and
    // the cap scales with confidence: 300 only at 6-7
    // weigh-in days/window, 200 at 5, 150 at the 3-4 minimum.
    let shrink: Double = weighInDaysPerWindow >= 6 ? 1.0
        : weighInDaysPerWindow == 5 ? 0.75 : 0.5
    let cap: Double = weighInDaysPerWindow >= 6 ? 300
        : weighInDaysPerWindow == 5 ? 200 : 150
    let raw = (abs(error) - band) * 500 * shrink
    let clamped = min(raw, cap) * (error < 0 ? -1 : 1)
    return Int((clamped / 10).rounded()) * 10
}

/// Patch 420: noise-scaled keep band (lb/week) from the
/// sparser window's weigh-in days. Evidence-scaled band is
/// ~0.35-0.55 at full data, wider when sparse.
public func checkInKeepBand(weighInDaysPerWindow: Int) -> Double {
    switch weighInDaysPerWindow {
    case 7...: return 0.35
    case 6: return 0.4
    case 5: return 0.45
    case 4: return 0.55
    default: return 0.65
    }
}

/// Patch 420: robust regression rate over daily weights.
/// Theil-Sen slope (median of pairwise slopes) over the
/// trailing `windowDays` ending on `endingOn` uses every
/// weigh-in day, handles clustered days, and is ~2.7x as
/// precise as two 7-day medians at 21 days. Nil below 10
/// weigh-in days or a 14-day span, so sparse data keeps
/// the median verdict. One value per day (mean).
public func checkInRegressionRate(
    weighIns: [(date: Date, weightLbs: Double)],
    endingOn: Date, windowDays: Int = 28
) -> Double? {
    let calendar = Calendar(identifier: .gregorian)
    let end = calendar.startOfDay(for: endingOn)
    guard let start = calendar.date(byAdding: .day, value: -(windowDays - 1), to: end)
    else { return nil }
    var byDay: [Date: [Double]] = [:]
    for weighIn in weighIns where weighIn.weightLbs.isFinite {
        let day = calendar.startOfDay(for: weighIn.date)
        // 6 lookback days feed the first rolling medians.
        guard day >= (calendar.date(byAdding: .day, value: -6, to: start) ?? start),
              day <= end else { continue }
        byDay[day, default: []].append(weighIn.weightLbs)
    }
    // Patch 724: slope of the 7-day rolling-median trend,
    // not raw mornings. Water/glycogen/gut shifts move a
    // raw weigh-in pounds with near-zero stored energy;
    // pricing them at 500 Cal per lb/week (Jan 1: Platón
    // 1,551 vs BWS 1,947 on the same weight) invents a
    // burn change. A linear trend keeps its slope through
    // the median lag; a one-day spike does not.
    let daily: [(day: Double, lbs: Double)] = byDay.map { day, readings in
        (day: Double(calendar.dateComponents([.day], from: start, to: day).day ?? 0),
         lbs: readings.reduce(0, +) / Double(readings.count))
    }.sorted { $0.day < $1.day }
    let points: [(day: Double, lbs: Double)] = daily.filter { $0.day >= 0 }.compactMap { point in
        let window = daily.filter { $0.day <= point.day && $0.day > point.day - 7 }
            .map(\.lbs).sorted()
        guard window.count >= 3 else { return nil }
        let median = window.count % 2 == 1
            ? window[window.count / 2]
            : (window[window.count / 2 - 1] + window[window.count / 2]) / 2
        return (day: point.day, lbs: median)
    }
    guard points.count >= 10,
          let first = points.first, let last = points.last,
          last.day - first.day >= 14 else { return nil }
    var slopes: [Double] = []
    for i in points.indices {
        for j in (i + 1)..<points.count where points[j].day > points[i].day {
            slopes.append((points[j].lbs - points[i].lbs) / (points[j].day - points[i].day))
        }
    }
    guard !slopes.isEmpty else { return nil }
    let sorted = slopes.sorted()
    let median = sorted.count % 2 == 1
        ? sorted[sorted.count / 2]
        : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    return median * 7
}

/// Patch 638: ONE estimator for every calibration/TDEE
/// rate. The 21-day regression rate (`checkInRegressionRate`)
/// is primary — the same rate the logged-TDEE surfaces use
/// (Patch 482: average intake − 500 × trend rate) and the
/// verdict already preferred. Calibration alone priced its
/// rate from two 7-day medians ~21 days apart, so on the
/// same logs it observed ~1,748 Cal while Estimated TDEE
/// read ~1,877 and Settings ~1,880 (Dec 29) — three numbers,
/// one data set. The median-window rate remains only as the
/// sparse fallback (regression needs 10 weigh-in days over
/// a 14-day span; medians need 3 + 3), exactly the verdict's
/// ordering. The weight trend DISPLAY stays the median,
/// worded "trend" (standing rule) — this unifies only the
/// rate estimator behind calibration/TDEE.
///
/// Patch 673: the estimate also names WHICH estimator
/// priced it. "Regression-first" still falls back to the
/// median windows when weigh-ins are sparse, and a prior
/// recorded on a fallback day was stamped with the same
/// version as a regression-priced one (Patch 643) — so
/// the stamp alone could not tell a median-priced prior
/// from a regression-priced one once regression data
/// arrived. The stale-prior check below needs that
/// distinction: it only overrules a stamped prior
/// against a regression-priced observed burn.
public struct CheckInCalibrationRateEstimate: Equatable {
    public let ratePerWeek: Double
    /// True when the 21-day regression priced the rate;
    /// false for the sparse median-window fallback.
    public let isRegression: Bool

    public init(ratePerWeek: Double, isRegression: Bool) {
        self.ratePerWeek = ratePerWeek
        self.isRegression = isRegression
    }
}

public func checkInCalibrationRateEstimate(
    weighIns: [(date: Date, weightLbs: Double)],
    endingOn: Date
) -> CheckInCalibrationRateEstimate? {
    if let regression = checkInRegressionRate(weighIns: weighIns, endingOn: endingOn) {
        return CheckInCalibrationRateEstimate(
            ratePerWeek: regression, isRegression: true)
    }
    let calendar = Calendar(identifier: .gregorian)
    let current = checkInTrailingWindows(weighIns: weighIns, endingOn: endingOn).current
    let old = checkInTrailingWindows(
        weighIns: weighIns,
        endingOn: calendar.date(byAdding: .day, value: -21, to: endingOn) ?? endingOn
    ).current
    guard current.loggedDays >= 3, old.loggedDays >= 3,
          let currentMedian = current.medianLbs,
          let oldMedian = old.medianLbs,
          let currentCentre = current.centreDate,
          let oldCentre = old.centreDate else { return nil }
    let separation = currentCentre.timeIntervalSince(oldCentre) / 86_400
    guard separation >= 14 else { return nil }
    return CheckInCalibrationRateEstimate(
        ratePerWeek: checkInWeeklyRate(
            lastWeekMedian: currentMedian,
            priorWeekMedian: oldMedian,
            separationDays: separation
        ),
        isRegression: false)
}

/// Patch 638 rate alone, for callers that do not need to
/// know which estimator priced it (Patch 673 split above).
public func checkInCalibrationRate(
    weighIns: [(date: Date, weightLbs: Double)],
    endingOn: Date
) -> Double? {
    checkInCalibrationRateEstimate(weighIns: weighIns, endingOn: endingOn)?.ratePerWeek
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
    _ = calorieCenter
    // Patch 420: threshold from the user's own typical day
    // (75th percentile), not 80% of centre — a centre far
    // above actual intake down-weighted every honest day.
    let sortedLogged = logged.sorted()
    let typical = sortedLogged[min(sortedLogged.count - 1, sortedLogged.count * 3 / 4)]
    let threshold = max(600, 0.8 * typical)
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
public func checkInRecommendedCentre(currentCentre: Double, step: Int, weightedAvgIntake: Double?, sex: Sex? = nil) -> Int {
    // Patch 443: Patch 420's sex-aware floor (1500 M / 1200 F)
    // binds check-in advice too, not only the main centre path.
    let floor = recommendedCalorieFloor(sex: sex)
    let proposed = Int(((currentCentre + Double(step)) / 10).rounded()) * 10
    // Patch 374: the recommendation floor binds EVERY proposed
    // centre, not only decreases below intake — centre 1,300,
    // intake 1,400, gaining fast used to recommend 1,000. The
    // 8,000 cap matches `PlatonTargets` override validity, so an
    // accepted centre is never written then silently ignored.
    var result = min(max(proposed, floor), 8000)
    if step < 0, let intake = weightedAvgIntake, intake < currentCentre {
        let floorCentre = Int((intake / 10).rounded(.up)) * 10
        // Patch 280 (D2): intake floor never raises above the
        // current centre; Patch 374: nor below the floor above.
        result = min(max(result, floorCentre), max(Int(currentCentre.rounded()), floor))
    }
    return result
}

// MARK: - Calibrated TDEE (Patch 374)
//
// BWS-style adaptation, own code: expenditure is estimated from
// what was actually eaten and how the trend actually moved —
// observed TDEE = average intake - 500 x rate (lb/week) — over
// a trailing 28-day window with recency weighting, then blended
// with the prior estimate by data confidence. Before this, the
// check-in only nudged the current centre by a rate-error step
// and used intake as a guard, so eating 1,800 with a stable
// trend under a 2,840 centre "kept" 2,840 forever: the target
// was never learned from the data. Days below 80% of the
// current centre are excluded from the intake average (a
// partial log is not a low day); at least 10 eligible days and
// a 21-day-separated trend rate are required, so one unusual
// week cannot swing the estimate. The desired centre is
// calibrated TDEE + the goal's pace delta, bounded to a
// 50...300 Cal move from the current centre (standing step
// rule), floored at the recommendation floor, and never below
// actual average intake on a decrease (Patch 259 rule).

public struct CheckInCalibration: Equatable {
    /// Recency-weighted average intake over eligible days.
    public let averageIntake: Double
    /// Eligible (complete-enough) food-log days in the window.
    public let eligibleDays: Int
    /// Trend rate over the calibration window, lb/week.
    public let ratePerWeek: Double
    /// Intake-implied expenditure before blending with the prior.
    public let observedTDEE: Double
    /// Observed blended with the prior by data confidence.
    public let calibratedTDEE: Double
    /// Calibrated TDEE + goal pace delta, bounded/floored.
    public let desiredCentre: Int
}

/// Patch 643: the estimator that priced the persisted
/// calibration prior. Version 2 is Patch 638's
/// regression-first rate; version 1 (never written — the
/// stamp simply did not exist) is the old median-window
/// rate. The week stamp (Patch 637) said WHICH week
/// advanced the prior but not which estimator priced it,
/// so a prior advanced under the median estimator stayed
/// frozen at ~1,830 all week while the evidence line
/// truthfully said "burn about 1,877". Recording writes
/// this version beside the prior + week stamp; a prior
/// priced by an older estimator is repriced once (below).
///
/// Patch 673: version 3. On the phone the centre still
/// read 1,830 after Patch 643, so the stamp alone is no
/// longer trusted as proof of pricing: version 2 could
/// sit beside a median-fallback-priced prior (above),
/// and an unstamped prior with no week stamp and no
/// due-week record slipped past Patch 643 entirely and
/// blended the contaminated value instead of repricing.
/// Version 3 means "priced or value-checked under Patch
/// 673's rule" — recording the one fresh blend stamps
/// it, and a version-3 prior is never repriced again,
/// so the fresh blend happens exactly once.
public let checkInCalibrationEstimatorVersion = 3

/// Patch 673: how far outside the anchor↔observed
/// interval a version-2 prior may sit before its value
/// alone proves it was not priced from that anchor and
/// that observed burn. A blend of the two must land
/// between them; 20 Cal of slack absorbs centre/observed
/// drift within the week and rounding, while Michael's
/// prior (1,830 against anchor 1,900 and regression
/// observed 1,877 — 47 Cal below the interval) is well
/// past it.
public let checkInCalibrationPriorMismatchSlack = 20.0

/// Patch 643: how the persisted prior may be used for
/// this due-week's calibration.
public struct CheckInCalibrationPriorDecision: Equatable {
    /// The prior to blend from: the stored prior, or the
    /// no-prior anchor (centre − goal delta) when there is
    /// no stored prior or the stored one is stale.
    public let priorTDEE: Double
    /// Patch 637: this due-week already advanced a
    /// trusted prior (version 3+, or version 2 that
    /// passed Patch 673's value check) — calibrated =
    /// prior as-is, the same data never blends twice.
    public let alreadyCalibrated: Bool
    /// A stale stored prior was discarded for one fresh
    /// blend from the anchor; the evidence line labels it
    /// ("Burn estimate repriced with the updated method.").
    public let repriced: Bool
}

/// Patch 643: decide the prior for this due-week.
/// Patch 673 hardened it after the phone still read
/// 1,830: the stamp is evidence, not proof.
///
/// Stale (discard for one blend from `anchorTDEE`) when:
/// - no version stamp at all (<= 0), whatever the week
///   stamp or due-week record say. Patch 643 repriced
///   only beside a stamp or a record; an unstamped prior
///   from an earlier week — priced before Patch 637
///   stamped weeks, or by a build that never had Patch
///   643 — blended its contaminated value instead. An
///   unstamped prior's estimator is simply unknown, so
///   it reprices once from the anchor, labelled. (A
///   regression-priced unstamped prior from a Patch
///   638–642 build pays the same one-time anchor blend;
///   the anchor is the centre's implied burn, the same
///   starting point a first-ever calibration uses.)
/// - an explicit version 1 (the old median estimator);
/// - a version-2 prior whose VALUE cannot be a blend of
///   today's anchor and today's regression-priced
///   observed burn: outside the interval between them
///   by more than `checkInCalibrationPriorMismatchSlack`.
///   Version 2 was stamped for median-fallback pricing
///   too, so a same-week stamp could freeze 1,830 while
///   the regression evidence said burn ~1,877 — the
///   value, not the stamp, gives it away. Only a
///   regression observed burn can overrule the stamp:
///   with sparse data the median fallback is the only
///   estimate there is, and it does not reprice.
/// A version-2 prior inside the interval is legitimate:
/// frozen if stamped this week (Patch 637), blended
/// from next week, exactly as before. Version 3+ is
/// never repriced — recording the fresh blend stamps
/// it, so the reprice is one blend, never a ratchet.
/// Nothing persists here — the reprice lands only when
/// the check-in records, which overwrites prior + week
/// + version; re-opening without recording recomputes
/// the same anchor blend. `hasRecordForDueWeek` is
/// retained for call-site stability; Patch 673's
/// unstamped rule no longer needs it as provenance.
public func checkInCalibrationPrior(
    storedPrior: Double,
    stampWeekStart: Date?,
    estimatorVersion: Int,
    dueWeekStart: Date,
    hasRecordForDueWeek: Bool,
    anchorTDEE: Double,
    observedTDEE: Double? = nil,
    observedIsRegression: Bool = false
) -> CheckInCalibrationPriorDecision {
    guard storedPrior.isFinite, storedPrior > 0 else {
        return CheckInCalibrationPriorDecision(
            priorTDEE: anchorTDEE, alreadyCalibrated: false, repriced: false)
    }
    let calendar = Calendar(identifier: .gregorian)
    let stampedThisWeek = stampWeekStart.map {
        calendar.isDate($0, inSameDayAs: dueWeekStart)
    } ?? false
    // Patch 673 value/estimator mismatch (version 2 only).
    var valueMismatch = false
    if estimatorVersion == 2, observedIsRegression,
       let observedTDEE, observedTDEE.isFinite, observedTDEE > 0,
       anchorTDEE.isFinite, anchorTDEE > 0 {
        let low = min(anchorTDEE, observedTDEE)
            - checkInCalibrationPriorMismatchSlack
        let high = max(anchorTDEE, observedTDEE)
            + checkInCalibrationPriorMismatchSlack
        valueMismatch = storedPrior < low || storedPrior > high
    }
    let stale = estimatorVersion <= 0
        || estimatorVersion == 1
        || valueMismatch
    if stale {
        return CheckInCalibrationPriorDecision(
            priorTDEE: anchorTDEE, alreadyCalibrated: false, repriced: true)
    }
    // Patch 673: a version-2 prior that passed the value
    // check is frozen for its stamped week exactly like
    // version 3 — only its stamp upgrades (to 3, same
    // value) when the check-in records, because the
    // record path's already-advanced check requires the
    // current version. Without this, a legitimate
    // version-2 prior would blend the same week twice.
    return CheckInCalibrationPriorDecision(
        priorTDEE: storedPrior,
        alreadyCalibrated: stampedThisWeek && estimatorVersion >= 2,
        repriced: false)
}

/// Patch 482: the logged TDEE itself — average intake
/// minus 500 x trend rate (lb/week). Eating ~1,850 with a
/// flat trend burns ~1,850, whatever the activity picker
/// says; the picker formula (BMR x 1.725 = ~2,842 for
/// Michael) is only a starting estimate until logs exist.
/// This is the number every Estimated TDEE surface shows
/// once the data supports it.
public struct LoggedTDEE: Equatable {
    public let tdee: Double
    public let averageIntake: Double
    public let eligibleDays: Int
    public let ratePerWeek: Double
}

public func loggedTDEE(
    dailyIntake: [(daysAgo: Int, kcal: Double)],
    ratePerWeek: Double?
) -> LoggedTDEE? {
    guard let ratePerWeek, ratePerWeek.isFinite else { return nil }
    // Patch 420 (trap #1): eligibility detects PARTIAL
    // logging against the user's own typical logged day,
    // never distance from centre. The old >=80%-of-centre
    // gate made calibration impossible exactly when the
    // centre was too high (centre 2,840, eating 1,800
    // stable = zero eligible days) and selected high days,
    // biasing intake up. Typical = 75th percentile of
    // logged days in the window; eligible >= 60% of it
    // (and >= 600 Cal, below any complete day). Eating
    // 1,800 under a 2,840 centre now calibrates; a 400-Cal
    // partial log still does not count.
    let logged = dailyIntake.filter {
        (0..<28).contains($0.daysAgo) && $0.kcal.isFinite && $0.kcal > 0
    }
    guard logged.count >= 10 else { return nil }
    let sortedKcal = logged.map(\.kcal).sorted()
    let typical = sortedKcal[min(sortedKcal.count - 1, sortedKcal.count * 3 / 4)]
    let eligible = logged.filter { $0.kcal >= max(600, 0.6 * typical) }
    guard eligible.count >= 10 else { return nil }
    // Span guard: 10 days clustered in one week is not a
    // 28-day measurement (weekend coverage matters too;
    // span is the enforceable half).
    let span = (eligible.map(\.daysAgo).max() ?? 0) - (eligible.map(\.daysAgo).min() ?? 0)
    guard span >= 13 else { return nil }
    // Patch 724: plain mean over the same complete days
    // the rate covers. Energy balance is an identity over
    // one window (mean intake - stored-energy change);
    // recency-weighting intake while the rate spans the
    // whole window breaks that identity and lets the
    // newest week price the oldest weight change.
    let averageIntake = eligible.reduce(0) { $0 + $1.kcal }
        / Double(eligible.count)
    let observed = averageIntake - 500 * ratePerWeek
    guard observed.isFinite, (800...8000).contains(observed) else { return nil }
    return LoggedTDEE(
        tdee: observed,
        averageIntake: averageIntake,
        eligibleDays: eligible.count,
        ratePerWeek: ratePerWeek
    )
}

public func checkInCalibration(
    dailyIntake: [(daysAgo: Int, kcal: Double)],
    currentCentre: Double,
    priorTDEE: Double,
    goal: Goal,
    paceLbsPerWeek: Double,
    ratePerWeek: Double?,
    sex: Sex? = nil,
    // Patch 637: the prior already advanced for this
    // due-week (a check-in was recorded and the flow was
    // re-opened). The same 28 days must not blend a second
    // time — Dec 29 the re-blend moved the centre
    // 1,860 → 1,830 on identical data after he had rejected
    // the drop. Calibrated = prior as-is; observed is still
    // reported for the evidence text.
    alreadyCalibrated: Bool = false
) -> CheckInCalibration? {
    guard currentCentre.isFinite, currentCentre > 0,
          priorTDEE.isFinite, priorTDEE > 0,
          let logged = loggedTDEE(dailyIntake: dailyIntake, ratePerWeek: ratePerWeek)
    else { return nil }
    let averageIntake = logged.averageIntake
    let eligibleCount = logged.eligibleDays
    let observed = logged.tdee
    // Patch 420: inverse-variance-scale confidence. At
    // minimum data the observed TDEE carries ~250-400 Cal
    // SE, so it earns 15%, rising to 60% only near-complete
    // logging; the old 40-75% over-trusted sparse data and,
    // re-anchored weekly, ratcheted 300/week. The caller
    // now persists the calibrated value as the prior, so
    // this weight is a proper update gain.
    let observedWeight = min(0.6, 0.15 + 0.45 * Double(eligibleCount - 10) / 18)
    let calibrated = alreadyCalibrated
        ? priorTDEE
        : observedWeight * observed + (1 - observedWeight) * priorTDEE
    let pace = paceLbsPerWeek.isFinite
        ? min(max(paceLbsPerWeek, 0), paceCeilingLbsPerWeek(for: goal))
        : 0
    let goalDelta: Double
    switch goal {
    case .loseFat: goalDelta = -500 * pace
    case .maintain: goalDelta = 0
    case .leanBulk: goalDelta = 500 * pace
    }
    var desired = Int(((calibrated + goalDelta) / 10).rounded()) * 10
    // Bounded move from the current centre (standing 300 cap),
    // recommendation floor, override-validity cap, and the
    // Patch 259 intake floor on decreases.
    desired = min(max(desired, Int(currentCentre.rounded()) - 300), Int(currentCentre.rounded()) + 300)
    desired = min(max(desired, recommendedCalorieFloor(sex: sex)), 8000)
    if desired < Int(currentCentre.rounded()), averageIntake < currentCentre {
        let intakeFloor = Int((averageIntake / 10).rounded(.up)) * 10
        desired = min(max(desired, intakeFloor), max(Int(currentCentre.rounded()), recommendedCalorieFloor(sex: sex)))
    }
    return CheckInCalibration(
        averageIntake: averageIntake,
        eligibleDays: eligibleCount,
        ratePerWeek: logged.ratePerWeek,
        observedTDEE: observed,
        calibratedTDEE: calibrated,
        desiredCentre: desired
    )
}

/// Patch 732: the recommendation centre from logged data,
/// priced the SAME way the weekly check-in prices it —
/// prior-blended (anchor = current centre − goal delta),
/// bounded ±300 from current, intake floor on decreases.
/// Settings/Philosopher used to show the raw observed TDEE
/// as the maintain recommendation (Michael, Jan 1: 1,740
/// while eating ~1,950 at a 1,900 centre — the raw number
/// still prices holiday water + cut-window intake as burn).
/// Raw observed stays the Estimated TDEE tile; a
/// recommendation is a step, not a swing.
public func calibratedRecommendationCentre(
    logged: LoggedTDEE,
    currentCentre: Double,
    goal: Goal,
    paceLbsPerWeek: Double,
    sex: Sex? = nil
) -> Int? {
    guard currentCentre.isFinite, (800...8000).contains(currentCentre),
          logged.tdee.isFinite, logged.tdee > 0 else { return nil }
    let pace = paceLbsPerWeek.isFinite
        ? min(max(paceLbsPerWeek, 0), paceCeilingLbsPerWeek(for: goal))
        : 0
    let goalDelta: Double
    switch goal {
    case .loseFat: goalDelta = -500 * pace
    case .maintain: goalDelta = 0
    case .leanBulk: goalDelta = 500 * pace
    }
    let priorTDEE = currentCentre - goalDelta
    guard priorTDEE > 0 else { return nil }
    let observedWeight = min(0.6, 0.15 + 0.45 * Double(logged.eligibleDays - 10) / 18)
    let calibrated = observedWeight * logged.tdee + (1 - observedWeight) * priorTDEE
    var desired = Int(((calibrated + goalDelta) / 10).rounded()) * 10
    desired = min(max(desired, Int(currentCentre.rounded()) - 300), Int(currentCentre.rounded()) + 300)
    desired = min(max(desired, recommendedCalorieFloor(sex: sex)), 8000)
    if desired < Int(currentCentre.rounded()), logged.averageIntake < currentCentre {
        let intakeFloor = Int((logged.averageIntake / 10).rounded(.up)) * 10
        desired = min(max(desired, intakeFloor), max(Int(currentCentre.rounded()), recommendedCalorieFloor(sex: sex)))
    }
    return desired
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


/// Patch 678: a check-in record's evidence snapshot is
/// frozen history (Patch 255/607) — re-saving or editing
/// must never silently drop its frozen Estimated TDEE
/// line. The CheckInPage upsert rewrote the snapshot from
/// evidence text alone, and a flow re-record with no
/// current estimate did the same; the history tile then
/// lost its "at that check-in" TDEE. When the new snapshot
/// carries no TDEE line and the stored one does, the
/// stored line is carried over verbatim. A new TDEE line
/// (a fresh estimate frozen at record time) wins as
/// before; nothing else in either snapshot is touched.
public func checkInEvidenceSnapshotPreservingFrozenTDEE(
    existing: String?, new: String?
) -> String? {
    func tdeeLine(in snapshot: String?) -> String? {
        guard let snapshot else { return nil }
        // "Estimated TDEE ~2,839 Cal." — the flow's frozen
        // format (CheckInFlowView evidenceSnapshotText),
        // commas and legacy kcal included.
        guard let regex = try? NSRegularExpression(
            pattern: #"Estimated TDEE ~[\d,]+ (?:kcal|Cal)\."#),
              let match = regex.firstMatch(
                in: snapshot,
                range: NSRange(snapshot.startIndex..., in: snapshot)),
              let range = Range(match.range, in: snapshot)
        else { return nil }
        return String(snapshot[range])
    }
    if tdeeLine(in: new) != nil { return new }
    guard let frozen = tdeeLine(in: existing) else { return new }
    guard let new, !new.isEmpty else { return frozen }
    return new + " " + frozen
}
