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
// Patch 357 (user Dec 20, 2026): the cycle RESETS after the
// deload ends — the next day is week 1 of the next cycle, and
// cycles repeat from the stored start date until the mesocycle
// is turned off or the start date is cleared/changed. The old
// assumption (phase .off forever after one cycle) is gone.
// Fatigue extension weeks belong to the cycle they were added
// in (the anchored first cycle); later cycles run the plain
// hard + deload length, so an old extension never stretches
// every future cycle.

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

/// Patch 574: a mesocycle week is a training week, so its
/// boundaries land on the profile's week-start day — the
/// same day the Schedule week begins. Michael, Dec 27,
/// 2026: cycle anchored Sunday Dec 20 with a Monday week
/// start, so Sunday rest day already read "Week 2 of 5 ·
/// reps 77%" while Mon Dec 21–Sat Dec 26 were complete
/// and Week 2 had not begun. The aligned anchor is the
/// first week-start day on or after `date` (Sunday Dec 20
/// → Monday Dec 21; an already-aligned date is itself),
/// so Week 1 runs Mon Dec 21–Sun Dec 27 and Week 2 starts
/// Mon Dec 28. Forward, never back: snapping back would
/// put Dec 27 in Week 3. Every cycle boundary after the
/// anchor is a whole number of weeks later, so aligning
/// the anchor aligns the whole repeating cycle.
public func mesocycleAlignedStartDate(_ date: Date, weekStart: WeekStart) -> Date {
    let start = mesocycleCalendar.startOfDay(for: date)
    let targetWeekday = weekStart == .sunday ? 1 : 2
    let weekday = mesocycleCalendar.component(.weekday, from: start)
    let daysForward = (targetWeekday - weekday + 7) % 7
    return mesocycleCalendar.date(byAdding: .day, value: daysForward, to: start) ?? start
}

/// Where `today` sits in the repeating mesocycle (Patch 357):
/// the 1-based cycle number, the 0-based week inside that
/// cycle, and how many fatigue-extension deload weeks the
/// CURRENT cycle carries (only the anchored first cycle can
/// carry them; see the file header). Nil before `startDate`
/// or when hardWeeks is below 1.
public struct MesocycleCyclePosition: Equatable {
    public var cycleNumber: Int
    public var weekIndex: Int
    public var extraDeloadWeeks: Int

    public init(cycleNumber: Int, weekIndex: Int, extraDeloadWeeks: Int) {
        self.cycleNumber = cycleNumber
        self.weekIndex = weekIndex
        self.extraDeloadWeeks = extraDeloadWeeks
    }
}

public func mesocycleCyclePosition(
    startDate: Date, today: Date, hardWeeks: Int,
    deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0
) -> MesocycleCyclePosition? {
    guard hardWeeks >= 1 else { return nil }
    let offset = mesocycleDaysBetween(startDate, today)
    guard offset >= 0 else { return nil }
    let deload = max(1, deloadWeeks)
    let extra = max(0, extraDeloadWeeks)
    let week = offset / 7
    let firstCycleWeeks = hardWeeks + deload + extra
    if week < firstCycleWeeks {
        return MesocycleCyclePosition(cycleNumber: 1, weekIndex: week, extraDeloadWeeks: extra)
    }
    let cycleWeeks = hardWeeks + deload
    let weeksAfterFirst = week - firstCycleWeeks
    return MesocycleCyclePosition(
        cycleNumber: 2 + weeksAfterFirst / cycleWeeks,
        weekIndex: weeksAfterFirst % cycleWeeks,
        extraDeloadWeeks: 0)
}

/// First day of the cycle containing `today` (the stored
/// `startDate` itself for cycle 1 and for prestart dates).
/// Nil only when `startDate` is nil or hardWeeks is below 1.
public func mesocycleCurrentCycleStartDate(
    startDate: Date?, today: Date = Date(), hardWeeks: Int,
    deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0
) -> Date? {
    guard let startDate, hardWeeks >= 1 else { return nil }
    let start = mesocycleCalendar.startOfDay(for: startDate)
    guard let position = mesocycleCyclePosition(
        startDate: start, today: today, hardWeeks: hardWeeks,
        deloadWeeks: deloadWeeks, extraDeloadWeeks: extraDeloadWeeks)
    else { return start }
    let deload = max(1, deloadWeeks)
    let firstCycleWeeks = hardWeeks + deload + max(0, extraDeloadWeeks)
    let weeksBefore = position.cycleNumber == 1
        ? 0
        : firstCycleWeeks + (position.cycleNumber - 2) * (hardWeeks + deload)
    return mesocycleCalendar.date(byAdding: .day, value: 7 * weeksBefore, to: start)
}

/// Patch 386: first day of the mesocycle week containing
/// `today`. Scaled targets run by this week, not by the
/// last session: training the same exercise Monday and
/// Thursday must not let Monday move Thursday's target.
/// Nil before the start date or when hardWeeks is below 1.
public func mesocycleCurrentWeekStartDate(
    startDate: Date?, today: Date = Date(), hardWeeks: Int,
    deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0
) -> Date? {
    guard let startDate, hardWeeks >= 1,
          let position = mesocycleCyclePosition(
            startDate: startDate, today: today, hardWeeks: hardWeeks,
            deloadWeeks: deloadWeeks, extraDeloadWeeks: extraDeloadWeeks),
          let cycleStart = mesocycleCurrentCycleStartDate(
            startDate: startDate, today: today, hardWeeks: hardWeeks,
            deloadWeeks: deloadWeeks, extraDeloadWeeks: extraDeloadWeeks)
    else { return nil }
    return mesocycleCalendar.date(
        byAdding: .day, value: 7 * position.weekIndex, to: cycleStart)
}

/// Patch 384: the stored anchor to write when the user edits
/// the CURRENT cycle's start date in Settings. Cycles reset
/// automatically after the deload (Patch 357), so the date
/// Settings shows is the current cycle's first day, not the
/// original anchor the repeating math counts from — showing
/// the anchor made it look like nothing had reset and the
/// start had to be moved by hand (Michael, Dec 20, 2026).
/// Editing that displayed date shifts the whole schedule by
/// the same number of days: the anchor moves by the edit's
/// delta, so the cycle number and week position are
/// preserved and only the boundaries move. With no stored
/// anchor (or a prestart anchor, where current == stored)
/// the picked date is the anchor. Normalised to start-of-day.
public func mesocycleStoredStartDate(
    forCurrentCycleStart picked: Date, storedStartDate: Date?,
    today: Date = Date(), hardWeeks: Int,
    deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0
) -> Date {
    let pickedStart = mesocycleCalendar.startOfDay(for: picked)
    guard let storedStartDate,
          let currentStart = mesocycleCurrentCycleStartDate(
            startDate: storedStartDate, today: today,
            hardWeeks: hardWeeks, deloadWeeks: deloadWeeks,
            extraDeloadWeeks: extraDeloadWeeks)
    else { return pickedStart }
    let anchorOffset = mesocycleDaysBetween(storedStartDate, currentStart)
    return mesocycleCalendar.date(
        byAdding: .day, value: -anchorOffset, to: pickedStart) ?? pickedStart
}

/// Patch 675: first day of the schedule week containing
/// `date` under `weekStart` (the week-start day on or
/// before it). The forward snap above
/// (`mesocycleAlignedStartDate`) is for scheduling a
/// future start; this containing-week form is for edits
/// that must keep today inside the same mesocycle week.
public func mesocycleWeekStartDate(containing date: Date, weekStart: WeekStart) -> Date {
    let start = mesocycleCalendar.startOfDay(for: date)
    let targetWeekday = weekStart == .sunday ? 1 : 2
    let weekday = mesocycleCalendar.component(.weekday, from: start)
    let daysBack = (weekday - targetWeekday + 7) % 7
    return mesocycleCalendar.date(byAdding: .day, value: -daysBack, to: start) ?? start
}

/// Patch 675 (P0, default pick flagged): the stored
/// anchor to write when "bring deload forward" is
/// applied. The old write anchored `hardWeeks` before
/// TODAY, so on any day but the week-start day the
/// anchor sat mid-week and the Patch 574 root aligner
/// snapped it forward to the next week-start day —
/// pushing the deload start into the future and
/// leaving today in peak (audit Dec 29, 2026: broken
/// 6 of 7 days). The deload instead takes over the
/// CURRENT schedule week: the anchor is `hardWeeks`
/// before this week's first day, so today is a deload
/// day on every weekday, the anchor stays on the
/// week-start day (the aligner is a no-op), the deload
/// ends on the week's last day, and the next cycle's
/// week 1 begins on the next week-start day. Days
/// earlier this week read as deload too — that is the
/// "deload now starts this week" the applied copy
/// already promised. Applying on the week's last day
/// leaves one deload day before the reset; flagged.
public func mesocycleBringDeloadForwardStartDate(
    today: Date, hardWeeks: Int, weekStart: WeekStart
) -> Date {
    let currentWeekStart = mesocycleWeekStartDate(containing: today, weekStart: weekStart)
    return mesocycleCalendar.date(
        byAdding: .day, value: -7 * max(1, hardWeeks), to: currentWeekStart
    ) ?? currentWeekStart
}

/// Patch 675: the schedule an edit re-anchors to — the
/// stored anchor plus the fatigue-extension weeks that
/// belong with it. Both must be written together: an
/// extension only ever rides the anchored first cycle
/// (Patch 357), so moving the anchor without it would
/// stretch or drop a deload invisibly.
public struct MesocycleReanchoredSchedule: Equatable {
    public var startDate: Date
    public var extraDeloadWeeks: Int

    public init(startDate: Date, extraDeloadWeeks: Int) {
        self.startDate = startDate
        self.extraDeloadWeeks = extraDeloadWeeks
    }
}

