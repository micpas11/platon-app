import Foundation

// MARK: - TDEE
//
// Pure Foundation logic for basal metabolic rate, activity factors,
// measured activity, blended TDEE, calorie targets, and macro ranges.
// No SwiftUI, no SwiftData, no persistence, no user data.
//
// Shared contract types defined in this file: Sex, ActivityLevel, Goal.
// (WeekStart lives in WeightLogic.swift, CheckInVerdict in CheckIn.swift,
// SetType and EquipmentKind in Overload.swift.)
//
// Calendar: a Gregorian calendar is used for all day math. Dates are
// normalised with startOfDay before any day arithmetic, so no raw
// time-interval division is used anywhere in this file.
//
// Macro ranges (Patch 526, user Dec 25, 2026): protein top
// 1.2 g/lb and fat 0.35-0.5 g/lb — the reference app's wider
// logic, reverse-engineered from same-calorie screenshots
// (carbs proven exactly as the remainder; protein/fat
// coefficients best-fit, not proven). Protein floors stay
// goal-based (cut 0.9, bulk 0.8, maintain 0.7 g/lb), so
// maintenance matches the reference span exactly while a cut
// keeps its higher lean-mass floor. Carbs come from the
// remaining calories after protein and fat at their opposite
// ends of their ranges (see macroTargets).
// ASSUMPTION: ageYears is a whole number of years (Int), matching the
// profile model used elsewhere in the app.
// ASSUMPTION: calorieTargetCenter returns the rounded centre of the
// target range. The range shown in the UI is centre +/- 50 kcal; the
// range itself is a UI presentation rule, not part of this function.

public enum Sex: String, Codable, CaseIterable {
    case female
    case male
}

public enum ActivityLevel: String, Codable, CaseIterable {
    case sedentary
    case light
    case moderate
    case active
    case veryActive
}

public enum Goal: String, Codable, CaseIterable {
    case loseFat
    case maintain
    case leanBulk
}

private let tdeeCalendar = Calendar(identifier: .gregorian)

/// Mifflin-St Jeor BMR.
///
/// Male:   10 * weightKg + 6.25 * heightCm - 5 * age + 5
/// Female: 10 * weightKg + 6.25 * heightCm - 5 * age - 161
/// where weightKg = weightLbs * 0.45359237 and heightCm = heightInches * 2.54.
public func bmrMifflin(sex: Sex, ageYears: Int, heightInches: Double, weightLbs: Double) -> Double {
    let weightKg = weightLbs * 0.45359237
    let heightCm = heightInches * 2.54
    let base = 10 * weightKg + 6.25 * heightCm - 5 * Double(ageYears)
    switch sex {
    case .male:
        return base + 5
    case .female:
        return base - 161
    }
}

/// Standard activity multiplier for an activity level.
public func activityFactor(_ level: ActivityLevel) -> Double {
    switch level {
    case .sedentary:
        return 1.2
    case .light:
        return 1.375
    case .moderate:
        return 1.55
    case .active:
        return 1.725
    case .veryActive:
        return 1.9
    }
}

/// Picker-only TDEE: Mifflin-St Jeor BMR x the activity-level picker,
/// with NO measured activity blended in.
///
/// This is the explicit entry point for the profile-setup
/// recommendation (and any other caller that must show the
/// picker-only number the setup UI labels as picker-only). It exists
/// so that picker-only callers never have to rely on
/// `PlatonTargets.tdee(profile:)` happening to receive no measured
/// data: that shared helper always runs the measured-activity /
/// blend path, and returns the picker value only when the measured
/// input it was given yields no measured value (e.g. the empty
/// dictionaries the setup call passes today). Composing
/// `bmrMifflin` + `activityFactor` directly here makes the
/// picker-only result independent of any measured data by
/// construction. No behaviour of any existing caller changes: this
/// is the same arithmetic `blendedTDEE(..., measured: nil)` performs.
/// (Patch 24 audit: the setup call as written was already
/// picker-only in effect, via empty measured inputs; this helper
/// only makes that guarantee explicit and testable. Wiring the
/// setup view / `PlatonTargets` recommendation helpers to it is a
/// separate, view-layer change — see the Patch 24 report.)
public func pickerOnlyTDEE(
    sex: Sex,
    ageYears: Int,
    heightInches: Double,
    weightLbs: Double,
    activityLevel: ActivityLevel
) -> Double {
    bmrMifflin(sex: sex, ageYears: ageYears, heightInches: heightInches, weightLbs: weightLbs)
        * activityFactor(activityLevel)
}

