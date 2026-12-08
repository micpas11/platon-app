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
/// The total cycle is `hardWeeks` hard weeks plus `deloadWeeks`
/// deload weeks. Weeks are 7 calendar days starting on
/// `startDate`: weeks 1 through hardWeeks - 1 are build weeks,
/// the last hard week is the peak week, the following
/// `deloadWeeks` weeks are deload weeks, and any day after the
/// cycle (or before `startDate`, or when hardWeeks is below 1)
/// is .off.
///
/// `extraDeloadWeeks` extends the deload: each fatigue check-in that
/// applies "extend deload" adds one week to the deload span, so the
/// cycle's deload runs for `deloadWeeks` + extraDeloadWeeks weeks
/// before .off. `deloadWeeks` below 1 is clamped to 1.
public func phase(startDate: Date, today: Date, hardWeeks: Int, deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0) -> CyclePhase {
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
    if weekIndex <= hardWeeks + max(1, deloadWeeks) + max(0, extraDeloadWeeks) - 1 {
        return .deload
    }
    return .off
}

/// Last day of hard training for a cycle starting on `startDate`.
///
/// Week blocks are 7 calendar days from `startDate`, as in
/// `phase()`: the hard block runs for `hardWeeks` weeks, so its
/// last day is `startDate + (7 * hardWeeks - 1)` days, computed
/// from start-of-day via the Gregorian calendar so a
/// daylight-saving transition cannot shift the boundary.
/// The deload that follows lasts the user-set
/// `mesocycleDeloadWeeks` (Patch 106, F14); see
/// `mesocycleDeloadEndDate`. A nil start date returns nil, so
/// callers hide the date rather than showing a placeholder.
public func mesocycleHardTrainingEndDate(startDate: Date?, hardWeeks: Int) -> Date? {
    guard let startDate = startDate else { return nil }
    let start = mesocycleCalendar.startOfDay(for: startDate)
    return mesocycleCalendar.date(byAdding: .day, value: 7 * hardWeeks - 1, to: start)
}

/// Last day of the deload for a cycle starting on
/// `startDate`: the hard block (`hardWeeks` weeks) plus the
/// deload (`deloadWeeks` weeks + `extraDeloadWeeks` fatigue
/// extensions — Patch 93.4: the old form ignored extensions, so the
/// Settings "Deload week ends" row showed a date one week
/// early per extension week while the card and dots honored
/// them), so `startDate + (7 * (hardWeeks + deloadWeeks +
/// extraDeloadWeeks) - 1)` days, computed from start-of-day
/// exactly as in `mesocycleHardTrainingEndDate`. A nil start
/// date returns nil.
public func mesocycleDeloadEndDate(startDate: Date?, hardWeeks: Int, deloadWeeks: Int = 1, extraDeloadWeeks: Int = 0) -> Date? {
    guard let startDate = startDate else { return nil }
    let start = mesocycleCalendar.startOfDay(for: startDate)
    return mesocycleCalendar.date(byAdding: .day, value: 7 * (hardWeeks + max(1, deloadWeeks) + max(0, extraDeloadWeeks)) - 1, to: start)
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
