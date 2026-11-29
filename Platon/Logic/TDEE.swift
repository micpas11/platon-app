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
// ASSUMPTION (flagged per contract): the macro-range formula in
// macroTargets is a documented assumption. The prototype's exact
// macro-range math was not recoverable from the spec files. The formula
// used here is: protein 0.7-1.0 g/lb, fat 0.3-0.45 g/lb (each rounded to
// whole grams), and carbs from the remaining calories after protein and
// fat at their opposite ends of their ranges (see macroTargets).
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

/// Recency-weighted average daily activity calories over the trailing
/// `windowDays` calendar days ending on `endDate` (inclusive).
///
/// Day offset d (0 = endDate, windowDays - 1 = oldest day) carries weight
/// 1.0 - 0.75 * (d / (windowDays - 1)), falling linearly from 1.0 to 0.25.
/// Daily activity = cardio calories + steps * 0.0004 * weightKg.
/// Only days with cardio > 0 or steps > 0 count as active days, and the
/// weighted average is taken over active days only (the denominator is
/// the sum of the weights of active days). Returns nil when fewer than
/// 7 active days are present.
///
/// Dictionary keys are normalised with startOfDay, so entries stamped
/// at different times on the same day are merged (cardio calories and
/// steps are summed within the day). Negative cardio/step entries are
/// ignored (clamped to zero before summing within the day), so a
/// stored negative record can neither cancel a positive record on
/// the same day nor flip that day inactive, and never counts a day
/// as active on its own. (Patch 22: this guard lives here because
/// the grouping helper in NutritionView.swift sums values verbatim
/// and is owned by another file; guarding here covers grouped and
/// ungrouped callers alike.)
public func measuredActivityCalories(
    cardioCaloriesByDay: [Date: Double],
    stepsByDay: [Date: Int],
    weightLbs: Double,
    endDate: Date,
    windowDays: Int = 28
) -> Double? {
    guard windowDays >= 1 else { return nil }

    var cardioByDay: [Date: Double] = [:]
    for (date, value) in cardioCaloriesByDay {
        let day = tdeeCalendar.startOfDay(for: date)
        // Ignore negative entries before summing: a negative record
        // must not cancel a positive record stamped the same day.
        cardioByDay[day, default: 0] += max(0, value)
    }
    var stepsByDayNormalized: [Date: Int] = [:]
    for (date, value) in stepsByDay {
        let day = tdeeCalendar.startOfDay(for: date)
        stepsByDayNormalized[day, default: 0] += max(0, value)
    }

    let weightKg = weightLbs * 0.45359237
    let endStart = tdeeCalendar.startOfDay(for: endDate)

    var weightedSum = 0.0
    var weightSum = 0.0
    var activeDays = 0

    for offset in 0..<windowDays {
        guard let day = tdeeCalendar.date(byAdding: .day, value: -offset, to: endStart) else { continue }
        let cardio = cardioByDay[day] ?? 0
        let steps = stepsByDayNormalized[day] ?? 0
        let isActive = cardio > 0 || steps > 0
        guard isActive else { continue }
        let dayWeight: Double
        if windowDays == 1 {
            dayWeight = 1.0
        } else {
            dayWeight = 1.0 - 0.75 * (Double(offset) / Double(windowDays - 1))
        }
        let dailyActivity = max(0, cardio) + Double(max(0, steps)) * 0.0004 * weightKg
        weightedSum += dayWeight * dailyActivity
        weightSum += dayWeight
        activeDays += 1
    }

    guard activeDays >= 7, weightSum > 0 else { return nil }
    return weightedSum / weightSum
}

/// Blends a picker-based TDEE with measured activity calories.
///
/// pickerTDEE = bmr * pickerFactor. When `measured` is nil the picker
/// value is returned with usedBlend false. Otherwise the activity
/// component is the 50/50 blend of the picker activity
/// (pickerTDEE - bmr) and the measured value, tdee = bmr + activity,
/// clamped to pickerTDEE +/- 15%, and usedBlend is true.
public func blendedTDEE(bmr: Double, pickerFactor: Double, measured: Double?) -> (tdee: Double, usedBlend: Bool) {
    let pickerTDEE = bmr * pickerFactor
    guard let measured = measured else {
        return (tdee: pickerTDEE, usedBlend: false)
    }
    let pickerActivity = pickerTDEE - bmr
    let blendedActivity = 0.5 * pickerActivity + 0.5 * measured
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
public func calorieTargetCenter(tdee: Double, goal: Goal, paceLbsPerWeek: Double) -> Int {
    let adjusted: Double
    switch goal {
    case .loseFat:
        adjusted = tdee - 500 * paceLbsPerWeek
    case .maintain:
        adjusted = tdee
    case .leanBulk:
        adjusted = tdee + 500 * paceLbsPerWeek
    }
    return Int((adjusted / 10).rounded()) * 10
}

/// Daily macro target ranges for a calorie centre and a body weight.
///
/// ASSUMPTION (flagged per contract): this formula is a documented
/// assumption; the prototype's exact macro-range math was not
/// recoverable from the spec files. Protein is 0.7-1.0 g per lb and fat
/// is 0.3-0.45 g per lb, each bound rounded to the nearest whole gram.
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
    weightLbs: Double
) -> (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>) {
    let proteinLow = max(0, Int((0.7 * weightLbs).rounded()))
    let proteinHigh = max(0, Int((1.0 * weightLbs).rounded()))
    let fatLow = max(0, Int((0.3 * weightLbs).rounded()))
    let fatHigh = max(0, Int((0.45 * weightLbs).rounded()))
    let centre = Double(calorieCenter)
    let carbsLow = max(0, Int(((centre - Double(proteinHigh) * 4 - Double(fatHigh) * 9) / 4).rounded()))
    let carbsHigh = max(0, Int(((centre - Double(proteinLow) * 4 - Double(fatLow) * 9) / 4).rounded()))
    return (
        protein: proteinLow...proteinHigh,
        fat: fatLow...fatHigh,
        carbs: carbsLow...carbsHigh
    )
}