/// Patch 675 (P0, default pick flagged): re-anchor a
/// running mesocycle for a length or week-start edit
/// so today keeps its week and phase. Length edits
/// used to write only the new length and let the
/// repeating-cycle math reinterpret every week from
/// the original anchor: lengthening the deload in
/// cycle 2 read today as peak (the deload cancelled
/// itself), lengthening hard weeks during a deload
/// did the same, and a week-start change snapped the
/// anchor forward up to six days, dropping today a
/// week. The new anchor is instead counted back from
/// the current schedule week (under the week-start in
/// force after the edit), preserving:
/// - build weeks keep their week number, unless the
///   cycle shrinks below them — then the last build
///   week, because phase wins over week number when
///   both cannot survive (a 1-hard-week cycle has no
///   build week at all, so week 1 reads peak);
/// - peak stays peak (it is always the final hard
///   week, so its number moves with the length);
/// - deload keeps its offset into the deload, so
///   lengthening hard weeks or the deload can never
///   cancel a deload already under way, and
///   lengthening the deload extends its end by the
///   added weeks. Shortening the deload past today
///   keeps today as the final deload week via
///   extension weeks, so the next cycle still runs
///   the new plain length.
/// The current cycle becomes the anchored first
/// cycle, so the displayed cycle count restarts at 1
/// after such an edit (no stored cycle count exists
/// to preserve; flagged) and a stale extension from
/// an earlier cycle is cleared rather than carried.
/// Prestart (or an invalid old length) keeps the
/// Patch 574 rule: the future anchor aligns forward
/// to the week-start day and the new length simply
/// governs the cycle when it begins.
public func mesocycleReanchoredSchedule(
    startDate: Date, today: Date,
    oldHardWeeks: Int, oldDeloadWeeks: Int, extraDeloadWeeks: Int,
    newHardWeeks: Int, newDeloadWeeks: Int, weekStart: WeekStart
) -> MesocycleReanchoredSchedule {
    let extra = max(0, extraDeloadWeeks)
    guard oldHardWeeks >= 1, newHardWeeks >= 1,
          let position = mesocycleCyclePosition(
            startDate: startDate, today: today, hardWeeks: oldHardWeeks,
            deloadWeeks: oldDeloadWeeks, extraDeloadWeeks: extra)
    else {
        return MesocycleReanchoredSchedule(
            startDate: mesocycleAlignedStartDate(startDate, weekStart: weekStart),
            extraDeloadWeeks: extra)
    }
    let week = position.weekIndex
    let newWeek: Int
    if week < oldHardWeeks - 1 {
        newWeek = min(week, max(0, newHardWeeks - 2))
    } else if week == oldHardWeeks - 1 {
        newWeek = newHardWeeks - 1
    } else {
        newWeek = newHardWeeks + (week - oldHardWeeks)
    }
    var newExtra = position.cycleNumber == 1 ? extra : 0
    if week >= oldHardWeeks {
        let deloadOffset = week - oldHardWeeks
        let newDeload = max(1, newDeloadWeeks)
        if deloadOffset >= newDeload {
            newExtra = max(newExtra, deloadOffset - newDeload + 1)
        }
    }
    let currentWeekStart = mesocycleWeekStartDate(containing: today, weekStart: weekStart)
    let anchor = mesocycleCalendar.date(
        byAdding: .day, value: -7 * newWeek, to: currentWeekStart) ?? currentWeekStart
    return MesocycleReanchoredSchedule(startDate: anchor, extraDeloadWeeks: newExtra)
}

/// Patch 675 (P0, default pick flagged): the start
/// picker is an explicit reset, not a silent move.
/// Picking a date restarts the cycle with week 1 on
/// the week-start day of the picked week, and today
/// is recalculated from there; the caller clears any
/// fatigue extension, which belonged to the old
/// cycle. The containing week (not the forward snap)
/// is used so picking a day this week starts week 1
/// this week instead of prestarting next week.
public func mesocycleResetStartDate(pickedDate: Date, weekStart: WeekStart) -> Date {
    mesocycleWeekStartDate(containing: pickedDate, weekStart: weekStart)
}

/// Patch 675: the start picker is constrained to
/// today or earlier, so a reset can never silently
/// prestart the cycle and turn today off. The one
/// exception is a cycle already scheduled to start
/// in the future (enabling mid-week begins next
/// week-start day, Patch 574): its displayed start
/// stays selectable, so the picker value is never
/// outside its own range.
public func mesocycleStartPickerRange(
    today: Date, currentCycleStart: Date?
) -> ClosedRange<Date> {
    let todayStart = mesocycleCalendar.startOfDay(for: today)
    let displayedStart = currentCycleStart.map {
        mesocycleCalendar.startOfDay(for: $0)
    } ?? todayStart
    return Date.distantPast...max(todayStart, displayedStart)
}

/// The mesocycle phase on `today` for cycles anchored on
/// `startDate` (Patch 357: cycles repeat — after the deload
/// ends, the next cycle's week 1 begins the following day).
///
/// One cycle is `hardWeeks` hard weeks plus `deloadWeeks`
/// deload weeks (plus any fatigue `extraDeloadWeeks` on the
/// anchored first cycle only). Weeks are 7 calendar days:
/// weeks 1 through hardWeeks - 1 are build weeks, the last
/// hard week is the peak week, and the following deload
/// weeks are deload weeks. Before `startDate`, or when
/// hardWeeks is below 1, the phase is .off; after the start
/// it never returns .off. `deloadWeeks` below 1 clamps to 1.
public func phase(startDate: Date, today: Date, hardWeeks: Int, deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0) -> CyclePhase {
    guard let position = mesocycleCyclePosition(
        startDate: startDate, today: today, hardWeeks: hardWeeks,
        deloadWeeks: deloadWeeks, extraDeloadWeeks: extraDeloadWeeks)
    else { return .off }
    if position.weekIndex < hardWeeks - 1 {
        return .build(week: position.weekIndex + 1)
    }
    if position.weekIndex == hardWeeks - 1 {
        return .peak
    }
    return .deload
}

/// Patch 723 (Michael, Jan 1, 2027): plain history label
/// for the mesocycle week a workout fell in — "Ramp
/// Week 1", "Peak Week", "Deload" (mockup B, plain
/// muted text). New sessions stamp this at Finish so an
/// anchor shift never reinterprets them; unstamped
/// history derives it here. Derivation is bounded:
/// never a future date, and before the anchor only the
/// one cycle immediately preceding it (Michael's
/// Dec 16/18, 2026 deload sits in that cycle; older
/// history predates the cycle and stays unlabelled
/// rather than inventing weeks). Ramp wording only
/// while the ramp is on; otherwise "Week N".
public func mesocycleWeekLabel(
    on date: Date, startDate: Date?, hardWeeks: Int,
    deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0,
    rampEnabled: Bool, weekStart: WeekStart,
    allowPreviousCycle: Bool = false, today: Date = Date()
) -> String? {
    guard let startDate, hardWeeks >= 1,
          mesocycleDaysBetween(date, today) >= 0 else { return nil }
    let aligned = mesocycleAlignedStartDate(startDate, weekStart: weekStart)
    let offset = mesocycleDaysBetween(aligned, date)
    func label(weekIndex: Int) -> String {
        if weekIndex < hardWeeks - 1 {
            return rampEnabled ? "Ramp Week \(weekIndex + 1)" : "Week \(weekIndex + 1)"
        }
        return weekIndex == hardWeeks - 1 ? "Peak Week" : "Deload"
    }
    if offset >= 0 {
        switch phase(startDate: aligned, today: date, hardWeeks: hardWeeks,
                     deloadWeeks: deloadWeeks,
                     extraDeloadWeeks: extraDeloadWeeks) {
        case .build(let week): return label(weekIndex: week - 1)
        case .peak: return "Peak Week"
        case .deload: return "Deload"
        case .off: return nil
        }
    }
    guard allowPreviousCycle else { return nil }
    let cycleWeeks = hardWeeks + max(1, deloadWeeks)
    let weeksBefore = (-offset + 6) / 7
    guard weeksBefore <= cycleWeeks else { return nil }
    return label(weekIndex: cycleWeeks - weeksBefore)
}

/// Last day of hard training in the cycle containing
/// `today` (Patch 357: after a reset this is the NEW cycle's
/// hard end, not the anchored first cycle's). Before the
/// start date it is the first cycle's. A nil start date
/// returns nil, so callers hide the date.
public func mesocycleHardTrainingEndDate(
    startDate: Date?, hardWeeks: Int,
    deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0, today: Date = Date()
) -> Date? {
    guard hardWeeks >= 1,
          let cycleStart = mesocycleCurrentCycleStartDate(
            startDate: startDate, today: today, hardWeeks: hardWeeks,
            deloadWeeks: deloadWeeks, extraDeloadWeeks: extraDeloadWeeks)
    else { return nil }
    return mesocycleCalendar.date(byAdding: .day, value: 7 * hardWeeks - 1, to: cycleStart)
}

/// Last day of the deload in the cycle containing `today`:
/// the current cycle's start plus its hard weeks and deload
/// weeks (fatigue extensions count only on the anchored
/// first cycle, Patch 357), minus one day. A nil start date
/// returns nil.
public func mesocycleDeloadEndDate(
    startDate: Date?, hardWeeks: Int, deloadWeeks: Int = 1,
    extraDeloadWeeks: Int = 0, today: Date = Date()
) -> Date? {
    guard let startDate, hardWeeks >= 1,
          let cycleStart = mesocycleCurrentCycleStartDate(
            startDate: startDate, today: today, hardWeeks: hardWeeks,
            deloadWeeks: deloadWeeks, extraDeloadWeeks: extraDeloadWeeks)
    else { return nil }
    // Extensions ride the anchored first cycle only; a reset
    // cycle's deload is the plain length. Prestart reads as
    // the first cycle, extensions included.
    let position = mesocycleCyclePosition(
        startDate: startDate, today: today, hardWeeks: hardWeeks,
        deloadWeeks: deloadWeeks, extraDeloadWeeks: extraDeloadWeeks)
    let extra = position?.extraDeloadWeeks ?? max(0, extraDeloadWeeks)
    return mesocycleCalendar.date(
        byAdding: .day,
        value: 7 * (hardWeeks + max(1, deloadWeeks) + extra) - 1,
        to: cycleStart)
}