/// Patch 265 (P1-20): caps for measured activity. A single logged
/// day must not be able to drag the blend: steps are capped at
/// 30,000/day (a typo'd 100,000 or a duplicated import reads as a
/// very active day, not a superhuman one) and total measured
/// activity at 2,000 kcal/day. The blend's own +/-15% clamp in
/// `blendedTDEE` still applies on top of these.
public let measuredStepsDailyCap = 30_000
public let measuredActivityDailyCapKcal = 2_000.0

/// Recency-weighted average daily activity calories over the trailing
/// `windowDays` calendar days ending on `endDate` (inclusive).
///
/// Day offset d (0 = endDate, windowDays - 1 = oldest day) carries weight
/// 1.0 - 0.75 * (d / (windowDays - 1)), falling linearly from 1.0 to 0.25.
/// Daily activity = cardio calories + step calories
/// (steps * 0.0004 * weightKg, steps capped per
/// `measuredStepsDailyCap`), minus the step/workout overlap below,
/// capped per `measuredActivityDailyCapKcal`.
/// Only days with cardio > 0 or steps > 0 count as active days, and the
/// weighted average is taken over active days only (the denominator is
/// the sum of the weights of active days). Returns nil when fewer than
/// 7 active days are present, so callers fall back to the picker
/// value (`blendedTDEE` with nil measured) until a week of measured
/// days exists. A day with no step entry is "not logged", never
/// zero steps: it simply does not count, exactly as a day with no
/// cardio entry does not count.
///
/// No double-counting workouts (Patch 265): a logged treadmill /
/// soccer session's calories already include the movement that
/// produced that day's steps, so adding the full step calories on
/// top would count that movement twice.
/// `stepOverlapCaloriesByDay` is the caller's per-day estimate of
/// cardio calories that came from step-generating activity; that
/// much (never more than the day's step calories) is subtracted
/// from the step leg before adding. Pass an empty dictionary to
/// assert no overlap (e.g. bike-only cardio: cycling produces no
/// steps, so bike calories and walking steps genuinely add).
/// Pass nil (the default) when the caller cannot split cardio by
/// kind: the overlap is then assumed to be the whole smaller leg,
/// i.e. the day counts as max(cardio, step calories) — conservative,
/// never double-counts, and may undercount bike-plus-walking days
/// until the caller supplies the split. Full/accessory workout
/// calories never enter `cardioCaloriesByDay` (cardio kinds only),
/// so steps taken while lifting are counted once, via steps.
///
/// Dictionary keys are normalised with startOfDay, so entries stamped
/// at different times on the same day are merged. Cardio calories
/// SUM within the day (separate sessions add). Steps take the MAX
/// within the day (Patch 265): a step entry is a whole-day total,
/// not an increment, so two rows for one day (duplicate import,
/// manual + future HealthKit) must not add into a fake double day.
/// Negative and non-finite values are ignored before merging, so
/// they never count a day as active or cancel a positive record.
/// That is all this guard does: records already summed into a
/// per-day total by `groupCardioCaloriesByDay` (NutritionView.swift,
/// `+= calories` verbatim) can cancel within that day before this
/// guard sees them. (Patch 22: the grouping helper sums values
/// verbatim and is owned by another file.)
public func measuredActivityCalories(
    cardioCaloriesByDay: [Date: Double],
    stepsByDay: [Date: Int],
    weightLbs: Double,
    endDate: Date,
    windowDays: Int = 28,
    stepOverlapCaloriesByDay: [Date: Double]? = nil
) -> Double? {
    guard windowDays >= 1, weightLbs.isFinite, weightLbs > 0 else { return nil }

    var cardioByDay: [Date: Double] = [:]
    for (date, value) in cardioCaloriesByDay where value.isFinite {
        let day = tdeeCalendar.startOfDay(for: date)
        // Ignore negative entries before summing: a negative record
        // must not cancel a positive record stamped the same day.
        cardioByDay[day, default: 0] += max(0, value)
    }
    var stepsByDayNormalized: [Date: Int] = [:]
    for (date, value) in stepsByDay {
        let day = tdeeCalendar.startOfDay(for: date)
        // Whole-day totals: keep the largest, never the sum.
        stepsByDayNormalized[day] = max(stepsByDayNormalized[day] ?? 0, max(0, value))
    }
    var overlapByDay: [Date: Double]? = nil
    if let stepOverlapCaloriesByDay {
        var normalized: [Date: Double] = [:]
        for (date, value) in stepOverlapCaloriesByDay where value.isFinite {
            let day = tdeeCalendar.startOfDay(for: date)
            normalized[day, default: 0] += max(0, value)
        }
        overlapByDay = normalized
    }

    let weightKg = weightLbs * 0.45359237
    let endStart = tdeeCalendar.startOfDay(for: endDate)

    var weightedSum = 0.0
    var activeDays = 0
    // Patch 343: denominator is the whole calendar window, not
    // active days only. Seven 800-Cal sessions in 28 days are
    // ~200/day, not 800/day; logging style must not set TDEE.
    var calendarWeightSum = 0.0

    for offset in 0..<windowDays {
        guard let day = tdeeCalendar.date(byAdding: .day, value: -offset, to: endStart) else { continue }
        let dayWeight: Double
        if windowDays == 1 {
            dayWeight = 1.0
        } else {
            dayWeight = 1.0 - 0.75 * (Double(offset) / Double(windowDays - 1))
        }
        calendarWeightSum += dayWeight
        let cardio = cardioByDay[day] ?? 0
        let steps = min(stepsByDayNormalized[day] ?? 0, measuredStepsDailyCap)
        let isActive = cardio > 0 || steps > 0
        guard isActive else { continue }
        let stepKcal = Double(steps) * 0.0004 * weightKg
        // Overlap can never exceed either leg: subtracting more
        // than the step leg would eat into non-step activity, and
        // more than the cardio leg would invent overlap from a
        // workout that was never logged.
        let overlap: Double
        if let overlapByDay {
            overlap = min(overlapByDay[day] ?? 0, stepKcal, cardio)
        } else {
            overlap = min(stepKcal, cardio)
        }
        let dailyActivity = min(
            measuredActivityDailyCapKcal,
            max(0, cardio) + stepKcal - overlap
        )
        weightedSum += dayWeight * dailyActivity
        activeDays += 1
    }

    guard activeDays >= 7, calendarWeightSum > 0 else { return nil }
    return weightedSum / calendarWeightSum
}

