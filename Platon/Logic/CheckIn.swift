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
    let error = targetRateLbsPerWeek - ratePerWeek
    guard abs(error) > 0.2 else { return 0 }
    let raw = error * 500
    let clamped = min(max(abs(raw), 50), 300) * (raw < 0 ? -1 : 1)
    return Int((clamped / 10).rounded()) * 10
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
    return !recordedWeekStarts.contains { calendar.isDate($0, inSameDayAs: dueWeek) }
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
    return min(max(proposed, floorCentre), Int(currentCentre.rounded()))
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

// MARK: - Meal audit (Patch 284)
//
// Adoption item (BWS logic/flow only, own code): a plain
// review of one day's logged meals against the day's own
// targets. Every flag states the logged numbers it came
// from; nothing is estimated, filled in, or auto-fixed —
// each flag carries the meal (or entry name) its tap-to-fix
// path opens. Thresholds are proposals flagged for veto in
// the Patch 284 companion: a single entry over 60% of the
// calorie centre, and a calorie/macro mismatch beyond the
// larger of 100 cal or 40% of the entry's calories.

/// One logged entry as the audit reads it (values copied
/// from the stored FoodEntry; never recomputed).
public struct MealAuditEntry {
    public let meal: Meal
    public let name: String
    public let calories: Double
    public let protein: Double
    public let carbs: Double
    public let fat: Double

    public init(meal: Meal, name: String, calories: Double,
                protein: Double, carbs: Double, fat: Double) {
        self.meal = meal
        self.name = name
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }
}

/// The day's targets as the audit reads them. Nil bounds
/// simply disable their flag — with no target centre the
/// audit still reports missing meals, duplicates, and
/// mismatches from the log itself.
public struct MealAuditTargets {
    public let calorieCenter: Double?
    public let calorieRangeLow: Double?
    public let calorieRangeTop: Double?
    public let proteinLow: Double?
    public let proteinTop: Double?
    public let carbsTop: Double?
    public let fatTop: Double?

    public init(calorieCenter: Double?, calorieRangeLow: Double?,
                calorieRangeTop: Double?, proteinLow: Double?,
                proteinTop: Double?, carbsTop: Double?, fatTop: Double?) {
        self.calorieCenter = calorieCenter
        self.calorieRangeLow = calorieRangeLow
        self.calorieRangeTop = calorieRangeTop
        self.proteinLow = proteinLow
        self.proteinTop = proteinTop
        self.carbsTop = carbsTop
        self.fatTop = fatTop
    }
}

public enum MealAuditFlagKind: Equatable {
    case nothingLogged
    case missingMeal
    case caloriesUnderRange
    case caloriesOverRange
    case proteinLow
    case carbsOver
    case fatOver
    case outlierEntry
    case macroMismatch
    case possibleDuplicate
}

/// One audit finding: plain title, the logged numbers
/// behind it, and where its fix tap goes (`meal` opens
/// Add Food for that meal; `entryName` opens that entry's
/// edit page; neither opens the Full Breakdown).
public struct MealAuditFlag: Equatable {
    public let kind: MealAuditFlagKind
    public let title: String
    public let detail: String
    public let meal: Meal?
    public let entryName: String?

    public init(kind: MealAuditFlagKind, title: String, detail: String,
                meal: Meal?, entryName: String?) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.meal = meal
        self.entryName = entryName
    }
}