/// Patch 542: every deload interval overlapping
/// the given range, for pale chart shading. Cycles
/// repeat from the anchor exactly as `phase` computes them
/// (fatigue extension weeks on the anchored first cycle
/// only). Intervals are clamped to the range; a range
/// entirely before the anchor, or hardWeeks below 1, yields
/// none. Pure and unit-tested.
public func mesocycleDeloadIntervals(
    startDate: Date, hardWeeks: Int, deloadWeeks: Int = 1,
    extraDeloadWeeks: Int = 0,
    rangeStart: Date, rangeEnd: Date
) -> [(start: Date, end: Date)] {
    guard hardWeeks >= 1, rangeEnd > rangeStart else { return [] }
    let anchor = mesocycleCalendar.startOfDay(for: startDate)
    let deload = max(1, deloadWeeks)
    let extra = max(0, extraDeloadWeeks)
    var intervals: [(start: Date, end: Date)] = []
    var cycleStart = anchor
    var isFirstCycle = true
    // Bounded walk: at most one interval per cycle, and the
    // loop stops once a cycle starts past the range.
    while cycleStart <= rangeEnd {
        let cycleDeloadWeeks = deload + (isFirstCycle ? extra : 0)
        guard let deloadStart = mesocycleCalendar.date(
                byAdding: .day, value: 7 * hardWeeks, to: cycleStart),
              let deloadEnd = mesocycleCalendar.date(
                byAdding: .day, value: 7 * cycleDeloadWeeks, to: deloadStart),
              let nextCycle = mesocycleCalendar.date(
                byAdding: .day, value: 7 * (hardWeeks + cycleDeloadWeeks),
                to: cycleStart)
        else { break }
        if deloadEnd > rangeStart, deloadStart < rangeEnd {
            intervals.append((
                start: max(deloadStart, rangeStart),
                end: min(deloadEnd, rangeEnd)
            ))
        }
        cycleStart = nextCycle
        isFirstCycle = false
    }
    return intervals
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

// MARK: - Ramp-up + single-number targets (Patch 268)
//
// User Dec 16, 2026: some lifters ramp a cycle — week 1 at
// ~60% reps, building to 100% (failure) on the final hard
// week before the deload. No ramp existed before (only RIR
// guidance text); these pure rules back the new setting.

/// The one deload line (Patch 268, shortened in 268.1):
/// percentages from the user's own mesocycle settings,
/// nothing else. No "Deload Week:" prefix — both surfaces
/// already title themselves "Mesocycle · Deload week", and
/// the prefix pushed "Reps: 60%" onto a second line
/// (user screenshot Dec 16, 2026).
public func deloadWeekSummary(weightPct: Double, setsPct: Double, repsPct: Double) -> String {
    "Weight: \(Int((weightPct * 100).rounded()))% - Sets: \(Int((setsPct * 100).rounded()))% - Reps: \(Int((repsPct * 100).rounded()))%"
}

/// Ramp reps % for a 1-based hard `week`: linear from
/// `startPct` in week 1 to `endPct` in the final hard week
/// (the peak week, normally 100% — to failure). A 1-week
/// cycle is all peak, so it reads `endPct`. Inputs clamp to
/// 10%...100% and end never sits below start.
public func mesocycleRampRepsPct(week: Int, hardWeeks: Int, startPct: Double, endPct: Double) -> Double {
    let start = min(1, max(0.1, startPct))
    let end = min(1, max(start, endPct))
    let weeks = max(1, hardWeeks)
    guard weeks > 1 else { return end }
    let clampedWeek = min(weeks, max(1, week))
    let progress = Double(clampedWeek - 1) / Double(weeks - 1)
    return start + (end - start) * progress
}

/// The single rep target shown under an exercise name
/// (Patch 268 — never a range). `baselineBestReps` is the
/// weekly usual performance a ramp/deload percentage
/// scales (Patch 386: never merely the last session when
/// that session sits in the same scaled week); without a
/// baseline, the midpoint of the normal rep range scales
/// the same way. Always at least 1.
public func singleRepTarget(
    baselineBestReps: Int?, repRange: ClosedRange<Int>, repsPct: Double,
    overloadReps: Int = 0
) -> Int {
    let pct = min(1, max(0.1, repsPct))
    let base: Double
    if let baselineBestReps, baselineBestReps > 0 {
        base = Double(baselineBestReps)
    } else {
        base = Double(repRange.lowerBound + repRange.upperBound) / 2
    }
    // Patch 420 (trap #3): the peak/ramp-end target carries
    // a +1 rep overload term. Without it, peak = 100% of
    // last cycle's best and following targets exactly
    // never exceeded the first baseline, cycle after cycle.
    return max(1, Int((base * pct).rounded()) + max(0, overloadReps))
}

/// Patch 500: a scaled target must never ask for reps the
/// lifter has not demonstrated this week. Michael, Dec 23,
/// 2026: Pec Deck Fly Monday 95 x 8, Wednesday of the same
/// ramp week read "Ramp target: 11 reps" with a 95 x 11
/// ghost. The 11 came from the rep-range midpoint fallback
/// (Pec Deck range 12...20, midpoint 16, ramp week 1 at
/// 70% = 11) because no pre-cycle baseline qualified — a
/// range guess outranked Monday's actual performance and
/// asked for +3 reps three days later.
///
/// Rules:
/// - Demonstrated earlier in the SAME mesocycle week: cap
///   at the demonstrated best. Monday's 8 caps Wednesday
///   at 8, whatever the baseline or midpoint said. The
///   weekly target still cannot be raised by Monday
///   (Patch 386); it can only be corrected down to what
///   was actually done.
/// - No pre-cycle baseline, demonstrated in an earlier
///   week of this cycle: the midpoint guess re-anchors to
///   the demonstrated performance, in both directions
///   (Patch 649: beating the guess raises the target —
///   Cable Curl 30 x 9 in Week 1 asks 10 in Week 2, not
///   the midpoint's 8). Implied usual =
///   demonstrated / that week's ramp %, scaled by the
///   current week's %, so 8 at 70% reads 8 this week,
///   9 at 80% next week, 11 at 100% peak (+1 overload
///   term = 12) — progression by about a rep a week, not
///   a jump back to the midpoint number. Hitting the
///   target exactly implies a usual that reproduces the
///   raw target, so a met target still progresses.
/// - Patch 617 (Michael's pick A, Dec 28, 2026): a real
///   pre-cycle baseline re-anchors UP when an earlier
///   ramp week BEAT its target. Smith Incline usual 8:
///   week 1 at 70% asked 6, he did 7, and week 2 at
///   77.5% still asked 6 with a down arrow — a ramp
///   asking for less than he just did. Beating the
///   percentage implies a higher usual (7 / 70% = 10),
///   so later weeks scale the re-anchored usual (77.5%
///   of 10 = 8). Meeting or missing the target leaves
///   the baseline alone: Cable Lateral Raise usual 12,
///   week 1 asked 8, he did 8, week 2 stays 77.5% of
///   12 = 9. One under-target session never rewrites
///   the baseline down, and the re-anchor never lowers
///   a target — it only replaces a stale usual with the
///   one the demonstrated reps imply, nothing beyond.
/// Patch 649: one demonstrated session of an exercise
/// inside the current cycle — its best completed
/// working/drop reps, the ramp % in force that week
/// (nil when that week carries no ramp %), and whether
/// it sits in the current mesocycle week. The ramp rule
/// below reads EVERY such session, not only the most
/// recent one: Smith Incline Monday Week 1 beat its
/// target (45 x 7 against 6), Thursday's repeat (45 x 6)
/// became "previous", and a latest-session-only rule
/// never saw Monday's beat, so Week 2 stayed at 6
/// instead of re-anchoring to 8 (Simulator, Dec 29,
/// 2026). Cable Curl is the twin case with no pre-cycle
/// baseline at all: a new exercise added in Week 1,
/// 30 x 9 against a midpoint-guess target of 7, read
/// Week 2 target 8 with a down arrow — the midpoint
/// guess only ever corrected DOWN to demonstrated
/// performance, so beating it never raised the target.
/// 9 at 70% implies usual ~13, and 77.5% of that is
/// 10, which is what Week 2 must ask.
public struct MesocycleDemonstratedSession: Equatable {
    public var bestReps: Int
    public var repsPct: Double?
    public var inSameWeek: Bool
    /// Patch 676: load of the top working set those reps
    /// were done at (0 when unknown / bodyweight), so a
    /// beat at a lighter load cannot re-anchor the usual
    /// as if it happened at the baseline load.
    public var weight: Double
    /// Patch 677: overload reps that week's target
    /// carried beyond the percentage (peak + 1). A
    /// ramp-off build week runs at 100% with no
    /// overload, so the percentage alone cannot tell
    /// build from peak.
    public var overloadReps: Int

    public init(
        bestReps: Int, repsPct: Double?, inSameWeek: Bool,
        weight: Double = 0, overloadReps: Int = 0
    ) {
        self.bestReps = bestReps
        self.repsPct = repsPct
        self.inSameWeek = inSameWeek
        self.weight = weight
        self.overloadReps = max(0, overloadReps)
    }
}

/// Patch 676 (default picks flagged): reps done at one
/// load, expressed at another load through the same
/// Epley estimate the PR engine uses — 100 x 10 implies
/// about 9 at 105 and about 11 at 95. A weight change
/// therefore adjusts the usual instead of being ignored
/// (audit Dec 29: weight up/down changed nothing, so a
/// heavier ghost carried the lighter load's rep target).
/// Unknown or bodyweight loads (0) never adjust.
public func mesocycleLoadAdjustedReps(
    reps: Int, fromWeight: Double, toWeight: Double
) -> Int {
    guard reps > 0, fromWeight > 0, toWeight > 0,
          fromWeight.isFinite, toWeight.isFinite,
          fromWeight != toWeight else { return reps }
    let estimatedMax = fromWeight * (1 + Double(reps) / 30)
    let adjusted = 30 * (estimatedMax / toWeight - 1)
    return max(1, Int(adjusted.rounded()))
}

/// Patch 676 (default pick flagged): a scaled target
/// never asks beyond the top of the prescribed range
/// plus 3 (peak's +1 overload over a usual already
/// clamped to range top + 2). Asking for more than
/// that is a load problem, not a rep target — the
/// overload arrow owns stepping the weight up. No
/// lower clamp: ramp week 1 sits below the range on
/// purpose.
public func mesocycleRangeClampedTarget(
    _ target: Int, repRange: ClosedRange<Int>
) -> Int {
    max(1, min(target, repRange.upperBound + 3))
}

/// Patch 649: the ramp adjustment over every
/// demonstrated session in the current cycle.
///
/// - Earlier weeks: the BEST implied usual wins, never
///   merely the latest session. With a pre-cycle
///   baseline, only a session that BEAT its own week's
///   target qualifies (Patch 617), and the target only
///   ever rises to what the best beat implies —
///   meeting or missing a later week never rewrites
///   the baseline down. With no baseline (new exercise
///   added mid-cycle), demonstrated performance IS the
///   anchor and re-anchors both ways: below the
///   midpoint guess it corrects down (Patch 500 Pec
///   Deck), above it it raises (Patch 649 Cable Curl
///   9 at 70% -> Week 2 target 10, not the midpoint's
///   8). The best earlier week anchors, so a later
///   miss cannot drag the implied usual back down.
/// - Same week (Patch 714, Michael Dec 31, 2026): a
///   repeat later in the same mesocycle week targets
///   exactly the best demonstrated earlier that week
///   (load-adjusted). Pec Deck Monday Week 2 95 x 10
///   read Thursday target 9 — the percentage asked
///   for less than he had just done. The same-week
///   best is now both floor and cap: never below
///   demonstrated (714), never above it either
///   (Patch 500: Monday 8 still caps Wednesday's 11
///   at 8). Earlier-week raises never override it.
public func mesocycleRampTargetAdjusted(
    rawTarget: Int,
    baselineBestReps: Int?,
    demonstrated: [MesocycleDemonstratedSession],
    currentRepsPct: Double,
    baselineWeight: Double? = nil,
    repRange: ClosedRange<Int>? = nil,
    currentOverloadReps: Int? = nil
) -> Int {
    // Patch 677: ramp-off build weeks run at 100%
    // without peak's + 1, so the caller states the
    // current overload explicitly there.
    let overload = currentOverloadReps
        ?? (currentRepsPct >= 0.999 ? 1 : 0)
    var candidate = rawTarget
    let earlierAdjusted: [Int] = demonstrated.compactMap { session in
        guard !session.inSameWeek, session.bestReps > 0,
              let pct = session.repsPct, pct > 0, pct <= 1
        else { return nil }
        // Patch 676: demonstrated reps are expressed at
        // the baseline load first — beating the target
        // after dropping the weight is not the same
        // usual, and beating it heavier counts for more.
        let repsAtBaselineLoad = mesocycleLoadAdjustedReps(
            reps: session.bestReps, fromWeight: session.weight,
            toWeight: baselineWeight ?? 0)
        if let baselineBestReps, baselineBestReps > 0 {
            // Patch 617: re-anchor up only on a beaten
            // target — demonstrated reps above what that
            // week's ramp % asked of the frozen usual
            // (peak weeks carry the +1 overload term in
            // what they ask).
            let weekTarget = max(1,
                Int((Double(baselineBestReps) * pct).rounded())
                + session.overloadReps)
            guard repsAtBaselineLoad > weekTarget else { return nil }
        }
        let impliedUsual = Double(
            max(0, repsAtBaselineLoad - session.overloadReps)) / pct
        return Int((impliedUsual * currentRepsPct).rounded()) + overload
    }
    if let bestEarlier = earlierAdjusted.max() {
        if let baselineBestReps, baselineBestReps > 0 {
            candidate = max(rawTarget, bestEarlier)
        } else {
            // No baseline: the midpoint guess gives way
            // to demonstrated performance in both
            // directions — never min() against the guess,
            // which is what held Cable Curl at 8.
            candidate = bestEarlier
        }
    }
    // Patch 714: same-week repeat = best demonstrated
    // this week, expressed at the reference load.
    let sameWeekBest = demonstrated
        .filter { $0.inSameWeek && $0.bestReps > 0 }
        .map {
            mesocycleLoadAdjustedReps(
                reps: $0.bestReps, fromWeight: $0.weight,
                toWeight: baselineWeight ?? 0)
        }.max()
    if let sameWeekBest {
        candidate = sameWeekBest
    }
    // Patch 714: absurd-anchor floor — 1-2 reps on a
    // high-rep prescription is placeholder data (Wrist
    // Curls logged 10 lb x 1), not performance. Floor
    // at the week's percentage of the range bottom;
    // credible low performance (5 in 12...20) and
    // low-rep ranges (deadlift 4...6) stay untouched.
    if let repRange, repRange.lowerBound >= 8, candidate <= 2 {
        let floor = Int(
            (Double(repRange.lowerBound) * currentRepsPct).rounded())
            + overload
        candidate = max(candidate, floor)
    }
    // Patch 676: one outlier beat cannot lock the target
    // far past the prescribed range for the whole cycle.
    if let repRange {
        candidate = mesocycleRangeClampedTarget(candidate, repRange: repRange)
    }
    return max(1, candidate)
}

/// Single-session form, kept for the pinned Patch
/// 500/617 tests; delegates to the list rule above so
/// the two can never drift.
public func mesocycleRampTargetAdjusted(
    rawTarget: Int,
    baselineBestReps: Int?,
    demonstratedBestReps: Int?,
    demonstratedRepsPct: Double?,
    currentRepsPct: Double,
    demonstratedInSameWeek: Bool
) -> Int {
    guard let demonstratedBestReps, demonstratedBestReps > 0 else {
        return rawTarget
    }
    return mesocycleRampTargetAdjusted(
        rawTarget: rawTarget,
        baselineBestReps: baselineBestReps,
        demonstrated: [MesocycleDemonstratedSession(
            bestReps: demonstratedBestReps,
            repsPct: demonstratedRepsPct,
            inSameWeek: demonstratedInSameWeek,
            overloadReps: (demonstratedRepsPct ?? 0) >= 0.999 ? 1 : 0)],
        currentRepsPct: currentRepsPct)
}

/// Patch 500/714: the deload twin of the same-week rule
/// above — a repeat in the same deload week targets
/// exactly the best demonstrated earlier that week
/// (floor and cap). With no same-week demonstration, an
/// absurd anchor cannot drag the target below the
/// deload percentage of the range floor (Patch 714).
public func mesocycleDeloadTargetAdjusted(
    rawTarget: Int,
    demonstrated: [MesocycleDemonstratedSession],
    repRange: ClosedRange<Int>? = nil,
    deloadRepsPct: Double? = nil,
    baselineWeight: Double? = nil
) -> Int {
    var candidate = rawTarget
    if let sameWeekBest = demonstrated
        .filter({ $0.inSameWeek && $0.bestReps > 0 })
        .map({
            mesocycleLoadAdjustedReps(
                reps: $0.bestReps, fromWeight: $0.weight,
                toWeight: baselineWeight ?? 0)
        }).max() {
        candidate = sameWeekBest
    }
    if let repRange, let deloadRepsPct,
       repRange.lowerBound >= 8, candidate <= 2 {
        let floor = Int(
            (Double(repRange.lowerBound) * deloadRepsPct).rounded())
        candidate = max(candidate, floor)
    }
    return max(1, candidate)
}

public func mesocycleDeloadTargetAdjusted(
    rawTarget: Int,
    demonstratedBestReps: Int?,
    demonstratedInSameWeek: Bool
) -> Int {
    guard demonstratedInSameWeek,
          let demonstratedBestReps, demonstratedBestReps > 0
    else { return rawTarget }
    return mesocycleDeloadTargetAdjusted(
        rawTarget: rawTarget,
        demonstrated: [MesocycleDemonstratedSession(
            bestReps: demonstratedBestReps, repsPct: nil,
            inSameWeek: true)])
}

/// Patch 420: weekly volume audit. Patch 710 (Michael,
/// Dec 31, 2026): primary muscle only, matching Muscle
/// Coverage — a set counts 1 for its primary muscle(s)
/// and nothing for secondary muscles (was secondary ½).
/// Returns muscles outside the evidence-consistent
/// 10-20 sets/week band, sorted. Advisory only; the
/// program is never auto-changed. `secondaryMuscles`
/// stays in the row shape for callers; it no longer
/// contributes.
public func weeklyVolumeAudit(
    exercises: [(primaryMuscles: [String], secondaryMuscles: [String], sets: Int)]
) -> [(muscle: String, setsPerWeek: Double)] {
    var totals: [String: Double] = [:]
    for exercise in exercises where exercise.sets > 0 {
        for muscle in exercise.primaryMuscles {
            totals[muscle, default: 0] += Double(exercise.sets)
        }
    }
    return totals
        .filter { $0.value < 10 || $0.value > 20 }
        .map { (muscle: $0.key, setsPerWeek: $0.value) }
        .sorted { $0.muscle < $1.muscle }
}

/// Patch 383, generalised in Patch 386: one completed
/// session considered as the scaled-target baseline — the
/// "usual" performance ramp and deload percentages scale.
/// `phase` is the session's mesocycle phase (see
/// `mesocycleBaselinePhase`) and `scalePct` is the rep
/// percentage that session was performed under (Patch
/// 502): 1 for an unscaled session, the ramp % for a
/// build/peak week, the deload reps % for a deload week.
/// A scaled session's reps are un-scaled before they can
/// stand for "usual" — raw deload or ramp reps never do,
/// because scaling them again compounds the reduction.
public struct MesocycleScaledBaselineCandidate: Equatable {
    public var date: Date
    public var bestReps: Int
    public var phase: CyclePhase
    public var scalePct: Double
    /// Patch 676: load of the top working set (0 when
    /// unknown / bodyweight), so the usual can be
    /// expressed at the load actually being lifted.
    public var weight: Double

    public init(date: Date, bestReps: Int, phase: CyclePhase, scalePct: Double = 1, weight: Double = 0) {
        self.date = date
        self.bestReps = bestReps
        self.phase = phase
        self.scalePct = scalePct
        self.weight = weight
    }
}

/// Patch 676: one completed set as the baseline rule
/// reads it. Only the TOP working set of a session can
/// set the usual: drop sets and lighter back-off sets
/// are excluded, because 60 x 15 after 100 x 8 used to
/// set usual 15 and ghost it at 100 (audit Dec 29).
public struct MesocycleSetPerformance: Equatable {
    public var weight: Double
    public var reps: Int
    public var type: SetType
    public var isComplete: Bool

    public init(weight: Double, reps: Int, type: SetType, isComplete: Bool) {
        self.weight = weight
        self.reps = reps
        self.type = type
        self.isComplete = isComplete
    }
}

/// Patch 677 (default pick flagged): whether a set must
/// carry a real load to count as demonstrated. Machine,
/// dumbbell, and barbell work at 0 lb is not a
/// performance — it is a blank field an effort tick
/// filled with the target reps (audit Dec 29: a new
/// loaded exercise fabricated a 0 x target baseline).
/// Bodyweight and other equipment (bands, rings,
/// suspension work) legitimately log 0 load, so their
/// reps stand.
public func mesocycleRequiresLoad(kind: EquipmentKind) -> Bool {
    switch kind {
    case .machine, .dumbbell, .barbell: return true
    case .bodyweight, .other: return false
    }
}

/// The top working set: heaviest completed working set,
/// most reps breaking a load tie. Bodyweight sessions
/// (every load 0) read as most reps at 0. Drop, warmup,
/// and deload-type sets never qualify. Patch 677: with
/// `requiresLoad`, a 0-load set never qualifies either
/// (see `mesocycleRequiresLoad`) — 0 load or 0 reps is
/// not demonstrated performance and cannot set a
/// baseline, a demonstrated session, or a target.
public func mesocycleTopSet(
    _ sets: [MesocycleSetPerformance], requiresLoad: Bool = false
) -> MesocycleSetPerformance? {
    sets.filter {
        $0.isComplete && $0.type == .working && $0.reps > 0
            && (!requiresLoad || $0.weight > 0)
    }
    .max {
        if $0.weight != $1.weight { return $0.weight < $1.weight }
        return $0.reps < $1.reps
    }
}

/// Patch 677 (default pick flagged): what an effort tick
/// may fill and whether it completes the set. Ticking
/// accepts the ghost load/reps into blank fields
/// (Patch 277/386) — but on a loaded exercise with no
/// typed or ghost load, the ghost reps are the target
/// guess, not a performance: they are not filled, the
/// set does not complete, and no 0 x target baseline is
/// fabricated. Typed reps are kept as typed (the user
/// can add the load and tick again); bodyweight/other
/// work completes at 0 load exactly as before.
public func mesocycleEffortTickCompletion(
    weight: Double, ghostWeight: Double?,
    reps: Int, ghostReps: Int?,
    requiresLoad: Bool
) -> (weight: Double, reps: Int, isComplete: Bool) {
    let filledWeight = weight == 0 ? (ghostWeight ?? 0) : weight
    if requiresLoad, filledWeight <= 0 {
        return (weight: filledWeight, reps: reps, isComplete: false)
    }
    let filledReps = reps == 0 ? (ghostReps ?? 0) : reps
    return (weight: filledWeight, reps: filledReps, isComplete: true)
}

/// Patch 676 (default pick flagged, superseding Patch
/// 383's backwards pattern): the phase a past session
/// counts as for scaled-target baseline purposes.
/// Sessions BEFORE the stored cycle start are
/// pre-mesocycle history: they were ordinary training,
/// not fictitious earlier cycles, so they read .off and
/// their top-set reps stand as the usual directly —
/// never un-scaled. Before, a normal 12 done the week
/// before the mesocycle started classified as a deload
/// week of an imaginary cycle, un-scaled to usual 20,
/// and week 1 asked 14 (audit Dec 29). Sessions on or
/// after the start classify through the ordinary
/// repeating-cycle `phase`, so a real prior cycle's
/// ramp/deload sessions still un-scale. Flagged
/// consequence: resetting the start date (Patch 675)
/// makes everything before the new start pre-mesocycle,
/// including a real deload just before it — that
/// deload's reduced reps then read as the usual.
public func mesocycleBaselinePhase(
    startDate: Date, date: Date, hardWeeks: Int,
    deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0
) -> CyclePhase {
    guard hardWeeks >= 1,
          mesocycleDaysBetween(startDate, date) >= 0 else { return .off }
    return phase(
        startDate: startDate, today: date, hardWeeks: hardWeeks,
        deloadWeeks: deloadWeeks, extraDeloadWeeks: extraDeloadWeeks)
}

/// Patch 676: the chosen scaled baseline — usual reps,
/// the load they were demonstrated at, and the session
/// they came from, so the weight ghost scales the same
/// session the reps came from.
public struct MesocycleScaledBaseline: Equatable {
    public var reps: Int
    public var weight: Double
    public var date: Date
    public var phase: CyclePhase

    public init(reps: Int, weight: Double, date: Date, phase: CyclePhase) {
        self.reps = reps
        self.weight = weight
        self.date = date
        self.phase = phase
    }
}

/// Patch 676 (default pick flagged): how far back a
/// baseline session may sit and still count — 12 weeks
/// before the cutoff (about two cycles). An ancient
/// peak no longer outranks a recent deload, and a
/// returning lifter's year-old usual no longer sets
/// this cycle's targets; with nothing inside the
/// window the caller falls back to the range midpoint
/// and demonstrated performance.
public let mesocycleBaselineRecencyDays = 84

/// Patch 383/386/502, reworked in Patch 676: the
/// scaled-target baseline — the usual performance ramp
/// and deload percentages scale. The caller sets the
/// cutoff that makes the target run by week rather
/// than by last session: ramp weeks anchor before the
/// current cycle started, a deload before the current
/// deload week started.
///
/// Rules, in order:
/// - Only sessions inside the recency window before
///   the cutoff qualify (above).
/// - A scaled session un-scales to the usual it
///   implies (bestReps / scalePct, Patch 502);
///   pre-mesocycle sessions (.off, Patch 676) stand as
///   the usual directly, scalePct 1.
/// - Non-deload sessions first, most recent wins; only
///   when none qualifies does the most recent deload
///   session stand in, un-scaled (Patch 502).
/// - Peak miss (Patch 676, flagged): a single peak
///   session below the previous peak / pre-mesocycle
///   usual does not ratchet the next cycle down — one
///   bad peak day kept the old usual. Two peak misses
///   in a row, or build weeks between the peaks that
///   already implied the lower usual, accept it.
/// - Outlier guard (Patch 676, flagged): a most-recent
///   session implying a usual more than 40% away from
///   the median of the next few sessions is one odd
///   day, not the usual; the median stands instead.
/// - Range clamp (Patch 676, flagged): with a rep
///   range, the usual clamps to range top + 2.
public func mesocycleScaledBaseline(
    candidates: [MesocycleScaledBaselineCandidate], before cutoff: Date,
    repRange: ClosedRange<Int>? = nil
) -> MesocycleScaledBaseline? {
    let start = mesocycleCalendar.startOfDay(for: cutoff)
    guard let windowStart = mesocycleCalendar.date(
        byAdding: .day, value: -mesocycleBaselineRecencyDays, to: start)
    else { return nil }
    let eligible = candidates.filter {
        let day = mesocycleCalendar.startOfDay(for: $0.date)
        return $0.bestReps > 0 && day < start && day >= windowStart
    }
    func impliedUsual(_ candidate: MesocycleScaledBaselineCandidate) -> Int {
        let pct = min(1, max(0.1, candidate.scalePct))
        return max(candidate.bestReps, Int((Double(candidate.bestReps) / pct).rounded()))
    }
    func sortedPool(_ pool: [MesocycleScaledBaselineCandidate])
        -> [MesocycleScaledBaselineCandidate] {
        pool.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return impliedUsual($0) > impliedUsual($1)
        }
    }
    let nonDeload = sortedPool(eligible.filter { $0.phase != .deload })
    let pool = nonDeload.isEmpty
        ? sortedPool(eligible.filter { $0.phase == .deload })
        : nonDeload
    guard var chosen = pool.first else { return nil }
    var chosenReps = impliedUsual(chosen)

    // Peak miss: one peak below the previous anchor
    // (earlier peak or pre-mesocycle usual) keeps the
    // anchor, unless the build weeks between them
    // already corroborated the lower usual.
    if chosen.phase == .peak,
       let anchor = pool.dropFirst().first(where: {
           $0.phase == .peak || $0.phase == .off
       }),
       impliedUsual(anchor) > chosenReps {
        let corroboratingBuilds = pool.filter {
            if case .build = $0.phase {
                return $0.date < chosen.date && $0.date > anchor.date
                    && impliedUsual($0) <= chosenReps + 1
            }
            return false
        }.count
        if corroboratingBuilds < 2 {
            chosen = anchor
            chosenReps = impliedUsual(anchor)
        }
    }

    // Outlier guard against the next few sessions in
    // the pool (skipped when the peak rule already
    // moved the choice to an older anchor).
    if chosen.date == pool.first?.date {
        let others = Array(pool.dropFirst().prefix(3))
        if others.count >= 2 {
            let sorted = others.map(impliedUsual).sorted()
            let median = sorted.count % 2 == 1
                ? Double(sorted[sorted.count / 2])
                : Double(sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
            if median > 0,
               Double(chosenReps) > median * 1.4
                || Double(chosenReps) < median * 0.6 {
                chosen = others[0]
                chosenReps = max(1, Int(median.rounded()))
            }
        }
    }

    if let repRange {
        chosenReps = min(chosenReps, repRange.upperBound + 2)
    }
    return MesocycleScaledBaseline(
        reps: max(1, chosenReps), weight: chosen.weight,
        date: chosen.date, phase: chosen.phase)
}

public func mesocycleScaledBaselineBestReps(
    candidates: [MesocycleScaledBaselineCandidate], before cutoff: Date,
    repRange: ClosedRange<Int>? = nil
) -> Int? {
    mesocycleScaledBaseline(
        candidates: candidates, before: cutoff, repRange: repRange)?.reps
}

/// Patch 676 (default pick flagged): the deload weight
/// ghost — usual load scaled by the deload weight %,
/// rounded DOWN to the equipment load step (machine /
/// barbell 5 lb, dumbbell / other 2.5 lb), never below
/// one step. Before, the ghost read unrounded loads
/// like 76.3 that no stack or rack offers (audit
/// Dec 29). At 100% the usual load stands exactly.
public func mesocycleDeloadGhostWeight(
    usualWeight: Double, weightPct: Double, kind: EquipmentKind
) -> Double? {
    guard usualWeight > 0, usualWeight.isFinite else { return nil }
    let pct = min(1, max(0.1, weightPct))
    guard pct < 1 else { return usualWeight }
    let step: Double = switch kind {
    case .machine, .barbell: 5
    case .dumbbell, .bodyweight, .other: 2.5
    }
    return max(step, (usualWeight * pct / step).rounded(.down) * step)
}

/// Patch 677 (default pick flagged): the hard-week rep
/// target with the ramp OFF. Before, hard weeks read
/// the ordinary previous-best target, so usual 10 /
/// peak 10 / deload 6 left next cycle's week 1 asking
/// the deload's 6 — and following the target stalled
/// at 6 forever, while Ask Platón already claimed
/// peak was usual + 1 (audit Dec 29). Ramp-off hard
/// weeks now run on the same weekly usual the ramp
/// scales (baseline anchored before the cycle, range
/// midpoint with no baseline): build weeks ask the
/// usual, peak asks usual + 1, and the cycle after a
/// deload returns to the usual — a demonstrated peak
/// of 11 becomes the next usual, a missed peak keeps
/// the old one (Patch 676 peak-miss guard). Beating
/// an earlier build week re-anchors up and a same-week
/// demonstration caps the rest of the week, exactly
/// the ramp rule at 100%.
public func mesocycleHardWeekTarget(
    baselineBestReps: Int?,
    repRange: ClosedRange<Int>,
    isPeak: Bool,
    demonstrated: [MesocycleDemonstratedSession],
    baselineWeight: Double? = nil
) -> Int {
    let raw = singleRepTarget(
        baselineBestReps: baselineBestReps, repRange: repRange,
        repsPct: 1, overloadReps: isPeak ? 1 : 0)
    return mesocycleRampTargetAdjusted(
        rawTarget: raw,
        baselineBestReps: baselineBestReps,
        demonstrated: demonstrated,
        currentRepsPct: 1,
        baselineWeight: baselineWeight,
        repRange: repRange,
        currentOverloadReps: isPeak ? 1 : 0)
}

// MARK: - Percentage schedule (Patch 677)
//
// Default pick flagged: a percentage edit (ramp on/off,
// ramp start/end, deload reps/sets/weight) made while
// a cycle is running preserves the CURRENT week and
// applies from the next mesocycle week — editing the
// deload % during a build week still reaches that
// cycle's deload, and editing it during the deload
// reaches the next cycle's. Past sessions keep the
// percentages they were performed under: every read
// asks for the percentages effective ON A DATE, so a
// later edit never reinterprets history (audit
// Dec 29: % edits reinterpreted past sessions when
// they were un-scaled). With no cycle running (off
// with no pause, prestart, no start date) an edit
// applies today. The schedule is a JSON segment list
// stored on the profile; the profile's own percentage
// fields stay as the legacy fallback for dates before
// the first segment and for older backups.

/// One full set of mesocycle percentages.
public struct MesocyclePercentages: Codable, Equatable {
    public var rampEnabled: Bool
    public var rampStartRepsPct: Double
    public var rampEndRepsPct: Double
    public var deloadRepsPct: Double
    public var deloadSetsPct: Double
    public var deloadWeightPct: Double

    public init(
        rampEnabled: Bool, rampStartRepsPct: Double,
        rampEndRepsPct: Double, deloadRepsPct: Double,
        deloadSetsPct: Double, deloadWeightPct: Double
    ) {
        self.rampEnabled = rampEnabled
        self.rampStartRepsPct = rampStartRepsPct
        self.rampEndRepsPct = rampEndRepsPct
        self.deloadRepsPct = deloadRepsPct
        self.deloadSetsPct = deloadSetsPct
        self.deloadWeightPct = deloadWeightPct
    }
}

/// Percentages effective from one calendar day
/// (day key, so segments compare lexicographically).
public struct MesocyclePercentageSegment: Codable, Equatable {
    public var effectiveDayKey: String
    public var percentages: MesocyclePercentages

    public init(effectiveDayKey: String, percentages: MesocyclePercentages) {
        self.effectiveDayKey = effectiveDayKey
        self.percentages = percentages
    }
}

/// Decoded schedule, sorted by effective day. Nil when
/// the stored raw is corrupt (callers fall back to the
/// profile fields and must quarantine before any
/// overwrite); empty when nothing is stored.
public func mesocyclePercentageSchedule(
    from raw: String?
) -> [MesocyclePercentageSegment]? {
    guard let raw,
          !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return [] }
    guard let data = raw.data(using: .utf8),
          let decoded = try? JSONDecoder().decode(
            [MesocyclePercentageSegment].self, from: data)
    else { return nil }
    return decoded.sorted { $0.effectiveDayKey < $1.effectiveDayKey }
}