/// Blends a picker-based TDEE with measured activity calories.
///
/// pickerTDEE = bmr * pickerFactor. When `measured` is nil the picker
/// value is returned with usedBlend false. Otherwise measured
/// activity above the picker activity raises the estimate at 25%
/// weight (Patch 374, upward only — see below), clamped to
/// pickerTDEE +15%, and usedBlend is true.
public func blendedTDEE(bmr: Double, pickerFactor: Double, measured: Double?) -> (tdee: Double, usedBlend: Bool) {
    let pickerTDEE = bmr * pickerFactor
    // Patch 265: a non-finite measured value is no measurement —
    // fall back to the picker rather than blending NaN into a target.
    guard let measured = measured, measured.isFinite else {
        return (tdee: pickerTDEE, usedBlend: false)
    }
    let pickerActivity = pickerTDEE - bmr
    // Patch 374: measured is a partial leg (cardio + steps; no
    // NEAT/TEF/lifting), so it can only ever raise the picker
    // estimate, never drag it down. Averaging a partial leg
    // against the picker's total activity (even at Patch 343's
    // 25% weight) punished honest logging: 9,000 steps/day cut
    // a correct Very-active estimate by ~240 Cal. Logged
    // activity above the picker activity is real evidence the
    // picker understates; below it proves nothing, because the
    // unlogged remainder is unmeasured, not zero. Downward
    // correction belongs to the weekly check-in, which now
    // calibrates TDEE from intake + weight trend.
    let blendedActivity = pickerActivity + 0.25 * max(0, measured - pickerActivity)
    let unclamped = bmr + blendedActivity
    let lower = pickerTDEE * 0.85
    let upper = pickerTDEE * 1.15
    let clamped = min(max(unclamped, lower), upper)
    return (tdee: clamped, usedBlend: true)
}

/// Centre of the daily calorie target, rounded to the nearest 10 kcal.
///
/// loseFat:  tdee - 500 * pace; maintain: tdee; leanBulk: tdee + 500 * pace.
/// The target RANGE shown in the UI is centre +/- 50 (a UI rule; see the
/// file-header note). No clamping is applied here; an extreme pace can
/// in principle produce a non-positive centre, and callers that need a
/// floor must apply it at the UI layer.
/// Patch 343: fastest pace the recommendation will price, per
/// goal — the preset ceilings. A typed/imported pace above the
/// ceiling is priced at the ceiling, never beyond it (a 2 lb/week
/// lean bulk was a +1,000 Cal surplus).
public func paceCeilingLbsPerWeek(for goal: Goal) -> Double {
    switch goal {
    case .loseFat: return 1.5
    case .maintain: return 0
    case .leanBulk: return 0.75
    }
}