/// Audit one day. `dayIsComplete` is false for today (meals
/// not yet logged are "not logged yet", and under-range /
/// protein-low stay silent — the day is not finished) and
/// true for a past day. Snacks are never "missing": they
/// are optional by design. Numbers round to nearest for
/// display (Patch 263); comparisons use the raw sums.
public func mealAudit(
    entries: [MealAuditEntry],
    targets: MealAuditTargets,
    dayIsComplete: Bool
) -> [MealAuditFlag] {
    func whole(_ value: Double) -> Int { Int(value.rounded()) }
    guard !entries.isEmpty else {
        return [MealAuditFlag(
            kind: .nothingLogged,
            title: dayIsComplete ? "Nothing logged" : "Nothing logged yet",
            detail: dayIsComplete
                ? "No food was logged this day."
                : "No food logged yet today. Tap to add your first meal.",
            meal: .breakfast, entryName: nil)]
    }

    var flags: [MealAuditFlag] = []
    let calories = entries.reduce(0) { $0 + $1.calories }
    let protein = entries.reduce(0) { $0 + $1.protein }
    let carbs = entries.reduce(0) { $0 + $1.carbs }
    let fat = entries.reduce(0) { $0 + $1.fat }

    // Missing main meals (snacks optional, never flagged).
    for meal in [Meal.breakfast, Meal.lunch, Meal.dinner]
    where !entries.contains(where: { $0.meal == meal }) {
        flags.append(MealAuditFlag(
            kind: .missingMeal,
            title: dayIsComplete ? "\(meal.label) not logged" : "\(meal.label) not logged yet",
            detail: dayIsComplete
                ? "No \(meal.label.lowercased()) entries this day. Tap to add what you ate, or leave it if you skipped it."
                : "No \(meal.label.lowercased()) entries yet. Tap to add food.",
            meal: meal, entryName: nil))
    }

    if dayIsComplete, let low = targets.calorieRangeLow, calories < low {
        flags.append(MealAuditFlag(
            kind: .caloriesUnderRange,
            title: "Calories under range",
            detail: "\(whole(calories)) Cal logged, range starts at \(whole(low)) Cal. A meal may be missing from the log.",
            meal: nil, entryName: nil))
    }
    if let top = targets.calorieRangeTop, calories > top {
        flags.append(MealAuditFlag(
            kind: .caloriesOverRange,
            title: "Calories over range",
            detail: "\(whole(calories)) Cal logged, range tops out at \(whole(top)) Cal (\(whole(calories - top)) over).",
            meal: nil, entryName: nil))
    }
    if dayIsComplete, let low = targets.proteinLow, protein < low {
        flags.append(MealAuditFlag(
            kind: .proteinLow,
            title: "Protein low",
            detail: targets.proteinTop.map {
                "\(whole(protein))g logged, target \(whole(low))–\(whole($0))g. Tap to add a protein food to dinner."
            } ?? "\(whole(protein))g logged, target starts at \(whole(low))g. Tap to add a protein food to dinner.",
            meal: .dinner, entryName: nil))
    }
    if let top = targets.carbsTop, carbs > top {
        flags.append(MealAuditFlag(
            kind: .carbsOver,
            title: "Carbs over target",
            detail: "\(whole(carbs))g logged, target tops out at \(whole(top))g.",
            meal: nil, entryName: nil))
    }
    if let top = targets.fatTop, fat > top {
        flags.append(MealAuditFlag(
            kind: .fatOver,
            title: "Fat over target",
            detail: "\(whole(fat))g logged, target tops out at \(whole(top))g.",
            meal: nil, entryName: nil))
    }

    // Per-entry checks: one entry dominating the day, and
    // calories that disagree with the entry's own macros.
    for entry in entries {
        if let center = targets.calorieCenter, center > 0,
           entry.calories > 0.6 * center {
            flags.append(MealAuditFlag(
                kind: .outlierEntry,
                title: "One entry is most of the day",
                detail: "\(entry.name) is \(whole(entry.calories)) Cal of a \(whole(center)) Cal target. Tap to check the serving.",
                meal: entry.meal, entryName: entry.name))
        }
        let macroCalories = 4 * entry.protein + 4 * entry.carbs + 9 * entry.fat
        if entry.calories > 0,
           abs(entry.calories - macroCalories) > max(100, 0.4 * entry.calories) {
            flags.append(MealAuditFlag(
                kind: .macroMismatch,
                title: "Calories don't match macros",
                detail: "\(entry.name): \(whole(entry.calories)) Cal logged, macros add up to about \(whole(macroCalories)) Cal. Tap to check the values.",
                meal: entry.meal, entryName: entry.name))
        }
    }

    // Same food, same meal, same calories twice: possibly
    // logged twice. Identical repeat servings are legitimate,
    // so this only ever asks.
    var seen: [String: Int] = [:]
    for entry in entries {
        let key = "\(entry.meal.rawValue)|\(entry.name.lowercased())|\(whole(entry.calories))"
        seen[key, default: 0] += 1
        if seen[key] == 2 {
            flags.append(MealAuditFlag(
                kind: .possibleDuplicate,
                title: "Logged twice?",
                detail: "\(entry.name) (\(whole(entry.calories)) Cal) appears twice in \(entry.meal.label). Tap to check one of them.",
                meal: entry.meal, entryName: entry.name))
        }
    }

    return flags
}