public func encodedMesocyclePercentageSchedule(
    _ segments: [MesocyclePercentageSegment]
) -> String? {
    let sorted = segments.sorted { $0.effectiveDayKey < $1.effectiveDayKey }
    guard let data = try? JSONEncoder().encode(sorted),
          let raw = String(data: data, encoding: .utf8) else { return nil }
    return raw
}

/// Percentages in force on `date`: the latest segment
/// effective on or before it, else the fallback (the
/// profile fields — legacy behaviour before any edit
/// was scheduled).
public func mesocycleEffectivePercentages(
    schedule: [MesocyclePercentageSegment],
    fallback: MesocyclePercentages, on date: Date
) -> MesocyclePercentages {
    let dayKey = mesocycleCheckInDayKey(for: date)
    return schedule.last { $0.effectiveDayKey <= dayKey }?.percentages
        ?? fallback
}

/// The first segment still in the future relative to
/// `reference` (today, or the pause day while paused —
/// a pending edit made during a pause is future
/// relative to the pause, whenever it is read).
public func mesocyclePendingPercentageSegment(
    schedule: [MesocyclePercentageSegment], after reference: Date
) -> MesocyclePercentageSegment? {
    let dayKey = mesocycleCheckInDayKey(for: reference)
    return schedule.first { $0.effectiveDayKey > dayKey }
}