/// Patch 420: pace ceiling as % body weight (Helms 2014
/// loss 0.5-1%/week, leaner slower; Iraki 2019 gain
/// 0.25-0.5%/week). Absolute ceilings were 1.36%/week at
/// 110 lb and 0.5% at 300 lb. Nil/invalid weight keeps
/// the absolute ceiling.
public func paceCeilingLbsPerWeek(for goal: Goal, weightLbs: Double?) -> Double {
    let absolute = paceCeilingLbsPerWeek(for: goal)
    guard let weightLbs, weightLbs.isFinite, weightLbs > 0 else { return absolute }
    switch goal {
    case .loseFat: return min(absolute, 0.01 * weightLbs)
    case .maintain: return 0
    case .leanBulk: return min(absolute, 0.005 * weightLbs)
    }
}

/// Patch 420: sex-aware recommendation floor (AHA/ACC/TOS
/// prescription ranges 1,200-1,500 F / 1,500-1,800 M
/// supervised). The unisex 1,200 was guideline-
/// inconsistent and no protection for a large man.
public func recommendedCalorieFloor(sex: Sex?) -> Int {
    sex == .male ? 1500 : recommendedCalorieFloor
}

/// Patch 343: no recommendation centre below this, whatever the
/// pace/TDEE arithmetic says. A manual override can still go
/// lower (800 floor there) — this binds only the app's own advice.
public let recommendedCalorieFloor = 1200

public func calorieTargetCenter(
    tdee: Double, goal: Goal, paceLbsPerWeek: Double,
    weightLbs: Double? = nil, sex: Sex? = nil
) -> Int {
    guard tdee.isFinite, tdee > 0 else { return 0 }
    let pace = paceLbsPerWeek.isFinite
        ? min(max(paceLbsPerWeek, 0), paceCeilingLbsPerWeek(for: goal, weightLbs: weightLbs))
        : 0
    let adjusted: Double
    switch goal {
    case .loseFat:
        adjusted = tdee - 500 * pace
    case .maintain:
        adjusted = tdee
    case .leanBulk:
        adjusted = tdee + 500 * pace
    }
    return max(recommendedCalorieFloor(sex: sex), Int((adjusted / 10).rounded()) * 10)
}

// MARK: - Phase transition (Patch 462)
//
// Where the user is coming from matters when a phase ends.
// Coming off a cut into maintenance is a reverse transition:
// calories come UP in 100-Cal weekly steps instead of jumping
// straight from a deficit to the full maintenance estimate.
// Coming down from a bulk into maintenance is the mirror:
// calories come DOWN in 100-Cal weekly steps instead of
// dropping the whole surplus in one day. This is an adherence
// and trend-reading choice, not a claim that slow steps
// "repair" metabolism — the weekly check-in still guards each
// step with the actual weight trend (see
// `goalTransitionNextCentre`), so a trend already moving the
// wrong way holds the step instead of marching on blindly.
//
// Only established phases transition: the caller supplies how
// long the origin phase / app history has run, and under
// `goalTransitionMinimumHistoryDays` the new goal prices
// directly, exactly as before. A gap of 100 Cal or less also
// prices directly — one step is not a transition.

public let goalTransitionWeeklyStepKcal = 100
public let goalTransitionMinimumHistoryDays = 28

public struct GoalTransitionPlan: Equatable {
    public let origin: Goal
    public let destination: Goal
    /// Centre the user is leaving (rounded to 10).
    public let currentCentre: Int
    /// Estimated maintenance centre the steps move toward.
    /// An estimate only: the trend guard can hold a step, and
    /// calibration at check-in can reprice the destination.
    public let destinationCentre: Int
    /// Centre that applies immediately on accepting the goal:
    /// one 100-Cal step from current toward destination.
    public let firstCentre: Int
    /// Signed weekly step (+100 reverse, -100 coming down).
    public let weeklyStep: Int
    /// Steps to cover the gap at 100/week, first step included.
    public let estimatedWeeks: Int
}