/// Schedule after an edit: the edited percentages take
/// over from `effectiveDate`, replacing any segment
/// scheduled for that day or later (a second edit
/// before the first lands edits the pending values,
/// it does not stack). The first scheduled edit also
/// records the fallback percentages as the segment in
/// force since before any cycle, so past sessions
/// keep un-scaling at the percentages they were
/// performed under even after the new ones land.
public func mesocycleScheduleApplyingEdit(
    schedule: [MesocyclePercentageSegment],
    fallback: MesocyclePercentages,
    edited: MesocyclePercentages,
    effectiveDate: Date
) -> [MesocyclePercentageSegment] {
    let effectiveDayKey = mesocycleCheckInDayKey(for: effectiveDate)
    var segments = schedule.filter { $0.effectiveDayKey < effectiveDayKey }
    if segments.isEmpty {
        segments.append(MesocyclePercentageSegment(
            effectiveDayKey: "0001-01-01", percentages: fallback))
    }
    segments.append(MesocyclePercentageSegment(
        effectiveDayKey: effectiveDayKey, percentages: edited))
    return segments.sorted { $0.effectiveDayKey < $1.effectiveDayKey }
}

/// Future segments shifted by whole days — a pause
/// resume or a week-start change moves the pending
/// edit with the cycle it was scheduled against,
/// never into the past or a week early.
public func mesocycleScheduleShiftingFutureSegments(
    schedule: [MesocyclePercentageSegment],
    after reference: Date, byDays days: Int
) -> [MesocyclePercentageSegment] {
    guard days != 0 else { return schedule }
    let referenceKey = mesocycleCheckInDayKey(for: reference)
    return schedule.map { segment in
        guard segment.effectiveDayKey > referenceKey,
              let date = mesocycleCheckInDates(
                from: segment.effectiveDayKey).first,
              let shifted = mesocycleCalendar.date(
                byAdding: .day, value: days, to: date)
        else { return segment }
        return MesocyclePercentageSegment(
            effectiveDayKey: mesocycleCheckInDayKey(for: shifted),
            percentages: segment.percentages)
    }.sorted { $0.effectiveDayKey < $1.effectiveDayKey }
}