/// The transition plan for a goal change, or nil when the new
/// goal should price directly: not a move into maintenance
/// from a cut/bulk, not enough history behind the origin
/// phase, centres missing/insane, the gap is one step or
/// less, or the destination sits on the wrong side of current
/// (the estimate already disagrees with the phase story, so
/// nothing is forced).
public func goalTransitionPlan(
    origin: Goal,
    destination: Goal,
    currentCentre: Double?,
    destinationCentre: Double?,
    historyDays: Int
) -> GoalTransitionPlan? {
    guard destination == .maintain,
          origin == .loseFat || origin == .leanBulk,
          historyDays >= goalTransitionMinimumHistoryDays,
          let currentCentre, currentCentre.isFinite,
          let destinationCentre, destinationCentre.isFinite,
          (800...8000).contains(currentCentre),
          (800...8000).contains(destinationCentre)
    else { return nil }
    let current = Int((currentCentre / 10).rounded()) * 10
    let target = Int((destinationCentre / 10).rounded()) * 10
    let gap = target - current
    // Direction must match the phase story: a cut ends below
    // maintenance, a bulk ends above it.
    switch origin {
    case .loseFat:
        guard gap > goalTransitionWeeklyStepKcal else { return nil }
    case .leanBulk:
        guard gap < -goalTransitionWeeklyStepKcal else { return nil }
    case .maintain:
        return nil
    }
    let step = gap > 0 ? goalTransitionWeeklyStepKcal : -goalTransitionWeeklyStepKcal
    let weeks = Int((Double(abs(gap)) / Double(goalTransitionWeeklyStepKcal)).rounded(.up))
    return GoalTransitionPlan(
        origin: origin,
        destination: destination,
        currentCentre: current,
        destinationCentre: target,
        firstCentre: current + step,
        weeklyStep: step,
        estimatedWeeks: weeks
    )
}

/// One weekly transition step at check-in. Returns the next
/// centre and whether the transition completes there, or nil
/// when no step should be proposed (no trend rate to guard
/// with, or the centres do not describe this transition).
///
/// Trend guard: reversing up, a trend already climbing faster
/// than the check-in keep band holds the step — the calories
/// already added are doing their job, and another +100 would
/// chase water/surplus. Coming down, a trend already falling
/// faster than the band holds the step for the mirror reason.
/// A held step returns the current centre, not nil, so the
/// check-in can say "hold" instead of going silent.
public func goalTransitionNextCentre(
    origin: Goal,
    currentCentre: Double,
    destinationCentre: Double,
    ratePerWeek: Double?,
    keepBandLbsPerWeek: Double
) -> (centre: Int, completes: Bool)? {
    guard origin == .loseFat || origin == .leanBulk,
          currentCentre.isFinite, destinationCentre.isFinite,
          (800...8000).contains(currentCentre),
          (800...8000).contains(destinationCentre),
          let ratePerWeek, ratePerWeek.isFinite,
          keepBandLbsPerWeek.isFinite, keepBandLbsPerWeek > 0
    else { return nil }
    let current = Int((currentCentre / 10).rounded()) * 10
    let target = Int((destinationCentre / 10).rounded()) * 10
    let gap = target - current
    switch origin {
    case .loseFat:
        // Already at/past the destination estimate: done,
        // wherever the centre sits.
        if gap <= 0 { return (current, true) }
        if ratePerWeek > keepBandLbsPerWeek { return (current, false) }
        let next = min(current + goalTransitionWeeklyStepKcal, target)
        return (next, next >= target)
    case .leanBulk:
        if gap >= 0 { return (current, true) }
        if ratePerWeek < -keepBandLbsPerWeek { return (current, false) }
        let next = max(current - goalTransitionWeeklyStepKcal, target)
        return (next, next <= target)
    case .maintain:
        return nil
    }
}

/// Daily macro target ranges for a calorie centre and a body weight.
///
/// Patch 526: protein top 1.2 g per lb and fat 0.35-0.5 g
/// per lb (the reference app's wider span, user-approved
/// Dec 25, 2026); protein floors stay goal-based below.
/// Each bound is rounded to the nearest whole gram.
/// Carbs come from the remaining calories: the low end uses protein and
/// fat at their HIGH ends, the high end uses them at their LOW ends:
///   carbsLow  = (centre - proteinHigh * 4 - fatHigh * 9) / 4
///   carbsHigh = (centre - proteinLow * 4 - fatLow * 9) / 4
/// both rounded to the nearest whole gram. Every bound is floored
/// at 0: a centre too small for the protein/fat floors (or a
/// non-positive weight, which would make the protein/fat bounds
/// negative) yields a 0 bound instead of a negative one, and
/// protein/fat are floored before carbs are derived from them so
/// carbsLow can never exceed carbsHigh. Normal-case values are
/// unchanged: the floor only binds on extreme inputs. (Patch 22:
/// previously no clamping was applied and the doc told callers to
/// handle negative carb bounds at the UI layer; no caller did.)
public func macroTargets(
    calorieCenter: Int,
    weightLbs: Double,
    goal: Goal = .maintain
) -> (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>) {
    // Patch 343: protein floor follows the goal — a cut
    // protects lean mass at 0.9 g/lb, a lean bulk builds at
    // 0.8, maintenance holds 0.7. Patch 526: the protein top
    // is 1.2 g/lb for every goal and fat is 0.35-0.5 g/lb,
    // the reference app's wider span (maintenance therefore
    // reads exactly protein 0.7-1.2 / fat 0.35-0.5, with
    // carbs the remainder). Non-finite weight reads as 0
    // (Int(NaN) would trap).
    let weight = weightLbs.isFinite ? max(0, weightLbs) : 0
    let proteinPerLb: (low: Double, high: Double)
    switch goal {
    case .loseFat: proteinPerLb = (0.9, 1.2)
    case .leanBulk: proteinPerLb = (0.8, 1.2)
    case .maintain: proteinPerLb = (0.7, 1.2)
    }
    let proteinLow = max(0, Int((proteinPerLb.low * weight).rounded()))
    let proteinHigh = max(0, Int((proteinPerLb.high * weight).rounded()))
    let fatLow = max(0, Int((0.35 * weight).rounded()))
    let fatHigh = max(0, Int((0.5 * weight).rounded()))
    let centre = Double(calorieCenter)
    let carbsLow = max(0, Int(((centre - Double(proteinHigh) * 4 - Double(fatHigh) * 9) / 4).rounded()))
    let carbsHigh = max(0, Int(((centre - Double(proteinLow) * 4 - Double(fatLow) * 9) / 4).rounded()))
    return (
        protein: proteinLow...proteinHigh,
        fat: fatLow...fatHigh,
        carbs: carbsLow...carbsHigh
    )
}

/// Patch 374: ONE coherent macro point target that sums to the
/// calorie centre — protein at its goal point (Patch 639:
/// 1.0 g/lb maintain/bulk, 1.05 cut) and fat at 0.375 g/lb,
/// both weight-based only, carbs filling the remainder — so
/// raising calories raises carbs, not protein or fat. The ranges from
/// `macroTargets` are a trade-off frontier (carbs high only when
/// protein/fat are low); taking all three range TOPS as targets
/// summed to 3,201 Cal against a 2,840 centre, so filling every
/// Nutrition bar overshot the calorie target by ~360. Bars,
/// Settings recommendation rows, and check-in writes now use
/// this point; the ranges remain display-only tolerance in the
/// Full Breakdown. Feasibility: when midpoint protein + fat
/// alone would leave under 10% of the centre for carbs (very
/// low centre, high body weight), both scale down together so
/// carbs stay positive and the point still sums to the centre —
/// a written override with 0 carbs was silently ignored by
/// `PlatonTargets` validity, so Accept claimed success while
/// nothing applied.
public func recommendedMacroTargets(
    calorieCenter: Int,
    weightLbs: Double,
    goal: Goal = .maintain,
    leanMassLbs: Double? = nil
) -> (protein: Int, carbs: Int, fat: Int) {
    let centre = max(0, calorieCenter)
    let weight = weightLbs.isFinite ? max(0, weightLbs) : 0
    // Patch 639 (Michael, Dec 29): protein point target
    // 1.0 g/lb — top of the science range 0.7-1.0 g/lb for
    // maintenance/bulk, so extra calories land in carbs
    // (the remainder below), never in a rising protein
    // point. Maintenance 0.85 → 1.0, lean bulk 0.9 → 1.0;
    // a cut already sat above it (1.05, lean-mass
    // protection) and stays. Each point remains inside its
    // Patch 526 display range (maintain 0.7-1.2, bulk
    // 0.8-1.2, cut 0.9-1.2), so range logic is unchanged.
    let proteinPerLb: Double
    switch goal {
    case .loseFat: proteinPerLb = 1.05
    case .leanBulk: proteinPerLb = 1.0
    case .maintain: proteinPerLb = 1.0
    }
    var protein = Int((proteinPerLb * weight).rounded())
    // Patch 420: protein by lean mass when DEXA lean mass
    // is known (Helms 2.3-3.1 g/kg FFM on a cut = ~1.2
    // g/lb FFM midpoint; Morton plateau otherwise).
    // Total-weight scaling prescribed 315 g at 300 lb /
    // 40% BF (3.86 g/kg FFM); lean scaling caps at the
    // total-weight value, so lean users are unchanged.
    if let leanMassLbs, leanMassLbs.isFinite, leanMassLbs > 0, leanMassLbs < weight {
        let perLbLean: Double
        switch goal {
        case .loseFat: perLbLean = 1.2
        case .leanBulk: perLbLean = 0.95
        case .maintain: perLbLean = 0.9
        }
        protein = min(protein, Int((perLbLean * leanMassLbs).rounded()))
    }
    var fat = Int((0.375 * weight).rounded())
    // Patch 420 feasibility: fat is cut first to its
    // ~0.5 g/kg floor, protein protected (it matters most
    // exactly when calories are low); only then does
    // protein scale, and never below 0.7 g/lb lean/total.
    let budget = Int((Double(centre) * 0.9).rounded())
    let fatFloor = Int((0.227 * weight).rounded())
    if protein * 4 + fat * 9 > budget {
        fat = max(fatFloor, (budget - protein * 4) / 9)
    }
    if protein * 4 + fat * 9 > budget, protein > 0 {
        let proteinFloor = Int((0.7 * min(weight, leanMassLbs ?? weight)).rounded())
        protein = max(proteinFloor, (budget - fat * 9) / 4)
    }
    if protein * 4 + fat * 9 > budget, fat > 0 {
        fat = max(0, (budget - protein * 4) / 9)
    }
    let carbs = max(0, Int((Double(centre - protein * 4 - fat * 9) / 4).rounded()))
    return (protein: protein, carbs: carbs, fat: fat)
}