/// Schedule with every future segment dropped — a
/// start-date reset or clear belongs to a new cycle,
/// so a pending edit scheduled against the old one
/// must not land mid-cycle. Past segments stay:
/// history keeps its percentages.
public func mesocycleScheduleClearingFutureSegments(
    schedule: [MesocyclePercentageSegment], after reference: Date
) -> [MesocyclePercentageSegment] {
    let referenceKey = mesocycleCheckInDayKey(for: reference)
    return schedule.filter { $0.effectiveDayKey <= referenceKey }
}

/// Patch 677: the day a percentage edit takes effect.
/// A running cycle preserves its current week (next
/// mesocycle week start); a paused cycle preserves
/// the week it paused in (the week after the pause
/// week, shifted with the anchor on resume);
/// anything else applies today.
public func mesocyclePercentageEffectiveDate(
    enabled: Bool, startDate: Date?, pausedAt: Date?,
    today: Date, hardWeeks: Int, deloadWeeks: Int,
    extraDeloadWeeks: Int, weekStart: WeekStart
) -> Date {
    let todayStart = mesocycleCalendar.startOfDay(for: today)
    if let pausedAt {
        let pauseWeekStart = mesocycleWeekStartDate(
            containing: pausedAt, weekStart: weekStart)
        return mesocycleCalendar.date(
            byAdding: .day, value: 7, to: pauseWeekStart) ?? todayStart
    }
    guard enabled, let startDate,
          let currentWeekStart = mesocycleCurrentWeekStartDate(
            startDate: startDate, today: today,
            hardWeeks: hardWeeks, deloadWeeks: deloadWeeks,
            extraDeloadWeeks: extraDeloadWeeks)
    else { return todayStart }
    return mesocycleCalendar.date(
        byAdding: .day, value: 7, to: currentWeekStart) ?? todayStart
}

/// Patch 677 (default pick flagged): turning the
/// mesocycle off PAUSES it. The anchor shifts on
/// resume by the whole schedule weeks spent off, so
/// the cycle resumes in the same week it paused in
/// and week boundaries stay on the week-start day
/// (Patch 574). Off and back on inside one schedule
/// week shifts nothing — that week still ends on
/// schedule. Before, the calendar kept running while
/// off and re-enabling landed in whatever week the
/// calendar had reached (audit Dec 29).
public func mesocycleResumedStartDate(
    startDate: Date, pausedAt: Date, resumeDate: Date,
    weekStart: WeekStart
) -> Date {
    let pauseWeekStart = mesocycleWeekStartDate(
        containing: pausedAt, weekStart: weekStart)
    let resumeWeekStart = mesocycleWeekStartDate(
        containing: resumeDate, weekStart: weekStart)
    let shiftDays = mesocycleDaysBetween(pauseWeekStart, resumeWeekStart)
    guard shiftDays > 0 else {
        return mesocycleCalendar.startOfDay(for: startDate)
    }
    return mesocycleCalendar.date(
        byAdding: .day, value: shiftDays,
        to: mesocycleCalendar.startOfDay(for: startDate))
        ?? mesocycleCalendar.startOfDay(for: startDate)
}

/// Patch 677 (default pick flagged): a deload extends
/// ONCE per cycle. Before, every day's check-in could
/// stack another week, invisibly and with no way back
/// (audit Dec 29). An extension already in force —
/// from fatigue or from a length edit that shortened
/// the deload past today (Patch 675) — blocks a
/// further fatigue extension; removing it (the card
/// and Settings now show it with a Remove control)
/// re-arms the one extension.
public func mesocycleCanExtendDeload(
    currentCycleExtraDeloadWeeks: Int
) -> Bool {
    currentCycleExtraDeloadWeeks < 1
}

/// Patch 677: the readiness −1-set cut applies only
/// while the mesocycle is enabled and running today.
/// Before, seeding read the applied day alone, so
/// applying readiness and then turning the mesocycle
/// off still cut a set from today's workout
/// (audit Dec 29: readiness leaks off).
public func mesocycleReadinessCutApplies(
    enabled: Bool, startDate: Date?, today: Date,
    hardWeeks: Int, deloadWeeks: Int,
    extraDeloadWeeks: Int, appliedDayKey: String
) -> Bool {
    guard appliedDayKey == mesocycleCheckInDayKey(for: today)
    else { return false }
    return mesocycleIsActive(
        enabled: enabled, startDate: startDate, today: today,
        hardWeeks: hardWeeks, deloadWeeks: deloadWeeks,
        extraDeloadWeeks: extraDeloadWeeks)
}

/// Patch 702: settled ramp week-1 default — 70% of
/// usual reps (45 lb x 10 -> 7), ramp off by default.
/// Deload reps stay at the standing 60%
/// (`mesocycleStandingPreset`). 60% was the pre-702
/// ramp-start default, which is why it needs care
/// below: a stored 60% may be that untouched default
/// or a percentage the user actually chose.
public let mesocycleRampStartDefaultPct: Double = 0.70
public let mesocycleRampStartLegacyDefaultPct: Double = 0.60

/// Patch 702: the ramp week-1 % to use when the ramp
/// is turned ON. Only the untouched old default moves:
/// a stored 60% with no explicit pick recorded and no
/// percentage-schedule segment that ever had the ramp
/// on (the % chips only show while the ramp is on, so
/// that profile never chose a start %) adopts the
/// settled 70%. Everything else is preserved exactly —
/// an explicit pick (including a chosen 60%), any
/// non-60% value, and a profile that has had the ramp
/// on under the schedule. Nothing is migrated on
/// launch or while the ramp stays off.
public func mesocycleRampStartPctOnEnable(
    current: Double, userSet: Bool?,
    everRampEnabledInSchedule: Bool
) -> Double {
    if userSet == true || everRampEnabledInSchedule {
        return current
    }
    if abs(current - mesocycleRampStartLegacyDefaultPct) < 0.0005 {
        return mesocycleRampStartDefaultPct
    }
    return current
}

/// Ramp chip options on the detail page (Patch 268).
public let mesocycleRampStartChipOptions: [Double] = [0.50, 0.60, 0.70, 0.80]
public let mesocycleRampEndChipOptions: [Double] = [0.90, 1.00]

/// Fatigue rule. Soreness is on the app's soreness scale, where 4 and
/// above counts as high soreness (the threshold fixed by the spec).
/// High soreness combined with poor sleep extends a deload week that
/// is already under way, or brings the deload forward when the user
/// is not yet in one. Any other combination returns nil — including
/// prestart (W-31): `evalCheckin` produces no suggestion before the
/// cycle's start date, so a check-in saved early must not suggest
/// extending or moving a deload that has not begun. `isPrestart`
/// defaults to false so existing 3-argument call sites (and the
/// pinned tests) keep compiling; post-cycle `.off` is NOT prestart
/// and keeps the bring-forward suggestion, per the W-31 scope.
public func fatigueSuggestion(soreness: Int, sleepPoor: Bool, inDeloadWeek: Bool, isPrestart: Bool = false) -> FatigueSuggestion? {
    guard !isPrestart else { return nil }
    guard soreness >= 4, sleepPoor else { return nil }
    if inDeloadWeek {
        return .extendDeload
    }
    return .bringDeloadForward
}

// MARK: - Mesocycle detail (shared Settings / Workout page, Patch 24)
//
// The detail page is ONE shared SwiftUI view (MesocycleDetailView,
// in SettingsView.swift) used from both entry points, editing a
// draft that is committed only on Done. The pure rules below pin
// the commit semantics and the template presets so tests can cover
// them without a SwiftData store.

/// Mesocycle template names, as on the web Mesocycle page
/// (Hypertrophy / Strength / Cut chips).
public enum MesocycleTemplate: String, CaseIterable {
    case hypertrophy
    case strength
    case cut

    public var label: String {
        switch self {
        case .hypertrophy: return "Hypertrophy"
        case .strength: return "Strength"
        case .cut: return "Cut"
        }
    }
}

/// The cycle + deload values a template stands for.
public struct MesocyclePreset: Equatable {
    public var hardWeeks: Int
    public var deloadWeightPct: Double
    public var deloadRepsPct: Double
    public var deloadSetsPct: Double

    public init(hardWeeks: Int, deloadWeightPct: Double, deloadRepsPct: Double, deloadSetsPct: Double) {
        self.hardWeeks = hardWeeks
        self.deloadWeightPct = deloadWeightPct
        self.deloadRepsPct = deloadRepsPct
        self.deloadSetsPct = deloadSetsPct
    }
}

/// The standing defaults: 5 hard weeks, deload at 100% weight,
/// 60% reps, 67% sets. These are the Profile defaults and must not
/// change (see Models.swift).
public let mesocycleStandingPreset = MesocyclePreset(
    hardWeeks: 5,
    deloadWeightPct: 1.0,
    deloadRepsPct: 0.60,
    deloadSetsPct: 0.67
)

/// The preset a template chip applies.
///
/// ASSISTANT-CHOSEN, FLAGGED — PARTIAL: every template currently
/// returns the standing defaults. No per-template values exist in
/// the native code (no template field on Profile, no template
/// definitions anywhere in the repo), and the web preset values
/// were not available to verify, so inventing distinct
/// Hypertrophy/Strength/Cut numbers would change mesocycle math
/// on a guess. Tapping a chip therefore resets the draft to the
/// standing defaults and marks the chip selected for the session;
/// the selection itself is not persisted. A real template system
/// needs verified web values plus a Profile field (Models.swift,
/// outside Patch 24 Worker C scope).
public func mesocyclePreset(for template: MesocycleTemplate) -> MesocyclePreset {
    mesocycleStandingPreset
}

/// Deload-reps chips on the detail page, as on the web page
/// (60 / 70 / 80%). All three sit inside the stored deload-reps
/// range (0.40...1.00, 5% steps) the old steppers used, so a chip
/// tap never writes an out-of-range value. A stored reps % outside
/// this set leaves no chip selected until the user taps one.
public let mesocycleDeloadRepChipOptions: [Double] = [0.60, 0.70, 0.80]

/// Deload-weight chips on the detail page, as on the web page
/// (80 / 90 / 100%). Same rule as the reps chips: a stored
/// weight % outside this set leaves no chip selected until the
/// user taps one.
/// Deload-sets chips on the detail page, as on the web page
/// (50 / 67 / 75 / 100%). Same rule as the reps chips.
public let mesocycleDeloadWeightChipOptions: [Double] = [0.80, 0.90, 1.00]
public let mesocycleDeloadSetsChipOptions: [Double] = [0.50, 0.67, 0.75, 1.00]

/// The start date a Done commit stores, or nil when nothing is
/// stored. Rules (unified from the two divergent pre-Patch-24
/// sheets): disabling never clears a stored start date (re-enabling
/// resumes the same cycle); enabling stores the draft date —
/// which the detail page initialises from the stored start, or
/// from today when none is stored — normalised to start-of-day,
/// so what was shown is what is stored. The draft date itself is
/// never written on Cancel / back — the commit is the only write.
public func mesocycleCommittedStartDate(enabled: Bool, storedStartDate: Date?, draftStartDate: Date) -> Date? {
    guard enabled else { return storedStartDate }
    return mesocycleCalendar.startOfDay(for: draftStartDate)
}

// MARK: - Daily mesocycle check-in (Patch 253)
//
// The fatigue check-in is a DAILY task now (user design Dec 15,
// 2026): it lives on the Dashboard checklist, completes for the
// day, and resets the next day, like the Weekly check-in row.
// Completed days persist as a comma-separated list of Gregorian
// day keys ("2026-12-15") in AppStorage under
// `mesocycleCheckInDaysStorageKey` — no SwiftData schema change,
// and the full history feeds the streak rule. The fatigue
// suggestion derives ONLY from a check-in recorded today, so
// yesterday's soreness/sleep can never fire a stale suggestion.

/// AppStorage key holding the comma-separated check-in day keys.
public let mesocycleCheckInDaysStorageKey = "platon.fatigue.checkInDays"