/// Patch 644: version of the macro point rule above. 1 was the
/// pre-639 points (0.85 g/lb maintain / 0.9 bulk protein); 2 is
/// Patch 639 (1.0 g/lb maintain/bulk, cut 1.05). A saved
/// override split carries the version that priced it
/// (`Profile.customMacroEngineVersion`); nil means the split
/// predates stamping or arrived without provenance, so its
/// origin is unknown — never assumed app-derived.
public let customMacroEngineVersionCurrent = 2

/// Patch 644: provenance stamps for a saved override split.
/// Raw strings stored on `Profile`; the three app writers
/// (Settings save, check-in Accept, goal-transition accept)
/// stamp their own source with the current engine version,
/// CSV import stamps `imported` (version unknown unless the
/// file carries one). A future engine bump can then tell an
/// app-derived split from an imported/hand one.
public enum CustomTargetsSource: String {
    case settings
    case checkIn
    case goalTransition
    case imported
}

/// Patch 644: the one-time saved-split refresh offer, or nil
/// when there is nothing to offer. Pure decision so Settings,
/// Ask, and tests share it: a sane stored override whose split
/// differs from the current rule at the SAME centre, priced by
/// an older/unknown engine version, and not dismissed for this
/// exact (centre, split, engine version) state.
///
/// Deliberately NOT offered when the split already carries the
/// current version: weight drift alone never prompts, because
/// the override is pinned on purpose — retyping the centre
/// stays a no-op (Patch 634) and check-in Keep stays
/// non-rewriting (Patch 374). This function only DECIDES; the
/// write happens on the user's explicit hold in Settings, so
/// an imported split that merely resembles the old formula is
/// prompted about, never auto-rewritten.
public struct CustomMacroRefreshOffer: Equatable {
    /// Stored centre, rounded — preserved exactly by the update.
    public let centre: Int
    public let storedProtein: Int
    public let storedCarbs: Int
    public let storedFat: Int
    /// Current-rule split at the stored centre.
    public let freshProtein: Int
    public let freshCarbs: Int
    public let freshFat: Int
    /// Dismissal identity for this exact state; storing it
    /// ("Keep saved split") silences this offer and only this
    /// offer — a new centre/split or engine version re-asks.
    public let dismissalKey: String

    public init(centre: Int, storedProtein: Int, storedCarbs: Int,
                storedFat: Int, freshProtein: Int, freshCarbs: Int,
                freshFat: Int, dismissalKey: String) {
        self.centre = centre
        self.storedProtein = storedProtein
        self.storedCarbs = storedCarbs
        self.storedFat = storedFat
        self.freshProtein = freshProtein
        self.freshCarbs = freshCarbs
        self.freshFat = freshFat
        self.dismissalKey = dismissalKey
    }
}

public func customMacroRefreshOffer(
    centre: Double?,
    protein: Double?,
    carbs: Double?,
    fat: Double?,
    engineVersion: Int?,
    dismissedKey: String?,
    weightLbs: Double?,
    goal: Goal
) -> CustomMacroRefreshOffer? {
    // Same sane-override test PlatonTargets applies, so the
    // offer never appears for a split the live surfaces ignore.
    guard let centre, centre.isFinite, (800...8000).contains(centre),
          let protein, protein.isFinite, protein > 0,
          let carbs, carbs.isFinite, carbs > 0,
          let fat, fat.isFinite, fat > 0,
          let weightLbs, weightLbs.isFinite, weightLbs > 0 else { return nil }
    // Already priced by the current rule: pinned, no prompt.
    if let engineVersion, engineVersion >= customMacroEngineVersionCurrent {
        return nil
    }
    let centreInt = Int(centre.rounded())
    let stored = (protein: Int(protein.rounded()),
                  carbs: Int(carbs.rounded()),
                  fat: Int(fat.rounded()))
    let fresh = recommendedMacroTargets(
        calorieCenter: centreInt, weightLbs: weightLbs, goal: goal)
    guard stored.protein != fresh.protein
            || stored.carbs != fresh.carbs
            || stored.fat != fresh.fat else { return nil }
    let key = "\(centreInt)|\(stored.protein)|\(stored.carbs)|\(stored.fat)"
        + "|v\(customMacroEngineVersionCurrent)"
    guard dismissedKey != key else { return nil }
    return CustomMacroRefreshOffer(
        centre: centreInt,
        storedProtein: stored.protein, storedCarbs: stored.carbs,
        storedFat: stored.fat,
        freshProtein: fresh.protein, freshCarbs: fresh.carbs,
        freshFat: fresh.fat,
        dismissalKey: key)
}

/// Patch 644: protein Remaining wording against the Patch 526
/// range floor and the point target in use. Reaching the floor
/// (102g at 146 lbs maintain) used to read "✓ hit" even 14g
/// under the 146g point Michael chose in Patch 639; now
/// floor-to-point reads "✓ in range" with the grams still to
/// the point, and only at/above the point reads "✓ hit".
/// Nil below the floor (the existing range numeral applies)
/// and nil for a non-finite value. A point at/below the floor
/// (or no point) keeps the old floor-is-hit reading — there is
/// no in-range band to name. Soft top: over is never "over".
public func proteinRemainingReading(
    value: Double,
    rangeFloor: Int,
    pointTarget: Double?
) -> (numeral: String, caption: String)? {
    guard value.isFinite else { return nil }
    let floor = Double(rangeFloor)
    guard value >= floor else { return nil }
    if let pointTarget, pointTarget.isFinite, pointTarget > floor,
       value < pointTarget {
        return ("\(Int((pointTarget - value).rounded()))", "✓ in range")
    }
    return ("0", "✓ hit")
}

/// Patch 647: the ONE average-calories definition (Patch 609,
/// Michael, Dec 28, 2026), shared by the Progress tile, the
/// collapsed Nutrition pill, and the philosopher status
/// report so the same-named metric can never drift again —
/// on Dec 29 Progress read 2,216 (Dec 22-28) while the
/// philosopher read 2,237 (Dec 23-29, today included).
/// Selection: day totals strictly before today (a
/// half-logged today never drags the average, future entries
/// excluded), a day totalling 0 Cal is not a logged day (the
/// streak rule), newest first, at most `count` days — an
/// unlogged day is skipped and the selection reaches further
/// back instead of shrinking the denominator. Fewer logged
/// days than `count` selects what exists; callers say how
/// many. `dates` is ascending (oldest selected first) so a
/// caller can label the exact span and filter its entries
/// (protein, fiber, micros) to exactly these days.
public struct CompleteLoggedDays {
    public let dates: [Date]
    public let totalCalories: Double
    public var days: Int { dates.count }
    public var averageCalories: Double? {
        dates.isEmpty ? nil : totalCalories / Double(dates.count)
    }
    public init(dates: [Date], totalCalories: Double) {
        self.dates = dates
        self.totalCalories = totalCalories
    }
}

public func lastCompleteLoggedDays(
    dayTotals: [Date: Double],
    today: Date,
    count: Int = 7,
    calendar: Calendar = .current
) -> CompleteLoggedDays {
    guard count > 0 else {
        return CompleteLoggedDays(dates: [], totalCalories: 0)
    }
    let todayStart = calendar.startOfDay(for: today)
    // Normalise keys to day starts, merging any duplicates,
    // so callers may pass raw entry dates as keys.
    var totalsByDay: [Date: Double] = [:]
    for (date, calories) in dayTotals {
        totalsByDay[calendar.startOfDay(for: date), default: 0] += calories
    }
    let selected = totalsByDay
        .filter { $0.key < todayStart && $0.value > 0 }
        .sorted { $0.key > $1.key }
        .prefix(count)
    return CompleteLoggedDays(
        dates: selected.map { $0.key }.sorted(),
        totalCalories: selected.reduce(0) { $0 + $1.value })
}