/// Gregorian day key ("2026-12-15") for `date`.
public func mesocycleCheckInDayKey(for date: Date) -> String {
    let parts = mesocycleCalendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

/// The valid day keys in a stored list: deduped, sorted, and
/// round-trip checked so an impossible date ("2026-02-30",
/// which the calendar would roll into March) is dropped rather
/// than silently moved.
public func mesocycleCheckInDayKeys(from raw: String) -> [String] {
    var keys: Set<String> = []
    for piece in raw.split(separator: ",") {
        let key = piece.trimmingCharacters(in: .whitespaces)
        let fields = key.split(separator: "-").compactMap { Int($0) }
        guard fields.count == 3,
              let date = mesocycleCalendar.date(from: DateComponents(year: fields[0], month: fields[1], day: fields[2])),
              mesocycleCheckInDayKey(for: date) == key
        else { continue }
        keys.insert(key)
    }
    return keys.sorted()
}

/// Completed check-in days as start-of-day dates (streak input).
public func mesocycleCheckInDates(from raw: String) -> [Date] {
    mesocycleCheckInDayKeys(from: raw).compactMap { key in
        let fields = key.split(separator: "-").compactMap { Int($0) }
        guard fields.count == 3 else { return nil }
        return mesocycleCalendar.date(from: DateComponents(year: fields[0], month: fields[1], day: fields[2]))
    }
}

/// Whether a check-in is recorded on `day`'s calendar day.
public func mesocycleCheckInRecorded(raw: String, on day: Date) -> Bool {
    mesocycleCheckInDayKeys(from: raw).contains(mesocycleCheckInDayKey(for: day))
}

/// The stored list with `day` recorded (idempotent: recording
/// the same day twice changes nothing — one check-in per day).
public func recordingMesocycleCheckIn(raw: String, on day: Date) -> String {
    var keys = Set(mesocycleCheckInDayKeys(from: raw))
    keys.insert(mesocycleCheckInDayKey(for: day))
    return keys.sorted().joined(separator: ",")
}

/// Whether the mesocycle is enabled AND running today: a start
/// date exists and today is on/after it (Patch 357: cycles
/// repeat, so there is no post-cycle gap — the daily check-in
/// row keeps rendering across resets). Prestart is not active.
public func mesocycleIsActive(
    enabled: Bool,
    startDate: Date?,
    today: Date,
    hardWeeks: Int,
    deloadWeeks: Int,
    extraDeloadWeeks: Int
) -> Bool {
    guard enabled, let startDate else { return false }
    return phase(
        startDate: startDate, today: today, hardWeeks: hardWeeks,
        deloadWeeks: deloadWeeks, extraDeloadWeeks: extraDeloadWeeks
    ) != .off
}

/// Identity of one day's fatigue condition (day + soreness +
/// sleep), for the Apply/Dismiss suppression keys. Day-scoped so
/// the same answers tomorrow are a fresh condition, and
/// suggestion-type-free so applying "bring deload forward" —
/// which flips the phase, and with it the re-derived suggestion
/// type — still matches its own applied key instead of
/// immediately offering "extend deload" on top.
public func mesocycleCheckInConditionKey(day: Date, soreness: Int, sleep: String) -> String {
    "\(mesocycleCheckInDayKey(for: day))|\(soreness)|\(sleep)"
}

// MARK: - Daily check-in history + readiness (Patch 275)
//
// User Dec 17, 2026 chose "wire it properly": answers used to
// overwrite daily in AppStorage (sleep hours + effort read by
// nothing). Now each day is one entry in a dated series
// (JSON in AppStorage, same no-schema-change pattern as the
// check-in days list), feeding the readiness suggestion, the
// Progress trend, and Export/Import. Re-answering the SAME day
// replaces that day only; earlier days are never overwritten.

/// AppStorage key holding the JSON-encoded [DailyCheckInEntry].
public let dailyCheckInHistoryStorageKey = "platon.fatigue.history"

/// One day's daily check-in answers. Blank answers stay blank:
/// soreness 0, empty quality/effort, nil hours — nothing guessed.
public struct DailyCheckInEntry: Codable, Equatable, Identifiable {
    public var dayKey: String
    public var soreness: Int
    public var sleepQuality: String
    public var sleepHours: Double?
    public var effort: String

    public var id: String { dayKey }

    public init(dayKey: String, soreness: Int = 0, sleepQuality: String = "",
                sleepHours: Double? = nil, effort: String = "") {
        self.dayKey = dayKey
        self.soreness = min(5, max(0, soreness))
        self.sleepQuality = sleepQuality
        self.sleepHours = sleepHours.map { min(24, max(0, $0)) }
        self.effort = effort
    }

    /// Start-of-day date for the day key, nil if impossible.
    public var date: Date? {
        mesocycleCheckInDates(from: dayKey).first
    }
}

/// Decoded history, sorted by day, deduped by day (last wins),
/// impossible day keys dropped. Corrupt JSON decodes to empty —
/// callers that write must use `upsertingDailyCheckIn`, which
/// preserves a corrupt original via the quarantine path in the
/// view layer before overwriting (Patch 265 rule).
public func dailyCheckInHistory(from raw: String) -> [DailyCheckInEntry] {
    guard let data = raw.data(using: .utf8),
          let decoded = try? JSONDecoder().decode([DailyCheckInEntry].self, from: data)
    else { return [] }
    var byDay: [String: DailyCheckInEntry] = [:]
    for entry in decoded where entry.date != nil {
        byDay[entry.dayKey] = entry
    }
    return byDay.values.sorted { $0.dayKey < $1.dayKey }
}

public func encodedDailyCheckInHistory(_ entries: [DailyCheckInEntry]) -> String {
    var byDay: [String: DailyCheckInEntry] = [:]
    for entry in entries where entry.date != nil { byDay[entry.dayKey] = entry }
    let sorted = byDay.values.sorted { $0.dayKey < $1.dayKey }
    guard let data = try? JSONEncoder().encode(sorted),
          let raw = String(data: data, encoding: .utf8) else { return "[]" }
    return raw
}

/// History with `entry` recorded: same day replaces, other
/// days untouched (the no-overwrite rule).
public func upsertingDailyCheckIn(raw: String, entry: DailyCheckInEntry) -> String {
    // Patch 443: corrupt history is quarantined before any
    // overwrite (the Patch 265 rule this comment always
    // claimed); if the copy cannot be preserved, the original
    // bytes stay untouched and nothing is written.
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty, trimmed != "[]",
       (try? JSONDecoder().decode([DailyCheckInEntry].self, from: Data(raw.utf8))) == nil {
        guard BlobQuarantine.preserve(Data(raw.utf8), field: "DailyCheckIn.history") else {
            return raw
        }
    }
    var entries = dailyCheckInHistory(from: raw)
    entries.removeAll { $0.dayKey == entry.dayKey }
    entries.append(entry)
    return encodedDailyCheckInHistory(entries)
}

public func dailyCheckInEntry(from raw: String, on day: Date) -> DailyCheckInEntry? {
    let key = mesocycleCheckInDayKey(for: day)
    return dailyCheckInHistory(from: raw).first { $0.dayKey == key }
}

/// Patch 358: was yesterday a rest day, for the check-in's
/// "Last session's effort" question? A rest day has no session
/// effort to rate, so the sheet swaps the Easy/Ideal/Max
/// toggles for a rest-day note and records effort "rest"
/// (neutral in readiness and the fatigue rule, which only
/// ever read "max"). Rest means: nothing was actually logged
/// yesterday AND the schedule called it rest — the active
/// program's day for that weekday, with no day-only workout
/// added for the date. Training on a scheduled rest day, or
/// adding a one-off workout to it, makes it a session day
/// again. With no program day to read, Sunday is the rest
/// fallback, matching the Workout schedule's no-program rule.
/// A scheduled training day with nothing logged is a missed
/// day, not a rest day — the effort question stays, rating
/// the last session that did happen.
public func checkInYesterdayWasRest(
    programDayIsRest: Bool?,
    yesterdayWeekday: Int,
    hasDayOnlyWorkout: Bool,
    hadSessionYesterday: Bool
) -> Bool {
    guard !hadSessionYesterday, !hasDayOnlyWorkout else { return false }
    if let programDayIsRest { return programDayIsRest }
    return yesterdayWeekday == 1
}

/// Readiness from one day's answers (Patch 275). Scoring:
/// soreness 4–5 = 2, 3 = 1; sleep Poor = 2, Fair = 1;
/// hours <6 = 2, <7 = 1; Max effort with soreness ≥3 = 1.
/// Low ≥4, caution ≥2, else ready. Blank answers score 0.
public enum DailyReadiness: String, Equatable {
    case ready
    case caution
    case low
}

public func dailyReadiness(for entry: DailyCheckInEntry) -> DailyReadiness {
    var score = 0
    if entry.soreness >= 4 { score += 2 } else if entry.soreness == 3 { score += 1 }
    if entry.sleepQuality == "Poor" { score += 2 } else if entry.sleepQuality == "Fair" { score += 1 }
    if let hours = entry.sleepHours {
        if hours < 6 { score += 2 } else if hours < 7 { score += 1 }
    }
    if entry.effort == "max", entry.soreness >= 3 { score += 1 }
    if score >= 4 { return .low }
    if score >= 2 { return .caution }
    return .ready
}

/// Plain-English readiness line naming the actual answers.
public func dailyReadinessText(for entry: DailyCheckInEntry) -> String? {
    let readiness = dailyReadiness(for: entry)
    guard readiness != .ready else { return nil }
    var parts: [String] = []
    if entry.soreness > 0 { parts.append("soreness \(entry.soreness)/5") }
    if !entry.sleepQuality.isEmpty { parts.append("sleep \(entry.sleepQuality.lowercased())") }
    if let hours = entry.sleepHours {
        parts.append("\(hours == hours.rounded() ? String(Int(hours)) : String(hours))h sleep")
    }
    if entry.effort == "max" { parts.append("last session max effort") }
    let lead = parts.isEmpty ? "Readiness is down" : parts.joined(separator: ", ").capitalizedFirst
    return readiness == .low
        ? "\(lead) — consider −1 set per exercise and holding weights today."
        : "\(lead) — consider −1 set per exercise today."
}

private extension String {
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}

/// Fatigue rule with sleep hours + effort joined (Patch 275):
/// under 6h counts as poor sleep even if quality wasn't marked
/// Poor; Max effort + high soreness + under 7h also fires.
/// The original 4-argument rule above is unchanged.
public func fatigueSuggestion(entry: DailyCheckInEntry, inDeloadWeek: Bool, isPrestart: Bool = false) -> FatigueSuggestion? {
    guard !isPrestart, entry.soreness >= 4 else { return nil }
    let shortSleep = entry.sleepHours.map { $0 < 6 } ?? false
    let maxEffortShortSleep = entry.effort == "max" && (entry.sleepHours.map { $0 < 7 } ?? false)
    guard entry.sleepQuality == "Poor" || shortSleep || maxEffortShortSleep else { return nil }
    return inDeloadWeek ? .extendDeload : .bringDeloadForward
}

/// Condition identity including hours/effort (Patch 275), so
/// re-answering today with different hours/effort re-offers
/// Apply/Dismiss instead of matching the old condition.
public func dailyCheckInConditionKey(entry: DailyCheckInEntry) -> String {
    let hours = entry.sleepHours.map { String($0) } ?? ""
    return "\(entry.dayKey)|\(entry.soreness)|\(entry.sleepQuality)|\(hours)|\(entry.effort)"
}
