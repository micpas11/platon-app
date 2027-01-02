import XCTest

@testable import Platon

// MARK: - Test helpers
//
// All dates are built at noon in America/New_York with a Gregorian
// calendar, so daylight-saving transitions cannot move a date across
// a day boundary. No Swift toolchain exists on this Linux box, so
// these tests were written but never run; see the handoff report.
// The module name Platon comes from the XcodeGen target name in
// project.yml (target: Platon).

private enum TestDateError: Error {
    case invalidComponents
}

private func makeTestDate(year: Int, month: Int, day: Int, hour: Int = 12, minute: Int = 0) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York") ?? calendar.timeZone
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    guard let date = calendar.date(from: components) else {
        throw TestDateError.invalidComponents
    }
    return date
}

private func addingDays(_ date: Date, _ days: Int) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York") ?? calendar.timeZone
    guard let result = calendar.date(byAdding: .day, value: days, to: date) else {
        throw TestDateError.invalidComponents
    }
    return result
}

// MARK: - TDEE

final class TDEETests: XCTestCase {

    // Dataset: male, 30 years, 73 in, 180 lb.
    // Arithmetic: weightKg = 180 * 0.45359237 = 81.6466; heightCm = 73 * 2.54 = 185.42.
    // BMR = 10 * 81.6466 + 6.25 * 185.42 - 5 * 30 + 5
    //     = 816.47 + 1158.88 - 150 + 5 = 1830.35.
    func testBmrMifflinMale() {
        let bmr = bmrMifflin(sex: .male, ageYears: 30, heightInches: 73, weightLbs: 180)
        XCTAssertEqual(bmr, 1830.35, accuracy: 0.5)
    }

    // Dataset: female, 30 years, 65 in, 140 lb.
    // Arithmetic: weightKg = 140 * 0.45359237 = 63.5029; heightCm = 65 * 2.54 = 165.10.
    // BMR = 10 * 63.5029 + 6.25 * 165.10 - 150 - 161
    //     = 635.03 + 1031.88 - 311 = 1355.90.
    func testBmrMifflinFemale() {
        let bmr = bmrMifflin(sex: .female, ageYears: 30, heightInches: 65, weightLbs: 140)
        XCTAssertEqual(bmr, 1355.90, accuracy: 0.5)
    }

    func testActivityFactors() {
        XCTAssertEqual(activityFactor(.sedentary), 1.2, accuracy: 0.001)
        XCTAssertEqual(activityFactor(.light), 1.375, accuracy: 0.001)
        XCTAssertEqual(activityFactor(.moderate), 1.55, accuracy: 0.001)
        XCTAssertEqual(activityFactor(.active), 1.725, accuracy: 0.001)
        XCTAssertEqual(activityFactor(.veryActive), 1.9, accuracy: 0.001)
    }

    // Picker-only blend: BMR 1694.26, moderate factor 1.55.
    // pickerTDEE = 1694.26 * 1.55 = 2626.11. Measured is nil, so the
    // picker value is returned and usedBlend is false.
    func testBlendedTDEEPickerOnly() {
        let blend = blendedTDEE(bmr: 1694.26, pickerFactor: 1.55, measured: nil)
        XCTAssertEqual(blend.tdee, 2626.11, accuracy: 0.5)
        XCTAssertFalse(blend.usedBlend)
    }

    // Dataset: 28 days x 300 kcal cardio, weight 150 lb, ending Nov 28 2026.
    // Every day has the same value, so the recency weights cancel and
    // measured = 300/day. Blend = 1694.26 + 0.5 * (2626.11 - 1694.26)
    // + 0.5 * 300 = 1694.26 + 465.93 + 150 = 2310.19.
    func testMeasuredActivityUniformCardioAndBlend() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        var cardio: [Date: Double] = [:]
        for offset in 0..<28 {
            cardio[try addingDays(end, -offset)] = 300
        }
        let measured = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: cardio, stepsByDay: [:], weightLbs: 150, endDate: end))
        XCTAssertEqual(measured, 300, accuracy: 0.001)
        let blend = blendedTDEE(bmr: 1694.26, pickerFactor: 1.55, measured: measured)
        XCTAssertEqual(blend.tdee, 2626.11, accuracy: 1) // Patch 374: partial measured leg never drags picker down
        XCTAssertTrue(blend.usedBlend)
    }

    // Dataset: 28 days x 10,000 steps, weight 150 lb (= 68.04 kg).
    // Steps calories = 10,000 * 0.0004 * 68.04 = 272.16/day.
    // Blend = 1694.26 + 465.93 + 0.5 * 272.16 = 2296.26.
    func testMeasuredActivityStepsAndBlend() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        var steps: [Date: Int] = [:]
        for offset in 0..<28 {
            steps[try addingDays(end, -offset)] = 10_000
        }
        let measured = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: [:], stepsByDay: steps, weightLbs: 150, endDate: end))
        XCTAssertEqual(measured, 272.16, accuracy: 0.01)
        let blend = blendedTDEE(bmr: 1694.26, pickerFactor: 1.55, measured: measured)
        XCTAssertEqual(blend.tdee, 2626.11, accuracy: 1) // Patch 374 upward-only
        XCTAssertTrue(blend.usedBlend)
    }

    // Cap: 28 days x 3000 kcal. Unclamped blend = 1694.26 + 465.93
    // + 1500 = 3660.19, above the +15% cap of 2626.11 * 1.15 = 3020.02.
    func testBlendedTDEEUpperCap() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        var cardio: [Date: Double] = [:]
        for offset in 0..<28 {
            cardio[try addingDays(end, -offset)] = 3000
        }
        let measured = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: cardio, stepsByDay: [:], weightLbs: 150, endDate: end))
        let blend = blendedTDEE(bmr: 1694.26, pickerFactor: 1.55, measured: measured)
        XCTAssertEqual(blend.tdee, 2892.50, accuracy: 1) // Patch 374: 931.85 + 0.25*(2000-931.85) activity
        XCTAssertTrue(blend.usedBlend)
    }

    // Lower cap: 28 days x 250 steps at 68.04 kg = 6.80 kcal/day.
    // Unclamped blend = 1694.26 + 465.93 + 3.40 = 2163.59, below the
    // -15% floor of 2626.11 * 0.85 = 2232.19, so the floor applies.
    func testBlendedTDEELowerCap() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        var steps: [Date: Int] = [:]
        for offset in 0..<28 {
            steps[try addingDays(end, -offset)] = 250
        }
        let measured = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: [:], stepsByDay: steps, weightLbs: 150, endDate: end))
        let blend = blendedTDEE(bmr: 1694.26, pickerFactor: 1.55, measured: measured)
        XCTAssertEqual(blend.tdee, 2626.11, accuracy: 1) // Patch 374: no downward blend
        XCTAssertTrue(blend.usedBlend)
    }

    // Fallback: only 6 active days in a 28-day window is below the
    // 7-active-day minimum, so measured is nil and the blend is
    // picker-only.
    func testMeasuredActivityFallbackWithSixActiveDays() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        var cardio: [Date: Double] = [:]
        for offset in 0..<6 {
            cardio[try addingDays(end, -offset)] = 300
        }
        let measured = measuredActivityCalories(
            cardioCaloriesByDay: cardio, stepsByDay: [:], weightLbs: 150, endDate: end)
        XCTAssertNil(measured)
        let blend = blendedTDEE(bmr: 1694.26, pickerFactor: 1.55, measured: measured)
        XCTAssertEqual(blend.tdee, 2626.11, accuracy: 0.5)
        XCTAssertFalse(blend.usedBlend)
    }

    // Recency: the same multiset of daily values in swapped positions.
    // Recent block (offsets 0-6) weights sum to 6.4167; oldest block
    // (offsets 21-27) weights sum to 2.3333. Scenario A (700 recent,
    // 100 oldest): (700 * 6.4167 + 100 * 2.3333) / 8.75 = 540.
    // Scenario B (100 recent, 700 oldest): 260. Difference = 280.
    func testMeasuredActivityRecencyWeighting() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        var recentHigh: [Date: Double] = [:]
        var oldestHigh: [Date: Double] = [:]
        for offset in 0..<7 {
            recentHigh[try addingDays(end, -offset)] = 700
            oldestHigh[try addingDays(end, -offset)] = 100
        }
        for offset in 21..<28 {
            recentHigh[try addingDays(end, -offset)] = 100
            oldestHigh[try addingDays(end, -offset)] = 700
        }
        let recent = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: recentHigh, stepsByDay: [:], weightLbs: 150, endDate: end))
        let oldest = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: oldestHigh, stepsByDay: [:], weightLbs: 150, endDate: end))
        XCTAssertEqual(recent, 270, accuracy: 1)
        XCTAssertEqual(oldest, 130, accuracy: 1)
        XCTAssertGreaterThan(recent - oldest, 100)
    }

    // Same-day merging: two cardio entries stamped at 09:00 and 18:00
    // on each of 7 days (100 + 200) merge to 300/day, giving a
    // measured value of 300.
    func testMeasuredActivityMergesSameDayEntries() throws {
        var cardio: [Date: Double] = [:]
        for offset in 0..<7 {
            let day = try addingDays(try makeTestDate(year: 2026, month: 11, day: 28), -offset)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/New_York") ?? calendar.timeZone
            let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
            let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day) ?? day
            cardio[morning] = 100
            cardio[evening] = 200
        }
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        let measured = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: cardio, stepsByDay: [:], weightLbs: 150, endDate: end, windowDays: 7))
        XCTAssertEqual(measured, 300, accuracy: 0.001)
    }

    // Negative entries are ignored (Patch 22). Each of 7 days has
    // two cardio entries stamped at 09:00 (+300) and 18:00 (-100):
    // ignoring the negative entry leaves 300/day, so measured is
    // 300. (Summing verbatim first would give 200/day.) Steps behave
    // the same way: 10,000 at 09:00 and -4,000 at 18:00 leaves
    // 10,000/day = 10,000 * 0.0004 * 68.04 = 272.16 kcal/day at
    // 150 lb. A day whose only record is negative never counts as
    // active: 7 days of -50 cardio alone give nil.
    func testMeasuredActivityIgnoresNegativeEntries() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        var cardio: [Date: Double] = [:]
        var steps: [Date: Int] = [:]
        for offset in 0..<7 {
            let day = try addingDays(end, -offset)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/New_York") ?? calendar.timeZone
            let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
            let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day) ?? day
            cardio[morning] = 300
            cardio[evening] = -100
            steps[morning] = 10_000
            steps[evening] = -4_000
        }
        let cardioOnly = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: cardio, stepsByDay: [:], weightLbs: 150, endDate: end, windowDays: 7))
        XCTAssertEqual(cardioOnly, 300, accuracy: 0.001)
        let stepsOnly = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: [:], stepsByDay: steps, weightLbs: 150, endDate: end, windowDays: 7))
        XCTAssertEqual(stepsOnly, 272.16, accuracy: 0.01)
        var negativeOnly: [Date: Double] = [:]
        for offset in 0..<7 {
            negativeOnly[try addingDays(end, -offset)] = -50
        }
        XCTAssertNil(measuredActivityCalories(
            cardioCaloriesByDay: negativeOnly, stepsByDay: [:], weightLbs: 150, endDate: end, windowDays: 7))
    }

    // Calorie centres, rounded to the nearest 10.
    // Lose fat: 2626.11 - 500 * 1.0 = 2126.11 -> 2130.
    // Maintain: 2626.11 -> 2630. Lean bulk: 2626.11 + 500 * 0.5 = 2876.11 -> 2880.
    func testCalorieTargetCenter() {
        XCTAssertEqual(calorieTargetCenter(tdee: 2626.11, goal: .loseFat, paceLbsPerWeek: 1.0), 2130)
        XCTAssertEqual(calorieTargetCenter(tdee: 2626.11, goal: .maintain, paceLbsPerWeek: 1.0), 2630)
        XCTAssertEqual(calorieTargetCenter(tdee: 2626.11, goal: .leanBulk, paceLbsPerWeek: 0.5), 2880)
    }

    // Macros at centre 2000, weight 150 lb, maintain (Patch 526
    // wider span). Protein: 0.7 * 150 = 105 to 1.2 * 150 = 180.
    // Fat: 0.35 * 150 = 52.5 -> 53 to 0.5 * 150 = 75.
    // Carbs low = (2000 - 180 * 4 - 75 * 9) / 4 = 605 / 4 = 151.25 -> 151.
    // Carbs high = (2000 - 105 * 4 - 53 * 9) / 4 = 1103 / 4 = 275.75 -> 276.
    func testMacroTargets() {
        let macros = macroTargets(calorieCenter: 2000, weightLbs: 150)
        XCTAssertEqual(macros.protein, 105...180)
        XCTAssertEqual(macros.fat, 53...75)
        XCTAssertEqual(macros.carbs, 151...276)
    }

    // Patch 526: the reference app's logic at Michael's
    // Dec 25, 2026 numbers — centre 1800 (1750-1850), ~140 lb
    // effective weight, maintain. Their screenshot read
    // Protein 98-166g+, Carbs 127-244g, Fat 48-70g; ours at
    // exactly 140 lb reads Protein 98-168, Fat 49-70, Carbs
    // low (1800 - 168*4 - 70*9)/4 = 124.5 -> 125, high
    // (1800 - 98*4 - 49*9)/4 = 241.75 -> 242 — within 1-3g
    // on every bound (their effective weight is not a round
    // 140). Goal floors stay: cut protein floor 0.9, bulk 0.8,
    // top 1.2 for every goal.
    func testPatch526WiderMacroRanges() {
        let macros = macroTargets(calorieCenter: 1800, weightLbs: 140, goal: .maintain)
        XCTAssertEqual(macros.protein, 98...168)
        XCTAssertEqual(macros.fat, 49...70)
        XCTAssertEqual(macros.carbs, 125...242)
        XCTAssertEqual(macroTargets(calorieCenter: 1800, weightLbs: 140, goal: .loseFat).protein, 126...168)
        XCTAssertEqual(macroTargets(calorieCenter: 1800, weightLbs: 140, goal: .leanBulk).protein, 112...168)
    }

    // Floor at 0 (Patch 22): extreme inputs must never yield a
    // negative bound. Centre 500, weight 200 lb: protein 140...240
    // (Patch 526 top), fat 70...100. Raw carbs low and high are
    // both negative; both floor to 0. Centre 1500, same weight:
    // raw carbs low floored to 0; raw carbs high =
    // (1500 - 560 - 630) / 4 = 77.5 -> 78. A normal case is
    // unchanged by the floor: centre 2000 at 150 lb still gives
    // 105...180 / 53...75 / 151...276 (same arithmetic as
    // testMacroTargets). A non-positive weight floors protein/fat
    // to 0...0 instead of producing negative bounds (which would
    // also invert the range); carbs then come from the centre
    // alone: 2000 / 4 = 500.
    func testMacroTargetsFloorsNegativeBoundsAtZero() {
        let tiny = macroTargets(calorieCenter: 500, weightLbs: 200)
        XCTAssertEqual(tiny.protein, 140...240)
        XCTAssertEqual(tiny.fat, 70...100)
        XCTAssertEqual(tiny.carbs, 0...0)
        let mixed = macroTargets(calorieCenter: 1500, weightLbs: 200)
        XCTAssertEqual(mixed.protein, 140...240)
        XCTAssertEqual(mixed.fat, 70...100)
        XCTAssertEqual(mixed.carbs, 0...78)
        let normal = macroTargets(calorieCenter: 2000, weightLbs: 150)
        XCTAssertEqual(normal.protein, 105...180)
        XCTAssertEqual(normal.fat, 53...75)
        XCTAssertEqual(normal.carbs, 151...276)
        let negativeWeight = macroTargets(calorieCenter: 2000, weightLbs: -50)
        XCTAssertEqual(negativeWeight.protein, 0...0)
        XCTAssertEqual(negativeWeight.fat, 0...0)
        XCTAssertEqual(negativeWeight.carbs, 500...500)
    }

    // Override split (Patch 49): when the user enters their own
    // calorie target, blank macros are worked out from the goal
    // percentage split, not from the weight-based engine ranges
    // above. Protein rounds from its calorie share, fat rounds
    // from its calorie share, carbs take the remainder. 1770 cal
    // at the fat-loss split (40/30/30): protein round(1770*0.40/4)
    // = 177, fat round(1770*0.30/9) = 59, carbs
    // round((1770-708-531)/4) = round(132.75) = 133.
    func testOverrideSplitFatLoss1770() {
        let macros = GoalMacroSplit.split(for: .loseFat).macros(calories: 1770)
        XCTAssertEqual(macros.protein, 177)
        XCTAssertEqual(macros.carbs, 133)
        XCTAssertEqual(macros.fat, 59)
    }

    // Muscle-gain split (30/45/25) at 2000 cal: protein
    // round(2000*0.30/4) = 150, fat round(2000*0.25/9) =
    // round(55.55) = 56, carbs (2000-600-504)/4 = 224.
    func testOverrideSplitMuscleGain() {
        let macros = GoalMacroSplit.split(for: .leanBulk).macros(calories: 2000)
        XCTAssertEqual(macros.protein, 150)
        XCTAssertEqual(macros.carbs, 224)
        XCTAssertEqual(macros.fat, 56)
    }

    // Unset/unknown goal falls back to the maintenance split
    // (25/45/30): protein round(2000*0.25/4) = 125, fat
    // round(2000*0.30/9) = round(66.67) = 67, carbs
    // (2000-500-603)/4 = round(224.25) = 224. Every split sums
    // to 100%.
    func testOverrideSplitUnknownGoalFallsBackToMaintenance() {
        let fallback = GoalMacroSplit.split(for: nil).macros(calories: 2000)
        XCTAssertEqual(fallback.protein, 125)
        XCTAssertEqual(fallback.carbs, 224)
        XCTAssertEqual(fallback.fat, 67)
        let maintain = GoalMacroSplit.split(for: .maintain).macros(calories: 2000)
        XCTAssertEqual(maintain.protein, fallback.protein)
        XCTAssertEqual(maintain.carbs, fallback.carbs)
        XCTAssertEqual(maintain.fat, fallback.fat)
        for split in [GoalMacroSplit.fatLoss, .muscleGain, .maintenance] {
            XCTAssertEqual(split.proteinPct + split.carbsPct + split.fatPct, 1.0, accuracy: 0.001)
        }
    }
}

// MARK: - Weight logic

final class WeightLogicTests: XCTestCase {

    // Hand-built 3-week dataset (all noon, America/New_York).
    // Week of Mon Nov 2 2026: Nov 2: 150.0, Nov 4: 149.0,
    //   Nov 6: 148.0 and 148.6 (two readings, one day).
    // Week of Mon Nov 9 2026: no weigh-ins (gap week, omitted).
    // Week of Mon Nov 16 2026: Nov 17: 147.0, Nov 19: 146.0.
    private func threeWeekWeighIns() throws -> [(date: Date, weightLbs: Double)] {
        return [
            (date: try makeTestDate(year: 2026, month: 11, day: 2), weightLbs: 150.0),
            (date: try makeTestDate(year: 2026, month: 11, day: 4), weightLbs: 149.0),
            (date: try makeTestDate(year: 2026, month: 11, day: 6, hour: 8), weightLbs: 148.0),
            (date: try makeTestDate(year: 2026, month: 11, day: 6, hour: 20), weightLbs: 148.6),
            (date: try makeTestDate(year: 2026, month: 11, day: 17), weightLbs: 147.0),
            (date: try makeTestDate(year: 2026, month: 11, day: 19), weightLbs: 146.0),
        ]
    }

    // Rolling median is the median of READINGS in the window.
    // Nov 2-8 (7 days ending Nov 8): sorted 148, 148.6, 149, 150,
    //   median = (148.6 + 149) / 2 = 148.8.
    // Nov 6-8 (3 days ending Nov 8): median of 148, 148.6 = 148.3.
    func testRollingMedian() throws {
        let weighIns = try threeWeekWeighIns()
        let end = try makeTestDate(year: 2026, month: 11, day: 8)
        let sevenDay = try XCTUnwrap(rollingMedian(weighIns: weighIns, endDate: end, days: 7))
        XCTAssertEqual(sevenDay, 148.8, accuracy: 0.001)
        let threeDay = try XCTUnwrap(rollingMedian(weighIns: weighIns, endDate: end, days: 3))
        XCTAssertEqual(threeDay, 148.3, accuracy: 0.001)
    }

    // Readings after endDate are excluded: 7 days ending Nov 4 sees
    // only Nov 2 and Nov 4: median of 150, 149 = 149.5.
    func testRollingMedianExcludesFutureReadings() throws {
        let weighIns = try threeWeekWeighIns()
        let end = try makeTestDate(year: 2026, month: 11, day: 4)
        let median = try XCTUnwrap(rollingMedian(weighIns: weighIns, endDate: end, days: 7))
        XCTAssertEqual(median, 149.5, accuracy: 0.001)
    }

    // No readings in the window (gap week Nov 9-15) returns nil.
    func testRollingMedianNilWhenEmpty() throws {
        let weighIns = try threeWeekWeighIns()
        let end = try makeTestDate(year: 2026, month: 11, day: 15)
        XCTAssertNil(rollingMedian(weighIns: weighIns, endDate: end, days: 7))
    }

    // Patch 399: the range-compare window must keep the
    // exact day boundaries — window-start midnight and
    // end-day late evening in, the instants just outside
    // either end out.
    func testRollingMedianWindowBoundaries() throws {
        let calendar = Calendar.current
        let endDay = calendar.startOfDay(for: try makeTestDate(year: 2026, month: 11, day: 8))
        let windowStart = try XCTUnwrap(calendar.date(byAdding: .day, value: -6, to: endDay))
        let weighIns: [(date: Date, weightLbs: Double)] = [
            (date: windowStart.addingTimeInterval(-3600), weightLbs: 200.0),
            (date: windowStart, weightLbs: 150.0),
            (date: endDay.addingTimeInterval(23 * 3600), weightLbs: 148.0),
            (date: endDay.addingTimeInterval(24 * 3600), weightLbs: 100.0),
        ]
        let median = try XCTUnwrap(rollingMedian(
            weighIns: weighIns, endDate: endDay, days: 7))
        XCTAssertEqual(median, 149.0, accuracy: 0.001)
    }

    // Patch 359: current weight pulls the rolling trend and
    // never blanks while a past weigh-in exists. Trailing window
    // wins when it has data (Nov 14-20: 147, 146 -> 146.5); a gap
    // week re-anchors on the most recent past weigh-in (ending
    // Nov 15, latest past Nov 6: daily 150, 149, 148.3 -> 149);
    // future readings never anchor it; no past weigh-in is nil.
    func testCurrentTrendWeight() throws {
        let weighIns = try threeWeekWeighIns()
        let trailing = try XCTUnwrap(currentTrendWeight(
            weighIns: weighIns,
            endDate: try makeTestDate(year: 2026, month: 11, day: 20),
            days: 7))
        XCTAssertEqual(trailing, 146.5, accuracy: 0.001)
        let gapWeek = try XCTUnwrap(currentTrendWeight(
            weighIns: weighIns,
            endDate: try makeTestDate(year: 2026, month: 11, day: 15),
            days: 7))
        XCTAssertEqual(gapWeek, 149.0, accuracy: 0.001)
        let futureOnly = [
            (date: try makeTestDate(year: 2026, month: 11, day: 20), weightLbs: 100.0),
        ]
        XCTAssertNil(currentTrendWeight(
            weighIns: futureOnly,
            endDate: try makeTestDate(year: 2026, month: 11, day: 15),
            days: 7))
        XCTAssertNil(currentTrendWeight(
            weighIns: [],
            endDate: try makeTestDate(year: 2026, month: 11, day: 15),
            days: 7))
    }

    // Weekly medians average multiple readings within a day first,
    // then take the median of the daily values.
    // Week Nov 2: daily values 150, 149, (148 + 148.6) / 2 = 148.3;
    //   median = 149.
    // Week Nov 16: median of 147, 146 = 146.5; change = 146.5 - 149.0 = -2.5.
    // The gap week produces no entry; the earliest week has nil change.
    func testWeeklyMedians() throws {
        let weighIns = try threeWeekWeighIns()
        let weeks = weeklyMedians(weighIns: weighIns, weekStart: .monday)
        guard weeks.count == 2 else {
            XCTFail("Expected 2 weeks, got \(weeks.count)")
            return
        }
        XCTAssertEqual(weeks[0].weekLabel, "Nov 2")
        XCTAssertEqual(weeks[0].medianLbs, 149.0, accuracy: 0.001)
        XCTAssertNil(weeks[0].changeVsPrior)
        XCTAssertEqual(weeks[1].weekLabel, "Nov 16")
        XCTAssertEqual(weeks[1].medianLbs, 146.5, accuracy: 0.001)
        XCTAssertEqual(weeks[1].changeVsPrior ?? 0, -2.5, accuracy: 0.001)
    }

    // The same Monday reading belongs to the week starting Sunday
    // Nov 1 under a Sunday start, and Monday Nov 2 under a Monday start.
    func testWeeklyMediansWeekStartLabels() throws {
        let weighIns = [(date: try makeTestDate(year: 2026, month: 11, day: 2), weightLbs: 150.0)]
        let sundayWeeks = weeklyMedians(weighIns: weighIns, weekStart: .sunday)
        let mondayWeeks = weeklyMedians(weighIns: weighIns, weekStart: .monday)
        XCTAssertEqual(sundayWeeks.first?.weekLabel, "Nov 1")
        XCTAssertEqual(mondayWeeks.first?.weekLabel, "Nov 2")
    }

    func testWeeklyMediansEmpty() {
        XCTAssertTrue(weeklyMedians(weighIns: [], weekStart: .monday).isEmpty)
    }

    // Patch 262: long-range chart buckets — weekly medians with
    // evidence counts, gap weeks omitted, centre dates inside
    // their weeks.
    func testWeeklyWeightBuckets() throws {
        let weighIns = try threeWeekWeighIns()
        let buckets = weeklyWeightBuckets(weighIns: weighIns, weekStart: .monday)
        guard buckets.count == 2 else {
            XCTFail("Expected 2 buckets, got \(buckets.count)")
            return
        }
        XCTAssertEqual(buckets[0].medianLbs, 149.0, accuracy: 0.001)
        XCTAssertEqual(buckets[1].medianLbs, 146.5, accuracy: 0.001)
        XCTAssertTrue(buckets.allSatisfy { $0.loggedDays >= 1 })
        XCTAssertTrue(buckets.allSatisfy { $0.centreDate >= $0.weekStart })
        XCTAssertTrue(weeklyWeightBuckets(weighIns: [], weekStart: .monday).isEmpty)
    }

    // Dense set: 30 consecutive days ending Nov 28 2026, weights
    // alternating 150.0 / 150.2. Coverage 30/30 = 1.0 -> 40 points.
    // Longest gap 1 -> 20. Recency 0 -> 20. MAD vs trailing-7 trend
    // is about 0.09 (<= 0.4) -> 20. Score = 100, High, 7 segments.
    func testWeightConfidenceDenseHigh() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        var weighIns: [(date: Date, weightLbs: Double)] = []
        for offset in 0..<30 {
            let day = try addingDays(end, -offset)
            weighIns.append((date: day, weightLbs: offset % 2 == 0 ? 150.2 : 150.0))
        }
        let confidence = weightConfidence(weighIns: weighIns, endDate: end, windowDays: 30)
        XCTAssertEqual(confidence.score, 100, accuracy: 0.001)
        XCTAssertEqual(confidence.band, .high)
        XCTAssertEqual(confidence.segments, 7)
        XCTAssertEqual(confidence.coverage, 1.0, accuracy: 0.001)
        XCTAssertEqual(confidence.longestGapDays, 1)
        XCTAssertEqual(confidence.recencyDays, 0)
    }

    // Sparse set: Oct 30: 150, Nov 8: 145, Nov 18: 155; end Nov 28.
    // Coverage 3/30 = 0.1 -> 4 points. Gaps 9 and 10 days, longest
    // 10 -> 0. Recency 10 days -> 0. Each daily value is alone in its
    // trailing 7-day window, so trend = itself, deviations are all 0,
    // MAD = 0 -> 20. Score = 4 + 0 + 0 + 20 = 24, Low, 2 segments.
    func testWeightConfidenceSparseLow() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        let weighIns: [(date: Date, weightLbs: Double)] = [
            (date: try makeTestDate(year: 2026, month: 10, day: 30), weightLbs: 150.0),
            (date: try makeTestDate(year: 2026, month: 11, day: 8), weightLbs: 145.0),
            (date: try makeTestDate(year: 2026, month: 11, day: 18), weightLbs: 155.0),
        ]
        let confidence = weightConfidence(weighIns: weighIns, endDate: end, windowDays: 30)
        XCTAssertEqual(confidence.score, 24, accuracy: 0.001)
        XCTAssertEqual(confidence.band, .low)
        XCTAssertEqual(confidence.segments, 2)
        XCTAssertEqual(confidence.coverage, 0.1, accuracy: 0.001)
        XCTAssertEqual(confidence.longestGapDays, 10)
        XCTAssertEqual(confidence.recencyDays, 10)
    }

    func testWeightConfidenceEmpty() throws {
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        let confidence = weightConfidence(weighIns: [], endDate: end, windowDays: 30)
        XCTAssertEqual(confidence.band, .low)
        XCTAssertEqual(confidence.coverage, 0, accuracy: 0.001)
    }
}

// MARK: - Streaks

final class StreaksTests: XCTestCase {

    // Today Nov 28 2026, logged Nov 24-28: streak 5.
    func testCurrentStreakEndingToday() throws {
        var logged: Set<Date> = []
        for day in 24...28 {
            logged.insert(try makeTestDate(year: 2026, month: 11, day: day))
        }
        let today = try makeTestDate(year: 2026, month: 11, day: 28)
        XCTAssertEqual(currentStreak(loggedDays: logged, today: today), 5)
    }

    // Today unlogged but yesterday logged (Nov 24-27): streak 4,
    // counted through yesterday.
    func testCurrentStreakEndingYesterday() throws {
        var logged: Set<Date> = []
        for day in 24...27 {
            logged.insert(try makeTestDate(year: 2026, month: 11, day: day))
        }
        let today = try makeTestDate(year: 2026, month: 11, day: 28)
        XCTAssertEqual(currentStreak(loggedDays: logged, today: today), 4)
    }

    // Neither today nor yesterday logged: 0, even with older runs.
    func testCurrentStreakZeroWhenBroken() throws {
        var logged: Set<Date> = []
        for day in 20...22 {
            logged.insert(try makeTestDate(year: 2026, month: 11, day: day))
        }
        let today = try makeTestDate(year: 2026, month: 11, day: 28)
        XCTAssertEqual(currentStreak(loggedDays: logged, today: today), 0)
    }

    // A gap breaks the run: Nov 20-22 plus Nov 25-28 gives a
    // current streak of 4, not 8.
    func testCurrentStreakStopsAtGap() throws {
        var logged: Set<Date> = []
        for day in [20, 21, 22, 25, 26, 27, 28] {
            logged.insert(try makeTestDate(year: 2026, month: 11, day: day))
        }
        let today = try makeTestDate(year: 2026, month: 11, day: 28)
        XCTAssertEqual(currentStreak(loggedDays: logged, today: today), 4)
    }

    // Times of day are normalised: Nov 28 at 15:30 and Nov 27 count.
    func testCurrentStreakNormalisesTimes() throws {
        let logged: Set<Date> = [
            try makeTestDate(year: 2026, month: 11, day: 28, hour: 15, minute: 30),
            try makeTestDate(year: 2026, month: 11, day: 27, hour: 8),
        ]
        let today = try makeTestDate(year: 2026, month: 11, day: 28)
        XCTAssertEqual(currentStreak(loggedDays: logged, today: today), 2)
    }

    // Best streak: runs of 3 (Nov 10-12) and 5 (Nov 20-24): best 5.
    func testBestStreak() throws {
        var logged: Set<Date> = []
        for day in [10, 11, 12, 20, 21, 22, 23, 24] {
            logged.insert(try makeTestDate(year: 2026, month: 11, day: day))
        }
        XCTAssertEqual(bestStreak(loggedDays: logged), 5)
    }

    func testBestStreakEmptyAndSingle() throws {
        XCTAssertEqual(bestStreak(loggedDays: []), 0)
        let single: Set<Date> = [try makeTestDate(year: 2026, month: 11, day: 28)]
        XCTAssertEqual(bestStreak(loggedDays: single), 1)
        XCTAssertEqual(currentStreak(loggedDays: [], today: try makeTestDate(year: 2026, month: 11, day: 28)), 0)
    }
}

// MARK: - Overload

final class OverloadTests: XCTestCase {

    func testEstimated1RM() {
        // 100 x 10: 100 * (1 + 10/30) = 133.33.
        XCTAssertEqual(estimated1RM(weight: 100, reps: 10), 133.33, accuracy: 0.01)
        // 200 x 5: 200 * (1 + 5/30) = 233.33.
        XCTAssertEqual(estimated1RM(weight: 200, reps: 5), 233.33, accuracy: 0.01)
        // Reps 1 (and 0) return the weight itself.
        XCTAssertEqual(estimated1RM(weight: 100, reps: 1), 100, accuracy: 0.001)
        XCTAssertEqual(estimated1RM(weight: 100, reps: 0), 100, accuracy: 0.001)
    }

    // Above range on a machine: 13 reps vs 8...12 -> +5, reps to 12.
    func testOverloadAboveRangeMachine() {
        guard let suggestion = overloadSuggestion(previousReps: 13, repRange: 8...12, kind: .machine, weight: 100) else {
            XCTFail("Expected a suggestion")
            return
        }
        XCTAssertEqual(suggestion.weight, 105, accuracy: 0.001)
        XCTAssertEqual(suggestion.reps, 12)
    }

    // Below range with a dumbbell: 6 reps vs 8...12 -> -2.5, reps to 8 (Patch 420).
    func testOverloadBelowRangeDumbbell() {
        guard let suggestion = overloadSuggestion(previousReps: 6, repRange: 8...12, kind: .dumbbell, weight: 50) else {
            XCTFail("Expected a suggestion")
            return
        }
        XCTAssertEqual(suggestion.weight, 47.5, accuracy: 0.001)
        XCTAssertEqual(suggestion.reps, 8)
    }

    // Below-range decrease floors at 0: 2.0 - 2.5 -> 0.
    func testOverloadBelowRangeFloorsAtZero() {
        guard let suggestion = overloadSuggestion(previousReps: 6, repRange: 8...12, kind: .dumbbell, weight: 2) else {
            XCTFail("Expected a suggestion")
            return
        }
        XCTAssertEqual(suggestion.weight, 0, accuracy: 0.001)
        XCTAssertEqual(suggestion.reps, 8)
    }

    // In range (inclusive bounds) returns nil, for barbell and at
    // both bounds.
    func testOverloadInRangeNil() {
        XCTAssertNil(overloadSuggestion(previousReps: 10, repRange: 8...12, kind: .barbell, weight: 100))
        XCTAssertNil(overloadSuggestion(previousReps: 8, repRange: 8...12, kind: .barbell, weight: 100))
        XCTAssertNil(overloadSuggestion(previousReps: 12, repRange: 8...12, kind: .barbell, weight: 100))
    }

    // Bodyweight above range: weight unchanged, reps to the top.
    // Bodyweight in range: nil.
    func testOverloadBodyweight() {
        guard let suggestion = overloadSuggestion(previousReps: 15, repRange: 8...12, kind: .bodyweight, weight: 0) else {
            XCTFail("Expected a reps-only suggestion")
            return
        }
        XCTAssertEqual(suggestion.weight, 0, accuracy: 0.001)
        XCTAssertEqual(suggestion.reps, 8)
        XCTAssertNil(overloadSuggestion(previousReps: 10, repRange: 8...12, kind: .bodyweight, weight: 0))
    }

    // Patch 246: feedback-driven progression.
    func testProgressionFeedback() {
        // Too easy inside range steps up.
        let up = progressionSuggestion(feedback: .tooEasy, previousReps: 10, repRange: 8...12, kind: .machine, weight: 100, isDeloadWeek: false)
        XCTAssertEqual(up?.weight, 105)
        XCTAssertEqual(up?.reps, 12)
        // Deload never steps up.
        XCTAssertNil(progressionSuggestion(feedback: .tooEasy, previousReps: 10, repRange: 8...12, kind: .machine, weight: 100, isDeloadWeek: true))
        // Too hard inside range steps down to range bottom.
        let down = progressionSuggestion(feedback: .tooHard, previousReps: 10, repRange: 8...12, kind: .dumbbell, weight: 50, isDeloadWeek: false)
        XCTAssertEqual(down?.weight, 47.5)
        XCTAssertEqual(down?.reps, 8)
        // Just right inside range: no suggestion.
        XCTAssertNil(progressionSuggestion(feedback: .justRight, previousReps: 10, repRange: 8...12, kind: .machine, weight: 100, isDeloadWeek: false))
        // Bodyweight too easy: +2 reps.
        XCTAssertEqual(progressionSuggestion(feedback: .tooEasy, previousReps: 10, repRange: 8...12, kind: .bodyweight, weight: 0, isDeloadWeek: false)?.reps, 12)
        // Patch 386: a ramp week never steps up from last
        // session — too-easy, above-range (weight up), and
        // below-range (reps up to the top) all stay put, so
        // Monday cannot raise Thursday. Too-hard still
        // steps down.
        XCTAssertNil(progressionSuggestion(feedback: .tooEasy, previousReps: 10, repRange: 8...12, kind: .machine, weight: 100, isDeloadWeek: false, isRampWeek: true))
        XCTAssertNil(progressionSuggestion(feedback: nil, previousReps: 13, repRange: 8...12, kind: .machine, weight: 100, isDeloadWeek: false, isRampWeek: true))
        XCTAssertNil(progressionSuggestion(feedback: nil, previousReps: 6, repRange: 8...12, kind: .dumbbell, weight: 50, isDeloadWeek: false, isRampWeek: true))
        XCTAssertNil(progressionSuggestion(feedback: nil, previousReps: 6, repRange: 8...12, kind: .dumbbell, weight: 50, isDeloadWeek: true))
        let rampDown = progressionSuggestion(feedback: .tooHard, previousReps: 10, repRange: 8...12, kind: .dumbbell, weight: 50, isDeloadWeek: false, isRampWeek: true)
        XCTAssertEqual(rampDown?.weight, 47.5)
        XCTAssertEqual(rampDown?.reps, 8)
    }

    // Scripted session: 50x10 warmup + 110x10 + 110x9 + 90x12 drop
    // + 60x10 deload. Volume = 1100 + 990 + 1080 = 3170 (warmup and
    // deload excluded). Best set by Epley 1RM: 110x10 = 146.67, vs
    // 110x9 = 143.00 and 90x12 = 126.00.
    func testWorkingVolumeAndBestWorkingSet() {
        let sets: [(weight: Double, reps: Int, type: SetType)] = [
            (weight: 50, reps: 10, type: .warmup),
            (weight: 110, reps: 10, type: .working),
            (weight: 110, reps: 9, type: .working),
            (weight: 90, reps: 12, type: .drop),
            (weight: 60, reps: 10, type: .deload),
        ]
        XCTAssertEqual(workingVolume(sets: sets), 3170, accuracy: 0.001)
        guard let best = bestWorkingSet(sets: sets) else {
            XCTFail("Expected a best working set")
            return
        }
        XCTAssertEqual(best.weight, 110, accuracy: 0.001)
        XCTAssertEqual(best.reps, 10)
    }

    func testWorkingVolumeEmptyAndWarmupOnly() {
        XCTAssertEqual(workingVolume(sets: []), 0, accuracy: 0.001)
        let warmupOnly: [(weight: Double, reps: Int, type: SetType)] = [
            (weight: 50, reps: 10, type: .warmup),
        ]
        XCTAssertEqual(workingVolume(sets: warmupOnly), 0, accuracy: 0.001)
        XCTAssertNil(bestWorkingSet(sets: warmupOnly))
    }
}

// MARK: - Mesocycle

final class MesocycleTests: XCTestCase {

    // Start Mon Mar 1 2027, 5 hard weeks. US spring-forward is
    // Sun Mar 14 2027 (a 23-hour day). Mar 15 is 14 calendar days
    // after Mar 1, so it is still build week 3 under calendar-day
    // math; raw hour division would risk an off-by-one here.
    // Weeks: Mar 1-7 build 1, Mar 8-14 build 2, Mar 15-21 build 3,
    // Mar 22-28 build 4, Mar 29-Apr 4 peak, Apr 5-11 deload,
    // Apr 12+ cycle 2 build 1 (Patch 357 reset).
    func testPhaseAcrossSpringForwardDST() throws {
        let start = try makeTestDate(year: 2027, month: 3, day: 1)
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 3, day: 14), hardWeeks: 5), .build(week: 2))
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 3, day: 15), hardWeeks: 5), .build(week: 3))
    }

    func testPhaseBoundaries() throws {
        let start = try makeTestDate(year: 2027, month: 3, day: 1)
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 3, day: 1), hardWeeks: 5), .build(week: 1))
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 4, day: 1), hardWeeks: 5), .peak)
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 4, day: 7), hardWeeks: 5), .deload)
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 4, day: 12), hardWeeks: 5), .build(week: 1))
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 2, day: 28), hardWeeks: 5), .off)
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 3, day: 15), hardWeeks: 0), .off)
    }

    // One hard week: the single hard week is the peak week, and the
    // next week is the deload week.
    func testPhaseSingleHardWeek() throws {
        let start = try makeTestDate(year: 2027, month: 3, day: 1)
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 3, day: 3), hardWeeks: 1), .peak)
        XCTAssertEqual(phase(startDate: start, today: try makeTestDate(year: 2027, month: 3, day: 9), hardWeeks: 1), .deload)
    }

    // Deload reps: 8...12 at 60% -> lower round(4.8) = 5, upper
    // round(7.2) = 7. At 100% the range is unchanged. 6...10 at 50%
    // -> 3...5. A tiny percentage floors at 1...1, never inverted.
    func testDeloadReps() {
        XCTAssertEqual(deloadReps(repRange: 8...12, repsPct: 0.6), 5...7)
        XCTAssertEqual(deloadReps(repRange: 8...12, repsPct: 1.0), 8...12)
        XCTAssertEqual(deloadReps(repRange: 6...10, repsPct: 0.5), 3...5)
        XCTAssertEqual(deloadReps(repRange: 2...3, repsPct: 0.1), 1...1)
    }

    // Patch 268: ramp 60% -> 100% over 5 hard weeks steps
    // 60/70/80/90/100; 1 hard week is all peak (end %);
    // out-of-range weeks clamp; end below start lifts to start.
    func testMesocycleRampRepsPct() {
        let weeks = (1...5).map {
            mesocycleRampRepsPct(week: $0, hardWeeks: 5, startPct: 0.60, endPct: 1.0)
        }
        XCTAssertEqual(weeks, [0.60, 0.70, 0.80, 0.90, 1.0])
        XCTAssertEqual(mesocycleRampRepsPct(week: 1, hardWeeks: 1, startPct: 0.60, endPct: 1.0), 1.0)
        XCTAssertEqual(mesocycleRampRepsPct(week: 9, hardWeeks: 5, startPct: 0.60, endPct: 1.0), 1.0)
        XCTAssertEqual(mesocycleRampRepsPct(week: 1, hardWeeks: 5, startPct: 0.80, endPct: 0.50), 0.80)
    }

    // Patch 268: single target — history best scaled, else
    // range midpoint scaled; screenshot case 10...20 at 60%
    // with no history is 9, never "6-12".
    func testSingleRepTarget() {
        XCTAssertEqual(singleRepTarget(baselineBestReps: nil, repRange: 10...20, repsPct: 0.60), 9)
        XCTAssertEqual(singleRepTarget(baselineBestReps: 12, repRange: 8...12, repsPct: 0.60), 7)
        XCTAssertEqual(singleRepTarget(baselineBestReps: 12, repRange: 8...12, repsPct: 1.0), 12)
        XCTAssertEqual(singleRepTarget(baselineBestReps: nil, repRange: 8...12, repsPct: 1.0), 10)
        XCTAssertEqual(singleRepTarget(baselineBestReps: 2, repRange: 8...12, repsPct: 0.1), 1)
    }

    // Patch 500: Michael, Dec 23, 2026 — Pec Deck Fly
    // Monday 95 x 8, Wednesday same ramp week read target
    // 11. No pre-cycle baseline qualified, so the range
    // midpoint fallback invented it: Pec Deck range
    // 12...20, midpoint 16, week 1 at 70% = 11. A scaled
    // target now caps at demonstrated reps in the same
    // week, and a midpoint guess re-anchors to demonstrated
    // performance in later weeks instead of jumping back.
    func testMesocycleRampTargetCapsAtDemonstrated() {
        // The reported case, raw target reproduced first.
        let raw = singleRepTarget(
            baselineBestReps: nil, repRange: 12...20, repsPct: 0.70)
        XCTAssertEqual(raw, 11)
        // Wednesday, same week as Monday's 8: cap at 8.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: raw, baselineBestReps: nil,
            demonstratedBestReps: 8, demonstratedRepsPct: 0.70,
            currentRepsPct: 0.70, demonstratedInSameWeek: true), 8)
        // Same-week cap holds even with a real baseline:
        // Monday demonstrated 8, Wednesday never asks 11.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 11, baselineBestReps: 16,
            demonstratedBestReps: 8, demonstratedRepsPct: 0.70,
            currentRepsPct: 0.70, demonstratedInSameWeek: true), 8)
        // Later weeks, no baseline: implied usual 8 / 0.70,
        // scaled by the week — 9 at 80%, 10 at 90%,
        // 11 + 1 overload at peak. Never back to midpoint.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: singleRepTarget(
                baselineBestReps: nil, repRange: 12...20, repsPct: 0.80),
            baselineBestReps: nil,
            demonstratedBestReps: 8, demonstratedRepsPct: 0.70,
            currentRepsPct: 0.80, demonstratedInSameWeek: false), 9)
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: singleRepTarget(
                baselineBestReps: nil, repRange: 12...20, repsPct: 1.0,
                overloadReps: 1),
            baselineBestReps: nil,
            demonstratedBestReps: 8, demonstratedRepsPct: 0.70,
            currentRepsPct: 1.0, demonstratedInSameWeek: false), 12)
        // Hitting the target exactly still progresses:
        // 11 at 70% implies usual ~16, week 2 reads 13.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: singleRepTarget(
                baselineBestReps: nil, repRange: 12...20, repsPct: 0.80),
            baselineBestReps: nil,
            demonstratedBestReps: 11, demonstratedRepsPct: 0.70,
            currentRepsPct: 0.80, demonstratedInSameWeek: false), 13)
        // A real baseline in an earlier week is untouched.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 13, baselineBestReps: 16,
            demonstratedBestReps: 8, demonstratedRepsPct: 0.70,
            currentRepsPct: 0.80, demonstratedInSameWeek: false), 13)
        // No demonstrated performance: raw target stands.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 11, baselineBestReps: nil,
            demonstratedBestReps: nil, demonstratedRepsPct: nil,
            currentRepsPct: 0.70, demonstratedInSameWeek: false), 11)
        // Patch 714: demonstrated above target raises the
        // same-week repeat to demonstrated — never below.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 11, baselineBestReps: nil,
            demonstratedBestReps: 14, demonstratedRepsPct: 0.70,
            currentRepsPct: 0.70, demonstratedInSameWeek: true), 14)
        // Patch 714 reported case: Pec Deck Monday Week 2
        // 95 x 10, Thursday raw 9 at 77% reads 10.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 9, baselineBestReps: 12,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 10, repsPct: 0.775, inSameWeek: true,
                weight: 95)],
            currentRepsPct: 0.775, baselineWeight: 95,
            repRange: 8...12), 10)
        // Second reported case same workout: Straight-Bar
        // Pushdown previous 55 x 9 same Week 2, raw target
        // 8 with a down arrow reads 9.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 8, baselineBestReps: 10,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 9, repsPct: 0.775, inSameWeek: true,
                weight: 55)],
            currentRepsPct: 0.775, baselineWeight: 55,
            repRange: 8...12), 9)
        // Patch 714: absurd 1-rep anchor cannot target 1
        // in a 12...20 range at 77% (floor 9).
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 1, baselineBestReps: 1,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 1, repsPct: 0.70, inSameWeek: false)],
            currentRepsPct: 0.775, repRange: 12...20), 9)
        // Deload twin of both: same-week floor, range floor.
        XCTAssertEqual(mesocycleDeloadTargetAdjusted(
            rawTarget: 6,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 8, repsPct: nil, inSameWeek: true)]), 8)
        XCTAssertEqual(mesocycleDeloadTargetAdjusted(
            rawTarget: 1, demonstrated: [],
            repRange: 12...20, deloadRepsPct: 0.6), 7)
        // Deload twin: same-week cap, otherwise raw.
        XCTAssertEqual(mesocycleDeloadTargetAdjusted(
            rawTarget: 7, demonstratedBestReps: 5,
            demonstratedInSameWeek: true), 5)
        XCTAssertEqual(mesocycleDeloadTargetAdjusted(
            rawTarget: 7, demonstratedBestReps: 5,
            demonstratedInSameWeek: false), 7)
    }

    // Patch 649: best earlier-week session re-anchors,
    // app-wide — and a new exercise with no pre-cycle
    // baseline anchors to demonstrated performance in
    // both directions. Cable Curl (Michael, Dec 29,
    // 2026): added in Week 1, 30 x 9 against the
    // midpoint-guess target of 7, Week 2 read target 8
    // with a down arrow. 9 at 70% implies usual ~13;
    // 77.5% of that is 10. Smith Incline (Simulator,
    // Dec 29, 2026): usual 8, Monday Week 1 beat the
    // target of 6 with 7, Thursday's repeat of 6 became
    // "previous" and hid the beat from the
    // latest-session-only rule, so Week 2 stayed at 6
    // instead of re-anchoring to 8.
    func testMesocycleRampBestEarlierWeekReanchors() {
        // Cable Curl: no baseline, Week 1 raw midpoint
        // target 7, demonstrated 9, Week 2 asks 10 —
        // never the midpoint's 8.
        XCTAssertEqual(singleRepTarget(
            baselineBestReps: nil, repRange: 8...12, repsPct: 0.70), 7)
        let curlRawWeek2 = singleRepTarget(
            baselineBestReps: nil, repRange: 8...12, repsPct: 0.775)
        XCTAssertEqual(curlRawWeek2, 8)
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: curlRawWeek2, baselineBestReps: nil,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 9, repsPct: 0.70, inSameWeek: false)],
            currentRepsPct: 0.775), 10)
        // A later miss never drags the implied usual back
        // down: Week 3 still scales the best earlier
        // week (9 at 70%), not Week 2's 8 at 77.5%.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: singleRepTarget(
                baselineBestReps: nil, repRange: 8...12, repsPct: 0.85),
            baselineBestReps: nil,
            demonstrated: [
                MesocycleDemonstratedSession(
                    bestReps: 9, repsPct: 0.70, inSameWeek: false),
                MesocycleDemonstratedSession(
                    bestReps: 8, repsPct: 0.775, inSameWeek: false)],
            currentRepsPct: 0.85), 11)
        // Smith: Monday's beat survives Thursday's repeat,
        // in either session order. Week 2 asks 8, not 6.
        let smithRawWeek2 = singleRepTarget(
            baselineBestReps: 8, repRange: 8...12, repsPct: 0.775)
        XCTAssertEqual(smithRawWeek2, 6)
        for demonstrated in [
            [MesocycleDemonstratedSession(
                bestReps: 7, repsPct: 0.70, inSameWeek: false),
             MesocycleDemonstratedSession(
                bestReps: 6, repsPct: 0.70, inSameWeek: false)],
            [MesocycleDemonstratedSession(
                bestReps: 6, repsPct: 0.70, inSameWeek: false),
             MesocycleDemonstratedSession(
                bestReps: 7, repsPct: 0.70, inSameWeek: false)],
        ] {
            XCTAssertEqual(mesocycleRampTargetAdjusted(
                rawTarget: smithRawWeek2, baselineBestReps: 8,
                demonstrated: demonstrated,
                currentRepsPct: 0.775), 8)
        }
        // Meeting the target leaves the baseline alone:
        // usual 12, Week 1 asked 8 and got 8, Week 2
        // stays 77.5% of 12 = 9.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: singleRepTarget(
                baselineBestReps: 12, repRange: 8...12, repsPct: 0.775),
            baselineBestReps: 12,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 8, repsPct: 0.70, inSameWeek: false)],
            currentRepsPct: 0.775), 9)
        // Same-week cap wins over an earlier-week raise:
        // demonstrated 6 earlier this week holds the rest
        // of the week at 6, and the cap reads the best
        // demonstrated this week, not the latest.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: curlRawWeek2, baselineBestReps: nil,
            demonstrated: [
                MesocycleDemonstratedSession(
                    bestReps: 9, repsPct: 0.70, inSameWeek: false),
                MesocycleDemonstratedSession(
                    bestReps: 6, repsPct: 0.775, inSameWeek: true)],
            currentRepsPct: 0.775), 6)
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 11, baselineBestReps: nil,
            demonstrated: [
                MesocycleDemonstratedSession(
                    bestReps: 8, repsPct: 0.70, inSameWeek: true),
                MesocycleDemonstratedSession(
                    bestReps: 5, repsPct: 0.70, inSameWeek: true)],
            currentRepsPct: 0.70), 8)
        // Deload twin: best demonstrated this deload week
        // caps, a later lower session does not drag it.
        XCTAssertEqual(mesocycleDeloadTargetAdjusted(
            rawTarget: 10,
            demonstrated: [
                MesocycleDemonstratedSession(
                    bestReps: 8, repsPct: nil, inSameWeek: true),
                MesocycleDemonstratedSession(
                    bestReps: 5, repsPct: nil, inSameWeek: true)]), 8)
    }

    // Patch 383: ramp baseline is the pre-deload usual, not
    // the deload performance scaled a second time. Michael's
    // case: pushdown best 10 before the deload, 7 during it,
    // ramp week 1 at 70% must read 7 (continue the deload
    // level), and at 60% must read 6 — never 70%/60% of 7.
    // Patch 676 supersedes the backwards pattern: sessions
    // before the stored start are pre-mesocycle history
    // (.off, usual directly), while an anchored start still
    // classifies its real prior cycle. The candidate list
    // below still pins the un-scaling rule itself.
    func testMesocycleRampBaseline() throws {
        let resetStart = try makeTestDate(year: 2026, month: 12, day: 20)
        for day in [6, 13, 19] {
            XCTAssertEqual(
                mesocycleBaselinePhase(
                    startDate: resetStart,
                    date: try makeTestDate(year: 2026, month: 12, day: day),
                    hardWeeks: 5),
                .off)
        }
        // Anchored start (Nov 7): the same weeks classify
        // through the ordinary repeating-cycle phase.
        let anchoredStart = try makeTestDate(year: 2026, month: 11, day: 7)
        XCTAssertEqual(
            mesocycleBaselinePhase(
                startDate: anchoredStart,
                date: try makeTestDate(year: 2026, month: 12, day: 12),
                hardWeeks: 5),
            .deload)
        XCTAssertEqual(
            mesocycleBaselinePhase(
                startDate: anchoredStart,
                date: try makeTestDate(year: 2026, month: 12, day: 5),
                hardWeeks: 5),
            .peak)

        let candidates = [
            // Current cycle: never the baseline, even at a
            // higher number (earlier ramp weeks are reduced).
            MesocycleScaledBaselineCandidate(
                date: try makeTestDate(year: 2026, month: 12, day: 21),
                bestReps: 12, phase: .build(week: 1)),
            // Deload: already scaled down, so it never
            // outranks the peak session below (Patch 502
            // keeps it only as an un-scaled fallback).
            MesocycleScaledBaselineCandidate(
                date: try makeTestDate(year: 2026, month: 12, day: 13),
                bestReps: 7, phase: .deload, scalePct: 0.60),
            // Pre-deload peak: the usual performance.
            MesocycleScaledBaselineCandidate(
                date: try makeTestDate(year: 2026, month: 12, day: 6),
                bestReps: 10, phase: .peak),
            MesocycleScaledBaselineCandidate(
                date: try makeTestDate(year: 2026, month: 11, day: 29),
                bestReps: 9, phase: .build(week: 4)),
        ]
        let baseline = mesocycleScaledBaselineBestReps(
            candidates: candidates, before: resetStart)
        XCTAssertEqual(baseline, 10)
        XCTAssertEqual(
            singleRepTarget(baselineBestReps: baseline, repRange: 8...12, repsPct: 0.70), 7)
        XCTAssertEqual(
            singleRepTarget(baselineBestReps: baseline, repRange: 8...12, repsPct: 0.60), 6)
        // Patch 502 supersedes the old deload-only rule:
        // the deload session un-scales to the usual it
        // implies (7 at 60% -> 12) instead of the ramp
        // falling back to the range midpoint — and never
        // 70% of the raw 7.
        let deloadOnly = mesocycleScaledBaselineBestReps(
            candidates: [candidates[1]], before: resetStart)
        XCTAssertEqual(deloadOnly, 12)
        XCTAssertEqual(
            singleRepTarget(baselineBestReps: deloadOnly, repRange: 8...12, repsPct: 0.70), 8)
    }

    // Patch 502: Michael, Dec 24, 2026 — Pull-Up previous
    // 0 x 5 from last week's deload, ramp week 1 at 70%
    // read target 6, and Cable Lateral Raise previous
    // 12.5 x 7 read 8. Both numbers are right: 5 at the
    // 60% deload implies usual 8 and 70% of 8 is 6; 7
    // implies usual 12 and 70% of 12 is 8. The audit bug
    // was the route, not the result: with no pre-deload
    // peak session the old rule discarded the deload
    // performance and guessed from the rep-range midpoint
    // (Pull-Up 6...12 midpoint 9 also gives 6, by
    // coincidence; Cable Lateral 12...20 midpoint 16
    // would give 11, not 8), and a previous-cycle build
    // session was read raw and scaled a second time.
    func testMesocycleBaselineUnscalesScaledSessions() throws {
        let cycleStart = try makeTestDate(year: 2026, month: 12, day: 20)
        let deloadDay = try makeTestDate(year: 2026, month: 12, day: 17)
        // Pull-Up: deload-only history anchors at usual 8.
        let pullUpBaseline = mesocycleScaledBaselineBestReps(
            candidates: [MesocycleScaledBaselineCandidate(
                date: deloadDay, bestReps: 5, phase: .deload, scalePct: 0.60)],
            before: cycleStart)
        XCTAssertEqual(pullUpBaseline, 8)
        XCTAssertEqual(
            singleRepTarget(baselineBestReps: pullUpBaseline, repRange: 6...12, repsPct: 0.70), 6)
        // Cable Lateral Raise: deload-only anchors at 12,
        // never the midpoint guess of 11.
        let lateralBaseline = mesocycleScaledBaselineBestReps(
            candidates: [MesocycleScaledBaselineCandidate(
                date: deloadDay, bestReps: 7, phase: .deload, scalePct: 0.60)],
            before: cycleStart)
        XCTAssertEqual(lateralBaseline, 12)
        XCTAssertEqual(
            singleRepTarget(baselineBestReps: lateralBaseline, repRange: 12...20, repsPct: 0.70), 8)
        // A real peak session still outranks the deload
        // fallback, even when the deload implies more.
        let peakBaseline = mesocycleScaledBaselineBestReps(
            candidates: [
                MesocycleScaledBaselineCandidate(
                    date: deloadDay, bestReps: 5, phase: .deload, scalePct: 0.60),
                MesocycleScaledBaselineCandidate(
                    date: try makeTestDate(year: 2026, month: 12, day: 10),
                    bestReps: 8, phase: .peak),
            ],
            before: cycleStart)
        XCTAssertEqual(peakBaseline, 8)
        // A previous-cycle build session un-scales by its
        // ramp %: 8 done at 70% implies usual 11, so the
        // new week 1 asks 8 again, not 70% of 8 = 6.
        let buildBaseline = mesocycleScaledBaselineBestReps(
            candidates: [MesocycleScaledBaselineCandidate(
                date: try makeTestDate(year: 2026, month: 11, day: 23),
                bestReps: 8, phase: .build(week: 1), scalePct: 0.70)],
            before: cycleStart)
        XCTAssertEqual(buildBaseline, 11)
        XCTAssertEqual(
            singleRepTarget(baselineBestReps: buildBaseline, repRange: 8...12, repsPct: 0.70), 8)
        // No demonstrated performance at all: still nil,
        // midpoint fallback unchanged.
        XCTAssertNil(mesocycleScaledBaselineBestReps(candidates: [], before: cycleStart))
    }

    // Patch 676: audit Dec 29 baseline scenarios —
    // pre-mesocycle history, top set only, load-aware
    // usual, rounded ghost, recency, outlier, range
    // clamp, and a single peak miss.
    func testMesocycleBaselinePatch676() throws {
        let cycleStart = try makeTestDate(year: 2026, month: 12, day: 20)
        func day(_ month: Int, _ day: Int) throws -> Date {
            try makeTestDate(year: 2026, month: month, day: day)
        }

        // Pre-mesocycle: a normal 12 the week before the
        // mesocycle starts is the usual directly — week 1
        // at 70% asks 8, never the fictitious-deload
        // usual 20 asking 14.
        let prePhase = mesocycleBaselinePhase(
            startDate: cycleStart, date: try day(12, 13), hardWeeks: 5)
        XCTAssertEqual(prePhase, .off)
        let preBaseline = mesocycleScaledBaselineBestReps(
            candidates: [MesocycleScaledBaselineCandidate(
                date: try day(12, 13), bestReps: 12, phase: prePhase)],
            before: cycleStart)
        XCTAssertEqual(preBaseline, 12)
        XCTAssertEqual(
            singleRepTarget(
                baselineBestReps: preBaseline, repRange: 8...12, repsPct: 0.70), 8)

        // Top set only: drop 60 x 15 and back-off 80 x 12
        // never outrank the 100 x 8 top working set.
        let top = mesocycleTopSet([
            MesocycleSetPerformance(weight: 120, reps: 5, type: .warmup, isComplete: true),
            MesocycleSetPerformance(weight: 100, reps: 8, type: .working, isComplete: true),
            MesocycleSetPerformance(weight: 100, reps: 9, type: .working, isComplete: false),
            MesocycleSetPerformance(weight: 80, reps: 12, type: .working, isComplete: true),
            MesocycleSetPerformance(weight: 60, reps: 15, type: .drop, isComplete: true),
        ])
        XCTAssertEqual(top?.weight, 100)
        XCTAssertEqual(top?.reps, 8)
        XCTAssertEqual(mesocycleTopSet([
            MesocycleSetPerformance(weight: 0, reps: 9, type: .working, isComplete: true),
            MesocycleSetPerformance(weight: 0, reps: 12, type: .working, isComplete: true),
        ])?.reps, 12)

        // Weight change adjusts the usual (Epley): 90 x 12
        // expressed at 100 is 8, so ramp week 1 asks 6 —
        // not 70% of 12 ghosted at the heavier load.
        XCTAssertEqual(
            mesocycleLoadAdjustedReps(reps: 12, fromWeight: 90, toWeight: 100), 8)
        XCTAssertEqual(
            mesocycleLoadAdjustedReps(reps: 10, fromWeight: 100, toWeight: 100), 10)
        XCTAssertEqual(
            mesocycleLoadAdjustedReps(reps: 10, fromWeight: 0, toWeight: 100), 10)
        XCTAssertEqual(
            singleRepTarget(
                baselineBestReps: mesocycleLoadAdjustedReps(
                    reps: 12, fromWeight: 90, toWeight: 100),
                repRange: 8...12, repsPct: 0.70), 6)

        // Ghost rounds down to the load step.
        XCTAssertEqual(
            mesocycleDeloadGhostWeight(usualWeight: 95, weightPct: 0.80, kind: .machine), 75)
        XCTAssertEqual(
            mesocycleDeloadGhostWeight(usualWeight: 45, weightPct: 0.80, kind: .dumbbell), 35)
        XCTAssertEqual(
            mesocycleDeloadGhostWeight(usualWeight: 100, weightPct: 1.0, kind: .barbell), 100)
        XCTAssertNil(
            mesocycleDeloadGhostWeight(usualWeight: 0, weightPct: 0.80, kind: .machine))

        // Recency: an ancient peak no longer outranks a
        // recent deload; ancient-only history anchors
        // nothing (midpoint fallback).
        let recency = mesocycleScaledBaselineBestReps(
            candidates: [
                MesocycleScaledBaselineCandidate(
                    date: try day(12, 13), bestReps: 7, phase: .deload, scalePct: 0.60),
                MesocycleScaledBaselineCandidate(
                    date: try day(8, 1), bestReps: 10, phase: .peak),
            ],
            before: cycleStart)
        XCTAssertEqual(recency, 12)
        XCTAssertNil(mesocycleScaledBaselineBestReps(
            candidates: [MesocycleScaledBaselineCandidate(
                date: try day(8, 1), bestReps: 10, phase: .peak)],
            before: cycleStart))

        // Outlier guard: one odd day either way does not
        // become the usual.
        for odd in [20, 5] {
            XCTAssertEqual(mesocycleScaledBaselineBestReps(
                candidates: [
                    MesocycleScaledBaselineCandidate(
                        date: try day(12, 13), bestReps: odd, phase: .off),
                    MesocycleScaledBaselineCandidate(
                        date: try day(12, 6), bestReps: 10, phase: .off),
                    MesocycleScaledBaselineCandidate(
                        date: try day(11, 29), bestReps: 10, phase: .off),
                    MesocycleScaledBaselineCandidate(
                        date: try day(11, 22), bestReps: 11, phase: .off),
                ],
                before: cycleStart), 10)
        }

        // Range clamp: usual to range top + 2, target to
        // range top + 3.
        XCTAssertEqual(mesocycleScaledBaselineBestReps(
            candidates: [MesocycleScaledBaselineCandidate(
                date: try day(12, 13), bestReps: 20, phase: .off)],
            before: cycleStart, repRange: 8...12), 14)
        XCTAssertEqual(mesocycleRangeClampedTarget(25, repRange: 8...12), 15)
        XCTAssertEqual(mesocycleRangeClampedTarget(7, repRange: 8...12), 7)

        // Single peak miss keeps the prior usual; two
        // peak misses accept the lower one; build weeks
        // corroborating the lower usual accept it too.
        XCTAssertEqual(mesocycleScaledBaselineBestReps(
            candidates: [
                MesocycleScaledBaselineCandidate(
                    date: try day(12, 6), bestReps: 8, phase: .peak),
                MesocycleScaledBaselineCandidate(
                    date: try day(10, 25), bestReps: 10, phase: .off),
            ],
            before: cycleStart), 10)
        XCTAssertEqual(mesocycleScaledBaselineBestReps(
            candidates: [
                MesocycleScaledBaselineCandidate(
                    date: try day(12, 6), bestReps: 8, phase: .peak),
                MesocycleScaledBaselineCandidate(
                    date: try day(10, 25), bestReps: 8, phase: .peak),
            ],
            before: cycleStart), 8)
        XCTAssertEqual(mesocycleScaledBaselineBestReps(
            candidates: [
                MesocycleScaledBaselineCandidate(
                    date: try day(12, 6), bestReps: 8, phase: .peak),
                MesocycleScaledBaselineCandidate(
                    date: try day(11, 29), bestReps: 7, phase: .build(week: 4), scalePct: 0.85),
                MesocycleScaledBaselineCandidate(
                    date: try day(11, 22), bestReps: 6, phase: .build(week: 3), scalePct: 0.70),
                MesocycleScaledBaselineCandidate(
                    date: try day(10, 25), bestReps: 10, phase: .off),
            ],
            before: cycleStart), 8)

        // Audit core table, usual 10, ramp 70-100:
        // 7 / 8 / 9 / 9, peak 11, deload 6.
        let rampPcts = (1...5).map {
            mesocycleRampRepsPct(week: $0, hardWeeks: 5, startPct: 0.70, endPct: 1.0)
        }
        XCTAssertEqual(rampPcts.map {
            singleRepTarget(
                baselineBestReps: 10, repRange: 8...12, repsPct: $0,
                overloadReps: $0 >= 0.999 ? 1 : 0)
        }, [7, 8, 9, 9, 11])
        XCTAssertEqual(
            singleRepTarget(baselineBestReps: 10, repRange: 8...12, repsPct: 0.60), 6)

        // Beat outlier cannot lock past the range clamp,
        // and a beat at a lighter load does not re-anchor.
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 8, baselineBestReps: 10,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 20, repsPct: 0.70, inSameWeek: false, weight: 100)],
            currentRepsPct: 0.775, baselineWeight: 100,
            repRange: 8...12), 15)
        XCTAssertEqual(mesocycleRampTargetAdjusted(
            rawTarget: 8, baselineBestReps: 10,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 12, repsPct: 0.70, inSameWeek: false, weight: 80)],
            currentRepsPct: 0.775, baselineWeight: 100,
            repRange: 8...12), 8)
    }

    // Patch 677: mesocycle defaults from the Dec 29
    // audit — ramp-off peak + 1 / next cycle returns to
    // the usual, effort-tick fabricates no baseline,
    // toggle-off pauses, percentage edits preserve the
    // current week and past sessions, extend deload
    // once. Cycle anchored Mon Dec 21, 2026, 5 hard
    // weeks: peak week Jan 18, deload Jan 25, next
    // cycle Feb 1, 2027.
    func testMesocycleDefaultsPatch677() throws {
        func day(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
            try makeTestDate(year: year, month: month, day: day)
        }
        let cycleStart = try day(2026, 12, 21)
        let nextCycleStart = try day(2027, 2, 1)

        // Ramp off: build asks the usual, peak usual + 1.
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: 10, repRange: 8...12,
            isPeak: false, demonstrated: []), 10)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: 10, repRange: 8...12,
            isPeak: true, demonstrated: []), 11)
        // Deload 6 never stalls the next cycle: a
        // deload-only history un-scales to usual 10.
        let deloadOnlyBaseline = mesocycleScaledBaselineBestReps(
            candidates: [MesocycleScaledBaselineCandidate(
                date: try day(2027, 1, 27), bestReps: 6,
                phase: .deload, scalePct: 0.60)],
            before: nextCycleStart)
        XCTAssertEqual(deloadOnlyBaseline, 10)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: deloadOnlyBaseline, repRange: 8...12,
            isPeak: false, demonstrated: []), 10)
        // A demonstrated peak 11 becomes the next usual;
        // the deload session behind it never outranks it.
        let peakBaseline = mesocycleScaledBaselineBestReps(
            candidates: [
                MesocycleScaledBaselineCandidate(
                    date: try day(2027, 1, 27), bestReps: 6,
                    phase: .deload, scalePct: 0.60),
                MesocycleScaledBaselineCandidate(
                    date: try day(2027, 1, 20), bestReps: 11,
                    phase: .peak, scalePct: 1),
            ],
            before: nextCycleStart)
        XCTAssertEqual(peakBaseline, 11)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: peakBaseline, repRange: 8...12,
            isPeak: false, demonstrated: []), 11)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: peakBaseline, repRange: 8...12,
            isPeak: true, demonstrated: []), 12)
        // Beating an earlier build week re-anchors up;
        // meeting it leaves the usual; a same-week
        // demonstration caps the rest of the week.
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: 10, repRange: 8...12, isPeak: false,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 12, repsPct: 1, inSameWeek: false)]), 12)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: 10, repRange: 8...12, isPeak: true,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 12, repsPct: 1, inSameWeek: false)]), 13)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: 10, repRange: 8...12, isPeak: false,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 11, repsPct: 1, inSameWeek: false)]), 11)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: 10, repRange: 8...12, isPeak: false,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 10, repsPct: 1, inSameWeek: false)]), 10)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: 10, repRange: 8...12, isPeak: false,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 8, repsPct: 1, inSameWeek: true)]), 8)
        // No baseline: midpoint, then demonstrated
        // performance anchors both ways.
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: nil, repRange: 8...12,
            isPeak: false, demonstrated: []), 10)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: nil, repRange: 8...12, isPeak: false,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 8, repsPct: 1, inSameWeek: false)]), 8)
        XCTAssertEqual(mesocycleHardWeekTarget(
            baselineBestReps: nil, repRange: 8...12, isPeak: true,
            demonstrated: [MesocycleDemonstratedSession(
                bestReps: 8, repsPct: 1, inSameWeek: false)]), 9)

        // Effort tick: 0 load/reps is not demonstrated.
        XCTAssertTrue(mesocycleRequiresLoad(kind: .machine))
        XCTAssertTrue(mesocycleRequiresLoad(kind: .dumbbell))
        XCTAssertTrue(mesocycleRequiresLoad(kind: .barbell))
        XCTAssertFalse(mesocycleRequiresLoad(kind: .bodyweight))
        XCTAssertFalse(mesocycleRequiresLoad(kind: .other))
        XCTAssertNil(mesocycleTopSet([
            MesocycleSetPerformance(
                weight: 0, reps: 7, type: .working, isComplete: true),
        ], requiresLoad: true))
        XCTAssertEqual(mesocycleTopSet([
            MesocycleSetPerformance(
                weight: 0, reps: 15, type: .working, isComplete: true),
            MesocycleSetPerformance(
                weight: 100, reps: 8, type: .working, isComplete: true),
        ], requiresLoad: true)?.reps, 8)
        XCTAssertEqual(mesocycleTopSet([
            MesocycleSetPerformance(
                weight: 0, reps: 12, type: .working, isComplete: true),
        ], requiresLoad: false)?.reps, 12)
        XCTAssertNil(mesocycleTopSet([
            MesocycleSetPerformance(
                weight: 100, reps: 0, type: .working, isComplete: true),
        ], requiresLoad: true))
        // New loaded exercise, blank fields, target ghost
        // 7: nothing filled, not complete.
        let fabricated = mesocycleEffortTickCompletion(
            weight: 0, ghostWeight: nil, reps: 0, ghostReps: 7,
            requiresLoad: true)
        XCTAssertEqual(fabricated.weight, 0)
        XCTAssertEqual(fabricated.reps, 0)
        XCTAssertFalse(fabricated.isComplete)
        // Typed reps without a load stay typed, incomplete.
        let typedNoLoad = mesocycleEffortTickCompletion(
            weight: 0, ghostWeight: nil, reps: 10, ghostReps: 7,
            requiresLoad: true)
        XCTAssertEqual(typedNoLoad.reps, 10)
        XCTAssertFalse(typedNoLoad.isComplete)
        // Ghost load + ghost reps completes as before;
        // bodyweight completes at 0 load.
        let ghosted = mesocycleEffortTickCompletion(
            weight: 0, ghostWeight: 100, reps: 0, ghostReps: 7,
            requiresLoad: true)
        XCTAssertEqual(ghosted.weight, 100)
        XCTAssertEqual(ghosted.reps, 7)
        XCTAssertTrue(ghosted.isComplete)
        let bodyweight = mesocycleEffortTickCompletion(
            weight: 0, ghostWeight: nil, reps: 0, ghostReps: 12,
            requiresLoad: false)
        XCTAssertEqual(bodyweight.reps, 12)
        XCTAssertTrue(bodyweight.isComplete)

        // Toggle off pauses: anchor shifts by whole
        // schedule weeks on resume, week preserved.
        let pausedAt = try day(2026, 12, 30) // Wed, week 2
        XCTAssertEqual(
            phase(startDate: cycleStart, today: pausedAt, hardWeeks: 5),
            .build(week: 2))
        let resumed = mesocycleResumedStartDate(
            startDate: cycleStart, pausedAt: pausedAt,
            resumeDate: try day(2027, 1, 20), weekStart: .monday)
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: resumed), "2027-01-11")
        XCTAssertEqual(
            phase(startDate: resumed, today: try day(2027, 1, 20),
                  hardWeeks: 5),
            .build(week: 2))
        // Off and back on inside one schedule week: no shift.
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: mesocycleResumedStartDate(
                startDate: cycleStart, pausedAt: pausedAt,
                resumeDate: try day(2027, 1, 1), weekStart: .monday)),
            "2026-12-21")
        // Back on the next Monday: one week shifts.
        let resumedMonday = mesocycleResumedStartDate(
            startDate: cycleStart, pausedAt: pausedAt,
            resumeDate: try day(2027, 1, 4), weekStart: .monday)
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: resumedMonday), "2026-12-28")
        XCTAssertEqual(
            phase(startDate: resumedMonday, today: try day(2027, 1, 4),
                  hardWeeks: 5),
            .build(week: 2))
        // Prestart pause preserves the prestart offset.
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: mesocycleResumedStartDate(
                startDate: try day(2027, 1, 4), pausedAt: pausedAt,
                resumeDate: try day(2027, 1, 20), weekStart: .monday)),
            "2027-01-25")
        // Readiness never leaks while off / prestart.
        let today = try day(2026, 12, 30)
        XCTAssertTrue(mesocycleReadinessCutApplies(
            enabled: true, startDate: cycleStart, today: today,
            hardWeeks: 5, deloadWeeks: 1, extraDeloadWeeks: 0,
            appliedDayKey: mesocycleCheckInDayKey(for: today)))
        XCTAssertFalse(mesocycleReadinessCutApplies(
            enabled: false, startDate: cycleStart, today: today,
            hardWeeks: 5, deloadWeeks: 1, extraDeloadWeeks: 0,
            appliedDayKey: mesocycleCheckInDayKey(for: today)))
        XCTAssertFalse(mesocycleReadinessCutApplies(
            enabled: true, startDate: try day(2027, 1, 4),
            today: today, hardWeeks: 5, deloadWeeks: 1,
            extraDeloadWeeks: 0,
            appliedDayKey: mesocycleCheckInDayKey(for: today)))
        XCTAssertFalse(mesocycleReadinessCutApplies(
            enabled: true, startDate: cycleStart, today: today,
            hardWeeks: 5, deloadWeeks: 1, extraDeloadWeeks: 0,
            appliedDayKey: "2026-12-29"))

        // Percentage edits preserve the current week and
        // past sessions, applying next mesocycle week.
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: mesocyclePercentageEffectiveDate(
                enabled: true, startDate: cycleStart, pausedAt: nil,
                today: today, hardWeeks: 5, deloadWeeks: 1,
                extraDeloadWeeks: 0, weekStart: .monday)),
            "2027-01-04")
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: mesocyclePercentageEffectiveDate(
                enabled: false, startDate: cycleStart,
                pausedAt: pausedAt, today: try day(2027, 1, 20),
                hardWeeks: 5, deloadWeeks: 1,
                extraDeloadWeeks: 0, weekStart: .monday)),
            "2027-01-04")
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: mesocyclePercentageEffectiveDate(
                enabled: true, startDate: try day(2027, 1, 4),
                pausedAt: nil, today: today, hardWeeks: 5,
                deloadWeeks: 1, extraDeloadWeeks: 0,
                weekStart: .monday)),
            "2026-12-30")
        let fallback = MesocyclePercentages(
            rampEnabled: true, rampStartRepsPct: 0.70,
            rampEndRepsPct: 1.0, deloadRepsPct: 0.60,
            deloadSetsPct: 0.67, deloadWeightPct: 1.0)
        var edited = fallback
        edited.rampEnabled = false
        edited.deloadRepsPct = 0.70
        let schedule = mesocycleScheduleApplyingEdit(
            schedule: [], fallback: fallback, edited: edited,
            effectiveDate: try day(2027, 1, 4))
        // Past and current week keep the old percentages.
        XCTAssertEqual(mesocycleEffectivePercentages(
            schedule: schedule, fallback: fallback,
            on: try day(2026, 12, 30)), fallback)
        XCTAssertEqual(mesocycleEffectivePercentages(
            schedule: schedule, fallback: fallback,
            on: try day(2027, 1, 3)), fallback)
        XCTAssertEqual(mesocycleEffectivePercentages(
            schedule: schedule, fallback: fallback,
            on: try day(2027, 1, 4)), edited)
        XCTAssertEqual(
            mesocyclePendingPercentageSegment(
                schedule: schedule, after: today)?.percentages, edited)
        XCTAssertNil(mesocyclePendingPercentageSegment(
            schedule: schedule, after: try day(2027, 1, 4)))
        // A second edit before it lands replaces the pending one.
        var editedAgain = edited
        editedAgain.deloadRepsPct = 0.80
        let rescheduled = mesocycleScheduleApplyingEdit(
            schedule: schedule, fallback: fallback,
            edited: editedAgain, effectiveDate: try day(2027, 1, 4))
        XCTAssertEqual(rescheduled.count, 2)
        XCTAssertEqual(mesocycleEffectivePercentages(
            schedule: rescheduled, fallback: fallback,
            on: try day(2027, 1, 4)), editedAgain)
        XCTAssertEqual(mesocycleEffectivePercentages(
            schedule: rescheduled, fallback: fallback,
            on: try day(2026, 12, 30)), fallback)
        // Pause resume shifts the pending edit with the cycle.
        let shifted = mesocycleScheduleShiftingFutureSegments(
            schedule: schedule, after: pausedAt, byDays: 21)
        XCTAssertEqual(mesocycleEffectivePercentages(
            schedule: shifted, fallback: fallback,
            on: try day(2027, 1, 24)), fallback)
        XCTAssertEqual(mesocycleEffectivePercentages(
            schedule: shifted, fallback: fallback,
            on: try day(2027, 1, 25)), edited)
        // Reset drops the pending edit, keeps history.
        let cleared = mesocycleScheduleClearingFutureSegments(
            schedule: schedule, after: today)
        XCTAssertEqual(mesocycleEffectivePercentages(
            schedule: cleared, fallback: fallback,
            on: try day(2027, 1, 4)), fallback)
        // Encode/decode round-trip; corrupt reads nil.
        let raw = encodedMesocyclePercentageSchedule(schedule)
        XCTAssertEqual(
            mesocyclePercentageSchedule(from: raw), schedule)
        XCTAssertEqual(mesocyclePercentageSchedule(from: nil), [])
        XCTAssertEqual(mesocyclePercentageSchedule(from: ""), [])
        XCTAssertNil(mesocyclePercentageSchedule(from: "not json"))

        // Extend deload once per cycle.
        XCTAssertTrue(mesocycleCanExtendDeload(
            currentCycleExtraDeloadWeeks: 0))
        XCTAssertFalse(mesocycleCanExtendDeload(
            currentCycleExtraDeloadWeeks: 1))
        XCTAssertFalse(mesocycleCanExtendDeload(
            currentCycleExtraDeloadWeeks: 2))
    }

    // Patch 386: scaled targets run by WEEK, not by last
    // session (Michael, Dec 20, 2026: incline press Monday
    // and again Thursday — Thursday must not calculate
    // from Monday and increase). Ramp: cycle starts
    // Sunday Dec 20, week 1 at 70% of the pre-cycle usual
    // 10 reads 7 on Monday Dec 21 AND Thursday Dec 24,
    // even though Monday's session (best 12) is now the
    // most recent. The percentage only moves next week.
    // Deload: anchored start Nov 7 puts the deload week
    // Dec 12–18; Monday Dec 14 and Thursday Dec 17 both
    // read 60% of the peak-week usual 10 = 6, never 60%
    // of Monday's reduced 7.
    func testMesocycleScaledTargetRunsByWeekNotLastSession() throws {
        let cycleStart = try makeTestDate(year: 2026, month: 12, day: 20)
        // Week-start dates come back at start of day.
        let cycleStartDay = try makeTestDate(
            year: 2026, month: 12, day: 20, hour: 0)
        let monday = try makeTestDate(year: 2026, month: 12, day: 21)
        let thursday = try makeTestDate(year: 2026, month: 12, day: 24)
        for day in [monday, thursday] {
            XCTAssertEqual(
                phase(startDate: cycleStart, today: day, hardWeeks: 5),
                .build(week: 1))
            XCTAssertEqual(
                mesocycleCurrentWeekStartDate(
                    startDate: cycleStart, today: day, hardWeeks: 5),
                cycleStartDay)
        }
        let rampPct = mesocycleRampRepsPct(
            week: 1, hardWeeks: 5, startPct: 0.70, endPct: 1.0)
        let mondayCandidates = [
            MesocycleScaledBaselineCandidate(
                date: try makeTestDate(year: 2026, month: 12, day: 13),
                bestReps: 7, phase: .deload),
            MesocycleScaledBaselineCandidate(
                date: try makeTestDate(year: 2026, month: 12, day: 6),
                bestReps: 10, phase: .peak),
        ]
        // Thursday's history now leads with Monday.
        let thursdayCandidates = [
            MesocycleScaledBaselineCandidate(
                date: monday, bestReps: 12, phase: .build(week: 1)),
        ] + mondayCandidates
        for candidates in [mondayCandidates, thursdayCandidates] {
            let baseline = mesocycleScaledBaselineBestReps(
                candidates: candidates, before: cycleStart)
            XCTAssertEqual(baseline, 10)
            XCTAssertEqual(
                singleRepTarget(
                    baselineBestReps: baseline, repRange: 8...12, repsPct: rampPct),
                7)
        }
        // Next week the percentage moves; the baseline does not.
        XCTAssertEqual(
            phase(
                startDate: cycleStart,
                today: try makeTestDate(year: 2026, month: 12, day: 28),
                hardWeeks: 5),
            .build(week: 2))

        let anchoredStart = try makeTestDate(year: 2026, month: 11, day: 7)
        let deloadMonday = try makeTestDate(year: 2026, month: 12, day: 14)
        let deloadThursday = try makeTestDate(year: 2026, month: 12, day: 17)
        let deloadWeekStart = try makeTestDate(year: 2026, month: 12, day: 12)
        let deloadWeekStartDay = try makeTestDate(
            year: 2026, month: 12, day: 12, hour: 0)
        for day in [deloadMonday, deloadThursday] {
            XCTAssertEqual(
                phase(startDate: anchoredStart, today: day, hardWeeks: 5),
                .deload)
            XCTAssertEqual(
                mesocycleCurrentWeekStartDate(
                    startDate: anchoredStart, today: day, hardWeeks: 5),
                deloadWeekStartDay)
        }
        let deloadMondayCandidates = [
            MesocycleScaledBaselineCandidate(
                date: try makeTestDate(year: 2026, month: 12, day: 5),
                bestReps: 10, phase: .peak),
        ]
        let deloadThursdayCandidates = [
            MesocycleScaledBaselineCandidate(
                date: deloadMonday, bestReps: 7, phase: .deload),
        ] + deloadMondayCandidates
        for candidates in [deloadMondayCandidates, deloadThursdayCandidates] {
            let baseline = mesocycleScaledBaselineBestReps(
                candidates: candidates, before: deloadWeekStart)
            XCTAssertEqual(baseline, 10)
            XCTAssertEqual(
                singleRepTarget(
                    baselineBestReps: baseline, repRange: 8...12, repsPct: 0.60),
                6)
        }
    }

    // Patch 268: the exact deload line from settings.
    // Patch 268.1: no "Deload Week:" prefix (the title
    // already says it; the prefix wrapped to two lines).
    func testDeloadWeekSummary() {
        XCTAssertEqual(
            deloadWeekSummary(weightPct: 1.0, setsPct: 1.0, repsPct: 0.60),
            "Weight: 100% - Sets: 100% - Reps: 60%")
        XCTAssertEqual(
            deloadWeekSummary(weightPct: 0.80, setsPct: 0.67, repsPct: 0.70),
            "Weight: 80% - Sets: 67% - Reps: 70%")
    }

    func testFatigueSuggestion() {
        XCTAssertEqual(fatigueSuggestion(soreness: 4, sleepPoor: true, inDeloadWeek: true), .extendDeload)
        XCTAssertEqual(fatigueSuggestion(soreness: 5, sleepPoor: true, inDeloadWeek: true), .extendDeload)
        XCTAssertEqual(fatigueSuggestion(soreness: 4, sleepPoor: true, inDeloadWeek: false), .bringDeloadForward)
        XCTAssertNil(fatigueSuggestion(soreness: 3, sleepPoor: true, inDeloadWeek: false))
        XCTAssertNil(fatigueSuggestion(soreness: 4, sleepPoor: false, inDeloadWeek: false))
        XCTAssertNil(fatigueSuggestion(soreness: 2, sleepPoor: false, inDeloadWeek: true))
    }

    // Patch 253: daily mesocycle check-in day storage.
    func testMesocycleCheckInDays() {
        let calendar = Calendar(identifier: .gregorian)
        let dec15 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9))!
        let dec16 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 8))!
        XCTAssertEqual(mesocycleCheckInDayKey(for: dec15), "2026-12-15")
        // Record, idempotent re-record, next day resets.
        var raw = recordingMesocycleCheckIn(raw: "", on: dec15)
        XCTAssertEqual(raw, "2026-12-15")
        raw = recordingMesocycleCheckIn(raw: raw, on: dec15)
        XCTAssertEqual(raw, "2026-12-15")
        XCTAssertTrue(mesocycleCheckInRecorded(raw: raw, on: dec15))
        XCTAssertFalse(mesocycleCheckInRecorded(raw: raw, on: dec16))
        raw = recordingMesocycleCheckIn(raw: raw, on: dec16)
        XCTAssertEqual(mesocycleCheckInDates(from: raw).count, 2)
        // Junk and impossible dates are dropped, never moved.
        XCTAssertEqual(mesocycleCheckInDayKeys(from: "2026-02-30,garbage,2026-12-15,2026-12-15"), ["2026-12-15"])
        XCTAssertEqual(mesocycleCheckInDates(from: "").count, 0)
    }

    func testMesocycleIsActive() {
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 9))!
        let buildDay = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16))!
        let prestart = calendar.date(from: DateComponents(year: 2026, month: 11, day: 2))!
        // Patch 357: after the deload the cycle resets, so a
        // date past cycle 1 is inside cycle 2 and still active.
        let afterCycle = calendar.date(from: DateComponents(year: 2027, month: 1, day: 25))!
        XCTAssertTrue(mesocycleIsActive(enabled: true, startDate: start, today: buildDay, hardWeeks: 5, deloadWeeks: 1, extraDeloadWeeks: 0))
        XCTAssertFalse(mesocycleIsActive(enabled: false, startDate: start, today: buildDay, hardWeeks: 5, deloadWeeks: 1, extraDeloadWeeks: 0))
        XCTAssertFalse(mesocycleIsActive(enabled: true, startDate: nil, today: buildDay, hardWeeks: 5, deloadWeeks: 1, extraDeloadWeeks: 0))
        XCTAssertFalse(mesocycleIsActive(enabled: true, startDate: start, today: prestart, hardWeeks: 5, deloadWeeks: 1, extraDeloadWeeks: 0))
        XCTAssertTrue(mesocycleIsActive(enabled: true, startDate: start, today: afterCycle, hardWeeks: 5, deloadWeeks: 1, extraDeloadWeeks: 0))
    }

    func testMesocycleCheckInConditionKeyDayScoped() {
        let calendar = Calendar(identifier: .gregorian)
        let dec15 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let dec16 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16))!
        XCTAssertNotEqual(
            mesocycleCheckInConditionKey(day: dec15, soreness: 5, sleep: "Poor"),
            mesocycleCheckInConditionKey(day: dec16, soreness: 5, sleep: "Poor"))
        XCTAssertEqual(
            mesocycleCheckInConditionKey(day: dec15, soreness: 5, sleep: "Poor"),
            mesocycleCheckInConditionKey(day: dec15, soreness: 5, sleep: "Poor"))
    }

    // Patch 275: dated history, readiness, joined rule.
    func testDailyCheckInHistoryNoOverwrite() {
        var raw = upsertingDailyCheckIn(raw: "", entry: DailyCheckInEntry(
            dayKey: "2026-12-15", soreness: 4, sleepQuality: "Poor", sleepHours: 5.5, effort: "max"))
        raw = upsertingDailyCheckIn(raw: raw, entry: DailyCheckInEntry(
            dayKey: "2026-12-16", soreness: 2, sleepQuality: "Good", sleepHours: 8, effort: "ideal"))
        XCTAssertEqual(dailyCheckInHistory(from: raw).count, 2)
        // Re-answering one day replaces only that day.
        raw = upsertingDailyCheckIn(raw: raw, entry: DailyCheckInEntry(
            dayKey: "2026-12-16", soreness: 3, sleepQuality: "Fair", sleepHours: 6.5, effort: ""))
        let history = dailyCheckInHistory(from: raw)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history.first?.soreness, 4)
        XCTAssertEqual(history.last?.soreness, 3)
        XCTAssertEqual(dailyCheckInHistory(from: "garbage").count, 0)
    }

    func testDailyReadinessAndJoinedFatigueRule() {
        let low = DailyCheckInEntry(dayKey: "2026-12-16", soreness: 4,
            sleepQuality: "Fair", sleepHours: 5.5, effort: "max")
        XCTAssertEqual(dailyReadiness(for: low), .low)
        XCTAssertNotNil(dailyReadinessText(for: low))
        // Under 6h counts as poor sleep for the deload rule.
        XCTAssertEqual(fatigueSuggestion(entry: low, inDeloadWeek: false), .bringDeloadForward)
        let ready = DailyCheckInEntry(dayKey: "2026-12-16", soreness: 1,
            sleepQuality: "Good", sleepHours: 8, effort: "easy")
        XCTAssertEqual(dailyReadiness(for: ready), .ready)
        XCTAssertNil(dailyReadinessText(for: ready))
        XCTAssertNil(fatigueSuggestion(entry: ready, inDeloadWeek: false))
        // Max effort + high soreness + under 7h fires too.
        let maxed = DailyCheckInEntry(dayKey: "2026-12-16", soreness: 5,
            sleepQuality: "Good", sleepHours: 6.5, effort: "max")
        XCTAssertEqual(fatigueSuggestion(entry: maxed, inDeloadWeek: true), .extendDeload)
    }

    // Patch 358: rest-day effort. Yesterday counts as rest
    // only when the schedule said rest and nothing was
    // logged; "rest" effort is neutral in readiness and the
    // fatigue rule (only "max" ever scores/fires).
    func testCheckInRestDayEffort() {
        // Scheduled rest, nothing logged: rest.
        XCTAssertTrue(checkInYesterdayWasRest(
            programDayIsRest: true, yesterdayWeekday: 1,
            hasDayOnlyWorkout: false, hadSessionYesterday: false))
        // Trained on the rest day: a session day again.
        XCTAssertFalse(checkInYesterdayWasRest(
            programDayIsRest: true, yesterdayWeekday: 1,
            hasDayOnlyWorkout: false, hadSessionYesterday: true))
        // One-off workout added to the rest day: not rest.
        XCTAssertFalse(checkInYesterdayWasRest(
            programDayIsRest: true, yesterdayWeekday: 1,
            hasDayOnlyWorkout: true, hadSessionYesterday: false))
        // Scheduled training, nothing logged: missed day,
        // the effort question stays.
        XCTAssertFalse(checkInYesterdayWasRest(
            programDayIsRest: false, yesterdayWeekday: 7,
            hasDayOnlyWorkout: false, hadSessionYesterday: false))
        // No program day: Sunday fallback only.
        XCTAssertTrue(checkInYesterdayWasRest(
            programDayIsRest: nil, yesterdayWeekday: 1,
            hasDayOnlyWorkout: false, hadSessionYesterday: false))
        XCTAssertFalse(checkInYesterdayWasRest(
            programDayIsRest: nil, yesterdayWeekday: 2,
            hasDayOnlyWorkout: false, hadSessionYesterday: false))
        // Rest effort never scores or fires where Max would.
        let rested = DailyCheckInEntry(dayKey: "2026-12-20", soreness: 5,
            sleepQuality: "Good", sleepHours: 6.5, effort: "rest")
        XCTAssertNil(fatigueSuggestion(entry: rested, inDeloadWeek: true))
        let restedMild = DailyCheckInEntry(dayKey: "2026-12-20", soreness: 3,
            sleepQuality: "Good", sleepHours: 8, effort: "rest")
        XCTAssertEqual(dailyReadiness(for: restedMild), .ready)
    }

    // Patch 253: a check-in day counts toward the streak set.
    func testTaskCompletedDaysIncludesMesocycleCheckIn() {
        let calendar = Calendar(identifier: .gregorian)
        let dec15 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9))!
        let days = taskCompletedDayStarts(
            weighInDates: [], sessionDates: [], fullWorkoutActivityDates: [],
            foodEntries: [], mesocycleCheckInDates: [dec15])
        XCTAssertEqual(days, [calendar.startOfDay(for: dec15)])
    }
}

// MARK: - Check-in

final class CheckInTests: XCTestCase {

    // Rate = last - prior (negative = losing).
    // -1.4 vs target -1.0: losing faster -> increase.
    // -1.0 vs -1.0: on target -> keep.
    // -0.6 vs -1.0: losing slower -> decrease.
    func testCheckInVerdicts() {
        XCTAssertEqual(checkInVerdict(lastWeekMedian: 142.0, priorWeekMedian: 143.4, targetRateLbsPerWeek: -1.0), .increaseCalories)
        XCTAssertEqual(checkInVerdict(lastWeekMedian: 142.4, priorWeekMedian: 143.4, targetRateLbsPerWeek: -1.0), .keep)
        XCTAssertEqual(checkInVerdict(lastWeekMedian: 142.8, priorWeekMedian: 143.4, targetRateLbsPerWeek: -1.0), .decreaseCalories)
    }

    // Boundary: a rate 0.2 from target still keeps. Note 0.2 is not
    // exactly representable in binary floating point, so the pair
    // (140.0, 141.2) was chosen because its computed rate,
    // -1.1999999999999886, differs from -1.0 by just under 0.2.
    // (The pair 142.2 / 143.4 computes just OVER 0.2 and must not
    // be used for this boundary case.)
    func testCheckInBoundaryKeeps() {
        XCTAssertEqual(checkInVerdict(lastWeekMedian: 140.0, priorWeekMedian: 141.2, targetRateLbsPerWeek: -1.0), .keep)
    }

    // Patch 255 (rec 4): computed step = (target - rate) x 500,
    // clamped 50...300, rounded to 10; 0 inside the keep band.
    func testCheckInComputedStep() {
        // Patch 343: only error outside the ±0.2 keep band is
        // priced: (0.4-0.2)x500=100; (0.6-0.2)x500=200;
        // (0.25-0.2)x500=25 -> 50 floor.
        XCTAssertEqual(checkInComputedStepKcal(ratePerWeek: -1.4, targetRateLbsPerWeek: -1.0), 100)
        XCTAssertEqual(checkInComputedStepKcal(ratePerWeek: -0.4, targetRateLbsPerWeek: -1.0), -200)
        XCTAssertEqual(checkInComputedStepKcal(ratePerWeek: -1.1, targetRateLbsPerWeek: -1.0), 0)
        XCTAssertEqual(checkInComputedStepKcal(ratePerWeek: -3.0, targetRateLbsPerWeek: -1.0), 300)
        XCTAssertEqual(checkInComputedStepKcal(ratePerWeek: 0.5, targetRateLbsPerWeek: 0.25), -50)
    }

    // Patch 343: intake-aware guidance + floors/caps/protein.
    func testCheckInGuidance() {
        XCTAssertEqual(checkInGuidance(verdict: .decreaseCalories, loggedFoodDays: 2, averageIntake: 1800, currentCentre: 1800), .needFoodLog(days: 2))
        XCTAssertEqual(checkInGuidance(verdict: .decreaseCalories, loggedFoodDays: 6, averageIntake: 2100, currentCentre: 1800), .adherenceHold)
        XCTAssertEqual(checkInGuidance(verdict: .increaseCalories, loggedFoodDays: 6, averageIntake: 1500, currentCentre: 1800), .adherenceHold)
        XCTAssertEqual(checkInGuidance(verdict: .decreaseCalories, loggedFoodDays: 6, averageIntake: 1750, currentCentre: 1800), .proceed)
        XCTAssertEqual(checkInGuidance(verdict: .keep, loggedFoodDays: 0, averageIntake: nil, currentCentre: nil), .proceed)
    }

    func testRecommendationFloorAndPaceCeilings() {
        XCTAssertEqual(calorieTargetCenter(tdee: 1500, goal: .loseFat, paceLbsPerWeek: 1.5), 1200)
        XCTAssertEqual(calorieTargetCenter(tdee: 2000, goal: .leanBulk, paceLbsPerWeek: 2.0), 2380)
        XCTAssertEqual(calorieTargetCenter(tdee: .nan, goal: .maintain, paceLbsPerWeek: 0), 0)
        XCTAssertEqual(macroTargets(calorieCenter: 1800, weightLbs: 150, goal: .loseFat).protein, 135...180)
        XCTAssertEqual(macroTargets(calorieCenter: 1800, weightLbs: .nan).protein, 0...0)
    }

    // Patch 259 floor: avg intake 1487 already below centre
    // 1770, step -300 must not recommend centre below intake.
    func testCheckInRecommendedCentreFloor() {
        XCTAssertEqual(checkInRecommendedCentre(currentCentre: 1770, step: -300, weightedAvgIntake: 1487), 1490)
        XCTAssertEqual(checkInRecommendedCentre(currentCentre: 1770, step: -100, weightedAvgIntake: 1487), 1670)
        XCTAssertEqual(checkInRecommendedCentre(currentCentre: 1770, step: -300, weightedAvgIntake: 1900), 1470)
        XCTAssertEqual(checkInRecommendedCentre(currentCentre: 1770, step: 200, weightedAvgIntake: 1487), 1970)
        XCTAssertEqual(checkInRecommendedCentre(currentCentre: 1770, step: -300, weightedAvgIntake: nil), 1470)
        // Patch 280 (D2): floor capped at current centre.
        XCTAssertEqual(checkInRecommendedCentre(currentCentre: 1773, step: -50, weightedAvgIntake: 1772), 1773)
    }

    // Patch 374: floor binds every recommended centre; cap
    // matches override validity.
    func testCheckInRecommendedCentreFloorEverywhere() {
        XCTAssertEqual(checkInRecommendedCentre(currentCentre: 1300, step: -300, weightedAvgIntake: 1400), 1200)
        XCTAssertEqual(checkInRecommendedCentre(currentCentre: 900, step: 150, weightedAvgIntake: nil), 1200)
        XCTAssertEqual(checkInRecommendedCentre(currentCentre: 7950, step: 300, weightedAvgIntake: nil), 8000)
    }

    // Patch 374: coherent macro point sums to the centre.
    // Patch 639: maintain protein 1.0*145=145, fat
    // 0.375*145=54, carbs (2840-580-486)/4=444 (rounded).
    func testRecommendedMacroTargetsCoherent() {
        let point = recommendedMacroTargets(calorieCenter: 2840, weightLbs: 145, goal: .maintain)
        XCTAssertEqual(point.protein, 145)
        XCTAssertEqual(point.fat, 54)
        XCTAssertEqual(point.carbs, 444)
        XCTAssertLessThanOrEqual(abs(point.protein * 4 + point.carbs * 4 + point.fat * 9 - 2840), 2)
        // Low centre / high weight: scaled, carbs stay positive.
        let tight = recommendedMacroTargets(calorieCenter: 1200, weightLbs: 200, goal: .loseFat)
        XCTAssertGreaterThan(tight.carbs, 0)
        XCTAssertLessThanOrEqual(abs(tight.protein * 4 + tight.carbs * 4 + tight.fat * 9 - 1200), 2)
    }

    // Patch 639: 146 lb / 1,950 Cal maintain = 146P/218C/55F;
    // raising to 2,050 Cal adds carbs only (243C), protein
    // and fat points are weight-based and do not move.
    func testProteinPointOneGramPerLbCarbsAbsorbRaises() {
        let base = recommendedMacroTargets(calorieCenter: 1950, weightLbs: 146, goal: .maintain)
        XCTAssertEqual(base.protein, 146)
        XCTAssertEqual(base.carbs, 218)
        XCTAssertEqual(base.fat, 55)
        let raised = recommendedMacroTargets(calorieCenter: 2050, weightLbs: 146, goal: .maintain)
        XCTAssertEqual(raised.protein, 146)
        XCTAssertEqual(raised.fat, 55)
        XCTAssertEqual(raised.carbs, 243)
        // Lean bulk joins maintenance at 1.0; cut stays 1.05.
        XCTAssertEqual(
            recommendedMacroTargets(calorieCenter: 2500, weightLbs: 146, goal: .leanBulk).protein, 146)
        XCTAssertEqual(
            recommendedMacroTargets(calorieCenter: 1800, weightLbs: 146, goal: .loseFat).protein, 153)
    }

    // Patch 644: Michael's stale split — stored 1,900 Cal /
    // 124P / 227C / 55F (old 0.85 g/lb at 146 lbs), unknown
    // provenance — offers 146/205/55 at the SAME centre.
    func testCustomMacroRefreshOfferStaleSplitSameCentre() throws {
        let offer = try XCTUnwrap(customMacroRefreshOffer(
            centre: 1900, protein: 124, carbs: 227, fat: 55,
            engineVersion: nil, dismissedKey: nil,
            weightLbs: 146, goal: .maintain))
        XCTAssertEqual(offer.centre, 1900)
        XCTAssertEqual(offer.storedProtein, 124)
        XCTAssertEqual(offer.storedCarbs, 227)
        XCTAssertEqual(offer.storedFat, 55)
        XCTAssertEqual(offer.freshProtein, 146)
        XCTAssertEqual(offer.freshCarbs, 205)
        XCTAssertEqual(offer.freshFat, 55)
        // Dismissal silences exactly this state…
        XCTAssertNil(customMacroRefreshOffer(
            centre: 1900, protein: 124, carbs: 227, fat: 55,
            engineVersion: nil, dismissedKey: offer.dismissalKey,
            weightLbs: 146, goal: .maintain))
        // …not a different centre/split under the same rule.
        XCTAssertNotNil(customMacroRefreshOffer(
            centre: 1950, protein: 124, carbs: 240, fat: 55,
            engineVersion: nil, dismissedKey: offer.dismissalKey,
            weightLbs: 146, goal: .maintain))
        // An older stamped version prompts the same way; an
        // imported split that merely differs prompts too —
        // the decision never writes anything itself.
        XCTAssertNotNil(customMacroRefreshOffer(
            centre: 1900, protein: 124, carbs: 227, fat: 55,
            engineVersion: 1, dismissedKey: nil,
            weightLbs: 146, goal: .maintain))
        XCTAssertNotNil(customMacroRefreshOffer(
            centre: 1900, protein: 100, carbs: 250, fat: 56,
            engineVersion: nil, dismissedKey: nil,
            weightLbs: 146, goal: .maintain))
    }

    // Patch 644: a split already priced by the current rule
    // never prompts — not even when weight drift makes the
    // fresh point differ (the override is pinned on purpose;
    // retype stays a no-op, Keep stays non-rewriting). A
    // split already matching the rule, a partial/insane
    // override, and no trend weight offer nothing either.
    func testCustomMacroRefreshOfferPinnedAndInvalidStates() {
        XCTAssertNil(customMacroRefreshOffer(
            centre: 1900, protein: 146, carbs: 205, fat: 55,
            engineVersion: customMacroEngineVersionCurrent,
            dismissedKey: nil, weightLbs: 150, goal: .maintain))
        XCTAssertNil(customMacroRefreshOffer(
            centre: 1900, protein: 146, carbs: 205, fat: 55,
            engineVersion: nil, dismissedKey: nil,
            weightLbs: 146, goal: .maintain))
        XCTAssertNil(customMacroRefreshOffer(
            centre: 1900, protein: nil, carbs: 227, fat: 55,
            engineVersion: nil, dismissedKey: nil,
            weightLbs: 146, goal: .maintain))
        XCTAssertNil(customMacroRefreshOffer(
            centre: 1900, protein: 124, carbs: 227, fat: 55,
            engineVersion: nil, dismissedKey: nil,
            weightLbs: nil, goal: .maintain))
        XCTAssertNil(customMacroRefreshOffer(
            centre: 100, protein: 124, carbs: 227, fat: 55,
            engineVersion: nil, dismissedKey: nil,
            weightLbs: 146, goal: .maintain))
    }

    // Patch 644: protein Remaining — floor 102, point 146.
    // 132g is "14 / ✓ in range", never "0 / ✓ hit"; the
    // point and above hit; below the floor is the range
    // numeral's job (nil here).
    func testProteinRemainingInRangeVsHit() {
        XCTAssertNil(proteinRemainingReading(
            value: 90, rangeFloor: 102, pointTarget: 146))
        let inRange = proteinRemainingReading(
            value: 132, rangeFloor: 102, pointTarget: 146)
        XCTAssertEqual(inRange?.numeral, "14")
        XCTAssertEqual(inRange?.caption, "✓ in range")
        XCTAssertEqual(proteinRemainingReading(
            value: 102, rangeFloor: 102, pointTarget: 146)?.caption,
            "✓ in range")
        XCTAssertEqual(proteinRemainingReading(
            value: 146, rangeFloor: 102, pointTarget: 146)?.numeral, "0")
        XCTAssertEqual(proteinRemainingReading(
            value: 146, rangeFloor: 102, pointTarget: 146)?.caption,
            "✓ hit")
        XCTAssertEqual(proteinRemainingReading(
            value: 180, rangeFloor: 102, pointTarget: 146)?.caption,
            "✓ hit")
        // Point at/below the floor (or none): floor is hit,
        // no empty in-range band.
        XCTAssertEqual(proteinRemainingReading(
            value: 110, rangeFloor: 102, pointTarget: 100)?.caption,
            "✓ hit")
        XCTAssertEqual(proteinRemainingReading(
            value: 110, rangeFloor: 102, pointTarget: nil)?.caption,
            "✓ hit")
    }

    // Patch 644: provenance + dismissal ride the profile CSV
    // (append-only columns); an older file writing a split
    // without them stamps imported/unknown instead of
    // claiming app provenance.
    func testCustomTargetsProvenanceCSVRoundTrip() {
        let profile = Profile()
        profile.customCalorieCenter = 1900
        profile.customProteinTop = 124
        profile.customCarbsTop = 227
        profile.customFatTop = 55
        profile.customTargetsSourceRaw = CustomTargetsSource.settings.rawValue
        profile.customMacroEngineVersion = 1
        profile.customTargetsRefreshDismissedKey = "1900|124|227|55|v2"
        let csv = CSVExportService.profileCSV([profile])
        XCTAssertTrue(csv.contains("custom_targets_source"))
        XCTAssertTrue(csv.contains("custom_macro_engine_version"))
        XCTAssertTrue(csv.contains("custom_targets_refresh_dismissed_key"))
        XCTAssertTrue(csv.contains("1900|124|227|55|v2"))

        let restored = Profile()
        let outcome = CSVImportService.importProfile(
            [[
                "custom_calorie_center": "1900",
                "custom_protein_top": "124",
                "custom_carbs_top": "227",
                "custom_fat_top": "55",
                "custom_targets_source": "settings",
                "custom_macro_engine_version": "1",
                "custom_targets_refresh_dismissed_key": "1900|124|227|55|v2",
            ]], existing: [restored])
        outcome.toUpdate.first?.apply(restored)
        XCTAssertEqual(restored.customTargetsSourceRaw, "settings")
        XCTAssertEqual(restored.customMacroEngineVersion, 1)
        XCTAssertEqual(restored.customTargetsRefreshDismissedKey,
                       "1900|124|227|55|v2")

        let legacy = Profile()
        legacy.customTargetsSourceRaw = CustomTargetsSource.checkIn.rawValue
        legacy.customMacroEngineVersion = customMacroEngineVersionCurrent
        let legacyOutcome = CSVImportService.importProfile(
            [[
                "custom_calorie_center": "1900",
                "custom_protein_top": "124",
                "custom_carbs_top": "227",
                "custom_fat_top": "55",
            ]], existing: [legacy])
        legacyOutcome.toUpdate.first?.apply(legacy)
        XCTAssertEqual(legacy.customTargetsSourceRaw,
                       CustomTargetsSource.imported.rawValue)
        XCTAssertNil(legacy.customMacroEngineVersion)
        XCTAssertNil(legacy.customTargetsRefreshDismissedKey)
    }

    // Patch 724: a one-day +5 lb spike (holiday water)
    // must not price as fat gain; flat trend stays ~0.
    func testRegressionRateIgnoresOneDaySpike() throws {
        let end = Date(timeIntervalSince1970: 1_767_225_600)
        var weighIns: [(date: Date, weightLbs: Double)] = (0..<28).map { i in
            (date: end.addingTimeInterval(Double(i - 27) * 86_400),
             weightLbs: 146.0)
        }
        weighIns[27].weightLbs = 151.0
        let rate = try XCTUnwrap(
            checkInRegressionRate(weighIns: weighIns, endingOn: end))
        XCTAssertEqual(rate, 0, accuracy: 0.05)
        // Intake mean is unweighted over the window:
        // 14 days at 1600 + 14 at 2100 averages 1850
        // regardless of which half is recent.
        let intake = (0..<28).map {
            (daysAgo: $0, kcal: $0 < 14 ? 2100.0 : 1600.0)
        }
        XCTAssertEqual(
            loggedTDEE(dailyIntake: intake, ratePerWeek: 0)?.averageIntake ?? 0,
            1850, accuracy: 0.001)
    }

    // Patch 727: a stale stored split never wins — custom
    // 1,900 Cal with stored 124P derives 147P/204C/55F at
    // 146.6 lbs maintain (Michael's Jan 1, 2027 numbers).
    func testCustomMacrosDerivedNotStored() {
        let profile = Profile()
        profile.goal = .maintain
        profile.customCalorieCenter = 1900
        profile.customProteinTop = 124
        profile.customCarbsTop = 227
        profile.customFatTop = 55
        let macros = PlatonTargets.macroTargets(profile: profile, weightLbs: 146.6)
        XCTAssertEqual(macros?.protein, 147)
        XCTAssertEqual(macros?.carbs, 204)
        XCTAssertEqual(macros?.fat, 55)
        // No trend weight: stored tops remain the fallback.
        let fallback = PlatonTargets.macroTargets(profile: profile, weightLbs: nil)
        XCTAssertEqual(fallback?.protein, 124)
    }

    // Patch 374 calibration, Patch 420 weights: 28 complete
    // days at 2500 Cal, stable trend, centre/prior 2840
    // maintain. Observed TDEE 2500; Patch 420's
    // inverse-variance weight at 28 eligible days is 0.60
    // (not the old 75%), so calibrated = 0.6x2500 +
    // 0.4x2840 = 2636, desired 2640 (bounded move,
    // floored, rounded to 10). Patch 684: this test still
    // asserted the pre-420 numbers (2585 / 2590) and the
    // pre-420 partial-log rule — the code was right, the
    // expectations were stale (flagged in Patch 482/673).
    func testCheckInCalibration() throws {
        let intake = (0..<28).map { (daysAgo: $0, kcal: 2500.0) }
        let calibration = try XCTUnwrap(checkInCalibration(
            dailyIntake: intake, currentCentre: 2840, priorTDEE: 2840,
            goal: .maintain, paceLbsPerWeek: 0, ratePerWeek: 0))
        XCTAssertEqual(calibration.eligibleDays, 28)
        XCTAssertEqual(calibration.observedTDEE, 2500, accuracy: 0.001)
        XCTAssertEqual(calibration.calibratedTDEE, 2636, accuracy: 0.001)
        XCTAssertEqual(calibration.desiredCentre, 2640)
        // Patch 420 eligibility: partial logging is judged
        // against the user's own typical day, never distance
        // from centre — 28 uniform 1000-Cal days under a
        // 2840 centre are complete-enough days and DO
        // calibrate (the old >=80%-of-centre gate made a
        // too-high centre unfixable). Days under the 600-Cal
        // floor are partial logs: none eligible, no
        // calibration.
        let uniformLow = (0..<28).map { (daysAgo: $0, kcal: 1000.0) }
        XCTAssertNotNil(checkInCalibration(
            dailyIntake: uniformLow, currentCentre: 2840, priorTDEE: 2840,
            goal: .maintain, paceLbsPerWeek: 0, ratePerWeek: 0))
        let partial = (0..<28).map { (daysAgo: $0, kcal: 500.0) }
        XCTAssertNil(checkInCalibration(
            dailyIntake: partial, currentCentre: 2840, priorTDEE: 2840,
            goal: .maintain, paceLbsPerWeek: 0, ratePerWeek: 0))
        // Losing 1 lb/week eating 1800 under an 1800 centre:
        // observed 2300, calibrated 0.6x2300 + 0.4x1800 =
        // 2100, desired 2100.
        let losing = (0..<28).map { (daysAgo: $0, kcal: 1800.0) }
        let up = try XCTUnwrap(checkInCalibration(
            dailyIntake: losing, currentCentre: 1800, priorTDEE: 1800,
            goal: .maintain, paceLbsPerWeek: 0, ratePerWeek: -1.0))
        XCTAssertEqual(up.observedTDEE, 2300, accuracy: 0.001)
        XCTAssertEqual(up.calibratedTDEE, 2100, accuracy: 0.001)
        XCTAssertEqual(up.desiredCentre, 2100)
    }

    // Patch 482: logged TDEE is intake - 500 x rate.
    // Eating 1,850, trend flat = 1,850 (not the ~2,842
    // picker formula); losing 0.3/week = 2,000.
    func testLoggedTDEE() {
        let intake = (0..<28).map { (daysAgo: $0, kcal: 1850.0) }
        XCTAssertEqual(loggedTDEE(dailyIntake: intake, ratePerWeek: 0)?.tdee ?? 0, 1850, accuracy: 0.001)
        XCTAssertEqual(loggedTDEE(dailyIntake: intake, ratePerWeek: -0.3)?.tdee ?? 0, 2000, accuracy: 0.001)
        XCTAssertNil(loggedTDEE(dailyIntake: intake, ratePerWeek: nil))
        XCTAssertNil(loggedTDEE(dailyIntake: Array(intake.prefix(9)), ratePerWeek: 0))
    }

    // Patch 732: Settings maintain recommendation is
    // calibrated like the check-in, not raw observed.
    // Michael Jan 1: observed 1,740, avg intake 1,860,
    // centre 1,900 maintain, 28 eligible days. Blend
    // 0.6x1740+0.4x1900=1804 -> 1800, intake floor
    // lifts the decrease to 1,860.
    func testCalibratedRecommendationCentre() {
        let logged = LoggedTDEE(tdee: 1740, averageIntake: 1860, eligibleDays: 28, ratePerWeek: 0.24)
        XCTAssertEqual(calibratedRecommendationCentre(
            logged: logged, currentCentre: 1900, goal: .maintain,
            paceLbsPerWeek: 0, sex: .male), 1860)
    }

    // Patch 637: a prior that already advanced this
    // due-week does not blend the same data again.
    // Prior 1,858, observed 1,748: fresh blend centres
    // 1,790; already-calibrated holds 1,860.
    func testCalibrationPriorAdvancesOncePerWeek() throws {
        let intake = (0..<28).map { (daysAgo: $0, kcal: 1748.0) }
        let fresh = try XCTUnwrap(checkInCalibration(
            dailyIntake: intake, currentCentre: 1900, priorTDEE: 1858,
            goal: .maintain, paceLbsPerWeek: 0, ratePerWeek: 0))
        XCTAssertEqual(fresh.desiredCentre, 1790)
        let again = try XCTUnwrap(checkInCalibration(
            dailyIntake: intake, currentCentre: 1900, priorTDEE: 1858,
            goal: .maintain, paceLbsPerWeek: 0, ratePerWeek: 0,
            alreadyCalibrated: true))
        XCTAssertEqual(again.calibratedTDEE, 1858, accuracy: 0.001)
        XCTAssertEqual(again.observedTDEE, 1748, accuracy: 0.001)
        XCTAssertEqual(again.desiredCentre, 1860)
    }

    // Patch 643: a prior priced by the old (median)
    // estimator is discarded for one fresh blend from the
    // centre anchor. Michael's numbers: centre/pin 1,900
    // maintain (anchor 1,900), contaminated prior ~1,830
    // stamped this week with no estimator version,
    // regression observed 1,877. Repriced centre is about
    // 1,890 at any plausible eligible-day count (1,900
    // only near the 10-day minimum, weight 0.15).
    func testStalePriorRepricesFromCentreAnchor() throws {
        let dueWeek = Date(timeIntervalSince1970: 1_767_225_600)
        let decision = checkInCalibrationPrior(
            storedPrior: 1830, stampWeekStart: dueWeek,
            estimatorVersion: 0, dueWeekStart: dueWeek,
            hasRecordForDueWeek: true, anchorTDEE: 1900)
        XCTAssertTrue(decision.repriced)
        XCTAssertFalse(decision.alreadyCalibrated)
        XCTAssertEqual(decision.priorTDEE, 1900, accuracy: 0.001)
        // Eating 2,015 with the trend up 0.276 lb/week:
        // observed = 2,015 − 500×0.276 = 1,877, and intake
        // above the centre keeps the Patch 259 intake
        // floor out of the arithmetic. 28 eligible days:
        // weight 0.60, calibrated 1,886.2 → 1,890.
        let full = (0..<28).map { (daysAgo: $0, kcal: 2015.0) }
        let repriced = try XCTUnwrap(checkInCalibration(
            dailyIntake: full, currentCentre: 1900,
            priorTDEE: decision.priorTDEE, goal: .maintain,
            paceLbsPerWeek: 0, ratePerWeek: 0.276,
            alreadyCalibrated: decision.alreadyCalibrated))
        XCTAssertEqual(repriced.observedTDEE, 1877, accuracy: 0.001)
        XCTAssertEqual(repriced.calibratedTDEE, 1886.2, accuracy: 0.001)
        XCTAssertEqual(repriced.desiredCentre, 1890)
        // 14 eligible days: weight 0.25, calibrated
        // 1,894.25 → still 1,890.
        let sparse = stride(from: 0, through: 26, by: 2)
            .map { (daysAgo: $0, kcal: 2015.0) }
        let sparseRepriced = try XCTUnwrap(checkInCalibration(
            dailyIntake: sparse, currentCentre: 1900,
            priorTDEE: decision.priorTDEE, goal: .maintain,
            paceLbsPerWeek: 0, ratePerWeek: 0.276))
        XCTAssertEqual(sparseRepriced.eligibleDays, 14)
        XCTAssertEqual(sparseRepriced.calibratedTDEE, 1894.25, accuracy: 0.001)
        XCTAssertEqual(sparseRepriced.desiredCentre, 1890)
        // Blending the contaminated prior instead would
        // centre 1,840 — the decay this patch rejects.
        let decayed = try XCTUnwrap(checkInCalibration(
            dailyIntake: sparse, currentCentre: 1900,
            priorTDEE: 1830, goal: .maintain,
            paceLbsPerWeek: 0, ratePerWeek: 0.276))
        XCTAssertEqual(decayed.desiredCentre, 1840)
    }

    // Patch 643: stale is stale any week, and the record
    // that lands the reprice stamps the current version —
    // from then on the same week is frozen (Patch 637)
    // at the repriced value, and recording does not
    // overwrite it. A stale stamp is the opposite:
    // alreadyCalibrated false is what lets the record
    // path overwrite prior + week + version.
    func testStalePriorLaterWeekRepricesOnceThenStampsCurrent() {
        let dueWeek = Date(timeIntervalSince1970: 1_767_225_600)
        let lastWeek = dueWeek.addingTimeInterval(-7 * 86_400)
        let stale = checkInCalibrationPrior(
            storedPrior: 1830, stampWeekStart: lastWeek,
            estimatorVersion: 1, dueWeekStart: dueWeek,
            hasRecordForDueWeek: false, anchorTDEE: 1900)
        XCTAssertTrue(stale.repriced)
        XCTAssertFalse(stale.alreadyCalibrated)
        XCTAssertEqual(stale.priorTDEE, 1900, accuracy: 0.001)
        // After recording the repriced blend (prior
        // 1,894.25, stamp = due week, current version):
        let stamped = checkInCalibrationPrior(
            storedPrior: 1894.25, stampWeekStart: dueWeek,
            estimatorVersion: checkInCalibrationEstimatorVersion,
            dueWeekStart: dueWeek,
            hasRecordForDueWeek: true, anchorTDEE: 1900)
        XCTAssertFalse(stamped.repriced)
        XCTAssertTrue(stamped.alreadyCalibrated)
        XCTAssertEqual(stamped.priorTDEE, 1894.25, accuracy: 0.001)
        // Patch 673: version 3 = priced/value-checked
        // under the hardened stale rule.
        XCTAssertEqual(checkInCalibrationEstimatorVersion, 3)
    }

    // Patch 673: the phone still read 1,830 after Patch
    // 643. A version-2 stamp could sit beside a
    // median-fallback-priced prior, freezing it all week
    // while the regression evidence said burn ~1,877.
    // The value gives it away: 1,830 cannot be a blend of
    // anchor 1,900 and observed 1,877 (47 Cal below the
    // interval, slack 20), so it reprices once from the
    // anchor to Michael's ~1,890 centre. A version-2
    // prior inside the interval is legitimate and stays
    // frozen; a median-priced observed burn cannot
    // overrule the stamp; and version 3 (what recording
    // the fresh blend stamps) never reprices again.
    func testVersion2PriorValueMismatchRepricesOnce() throws {
        let dueWeek = Date(timeIntervalSince1970: 1_767_225_600)
        let decision = checkInCalibrationPrior(
            storedPrior: 1830, stampWeekStart: dueWeek,
            estimatorVersion: 2, dueWeekStart: dueWeek,
            hasRecordForDueWeek: true, anchorTDEE: 1900,
            observedTDEE: 1877, observedIsRegression: true)
        XCTAssertTrue(decision.repriced)
        XCTAssertFalse(decision.alreadyCalibrated)
        XCTAssertEqual(decision.priorTDEE, 1900, accuracy: 0.001)
        // Michael's numbers, full and sparse logging:
        // observed 1,877, centre ~1,890 either way.
        let full = (0..<28).map { (daysAgo: $0, kcal: 2015.0) }
        let repriced = try XCTUnwrap(checkInCalibration(
            dailyIntake: full, currentCentre: 1900,
            priorTDEE: decision.priorTDEE, goal: .maintain,
            paceLbsPerWeek: 0, ratePerWeek: 0.276,
            alreadyCalibrated: decision.alreadyCalibrated))
        XCTAssertEqual(repriced.observedTDEE, 1877, accuracy: 0.001)
        XCTAssertEqual(repriced.calibratedTDEE, 1886.2, accuracy: 0.001)
        XCTAssertEqual(repriced.desiredCentre, 1890)
        let sparse = stride(from: 0, through: 26, by: 2)
            .map { (daysAgo: $0, kcal: 2015.0) }
        let sparseRepriced = try XCTUnwrap(checkInCalibration(
            dailyIntake: sparse, currentCentre: 1900,
            priorTDEE: decision.priorTDEE, goal: .maintain,
            paceLbsPerWeek: 0, ratePerWeek: 0.276))
        XCTAssertEqual(sparseRepriced.calibratedTDEE, 1894.25, accuracy: 0.001)
        XCTAssertEqual(sparseRepriced.desiredCentre, 1890)
        // Legitimate version-2 prior inside the interval
        // (1,860 is within slack of 1,877): frozen for
        // its stamped week, no reprice, no second blend.
        let legit = checkInCalibrationPrior(
            storedPrior: 1860, stampWeekStart: dueWeek,
            estimatorVersion: 2, dueWeekStart: dueWeek,
            hasRecordForDueWeek: true, anchorTDEE: 1900,
            observedTDEE: 1877, observedIsRegression: true)
        XCTAssertFalse(legit.repriced)
        XCTAssertTrue(legit.alreadyCalibrated)
        XCTAssertEqual(legit.priorTDEE, 1860, accuracy: 0.001)
        // Same contaminated value, but the observed burn
        // is median-fallback-priced (sparse weigh-ins):
        // the stamp stands — sparse data does not reprice.
        let medianObserved = checkInCalibrationPrior(
            storedPrior: 1830, stampWeekStart: dueWeek,
            estimatorVersion: 2, dueWeekStart: dueWeek,
            hasRecordForDueWeek: true, anchorTDEE: 1900,
            observedTDEE: 1877, observedIsRegression: false)
        XCTAssertFalse(medianObserved.repriced)
        XCTAssertTrue(medianObserved.alreadyCalibrated)
        XCTAssertEqual(medianObserved.priorTDEE, 1830, accuracy: 0.001)
        // Version 3 is never repriced, even far from the
        // observed burn: the fresh blend happens once,
        // recording stamps 3, and the week stays frozen.
        let current = checkInCalibrationPrior(
            storedPrior: 1830, stampWeekStart: dueWeek,
            estimatorVersion: checkInCalibrationEstimatorVersion,
            dueWeekStart: dueWeek,
            hasRecordForDueWeek: true, anchorTDEE: 1900,
            observedTDEE: 1877, observedIsRegression: true)
        XCTAssertFalse(current.repriced)
        XCTAssertTrue(current.alreadyCalibrated)
        XCTAssertEqual(current.priorTDEE, 1830, accuracy: 0.001)
    }

    // Patch 643, Path B, hardened by Patch 673: an
    // unstamped prior reprices ALWAYS. Patch 643 needed
    // a week stamp or a due-week record as provenance;
    // an unstamped prior from an earlier week (or a
    // build that never had 643) blended its contaminated
    // value through instead — one way the phone kept
    // reading 1,830. Unknown estimator = one labelled
    // anchor blend, record or no record.
    func testAbsentStampAlwaysReprices() {
        let dueWeek = Date(timeIntervalSince1970: 1_767_225_600)
        let withRecord = checkInCalibrationPrior(
            storedPrior: 1830, stampWeekStart: nil,
            estimatorVersion: 0, dueWeekStart: dueWeek,
            hasRecordForDueWeek: true, anchorTDEE: 1900)
        XCTAssertTrue(withRecord.repriced)
        XCTAssertEqual(withRecord.priorTDEE, 1900, accuracy: 0.001)
        let withoutRecord = checkInCalibrationPrior(
            storedPrior: 1830, stampWeekStart: nil,
            estimatorVersion: 0, dueWeekStart: dueWeek,
            hasRecordForDueWeek: false, anchorTDEE: 1900)
        XCTAssertTrue(withoutRecord.repriced)
        XCTAssertFalse(withoutRecord.alreadyCalibrated)
        XCTAssertEqual(withoutRecord.priorTDEE, 1900, accuracy: 0.001)
        // No stored prior at all: plain anchor, no label.
        let none = checkInCalibrationPrior(
            storedPrior: 0, stampWeekStart: nil,
            estimatorVersion: 0, dueWeekStart: dueWeek,
            hasRecordForDueWeek: true, anchorTDEE: 1900)
        XCTAssertFalse(none.repriced)
        XCTAssertEqual(none.priorTDEE, 1900, accuracy: 0.001)
    }

    // Patch 643: the estimator version rides Export All
    // beside the prior + week stamp, so a restore keeps
    // the three keys consistent.
    func testEstimatorVersionRidesExportBackup() throws {
        XCTAssertTrue(CSVExportService.appStorageBackupKeys
            .contains("platon.calibratedLoggedTDEEEstimatorVersion"))
        XCTAssertTrue(CSVExportService.appStorageBackupKeys
            .contains("platon.calibratedLoggedTDEE"))
        XCTAssertTrue(CSVExportService.appStorageBackupKeys
            .contains("platon.calibratedLoggedTDEEWeek"))
        let suiteName = "Patch643Tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(1894.25, forKey: "platon.calibratedLoggedTDEE")
        defaults.set(1_767_225_600.0, forKey: "platon.calibratedLoggedTDEEWeek")
        defaults.set(checkInCalibrationEstimatorVersion,
                     forKey: "platon.calibratedLoggedTDEEEstimatorVersion")
        let csv = CSVExportService.userDefaultsCSV(defaults)
        XCTAssertTrue(csv.contains(
            "app_storage,platon.calibratedLoggedTDEEEstimatorVersion,number,3"))
    }

    // Patch 638: calibration rate = regression rate when
    // data supports it; median windows only when sparse.
    func testCalibrationRateIsRegressionFirst() throws {
        let end = Date(timeIntervalSince1970: 1_767_225_600)
        func day(_ offset: Int) -> Date { end.addingTimeInterval(Double(offset) * 86_400) }
        // 21 daily weigh-ins losing 0.1 lb/day, last 3 days
        // spiked +5 (holiday water): regression stays near
        // -0.7 lb/week; the current-window median jumps.
        var dense: [(date: Date, weightLbs: Double)] = (0..<21).map { i in
            (date: day(i - 20), weightLbs: 150 - 0.1 * Double(i) + (i >= 18 ? 5 : 0))
        }
        let regression = try XCTUnwrap(checkInRegressionRate(weighIns: dense, endingOn: end))
        let rate = try XCTUnwrap(checkInCalibrationRate(weighIns: dense, endingOn: end))
        XCTAssertEqual(rate, regression, accuracy: 0.0001)
        XCTAssertEqual(rate, -0.7, accuracy: 0.2)
        // Patch 673: the estimate names its estimator —
        // dense data is regression-priced, which is what
        // lets it overrule a version-2 prior stamp.
        let estimate = try XCTUnwrap(
            checkInCalibrationRateEstimate(weighIns: dense, endingOn: end))
        XCTAssertTrue(estimate.isRegression)
        XCTAssertEqual(estimate.ratePerWeek, regression, accuracy: 0.0001)
        // Sparse: 3 + 3 days, centres 25 days apart,
        // 150 → 147 = -0.84 lb/week by medians; regression
        // cannot run (needs 10 days), so the fallback does.
        dense = [(-27, 150.0), (-26, 150.0), (-25, 150.0),
                 (-2, 147.0), (-1, 147.0), (0, 147.0)]
            .map { (date: day($0.0), weightLbs: $0.1) }
        XCTAssertNil(checkInRegressionRate(weighIns: dense, endingOn: end))
        XCTAssertEqual(
            try XCTUnwrap(checkInCalibrationRate(weighIns: dense, endingOn: end)),
            -0.84, accuracy: 0.001)
        // Patch 673: sparse data is median-fallback-priced
        // and says so — it must not overrule a stamp.
        let fallback = try XCTUnwrap(
            checkInCalibrationRateEstimate(weighIns: dense, endingOn: end))
        XCTAssertFalse(fallback.isRegression)
        XCTAssertEqual(fallback.ratePerWeek, -0.84, accuracy: 0.001)
    }

    // Patch 255 (rec 4): days below 80% of the range lower end
    // (centre 1800 -> threshold 1400) count at reduced weight.
    func testCheckInWeightedIntake() {
        XCTAssertNil(checkInWeightedIntake(dailyKcal: [], calorieCenter: 1800))
        XCTAssertEqual(checkInWeightedIntake(dailyKcal: [1800, 1800], calorieCenter: 1800)!, 1800, accuracy: 0.001)
        // 700 kcal day weighs 0.5: (1800 + 350) / 1.5 = 1433.33,
        // above the plain mean 1250.
        XCTAssertEqual(checkInWeightedIntake(dailyKcal: [1800, 700], calorieCenter: 1800)!, 1433.333, accuracy: 0.01)
        XCTAssertEqual(checkInWeightedIntake(dailyKcal: [1800, 700], calorieCenter: nil)!, 1250, accuracy: 0.001)
    }

    // Patch 255 (rec 3): due on/after check-in day until
    // recorded for that week, across a week rollover.
    func testCheckInDueGating() {
        let cal = Calendar(identifier: .gregorian)
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d))!
        }
        // Check-in Sunday (1), week starts Monday. Sun Dec 13
        // 2026 due; Mon Dec 14 still due (missed, rollover);
        // recorded for week of Mon Dec 7 clears it; next due
        // Sun Dec 20.
        XCTAssertTrue(isCheckInDue(today: date(2026, 12, 13), checkInWeekday: 1, weekStart: .monday, recordedWeekStarts: []))
        XCTAssertTrue(isCheckInDue(today: date(2026, 12, 14), checkInWeekday: 1, weekStart: .monday, recordedWeekStarts: []))
        XCTAssertTrue(isCheckInDue(today: date(2026, 12, 19), checkInWeekday: 1, weekStart: .monday, recordedWeekStarts: []))
        XCTAssertFalse(isCheckInDue(today: date(2026, 12, 14), checkInWeekday: 1, weekStart: .monday, recordedWeekStarts: [date(2026, 12, 7)]))
        XCTAssertFalse(isCheckInDue(today: date(2026, 12, 19), checkInWeekday: 1, weekStart: .monday, recordedWeekStarts: [date(2026, 12, 7)]))
        XCTAssertTrue(isCheckInDue(today: date(2026, 12, 20), checkInWeekday: 1, weekStart: .monday, recordedWeekStarts: [date(2026, 12, 7)]))
        XCTAssertEqual(
            checkInDueWeekStart(today: date(2026, 12, 14), checkInWeekday: 1, weekStart: .monday),
            date(2026, 12, 7)
        )
    }

    // Patch 255.1: trailing 7-day windows ending on the due
    // day. Monday Dec 14, 2026 check-in reads Dec 8-14 vs
    // Dec 1-7 — never the one-day-old calendar week.
    func testCheckInTrailingWindows() {
        let cal = Calendar(identifier: .gregorian)
        func date(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d))! }
        var weighIns: [(date: Date, weightLbs: Double)] = []
        // Prior window Dec 1-7: median 150. Current Dec 8-14: 149.
        for d in [1, 3, 5, 7] { weighIns.append((date: date(d), weightLbs: 150)) }
        for d in [8, 10, 12, 14] { weighIns.append((date: date(d), weightLbs: 149)) }
        // After the due day: excluded by the anchor.
        weighIns.append((date: date(15), weightLbs: 120))
        let windows = checkInTrailingWindows(weighIns: weighIns, endingOn: date(14))
        XCTAssertEqual(windows.current.start, date(8))
        XCTAssertEqual(windows.current.end, date(14))
        XCTAssertEqual(windows.prior.start, date(1))
        XCTAssertEqual(windows.prior.end, date(7))
        XCTAssertEqual(windows.current.medianLbs!, 149, accuracy: 0.001)
        XCTAssertEqual(windows.prior.medianLbs!, 150, accuracy: 0.001)
        XCTAssertEqual(windows.current.loggedDays, 4)
        let evaluation = evaluateTrailingCheckIn(current: windows.current, prior: windows.prior, targetRateLbsPerWeek: -1)
        XCTAssertEqual(evaluation.verdict, .keep)
        XCTAssertEqual(evaluation.ratePerWeek!, -1, accuracy: 0.2)
        // Partial current window blocks with its day count.
        let partial = checkInTrailingWindows(
            weighIns: weighIns.filter { $0.date < date(12) }, endingOn: date(14))
        XCTAssertEqual(
            evaluateTrailingCheckIn(current: partial.current, prior: partial.prior, targetRateLbsPerWeek: -1).block,
            .latestPartial(days: 2))
        // Due date: Tue Dec 15, Monday check-in -> Mon Dec 14.
        XCTAssertEqual(checkInDueDate(today: date(15), checkInWeekday: 2), date(14))
        XCTAssertEqual(checkInDueDate(today: date(14), checkInWeekday: 2), date(14))
    }

    func testCheckInNotEnoughData() {
        XCTAssertEqual(checkInVerdict(lastWeekMedian: nil, priorWeekMedian: 143.4, targetRateLbsPerWeek: -1.0), .notEnoughData)
        XCTAssertEqual(checkInVerdict(lastWeekMedian: 142.0, priorWeekMedian: nil, targetRateLbsPerWeek: -1.0), .notEnoughData)
        XCTAssertEqual(checkInVerdict(lastWeekMedian: nil, priorWeekMedian: nil, targetRateLbsPerWeek: -1.0), .notEnoughData)
    }
}

// MARK: - Bars and conversions

final class BarsAndConversionsTests: XCTestCase {

    func testBarFill() {
        XCTAssertEqual(barFill(value: 50, topOfRange: 100), 0.5, accuracy: 0.001)
        XCTAssertEqual(barFill(value: 150, topOfRange: 100), 1, accuracy: 0.001)
        XCTAssertEqual(barFill(value: -10, topOfRange: 100), 0, accuracy: 0.001)
        XCTAssertEqual(barFill(value: 0, topOfRange: 100), 0, accuracy: 0.001)
        XCTAssertEqual(barFill(value: 50, topOfRange: 0), 0, accuracy: 0.001)
        XCTAssertEqual(barFill(value: 50, topOfRange: -10), 0, accuracy: 0.001)
    }

    func testRemainingText() {
        XCTAssertEqual(remainingText(consumed: 1800, top: 1770, unit: "cal"), "30 cal over")
        XCTAssertEqual(remainingText(consumed: 1700, top: 1770, unit: "cal"), "70 cal remaining")
        XCTAssertEqual(remainingText(consumed: 1770, top: 1770, unit: "cal"), "0 cal remaining")
        // Patch 263: whole numbers rounded to nearest (was ceil
        // under Patch 106/F22; the pre-106 one-decimal
        // expectations here were stale). 0.5 over -> "1";
        // 100 - 99.25 = 0.75 remaining -> "1"; 0.4 over -> "0",
        // where ceil used to read "1".
        XCTAssertEqual(remainingText(consumed: 100.5, top: 100, unit: "g"), "1 g over")
        XCTAssertEqual(remainingText(consumed: 99.25, top: 100, unit: "g"), "1 g remaining")
        XCTAssertEqual(remainingText(consumed: 100.4, top: 100, unit: "g"), "0 g over")
        XCTAssertEqual(remainingText(consumed: 99.6, top: 100, unit: "g"), "0 g remaining")
    }

    func testMacroWholeNumberRoundsToNearest() {
        // Patch 263: nearest, half away from zero — never ceil.
        XCTAssertEqual(414.356.macroWholeNumber, "414")
        XCTAssertEqual(44.581.macroWholeNumber, "45")
        XCTAssertEqual(40.299.macroWholeNumber, "40")
        XCTAssertEqual(14.009.macroWholeNumber, "14")
        XCTAssertEqual(45.333.macroWholeNumber, "45")
        XCTAssertEqual(47.501.macroWholeNumber, "48")
        XCTAssertEqual(2.5.macroWholeNumber, "3")
        XCTAssertEqual(0.08.macroWholeNumber, "0")
        XCTAssertEqual(Double.nan.macroWholeNumber, "—")
        XCTAssertEqual(Double.infinity.macroWholeNumber, "—")
    }

    // Direct coverage for mlPerVolumeUnit (Patch 22; Sweep 10 F13
    // correction — previously 0 direct tests). Millilitres in one
    // unit: ml 1, fl oz 29.5735, cup 236.588, tbsp 14.7868,
    // tsp 4.92892. Non-volume units return nil: weight units (g, oz,
    // kg), a count/empty string, and a long-form name the switch
    // does not carry ("millilitre").
    func testMlPerVolumeUnit() {
        XCTAssertEqual(mlPerVolumeUnit("ml") ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(mlPerVolumeUnit("fl oz") ?? 0, 29.5735, accuracy: 0.0001)
        XCTAssertEqual(mlPerVolumeUnit("cup") ?? 0, 236.588, accuracy: 0.001)
        XCTAssertEqual(mlPerVolumeUnit("tbsp") ?? 0, 14.7868, accuracy: 0.0001)
        XCTAssertEqual(mlPerVolumeUnit("tsp") ?? 0, 4.92892, accuracy: 0.00001)
        XCTAssertNil(mlPerVolumeUnit("g"))
        XCTAssertNil(mlPerVolumeUnit("oz"))
        XCTAssertNil(mlPerVolumeUnit("kg"))
        XCTAssertNil(mlPerVolumeUnit(""))
        XCTAssertNil(mlPerVolumeUnit("millilitre"))
    }

    func testConversions() {
        XCTAssertEqual(lbsToKg(180), 81.6466, accuracy: 0.0001)
        XCTAssertEqual(kgToLbs(81.6466), 180, accuracy: 0.001)
        XCTAssertEqual(inchesToCm(73), 185.42, accuracy: 0.001)
        XCTAssertEqual(cmToInches(185.42), 73, accuracy: 0.001)
        XCTAssertEqual(milesToKm(1), 1.60934, accuracy: 0.00001)
        XCTAssertEqual(ozToMl(1), 29.5735, accuracy: 0.0001)
        XCTAssertEqual(cupsToMl(1), 236.588, accuracy: 0.001)
        XCTAssertEqual(tbspToMl(1), 14.7868, accuracy: 0.0001)
        XCTAssertEqual(tspToMl(1), 4.92892, accuracy: 0.00001)
        XCTAssertEqual(flOzToMl(1), 29.5735, accuracy: 0.0001)
        // Round trips.
        XCTAssertEqual(kgToLbs(lbsToKg(150)), 150, accuracy: 0.001)
        XCTAssertEqual(cmToInches(inchesToCm(70)), 70, accuracy: 0.001)
    }

    // Serving-weight bridge: 2 servings at 30 g = 60 g; 60 g at
    // 30 g per serving = 2 servings. Nil, zero, and negative serving
    // weights return nil: the weight is never guessed.
    func testServingWeightBridge() throws {
        let grams = try XCTUnwrap(gramsForServings(2, servingWeightGrams: 30))
        XCTAssertEqual(grams, 60, accuracy: 0.001)
        let servings = try XCTUnwrap(servingsForGrams(60, servingWeightGrams: 30))
        XCTAssertEqual(servings, 2, accuracy: 0.001)
        XCTAssertNil(gramsForServings(2, servingWeightGrams: nil))
        XCTAssertNil(servingsForGrams(60, servingWeightGrams: nil))
        XCTAssertNil(gramsForServings(2, servingWeightGrams: 0))
        XCTAssertNil(servingsForGrams(60, servingWeightGrams: 0))
        XCTAssertNil(gramsForServings(2, servingWeightGrams: -5))
        XCTAssertNil(servingsForGrams(60, servingWeightGrams: -5))
    }
}

// MARK: - Micros

final class MicrosTests: XCTestCase {

    private func microValue(_ averages: [MicroKey: Double?], _ key: MicroKey) -> Double? {
        averages[key].flatMap { $0 }
    }

    // Two entries, 2 logged days. Fiber: (10 + 20) / 2 = 15. Sugar:
    // listed once (5) / 2 logged days = 2.5. Sodium: 400 / 2 = 200.
    // Calcium: 300 / 2 = 150. Iron, potassium, vitamin C, vitamin D:
    // listed by no entry -> nil (not listed, never zero).
    func testMicroAverage() {
        let entries: [(fiber: Double?, sugar: Double?, sodium: Double?, calcium: Double?, iron: Double?, potassium: Double?, vitaminC: Double?, vitaminD: Double?)] = [
            (fiber: 10, sugar: nil, sodium: 400, calcium: nil, iron: nil, potassium: nil, vitaminC: nil, vitaminD: nil),
            (fiber: 20, sugar: 5, sodium: nil, calcium: 300, iron: nil, potassium: nil, vitaminC: nil, vitaminD: nil),
        ]
        let averages = microAverage(entries: entries, loggedDays: 2)
        // Patch 722: microAverage returns the original eight
        // keys only; cholesterol/magnesium/zinc/vitaminB12
        // joined MicroKey in Patch 99 and are served by
        // microAverageAll / microDaySums, not here.
        XCTAssertEqual(Set(averages.keys),
                       [.fiber, .sugar, .sodium, .calcium,
                        .iron, .potassium, .vitaminC, .vitaminD])
        XCTAssertEqual(microValue(averages, .fiber) ?? 0, 15, accuracy: 0.001)
        XCTAssertEqual(microValue(averages, .sugar) ?? 0, 2.5, accuracy: 0.001)
        XCTAssertEqual(microValue(averages, .sodium) ?? 0, 200, accuracy: 0.001)
        XCTAssertEqual(microValue(averages, .calcium) ?? 0, 150, accuracy: 0.001)
        XCTAssertNil(microValue(averages, .iron))
        XCTAssertNil(microValue(averages, .potassium))
        XCTAssertNil(microValue(averages, .vitaminC))
        XCTAssertNil(microValue(averages, .vitaminD))
    }

    // Denominator is loggedDays, not the listing count: calcium
    // listed once (30) over 3 logged days = 10, not 30.
    func testMicroAverageDenominatorIsLoggedDays() {
        let entries: [(fiber: Double?, sugar: Double?, sodium: Double?, calcium: Double?, iron: Double?, potassium: Double?, vitaminC: Double?, vitaminD: Double?)] = [
            (fiber: nil, sugar: nil, sodium: nil, calcium: 30, iron: nil, potassium: nil, vitaminC: nil, vitaminD: nil),
            (fiber: nil, sugar: nil, sodium: nil, calcium: nil, iron: nil, potassium: nil, vitaminC: nil, vitaminD: nil),
            (fiber: nil, sugar: nil, sodium: nil, calcium: nil, iron: nil, potassium: nil, vitaminC: nil, vitaminD: nil),
        ]
        let averages = microAverage(entries: entries, loggedDays: 3)
        XCTAssertEqual(microValue(averages, .calcium) ?? 0, 10, accuracy: 0.001)
    }

    func testMicroAverageEmptyAndZeroDays() {
        let empty = microAverage(entries: [], loggedDays: 2)
        XCTAssertNil(microValue(empty, .fiber))
        let zeroDays = microAverage(
            entries: [(fiber: 10, sugar: nil, sodium: nil, calcium: nil, iron: nil, potassium: nil, vitaminC: nil, vitaminD: nil)],
            loggedDays: 0)
        XCTAssertNil(microValue(zeroDays, .fiber))
    }
}

// MARK: - Quick optimizations

final class QuickOptimizationsTests: XCTestCase {

    // Patch 722: ExerciseBest is a five-element tuple
    // (exerciseId, bestSet1RM, bestW, bestR,
    // completionIndex); these fixtures long wrote only
    // three elements, which is the 27-error compile break
    // seen Dec 31. bestW mirrors bestSet1RM and bestR is 1:
    // plateauedExercises reads only bestSet1RM (bestW/bestR
    // feed qoAnalysis's "Best:" line, not pinned here).

    // Six completions (index = position). Bench: prior max 102
    // (100, 102), recent-4 max 102 (100, 101, 102, 99) -> plateaued
    // (102 <= 102). Squat improves every block -> neither list. Curl
    // appears twice -> building data. Row appears 4 times but misses
    // recent completions 3 and 4 -> neither list.
    func testPlateauedExercises() {
        let completions: [[ExerciseBest]] = [
            [(exerciseId: "bench", bestSet1RM: 100, bestW: 100, bestR: 1, completionIndex: 0),
             (exerciseId: "squat", bestSet1RM: 100, bestW: 100, bestR: 1, completionIndex: 0),
             (exerciseId: "row", bestSet1RM: 80, bestW: 80, bestR: 1, completionIndex: 0)],
            [(exerciseId: "bench", bestSet1RM: 102, bestW: 102, bestR: 1, completionIndex: 1),
             (exerciseId: "squat", bestSet1RM: 110, bestW: 110, bestR: 1, completionIndex: 1),
             (exerciseId: "row", bestSet1RM: 82, bestW: 82, bestR: 1, completionIndex: 1)],
            [(exerciseId: "bench", bestSet1RM: 100, bestW: 100, bestR: 1, completionIndex: 2),
             (exerciseId: "squat", bestSet1RM: 115, bestW: 115, bestR: 1, completionIndex: 2),
             (exerciseId: "row", bestSet1RM: 84, bestW: 84, bestR: 1, completionIndex: 2)],
            [(exerciseId: "bench", bestSet1RM: 101, bestW: 101, bestR: 1, completionIndex: 3),
             (exerciseId: "squat", bestSet1RM: 116, bestW: 116, bestR: 1, completionIndex: 3)],
            [(exerciseId: "bench", bestSet1RM: 102, bestW: 102, bestR: 1, completionIndex: 4),
             (exerciseId: "squat", bestSet1RM: 117, bestW: 117, bestR: 1, completionIndex: 4),
             (exerciseId: "curl", bestSet1RM: 50, bestW: 50, bestR: 1, completionIndex: 4)],
            [(exerciseId: "bench", bestSet1RM: 99, bestW: 99, bestR: 1, completionIndex: 5),
             (exerciseId: "squat", bestSet1RM: 118, bestW: 118, bestR: 1, completionIndex: 5),
             (exerciseId: "row", bestSet1RM: 83, bestW: 83, bestR: 1, completionIndex: 5),
             (exerciseId: "curl", bestSet1RM: 52, bestW: 52, bestR: 1, completionIndex: 5)],
        ]
        let result = plateauedExercises(completions: completions)
        XCTAssertEqual(result, PlateauResult(plateaued: ["bench"], buildingData: ["curl"]))
    }

    // Duplicate entries in one completion use the best (max) value:
    // completion 0 lists bench at 105 and 90, so the prior max is
    // 105; recent values of 95 do not beat it -> plateaued. Taking
    // the last (90) instead would wrongly report no plateau.
    func testPlateauedExercisesUsesMaxWithinACompletion() {
        let completions: [[ExerciseBest]] = [
            [(exerciseId: "bench", bestSet1RM: 105, bestW: 105, bestR: 1, completionIndex: 0),
             (exerciseId: "bench", bestSet1RM: 90, bestW: 90, bestR: 1, completionIndex: 0)],
            [(exerciseId: "bench", bestSet1RM: 95, bestW: 95, bestR: 1, completionIndex: 1)],
            [(exerciseId: "bench", bestSet1RM: 95, bestW: 95, bestR: 1, completionIndex: 2)],
            [(exerciseId: "bench", bestSet1RM: 95, bestW: 95, bestR: 1, completionIndex: 3)],
            [(exerciseId: "bench", bestSet1RM: 95, bestW: 95, bestR: 1, completionIndex: 4)],
        ]
        let result = plateauedExercises(completions: completions)
        XCTAssertEqual(result, PlateauResult(plateaued: ["bench"], buildingData: []))
    }

    func testPlateauedExercisesEmptyAndTooFewCompletions() {
        XCTAssertEqual(plateauedExercises(completions: []), PlateauResult(plateaued: [], buildingData: []))
        let few: [[ExerciseBest]] = [
            [(exerciseId: "bench", bestSet1RM: 100, bestW: 100, bestR: 1, completionIndex: 0)],
            [(exerciseId: "bench", bestSet1RM: 100, bestW: 100, bestR: 1, completionIndex: 1)],
            [(exerciseId: "bench", bestSet1RM: 100, bestW: 100, bestR: 1, completionIndex: 2)],
        ]
        XCTAssertEqual(plateauedExercises(completions: few), PlateauResult(plateaued: [], buildingData: ["bench"]))
    }
}

// MARK: - Cycle logic

final class CycleLogicTests: XCTestCase {

    // 28-day cycle, last period start Sun Nov 1 2026. Ovulation day
    // = 28 - 14 = 14, ovulation window days 13-15, follicular 6-12.
    // Day 1 = Nov 1, day 2 = Nov 2, day 10 = Nov 10, day 13 = Nov 13,
    // day 14 = Nov 14, day 20 = Nov 20.
    func testPhaseForCycleTwentyEightDayCycle() throws {
        let start = try makeTestDate(year: 2026, month: 11, day: 1)
        let day1 = try XCTUnwrap(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: 28, today: start))
        XCTAssertEqual(day1.phase, .period)
        XCTAssertEqual(day1.cycleDay, 1)
        let day2 = try XCTUnwrap(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: 28, today: try makeTestDate(year: 2026, month: 11, day: 2)))
        XCTAssertEqual(day2.phase, .period)
        XCTAssertEqual(day2.cycleDay, 2)
        let day10 = try XCTUnwrap(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: 28, today: try makeTestDate(year: 2026, month: 11, day: 10)))
        XCTAssertEqual(day10.phase, .follicular)
        XCTAssertEqual(day10.cycleDay, 10)
        let day13 = try XCTUnwrap(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: 28, today: try makeTestDate(year: 2026, month: 11, day: 13)))
        XCTAssertEqual(day13.phase, .ovulation)
        let day14 = try XCTUnwrap(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: 28, today: try makeTestDate(year: 2026, month: 11, day: 14)))
        XCTAssertEqual(day14.phase, .ovulation)
        XCTAssertEqual(day14.cycleDay, 14)
        let day20 = try XCTUnwrap(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: 28, today: try makeTestDate(year: 2026, month: 11, day: 20)))
        XCTAssertEqual(day20.phase, .luteal)
        XCTAssertEqual(day20.cycleDay, 20)
    }

    // No average length: the 28-day default applies (day 2 -> period).
    // A cycle day beyond the average length stays luteal. Today
    // before the start, and a non-positive length, return nil.
    func testPhaseForCycleDefaultsAndNilCases() throws {
        let start = try makeTestDate(year: 2026, month: 11, day: 1)
        let defaulted = try XCTUnwrap(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: nil, today: try makeTestDate(year: 2026, month: 11, day: 2)))
        XCTAssertEqual(defaulted.phase, .period)
        let beyond = try XCTUnwrap(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: 28, today: try makeTestDate(year: 2026, month: 11, day: 30)))
        XCTAssertEqual(beyond.phase, .luteal)
        XCTAssertEqual(beyond.cycleDay, 30)
        XCTAssertNil(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: 28, today: try makeTestDate(year: 2026, month: 10, day: 31)))
        XCTAssertNil(phaseForCycle(lastPeriodStart: start, averageCycleLengthDays: 0, today: try makeTestDate(year: 2026, month: 11, day: 2)))
    }

    // Prediction: starts Oct 4 and Nov 1 2026 are 28 days apart, so
    // the next start is Nov 1 + 28 = Nov 29. Order of input does not
    // matter. One start (or none) returns nil.
    func testPredictedNextStart() throws {
        let first = try makeTestDate(year: 2026, month: 10, day: 4)
        let second = try makeTestDate(year: 2026, month: 11, day: 1)
        let expected = try makeTestDate(year: 2026, month: 11, day: 29)
        XCTAssertEqual(try XCTUnwrap(predictedNextStart(starts: [first, second])), expected)
        XCTAssertEqual(try XCTUnwrap(predictedNextStart(starts: [second, first])), expected)
        XCTAssertNil(predictedNextStart(starts: [first]))
        XCTAssertNil(predictedNextStart(starts: []))
    }

    // Irregular intervals average: Oct 1 -> Oct 29 = 28 days,
    // Oct 29 -> Nov 28 = 30 days; average 29 days; Nov 28 + 29 = Dec 27.
    func testPredictedNextStartAveragesIntervals() throws {
        let starts = [
            try makeTestDate(year: 2026, month: 10, day: 1),
            try makeTestDate(year: 2026, month: 10, day: 29),
            try makeTestDate(year: 2026, month: 11, day: 28),
        ]
        let expected = try makeTestDate(year: 2026, month: 12, day: 27)
        XCTAssertEqual(try XCTUnwrap(predictedNextStart(starts: starts)), expected)
    }

    // Patch 376: female-only gate. Available only for female;
    // active only when available AND opted in, so a stored
    // enabled flag on a male/unset profile reads as off.
    func testCycleTrackingFemaleOnlyGate() {
        XCTAssertTrue(cycleTrackingAvailable(sex: .female))
        XCTAssertFalse(cycleTrackingAvailable(sex: .male))
        XCTAssertFalse(cycleTrackingAvailable(sex: nil))
        XCTAssertTrue(cycleTrackingActive(sex: .female, enabled: true))
        XCTAssertFalse(cycleTrackingActive(sex: .female, enabled: false))
        XCTAssertFalse(cycleTrackingActive(sex: .male, enabled: true))
        XCTAssertFalse(cycleTrackingActive(sex: nil, enabled: true))
        XCTAssertEqual(cyclePhaseName(.luteal), "Luteal phase")
        XCTAssertNotNil(cycleScaleContextNote(.luteal))
        XCTAssertNotNil(cycleScaleContextNote(.period))
        XCTAssertNil(cycleScaleContextNote(.follicular))
        XCTAssertNil(cycleScaleContextNote(.ovulation))
    }

    // Period days are offsets 0-4 from a logged start: Nov 1-5 true,
    // Nov 6 false, Oct 31 (before the start) false. The predicted
    // window is NOT counted: Nov 29-30 (around the predicted Nov 29
    // start from Oct 4 / Nov 1) are false under the logged-only rule.
    func testIsPeriodDayLoggedStartsOnly() throws {
        let start = try makeTestDate(year: 2026, month: 11, day: 1)
        XCTAssertTrue(isPeriodDay(date: try makeTestDate(year: 2026, month: 11, day: 3), starts: [start], averageLength: 28))
        XCTAssertTrue(isPeriodDay(date: try makeTestDate(year: 2026, month: 11, day: 5), starts: [start], averageLength: 28))
        XCTAssertFalse(isPeriodDay(date: try makeTestDate(year: 2026, month: 11, day: 6), starts: [start], averageLength: 28))
        XCTAssertFalse(isPeriodDay(date: try makeTestDate(year: 2026, month: 10, day: 31), starts: [start], averageLength: 28))
        let starts = [try makeTestDate(year: 2026, month: 10, day: 4), start]
        XCTAssertFalse(isPeriodDay(date: try makeTestDate(year: 2026, month: 11, day: 29), starts: starts, averageLength: 28))
        XCTAssertFalse(isPeriodDay(date: try makeTestDate(year: 2026, month: 11, day: 30), starts: starts, averageLength: 28))
    }
}

// MARK: - DEXA logic

final class DEXALogicTests: XCTestCase {

    // Nov 28 -> Dec 19 2026 = 21 days.
    func testDaysUntil() throws {
        let from = try makeTestDate(year: 2026, month: 11, day: 28)
        let to = try makeTestDate(year: 2026, month: 12, day: 19)
        XCTAssertEqual(daysUntil(from: from, to: to), 21)
    }

    func testDaysUntilSameDayAndPast() throws {
        let day = try makeTestDate(year: 2026, month: 11, day: 28)
        XCTAssertEqual(daysUntil(from: day, to: day), 0)
        let to = try makeTestDate(year: 2026, month: 12, day: 19)
        XCTAssertEqual(daysUntil(from: to, to: day), -21)
    }

    // Across US spring-forward 2027 (Mar 14 is a 23-hour day):
    // Mar 13 -> Mar 15 is still 2 calendar days.
    func testDaysUntilAcrossSpringForward() throws {
        let from = try makeTestDate(year: 2027, month: 3, day: 13)
        let to = try makeTestDate(year: 2027, month: 3, day: 15)
        XCTAssertEqual(daysUntil(from: from, to: to), 2)
    }
}

// MARK: - Rep ranges (broad consensus) and mesocycle extension

final class RepRangeTests: XCTestCase {

    private func entry(id: String, name: String, group: String, equipment: String, muscles: [String] = []) -> ExerciseEntry {
        ExerciseEntry(
            id: id, name: name, group: group, primaryMuscles: muscles,
            secondaryMuscles: [], equipment: equipment, instructions: [],
            repRange: nil
        )
    }

    // Broad consensus: hypertrophy similar across ~5-30 reps near
    // failure; 6-12 is the practical sweet spot. Defaults below are
    // coaching consensus by exercise type, not per-exercise trials.
    func testDefaultRepRangeBarbellCompound() {
        let range = defaultRepRange(for: entry(id: "bench-press-barbell", name: "Barbell Bench Press", group: "CHEST", equipment: "Barbell"))
        XCTAssertEqual(range, 6...10)
    }

    func testDefaultRepRangeDeadliftLower() {
        let range = defaultRepRange(for: entry(id: "conventional-barbell-deadlift", name: "Conventional Barbell Deadlift", group: "BACK", equipment: "Barbell"))
        XCTAssertEqual(range, 4...6)
    }

    func testDefaultRepRangeIsolationHigher() {
        let range = defaultRepRange(for: entry(id: "barbell-curl", name: "Barbell Curl", group: "BICEPS", equipment: "Barbell"))
        XCTAssertEqual(range, 10...15)
    }

    func testDefaultRepRangeRaisesAndFlyes() {
        let range = defaultRepRange(for: entry(id: "dumbbell-lateral-raise", name: "Dumbbell Lateral Raise", group: "SHOULDERS", equipment: "Dumbbell"))
        XCTAssertEqual(range, 12...20)
    }

    func testDefaultRepRangeMachineCompound() {
        let range = defaultRepRange(for: entry(id: "leg-press-45-degree-standard-foot-placement-machine", name: "Leg Press", group: "QUADRICEPS", equipment: "Machine"))
        XCTAssertEqual(range, 8...15)
    }

    func testDefaultRepRangeNilForCardioAndTimedHolds() {
        XCTAssertNil(defaultRepRange(for: entry(id: "treadmill-run", name: "Treadmill Run", group: "CARDIO", equipment: "Machine")))
        XCTAssertNil(defaultRepRange(for: entry(id: "plank", name: "Plank", group: "ABS / CORE", equipment: "Bodyweight")))
    }

    func testPhaseExtraDeloadWeeksExtendsDeload() throws {
        let start = try makeTestDate(year: 2026, month: 11, day: 2)
        // 5 hard weeks from Mon Nov 2: weeks 1-4 build, week 5
        // (Nov 30-Dec 6) peak, week 6 (Dec 7-13) deload, week 7
        // cycle 2 build 1 without an extension (Patch 357).
        let deloadDay = try makeTestDate(year: 2026, month: 12, day: 10)
        let afterDay = try makeTestDate(year: 2026, month: 12, day: 17)
        XCTAssertEqual(phase(startDate: start, today: deloadDay, hardWeeks: 5), .deload)
        // Patch 357: without an extension Dec 17 is cycle 2
        // week 1; with one it is still cycle 1's deload.
        XCTAssertEqual(phase(startDate: start, today: afterDay, hardWeeks: 5), .build(week: 1))
        XCTAssertEqual(phase(startDate: start, today: afterDay, hardWeeks: 5, extraDeloadWeeks: 1), .deload)
    }

    // Patch 357 (user Dec 20, 2026): the cycle resets after
    // the deload. His dates: start Sat Nov 7 2026, 5 hard +
    // 1 deload — hard ends Dec 11, deload ends Dec 18, so
    // Dec 19 is cycle 2 week 1 and Dec 20 still is. Cycle 2
    // hard ends Jan 22 2027, its deload ends Jan 29, and
    // Jan 30 opens cycle 3. An old fatigue extension does
    // not stretch cycle 2.
    func testCycleResetsAfterDeload() throws {
        let start = try makeTestDate(year: 2026, month: 11, day: 7)
        let dec18 = try makeTestDate(year: 2026, month: 12, day: 18)
        let dec19 = try makeTestDate(year: 2026, month: 12, day: 19)
        let dec20 = try makeTestDate(year: 2026, month: 12, day: 20)
        XCTAssertEqual(phase(startDate: start, today: dec18, hardWeeks: 5), .deload)
        XCTAssertEqual(phase(startDate: start, today: dec19, hardWeeks: 5), .build(week: 1))
        XCTAssertEqual(phase(startDate: start, today: dec20, hardWeeks: 5), .build(week: 1))
        XCTAssertEqual(
            mesocycleCyclePosition(startDate: start, today: dec20, hardWeeks: 5),
            MesocycleCyclePosition(cycleNumber: 2, weekIndex: 0, extraDeloadWeeks: 0))
        // Day-key compares: helpers return start-of-day,
        // makeTestDate is noon.
        XCTAssertEqual(
            mesocycleCurrentCycleStartDate(startDate: start, today: dec20, hardWeeks: 5)
                .map(mesocycleCheckInDayKey(for:)), "2026-12-19")
        XCTAssertEqual(
            mesocycleHardTrainingEndDate(startDate: start, hardWeeks: 5, today: dec20)
                .map(mesocycleCheckInDayKey(for:)), "2027-01-22")
        XCTAssertEqual(
            mesocycleDeloadEndDate(startDate: start, hardWeeks: 5, today: dec20)
                .map(mesocycleCheckInDayKey(for:)), "2027-01-29")
        let jan30 = try makeTestDate(year: 2027, month: 1, day: 30)
        XCTAssertEqual(phase(startDate: start, today: jan30, hardWeeks: 5), .build(week: 1))
        XCTAssertEqual(
            mesocycleCyclePosition(startDate: start, today: jan30, hardWeeks: 5)?.cycleNumber, 3)
        // Extension on cycle 1 pushes the reset one week and
        // then drops out: Dec 19-25 extended deload, Dec 26
        // cycle 2 week 1, and cycle 2's deload is one week.
        let dec26 = try makeTestDate(year: 2026, month: 12, day: 26)
        XCTAssertEqual(phase(startDate: start, today: dec20, hardWeeks: 5, extraDeloadWeeks: 1), .deload)
        XCTAssertEqual(phase(startDate: start, today: dec26, hardWeeks: 5, extraDeloadWeeks: 1), .build(week: 1))
        XCTAssertEqual(
            mesocycleDeloadEndDate(startDate: start, hardWeeks: 5, extraDeloadWeeks: 1, today: dec26)
                .map(mesocycleCheckInDayKey(for:)), "2027-02-05")
        // Prestart stays off / first-cycle dates.
        let nov6 = try makeTestDate(year: 2026, month: 11, day: 6)
        XCTAssertEqual(phase(startDate: start, today: nov6, hardWeeks: 5), .off)
        XCTAssertEqual(
            mesocycleDeloadEndDate(startDate: start, hardWeeks: 5, today: nov6)
                .map(mesocycleCheckInDayKey(for:)), "2026-12-18")
    }

    /// Patch 384: Settings shows/edits the CURRENT cycle's
    /// start. Moving it shifts the stored anchor by the same
    /// delta, preserving cycle number and week position.
    func testMesocycleCurrentCycleStartEdit() throws {
        let anchor = try makeTestDate(year: 2026, month: 11, day: 7)
        let dec20 = try makeTestDate(year: 2026, month: 12, day: 20)
        // Cycle 2 began Dec 19 on its own; moving the current
        // start to Dec 20 shifts the anchor to Nov 8 and the
        // position stays cycle 2, week 1.
        let shifted = mesocycleStoredStartDate(
            forCurrentCycleStart: dec20, storedStartDate: anchor,
            today: dec20, hardWeeks: 5)
        XCTAssertEqual(mesocycleCheckInDayKey(for: shifted), "2026-11-08")
        XCTAssertEqual(
            mesocycleCyclePosition(startDate: shifted, today: dec20, hardWeeks: 5),
            MesocycleCyclePosition(cycleNumber: 2, weekIndex: 0, extraDeloadWeeks: 0))
        XCTAssertEqual(
            mesocycleCurrentCycleStartDate(startDate: shifted, today: dec20, hardWeeks: 5)
                .map(mesocycleCheckInDayKey(for:)), "2026-12-20")
        // No stored anchor: the picked date is the anchor.
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: mesocycleStoredStartDate(
                forCurrentCycleStart: dec20, storedStartDate: nil,
                today: dec20, hardWeeks: 5)),
            "2026-12-20")
        // Prestart: current == stored, edit writes the pick.
        let jan10 = try makeTestDate(year: 2027, month: 1, day: 10)
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: mesocycleStoredStartDate(
                forCurrentCycleStart: jan10, storedStartDate: anchor,
                today: try makeTestDate(year: 2026, month: 11, day: 6),
                hardWeeks: 5)),
            "2027-01-10")
    }

    /// Patch 574 (Michael, Dec 27, 2026): cycle anchored
    /// Sunday Dec 20 under a Monday week start read
    /// "Week 2 of 5" on Sunday Dec 27, his rest day, with
    /// Mon–Sat complete and Week 2 not begun. The anchor
    /// aligns forward to Monday Dec 21, so Dec 27 is still
    /// Week 1 and Week 2 starts Monday Dec 28. An aligned
    /// date is itself; a Sunday week start aligns to the
    /// next Sunday.
    func testMesocycleAnchorAlignsToWeekStart() throws {
        let dec20 = try makeTestDate(year: 2026, month: 12, day: 20)
        let dec21 = try makeTestDate(year: 2026, month: 12, day: 21)
        let dec27 = try makeTestDate(year: 2026, month: 12, day: 27)
        let dec28 = try makeTestDate(year: 2026, month: 12, day: 28)
        let aligned = mesocycleAlignedStartDate(dec20, weekStart: .monday)
        XCTAssertEqual(mesocycleCheckInDayKey(for: aligned), "2026-12-21")
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: mesocycleAlignedStartDate(dec21, weekStart: .monday)),
            "2026-12-21")
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: mesocycleAlignedStartDate(dec21, weekStart: .sunday)),
            "2026-12-27")
        XCTAssertEqual(phase(startDate: aligned, today: dec27, hardWeeks: 5), .build(week: 1))
        XCTAssertEqual(phase(startDate: aligned, today: dec28, hardWeeks: 5), .build(week: 2))
        // Hard training now ends Sunday Jan 24, deload
        // Jan 25–31, next cycle Monday Feb 1.
        XCTAssertEqual(
            mesocycleHardTrainingEndDate(startDate: aligned, hardWeeks: 5, today: dec27)
                .map(mesocycleCheckInDayKey(for:)), "2027-01-24")
        XCTAssertEqual(
            mesocycleDeloadEndDate(startDate: aligned, hardWeeks: 5, today: dec27)
                .map(mesocycleCheckInDayKey(for:)), "2027-01-31")
    }
    /// Patch 723: history mesocycle week label. Anchor
    /// Mon Dec 21, 2026, 5 hard + 1 deload, ramp on:
    /// Dec 24 = Ramp Week 1; the preceding cycle's
    /// deload (Dec 14-20) labels Dec 16/18 only when
    /// previous-cycle derivation is allowed; older than
    /// one cycle back and future dates stay unlabelled.
    func testMesocycleWeekLabelPatch723() throws {
        let anchor = try makeTestDate(year: 2026, month: 12, day: 21)
        let today = try makeTestDate(year: 2027, month: 1, day: 1)
        func label(_ y: Int, _ m: Int, _ d: Int, previous: Bool = false, ramp: Bool = true) throws -> String? {
            mesocycleWeekLabel(
                on: try makeTestDate(year: y, month: m, day: d),
                startDate: anchor, hardWeeks: 5, rampEnabled: ramp,
                weekStart: .monday, allowPreviousCycle: previous, today: today)
        }
        XCTAssertEqual(try label(2026, 12, 24), "Ramp Week 1")
        XCTAssertEqual(try label(2026, 12, 28), "Ramp Week 2")
        XCTAssertEqual(try label(2026, 12, 24, ramp: false), "Week 1")
        XCTAssertNil(try label(2026, 12, 18))
        XCTAssertEqual(try label(2026, 12, 18, previous: true), "Deload")
        XCTAssertEqual(try label(2026, 12, 16, previous: true), "Deload")
        XCTAssertEqual(try label(2026, 12, 7, previous: true), "Peak Week")
        XCTAssertNil(try label(2026, 11, 8, previous: true))
        XCTAssertNil(try label(2027, 1, 2, previous: true))
    }
    /// Patch 675 (P0): bring deload forward works on
    /// every weekday. The old anchor (hard weeks before
    /// today) sat mid-week and the Patch 574 aligner
    /// snapped it forward, leaving today in peak 6 of 7
    /// days. The deload now takes over the current
    /// schedule week: today is deload Mon–Sun under a
    /// Monday start and Sun–Sat under a Sunday start,
    /// the anchor is already aligned (aligner no-op),
    /// and week 1 of the next cycle begins on the next
    /// week-start day.
    func testBringDeloadForwardEveryWeekday() throws {
        // Monday start: week of Mon Dec 28, 2026.
        let mondayWeek = try makeTestDate(year: 2026, month: 12, day: 28)
        for offset in 0..<7 {
            let today = try addingDays(mondayWeek, offset)
            let anchor = mesocycleBringDeloadForwardStartDate(
                today: today, hardWeeks: 5, weekStart: .monday)
            XCTAssertEqual(mesocycleCheckInDayKey(for: anchor), "2026-11-23")
            XCTAssertEqual(
                mesocycleCheckInDayKey(for: mesocycleAlignedStartDate(anchor, weekStart: .monday)),
                "2026-11-23")
            XCTAssertEqual(phase(startDate: anchor, today: today, hardWeeks: 5), .deload)
            XCTAssertEqual(
                phase(startDate: anchor, today: try makeTestDate(year: 2027, month: 1, day: 3), hardWeeks: 5),
                .deload)
            XCTAssertEqual(
                phase(startDate: anchor, today: try makeTestDate(year: 2027, month: 1, day: 4), hardWeeks: 5),
                .build(week: 1))
        }
        // Sunday start: week of Sun Dec 27, 2026.
        let sundayWeek = try makeTestDate(year: 2026, month: 12, day: 27)
        for offset in 0..<7 {
            let today = try addingDays(sundayWeek, offset)
            let anchor = mesocycleBringDeloadForwardStartDate(
                today: today, hardWeeks: 5, weekStart: .sunday)
            XCTAssertEqual(mesocycleCheckInDayKey(for: anchor), "2026-11-22")
            XCTAssertEqual(
                mesocycleCheckInDayKey(for: mesocycleAlignedStartDate(anchor, weekStart: .sunday)),
                "2026-11-22")
            XCTAssertEqual(phase(startDate: anchor, today: today, hardWeeks: 5), .deload)
            XCTAssertEqual(
                phase(startDate: anchor, today: try makeTestDate(year: 2027, month: 1, day: 3), hardWeeks: 5),
                .build(week: 1))
        }
    }

    /// Patch 675 (P0): length edits preserve today's
    /// week/phase by re-anchoring. Anchor Mon Dec 21,
    /// 2026, 5 hard + 1 deload: build weeks Dec 21–
    /// Jan 17, peak Jan 18–24, deload Jan 25–31, cycle
    /// 2 from Feb 1 (its deload Mar 8–14).
    func testLengthEditsPreserveWeekAndPhase() throws {
        let anchor = try makeTestDate(year: 2026, month: 12, day: 21)
        func reanchored(
            today: Date, oldHard: Int, oldDeload: Int, extra: Int,
            newHard: Int, newDeload: Int
        ) -> MesocycleReanchoredSchedule {
            mesocycleReanchoredSchedule(
                startDate: anchor, today: today,
                oldHardWeeks: oldHard, oldDeloadWeeks: oldDeload,
                extraDeloadWeeks: extra,
                newHardWeeks: newHard, newDeloadWeeks: newDeload,
                weekStart: .monday)
        }
        // Build week 2 (Wed Dec 30), hard 5→6: same week,
        // same anchor, peak simply moves a week later.
        let dec30 = try makeTestDate(year: 2026, month: 12, day: 30)
        var schedule = reanchored(
            today: dec30, oldHard: 5, oldDeload: 1, extra: 0, newHard: 6, newDeload: 1)
        XCTAssertEqual(mesocycleCheckInDayKey(for: schedule.startDate), "2026-12-21")
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: dec30, hardWeeks: 6),
            .build(week: 2))
        // Peak (Wed Jan 20), hard 5→6: still peak, not
        // demoted to a build week; deload still follows.
        let jan20 = try makeTestDate(year: 2027, month: 1, day: 20)
        schedule = reanchored(
            today: jan20, oldHard: 5, oldDeload: 1, extra: 0, newHard: 6, newDeload: 1)
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: jan20, hardWeeks: 6), .peak)
        XCTAssertEqual(
            phase(startDate: schedule.startDate,
                  today: try makeTestDate(year: 2027, month: 1, day: 27), hardWeeks: 6),
            .deload)
        // Deload (Wed Jan 27), hard 5→6: deload is not
        // cancelled into peak, and the next cycle still
        // begins Mon Feb 1.
        let jan27 = try makeTestDate(year: 2027, month: 1, day: 27)
        schedule = reanchored(
            today: jan27, oldHard: 5, oldDeload: 1, extra: 0, newHard: 6, newDeload: 1)
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: jan27, hardWeeks: 6), .deload)
        XCTAssertEqual(
            phase(startDate: schedule.startDate,
                  today: try makeTestDate(year: 2027, month: 2, day: 1), hardWeeks: 6),
            .build(week: 1))
        // Lengthen deload 1→2 in cycle 1: still deload,
        // end extends Jan 31 → Feb 7.
        schedule = reanchored(
            today: jan27, oldHard: 5, oldDeload: 1, extra: 0, newHard: 5, newDeload: 2)
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: jan27, hardWeeks: 5, deloadWeeks: 2),
            .deload)
        XCTAssertEqual(
            mesocycleDeloadEndDate(
                startDate: schedule.startDate, hardWeeks: 5, deloadWeeks: 2, today: jan27)
                .map(mesocycleCheckInDayKey(for:)), "2027-02-07")
        // Lengthen deload 1→2 in cycle 2 (Wed Mar 10):
        // the naive length-only write read peak — the
        // deload cancelling itself. Re-anchored, today
        // stays deload and the end extends Mar 14 → 21.
        let mar10 = try makeTestDate(year: 2027, month: 3, day: 10)
        XCTAssertEqual(
            phase(startDate: anchor, today: mar10, hardWeeks: 5, deloadWeeks: 2), .peak)
        schedule = reanchored(
            today: mar10, oldHard: 5, oldDeload: 1, extra: 0, newHard: 5, newDeload: 2)
        XCTAssertEqual(mesocycleCheckInDayKey(for: schedule.startDate), "2027-02-01")
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: mar10, hardWeeks: 5, deloadWeeks: 2),
            .deload)
        XCTAssertEqual(
            mesocycleDeloadEndDate(
                startDate: schedule.startDate, hardWeeks: 5, deloadWeeks: 2, today: mar10)
                .map(mesocycleCheckInDayKey(for:)), "2027-03-21")
        // Lengthen hard 5→6 in cycle 2's deload: same
        // protection, next cycle still begins Mar 15.
        schedule = reanchored(
            today: mar10, oldHard: 5, oldDeload: 1, extra: 0, newHard: 6, newDeload: 1)
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: mar10, hardWeeks: 6), .deload)
        XCTAssertEqual(
            phase(startDate: schedule.startDate,
                  today: try makeTestDate(year: 2027, month: 3, day: 15), hardWeeks: 6),
            .build(week: 1))
        // Build week 4 (Wed Jan 13) shortened 5→3: phase
        // wins over week number — last build week, peak
        // next week, never a jump straight to deload.
        let jan13 = try makeTestDate(year: 2027, month: 1, day: 13)
        schedule = reanchored(
            today: jan13, oldHard: 5, oldDeload: 1, extra: 0, newHard: 3, newDeload: 1)
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: jan13, hardWeeks: 3),
            .build(week: 2))
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: jan20, hardWeeks: 3), .peak)
        // Peak shortened 5→4: still peak.
        schedule = reanchored(
            today: jan20, oldHard: 5, oldDeload: 1, extra: 0, newHard: 4, newDeload: 1)
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: jan20, hardWeeks: 4), .peak)
        // Second deload week (Wed Feb 3 of a 2-week
        // deload) shortened 2→1: today stays deload as
        // its final week (one extension week), and the
        // next cycle begins Mon Feb 8 at the new length.
        let feb3 = try makeTestDate(year: 2027, month: 2, day: 3)
        schedule = reanchored(
            today: feb3, oldHard: 5, oldDeload: 2, extra: 0, newHard: 5, newDeload: 1)
        XCTAssertEqual(schedule.extraDeloadWeeks, 1)
        XCTAssertEqual(
            phase(startDate: schedule.startDate, today: feb3, hardWeeks: 5,
                  deloadWeeks: 1, extraDeloadWeeks: schedule.extraDeloadWeeks),
            .deload)
        XCTAssertEqual(
            phase(startDate: schedule.startDate,
                  today: try makeTestDate(year: 2027, month: 2, day: 8), hardWeeks: 5,
                  deloadWeeks: 1, extraDeloadWeeks: schedule.extraDeloadWeeks),
            .build(week: 1))
        // Prestart: the future anchor is untouched and
        // today stays off; the new length governs the
        // cycle when it begins.
        let jan4 = try makeTestDate(year: 2027, month: 1, day: 4)
        let prestart = mesocycleReanchoredSchedule(
            startDate: jan4, today: dec30,
            oldHardWeeks: 5, oldDeloadWeeks: 1, extraDeloadWeeks: 0,
            newHardWeeks: 6, newDeloadWeeks: 2, weekStart: .monday)
        XCTAssertEqual(mesocycleCheckInDayKey(for: prestart.startDate), "2027-01-04")
        XCTAssertEqual(
            phase(startDate: prestart.startDate, today: dec30, hardWeeks: 6, deloadWeeks: 2),
            .off)
    }

    /// Patch 675 (P0): a week-start change preserves
    /// today's week/phase on every weekday, in both
    /// directions. Monday anchor Dec 21, 2026 has its
    /// deload week Mon Jan 25–Sun Jan 31; Sunday anchor
    /// Dec 20, 2026 has its deload Sun Jan 24–Sat
    /// Jan 30. Snapping the old anchor forward used to
    /// drop today up to a week.
    func testWeekStartEditPreservesWeekAndPhaseEveryWeekday() throws {
        let mondayAnchor = try makeTestDate(year: 2026, month: 12, day: 21)
        let deloadMonday = try makeTestDate(year: 2027, month: 1, day: 25)
        for offset in 0..<7 {
            let today = try addingDays(deloadMonday, offset)
            let schedule = mesocycleReanchoredSchedule(
                startDate: mondayAnchor, today: today,
                oldHardWeeks: 5, oldDeloadWeeks: 1, extraDeloadWeeks: 0,
                newHardWeeks: 5, newDeloadWeeks: 1, weekStart: .sunday)
            XCTAssertEqual(
                mesocycleCyclePosition(
                    startDate: schedule.startDate, today: today, hardWeeks: 5)?.weekIndex, 5)
            XCTAssertEqual(
                phase(startDate: schedule.startDate, today: today, hardWeeks: 5), .deload)
            XCTAssertEqual(
                mesocycleCheckInDayKey(
                    for: mesocycleAlignedStartDate(schedule.startDate, weekStart: .sunday)),
                mesocycleCheckInDayKey(for: schedule.startDate))
        }
        let sundayAnchor = try makeTestDate(year: 2026, month: 12, day: 20)
        let deloadSunday = try makeTestDate(year: 2027, month: 1, day: 24)
        for offset in 0..<7 {
            let today = try addingDays(deloadSunday, offset)
            let schedule = mesocycleReanchoredSchedule(
                startDate: sundayAnchor, today: today,
                oldHardWeeks: 5, oldDeloadWeeks: 1, extraDeloadWeeks: 0,
                newHardWeeks: 5, newDeloadWeeks: 1, weekStart: .monday)
            XCTAssertEqual(
                mesocycleCyclePosition(
                    startDate: schedule.startDate, today: today, hardWeeks: 5)?.weekIndex, 5)
            XCTAssertEqual(
                phase(startDate: schedule.startDate, today: today, hardWeeks: 5), .deload)
            XCTAssertEqual(
                mesocycleCheckInDayKey(
                    for: mesocycleAlignedStartDate(schedule.startDate, weekStart: .monday)),
                mesocycleCheckInDayKey(for: schedule.startDate))
        }
        // Build week too: Wed Dec 30 is build week 2
        // under both week starts.
        let dec30 = try makeTestDate(year: 2026, month: 12, day: 30)
        let buildSchedule = mesocycleReanchoredSchedule(
            startDate: mondayAnchor, today: dec30,
            oldHardWeeks: 5, oldDeloadWeeks: 1, extraDeloadWeeks: 0,
            newHardWeeks: 5, newDeloadWeeks: 1, weekStart: .sunday)
        XCTAssertEqual(mesocycleCheckInDayKey(for: buildSchedule.startDate), "2026-12-20")
        XCTAssertEqual(
            phase(startDate: buildSchedule.startDate, today: dec30, hardWeeks: 5),
            .build(week: 2))
    }

    /// Patch 675: the start picker is an explicit,
    /// constrained reset — week 1 begins on the
    /// week-start day of the picked week, and the
    /// picker cannot select a future date (which would
    /// silently prestart the cycle), except a start
    /// already scheduled in the future stays selectable
    /// so the displayed value is inside its own range.
    func testStartPickerResetAndRange() throws {
        let dec30 = try makeTestDate(year: 2026, month: 12, day: 30)
        let reset = mesocycleResetStartDate(pickedDate: dec30, weekStart: .monday)
        XCTAssertEqual(mesocycleCheckInDayKey(for: reset), "2026-12-28")
        XCTAssertEqual(phase(startDate: reset, today: dec30, hardWeeks: 5), .build(week: 1))
        // Picking the Sunday of the same week resets to
        // the same Monday, not the next one.
        let jan3 = try makeTestDate(year: 2027, month: 1, day: 3)
        XCTAssertEqual(
            mesocycleCheckInDayKey(
                for: mesocycleResetStartDate(pickedDate: jan3, weekStart: .monday)),
            "2026-12-28")
        let dec21 = try makeTestDate(year: 2026, month: 12, day: 21)
        let range = mesocycleStartPickerRange(today: dec30, currentCycleStart: dec21)
        XCTAssertEqual(mesocycleCheckInDayKey(for: range.upperBound), "2026-12-30")
        let jan4 = try makeTestDate(year: 2027, month: 1, day: 4)
        let prestartRange = mesocycleStartPickerRange(today: dec30, currentCycleStart: jan4)
        XCTAssertEqual(
            mesocycleCheckInDayKey(for: prestartRange.upperBound), "2027-01-04")
    }

}

// MARK: - Program generation

final class ProgramGenerationTests: XCTestCase {

    func testSplitOptionsFirstIsRecommended() {
        let options = splitOptions(daysPerWeek: 3, workoutType: .noPreference)
        XCTAssertFalse(options.isEmpty)
        XCTAssertTrue(options[0].recommended)
        XCTAssertEqual(options[0].id, "fb3")
    }

    func testGenerateProgramSevenDaysWithTrainingAndRest() {
        // PATCH24: daysPerWeek is derived from availableWeekdays
        // (the stale init value is ignored) — 6 available days
        // means 6 training days, 1 rest day.
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3, 4, 5, 6, 7],
            daysPerWeek: 3,
            prioritize: .balanced,
            emphasis: .balanced,
            workoutType: .noPreference,
            splitId: "fb3",
            gymType: .fullGym,
            customEquipmentTags: [],
            injuries: []
        )
        let split = splitOptions(daysPerWeek: 6, workoutType: .noPreference)[0]
        let generation = generateProgram(answers: answers, entries: [], split: split)
        XCTAssertEqual(generation.name, "Beginner Phase 1: 6-Day Push/Pull/Legs")
        XCTAssertEqual(generation.days.count, 7)
        XCTAssertEqual(generation.days.filter { !$0.isRest }.count, 6)
        XCTAssertEqual(generation.days.filter { $0.isRest }.count, 1)
    }

    func testBlankProgramIsAllRest() {
        let days = blankProgram()
        XCTAssertEqual(days.count, 7)
        XCTAssertTrue(days.allSatisfy { $0.isRest })
    }
}

// MARK: - Combined 30-day end-to-end (Patch 22)

final class CombinedEndToEndTests: XCTestCase {

    // 30 consecutive days, Fri Oct 30 - Sat Nov 28 2026, one weigh-in
    // per day falling 0.1 lb/day from 150.0 (Oct 30) to 147.1
    // (Nov 28), 300 kcal cardio every day, every day logged.
    // Hand-computed, chaining only existing Logic functions:
    // - Rolling 7-day median ending Nov 28 (Nov 22-28: 147.7 down
    //   to 147.1): median 147.4.
    // - Monday-start weekly medians: Oct 26 week (Oct 30-31:
    //   150.0, 149.9) 149.9; Nov 2 week 149.4; Nov 9 week 148.7;
    //   Nov 16 week 148.0; Nov 23 week (Nov 23-28: 147.6 down to
    //   147.1) 147.35. Last two weeks are adjacent (starts 7 days
    //   apart), rate = 147.35 - 148.0 = -0.65 vs target -1.0:
    //   0.35 from target, beyond the 0.2 tolerance, and slower
    //   than target -> decreaseCalories.
    // - Weight confidence, 30-day window: coverage 30/30 -> 40;
    //   longest gap 1 -> 20; recency 0 -> 20; MAD vs trailing-7
    //   trend is 0.3 (each day sits 0.3 above its trailing-7 mean
    //   once 7 days exist; earlier deviations 0, 0.05, 0.1, 0.15,
    //   0.2, 0.25; median of the 30 deviations is 0.3) -> 20.
    //   Score 100, High, 7 segments, gap 1, recency 0.
    // - Streaks over all 30 logged days: current 30, best 30.
    // - TDEE: measured 300/day over the trailing 28 days; BMR for
    //   male 30y / 73 in / 150 lb = 1694.26, picker 1.55 ->
    //   2626.11; blend = 1694.26 + 465.93 + 150 = 2310.19.
    func testThirtyDayCombinedEndToEnd() throws {
        let start = try makeTestDate(year: 2026, month: 10, day: 30)
        let end = try makeTestDate(year: 2026, month: 11, day: 28)
        var weighIns: [(date: Date, weightLbs: Double)] = []
        var cardio: [Date: Double] = [:]
        var logged: Set<Date> = []
        for offset in 0..<30 {
            let day = try addingDays(start, offset)
            weighIns.append((date: day, weightLbs: 150.0 - 0.1 * Double(offset)))
            cardio[day] = 300
            logged.insert(day)
        }

        let rolling = try XCTUnwrap(rollingMedian(weighIns: weighIns, endDate: end, days: 7))
        XCTAssertEqual(rolling, 147.4, accuracy: 0.001)

        let weeks = datedWeeklyMedians(weighIns: weighIns, weekStart: .monday)
        XCTAssertEqual(weeks.count, 5)
        XCTAssertEqual(weeks[0].medianLbs, 149.9, accuracy: 0.001)
        XCTAssertEqual(weeks[1].medianLbs, 149.4, accuracy: 0.001)
        XCTAssertEqual(weeks[2].medianLbs, 148.7, accuracy: 0.001)
        XCTAssertEqual(weeks[3].medianLbs, 148.0, accuracy: 0.001)
        XCTAssertEqual(weeks[4].medianLbs, 147.35, accuracy: 0.001)
        XCTAssertTrue(areAdjacentWeeks(weeks[3].weekStart, weeks[4].weekStart))
        let verdict = checkInVerdict(
            lastWeekMedian: weeks[4].medianLbs,
            priorWeekMedian: weeks[3].medianLbs,
            targetRateLbsPerWeek: -1.0)
        XCTAssertEqual(verdict, .decreaseCalories)

        let confidence = weightConfidence(weighIns: weighIns, endDate: end, windowDays: 30)
        XCTAssertEqual(confidence.score, 100, accuracy: 0.001)
        XCTAssertEqual(confidence.band, .high)
        XCTAssertEqual(confidence.segments, 7)
        XCTAssertEqual(confidence.coverage, 1.0, accuracy: 0.001)
        XCTAssertEqual(confidence.longestGapDays, 1)
        XCTAssertEqual(confidence.recencyDays, 0)

        XCTAssertEqual(currentStreak(loggedDays: logged, today: end), 30)
        XCTAssertEqual(bestStreak(loggedDays: logged), 30)

        let measured = try XCTUnwrap(measuredActivityCalories(
            cardioCaloriesByDay: cardio, stepsByDay: [:], weightLbs: 150, endDate: end))
        XCTAssertEqual(measured, 300, accuracy: 0.001)
        let blend = blendedTDEE(bmr: 1694.26, pickerFactor: 1.55, measured: measured)
        XCTAssertEqual(blend.tdee, 2626.11, accuracy: 1) // Patch 374 upward-only
        XCTAssertTrue(blend.usedBlend)
    }

    /// Patch 247: weigh-in entry locks to one decimal digit.
    func testSanitizeWeighInText() {
        XCTAssertEqual(sanitizeWeighInText("146.214"), "146.2")
        XCTAssertEqual(sanitizeWeighInText("146.2"), "146.2")
        XCTAssertEqual(sanitizeWeighInText("146"), "146")
        XCTAssertEqual(sanitizeWeighInText("146."), "146.")
        XCTAssertEqual(sanitizeWeighInText(".5"), "0.5")
        XCTAssertEqual(sanitizeWeighInText("."), "0.")
        XCTAssertEqual(sanitizeWeighInText("1.2.3"), "1.2")
        XCTAssertEqual(sanitizeWeighInText(""), "")
        // Invalid characters pass through so the existing
        // typed-weight error state still fires (F195).
        XCTAssertEqual(sanitizeWeighInText("146,2"), "146,2")
    }

    /// Patch 250: bundled library uses only canonical equipment
    /// tags / muscle names, ids and names unique, Palloff
    /// spelling settled.
    func testCanonicalExerciseVocabulary() {
        let entries = ExerciseLibrary.loadAll()
        // Patch 510: 875 -> 749 listed; Patch 620 revived
        // the lat-focused row pictured, 750 listed
        // (Patch 684: this assertion still said 749 —
        // flagged in Patch 660). The exercises with no
        // character card are removed from the library
        // (every listed row pictured); Low Incline Smith
        // Machine Press merged into the pictured Smith
        // Machine Incline Bench Press, and Patch 684
        // merged Low Incline Barbell Press into the
        // pictured Incline Barbell Bench Press the same
        // way (assertions below). Removed ids still
        // resolve for history.
        XCTAssertEqual(entries.count, 750)
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        XCTAssertEqual(Set(entries.map(\.name)).count, entries.count)
        for entry in entries {
            for tag in entry.equipmentTagList {
                XCTAssertTrue(ExerciseLibrary.canonicalEquipment.contains(tag),
                              "\(entry.id): \(tag)")
            }
            for muscle in entry.primaryMuscles + entry.secondaryMuscles {
                XCTAssertTrue(ExerciseLibrary.canonicalMuscles.contains(muscle),
                              "\(entry.id): \(muscle)")
            }
            XCTAssertFalse(entry.instructions.isEmpty, entry.id)
        }
        XCTAssertTrue(entries.contains { $0.name.hasPrefix("Palloff Press") })
        XCTAssertFalse(entries.contains { $0.name.hasPrefix("Pallof Press") })
        // Patch 498: merged duplicate ids resolve to the
        // canonical entry (history-safe), list once, and the
        // old names still find the exercise in search.
        XCTAssertEqual(
            ExerciseLibrary.entry(forId: "ez-bar-lying-tricep-extension")?.id,
            "skull-crusher-lying-ez-bar-triceps-extension")
        XCTAssertEqual(
            ExerciseLibrary.entry(forId: "side-lying-leg-raise")?.id,
            "side-lying-hip-abduction")
        XCTAssertFalse(entries.contains { $0.id == "ez-bar-lying-tricep-extension" })
        XCTAssertTrue(ExerciseLibrary.search("EZ-Bar Lying Tricep Extension")
            .contains { $0.id == "skull-crusher-lying-ez-bar-triceps-extension" })
        XCTAssertNotNil(ThumbnailMap.artwork(forExerciseId: "ez-bar-lying-tricep-extension"))
        XCTAssertNotNil(ThumbnailMap.artwork(forExerciseId: "pushdown-isometric"))
        // Patch 510: every listed exercise carries character
        // artwork; removed exercises are unlisted and
        // unsearchable but still resolve by id for history,
        // and the merged Low Incline Smith id resolves to
        // the pictured canonical entry and its artwork.
        for entry in entries {
            XCTAssertNotNil(ThumbnailMap.artwork(forExerciseId: entry.id), entry.id)
        }
        XCTAssertFalse(entries.contains { $0.id == "dumbbell-curl" })
        XCTAssertFalse(ExerciseLibrary.search("Dumbbell Curl")
            .contains { $0.id == "dumbbell-curl" })
        XCTAssertEqual(ExerciseLibrary.entry(forId: "dumbbell-curl")?.name,
                       "Dumbbell Curl")
        XCTAssertEqual(
            ExerciseLibrary.entry(forId: "low-incline-smith-machine-press")?.id,
            "smith-machine-incline-bench-press")
        XCTAssertTrue(ExerciseLibrary.search("Low Incline Smith Machine Press")
            .contains { $0.id == "smith-machine-incline-bench-press" })
        XCTAssertNotNil(ThumbnailMap.artwork(
            forExerciseId: "low-incline-smith-machine-press"))
        // Patch 684: Low Incline Barbell Press merged into
        // the pictured Incline Barbell Bench Press (its
        // bench is already ~30 degrees, "keep incline
        // low") — history resolves, the old name still
        // finds it, artwork follows. The dumbbell pair
        // (canonical 30-45 degrees, a real angle variant)
        // and the cable press (no pictured cable
        // counterpart) stay removed-but-resolvable.
        XCTAssertEqual(
            ExerciseLibrary.entry(forId: "low-incline-barbell-press")?.id,
            "incline-barbell-bench-press")
        XCTAssertFalse(entries.contains { $0.id == "low-incline-barbell-press" })
        XCTAssertTrue(ExerciseLibrary.search("Low Incline Barbell Press")
            .contains { $0.id == "incline-barbell-bench-press" })
        XCTAssertNotNil(ThumbnailMap.artwork(
            forExerciseId: "low-incline-barbell-press"))
        XCTAssertEqual(
            ExerciseLibrary.entry(forId: "low-incline-dumbbell-press")?.name,
            "Low Incline Dumbbell Press")
        XCTAssertEqual(
            ExerciseLibrary.entry(forId: "low-incline-cable-press")?.name,
            "Low Incline Cable Press")
    }

    /// Patch 260: swap ranking — progressing same-equipment
    /// candidate beats a stale tier peer; chips explain why;
    /// stalled current flagged; no history = honest flag.
    func testSwapSuggestionsRanking() throws {
        let now = try makeTestDate(year: 2026, month: 12, day: 16)
        func entry(_ id: String, _ name: String, equipment: String) -> ExerciseEntry {
            ExerciseEntry(id: id, name: name, group: "CHEST",
                          primaryMuscles: ["pec major"], secondaryMuscles: [],
                          equipment: equipment, instructions: ["x"],
                          repRange: nil)
        }
        let current = entry("cur", "Current Press", equipment: "Dumbbell, Flat bench")
        let progressing = entry("prog", "Progressing Press", equipment: "Dumbbell, Flat bench")
        let stale = entry("stale", "Stale Press", equipment: "Barbell")
        func session(daysAgo: Int, id: String, weight: Double,
                     feedback: ExerciseFeedback? = nil) -> (date: Date, exercises: [LoggedExercise]) {
            (date: now.addingTimeInterval(-Double(daysAgo) * 86400),
             exercises: [LoggedExercise(exerciseId: id, exerciseName: id,
                         sets: [LoggedSet(weight: weight, reps: 8, isComplete: true)],
                         feedback: feedback)])
        }
        var history: [(date: Date, exercises: [LoggedExercise])] = [
            session(daysAgo: 40, id: "prog", weight: 50),
            session(daysAgo: 7, id: "prog", weight: 60),
            session(daysAgo: 3, id: "prog", weight: 60, feedback: .tooEasy),
            session(daysAgo: 50, id: "stale", weight: 100),
        ]
        // Current: 4 sessions, no improvement -> stalled.
        for days in [49, 35, 21, 7] {
            history.append(session(daysAgo: days, id: "cur", weight: 80))
        }
        let result = swapSuggestions(
            current: current,
            candidates: [(progressing, 0, 0), (stale, 0, 0)],
            history: history, now: now)
        XCTAssertTrue(result.usedHistory)
        XCTAssertTrue(result.currentStalled)
        XCTAssertEqual(result.suggestions.first?.entry.id, "prog")
        XCTAssertTrue(result.suggestions.first?.reasons.contains("Progressing") ?? false)
        XCTAssertTrue(result.suggestions.first?.reasons.contains("Same equipment") ?? false)

        let noHistory = swapSuggestions(
            current: current,
            candidates: [(progressing, 0, 0)],
            history: [], now: now)
        XCTAssertFalse(noHistory.usedHistory)
        XCTAssertFalse(noHistory.currentStalled)
        XCTAssertTrue(noHistory.suggestions.first?.reasons.contains("New to you") ?? false)
    }

    /// Patch 375: equipment/injury profile layer removed
    /// with its Settings page — swap ranking carries no
    /// "Needs …" / "Loads your …" chips and demotes nothing
    /// for kit or injury. Stored-profile parsing stays
    /// (fields/CSV/wizard seeding retained).
    func testSwapSuggestionsNoEquipmentProfile() throws {
        let now = try makeTestDate(year: 2026, month: 12, day: 17)
        func entry(_ id: String, _ name: String, equipment: String) -> ExerciseEntry {
            ExerciseEntry(id: id, name: name, group: "CHEST",
                          primaryMuscles: ["pec major"], secondaryMuscles: [],
                          equipment: equipment, instructions: ["x"],
                          repRange: nil)
        }
        let current = entry("cur", "Current Press", equipment: "Dumbbell, Flat bench")
        let dumbbell = entry("db", "Dumbbell Press", equipment: "Dumbbell, Flat bench")
        let smith = entry("sm", "Smith Press", equipment: "Smith machine")
        let overhead = entry("oh", "Overhead Press", equipment: "Dumbbell")
        let candidates: [(entry: ExerciseEntry, tier: Int, secondaryScore: Int)] =
            [(smith, 0, 0), (overhead, 0, 0), (dumbbell, 0, 0)]

        let plain = swapSuggestions(
            current: current, candidates: candidates, history: [], now: now)
        XCTAssertFalse(plain.suggestions.flatMap(\.reasons)
            .contains { $0.hasPrefix("Needs ") || $0.hasPrefix("Loads ") })
        XCTAssertTrue(plain.suggestions.first?.reasons
            .contains("Same equipment") ?? false)

        // Stored-profile parsing: empty = no profile, the
        // sentinel = bodyweight only, unknown tags dropped.
        XCTAssertNil(equipmentProfileTags(fromRaw: ""))
        XCTAssertEqual(equipmentProfileTags(
            fromRaw: equipmentProfileBodyweightOnlyTag), [])
        XCTAssertEqual(equipmentProfileTags(fromRaw: "dumbbell,bench,bogus"),
                       ["dumbbell", "bench"])
        XCTAssertEqual(equipmentProfileRaw(tags: nil), "")
        XCTAssertEqual(equipmentProfileRaw(tags: []),
                       equipmentProfileBodyweightOnlyTag)
        XCTAssertEqual(injuryParts(fromRaw: "Lower back,Shoulder"),
                       [.back, .shoulder])
        XCTAssertEqual(injuryAreasRaw(parts: [.shoulder, .back]),
                       "Lower back,Shoulder")
    }

    // Patch 264: sliding-window trendSeries keeps the ±3-day
    // rule (gap excluded, unsorted input maps back to input
    // order, empty/single pass through).
    func testTrendSeriesSlidingWindow() throws {
        let day0 = try makeTestDate(year: 2026, month: 12, day: 1)
        func point(_ offset: Int, _ weight: Double) -> (date: Date, weightLbs: Double) {
            (date: day0.addingTimeInterval(Double(offset) * 86400), weightLbs: weight)
        }
        XCTAssertTrue(trendSeries(points: []).isEmpty)
        XCTAssertEqual(trendSeries(points: [point(0, 150)]), [150])
        // Days 0,1,2 average together; day 10 is outside ±3 of
        // all of them and stands alone.
        let sorted = trendSeries(points: [point(0, 150), point(1, 153), point(2, 156), point(10, 140)])
        XCTAssertEqual(sorted[0], 153, accuracy: 0.001)
        XCTAssertEqual(sorted[1], 153, accuracy: 0.001)
        XCTAssertEqual(sorted[3], 140, accuracy: 0.001)
        let shuffled = trendSeries(points: [point(10, 140), point(2, 156), point(0, 150), point(1, 153)])
        XCTAssertEqual(shuffled[0], 140, accuracy: 0.001)
        XCTAssertEqual(shuffled[1], 153, accuracy: 0.001)
    }

    // Patch 521: one PR definition app-wide — the both-count
    // rule (Michael, Dec 25, 2026). Dates are relative to
    // today so the future-session exclusion cannot age the
    // fixtures out.
    private func prSession(
        daysAgo: Int, exerciseId: String = "bench",
        exerciseName: String = "Bench",
        sets: [(weight: Double, reps: Int)]
    ) -> WorkoutSession {
        WorkoutSession(
            date: Date().addingTimeInterval(-Double(daysAgo) * 86400),
            workoutName: "Push", durationMinutes: 60,
            exercises: [LoggedExercise(
                exerciseId: exerciseId, exerciseName: exerciseName,
                sets: sets.map {
                    LoggedSet(weight: $0.weight, reps: $0.reps, isComplete: true)
                })])
    }

    func testPRBothCountRule() {
        // Prior 100x5. Next day 100x6 (more reps at that
        // weight) AND 105x5 (heavier) are both PRs, counted
        // once for the exercise. A later tie at 105x5 is not
        // a PR, and beating it later still does not take the
        // earlier day's PR away.
        let baseline = prSession(daysAgo: 21, sets: [(100, 5)])
        let both = prSession(daysAgo: 14, sets: [(100, 6), (105, 5)])
        let tie = prSession(daysAgo: 7, sets: [(105, 5), (100, 6)])
        let later = prSession(daysAgo: 1, sets: [(110, 5)])
        let all = [baseline, both, tie, later]
        let counts = analysisPRCounts(sessions: all, allSessions: all)
        XCTAssertEqual(counts[baseline.persistentModelID], 0)
        XCTAssertEqual(counts[both.persistentModelID], 1)
        XCTAssertEqual(counts[tie.persistentModelID], 0)
        XCTAssertEqual(counts[later.persistentModelID], 1)
        for candidate in all {
            XCTAssertEqual(
                counts[candidate.persistentModelID] ?? -1,
                analysisPRsSet(in: candidate, allSessions: all).count)
        }
        // Recent PRs: the lift's most recent PR is the later
        // 110x5; before that day it was the heaviest PR set
        // of the both-count day, 105x5.
        let records = analysisPersonalRecords(sessions: all)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.weight, 110)
        XCTAssertEqual(records.first?.reps, 5)
        let earlierRecords = analysisPersonalRecords(
            sessions: [baseline, both, tie])
        XCTAssertEqual(earlierRecords.first?.weight, 105)
        XCTAssertEqual(earlierRecords.first?.reps, 5)
    }

    func testPRFirstPerformanceBodyweightAndZeroReps() {
        // First-ever performance sets the baseline, not a PR.
        // Pull-ups 8 -> 10 at zero added weight is a PR.
        // A completed 100x0 never earns or establishes one.
        let first = prSession(
            daysAgo: 14, exerciseId: "pull-up",
            exerciseName: "Pull-Up", sets: [(0, 8)])
        let more = prSession(
            daysAgo: 7, exerciseId: "pull-up",
            exerciseName: "Pull-Up", sets: [(0, 10)])
        let zeroReps = prSession(daysAgo: 3, sets: [(100, 0)])
        let firstBench = prSession(daysAgo: 1, sets: [(100, 5)])
        let all = [first, more, zeroReps, firstBench]
        let counts = analysisPRCounts(sessions: all, allSessions: all)
        XCTAssertEqual(counts[first.persistentModelID], 0)
        XCTAssertEqual(counts[more.persistentModelID], 1)
        XCTAssertEqual(counts[zeroReps.persistentModelID], 0)
        XCTAssertEqual(counts[firstBench.persistentModelID], 0)
        let records = analysisPersonalRecords(sessions: all)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.weight, 0)
        XCTAssertEqual(records.first?.reps, 10)
    }

    func testPRMergedHistoryAndSameDay() {
        // Merged ids are one lift: Low Incline Smith history
        // is the bar for Smith Machine Incline Bench Press.
        let merged = prSession(
            daysAgo: 14,
            exerciseId: "low-incline-smith-machine-press",
            exerciseName: "Low Incline Smith Machine Press",
            sets: [(100, 5)])
        let canonical = prSession(
            daysAgo: 7,
            exerciseId: "smith-machine-incline-bench-press",
            exerciseName: "Smith Machine Incline Bench Press",
            sets: [(100, 5)])
        let beat = prSession(
            daysAgo: 1,
            exerciseId: "smith-machine-incline-bench-press",
            exerciseName: "Smith Machine Incline Bench Press",
            sets: [(100, 6)])
        let all = [merged, canonical, beat]
        let counts = analysisPRCounts(sessions: all, allSessions: all)
        XCTAssertEqual(counts[canonical.persistentModelID], 0)
        XCTAssertEqual(counts[beat.persistentModelID], 1)
        XCTAssertEqual(analysisPersonalRecords(sessions: all).count, 1)

        // Same-day sessions are judged against earlier days
        // only (intra-day order is not stored): both can
        // earn, and neither takes the other's PR away.
        let prior = prSession(daysAgo: 7, sets: [(100, 5)])
        let morning = prSession(daysAgo: 1, sets: [(100, 6)])
        let evening = prSession(daysAgo: 1, sets: [(105, 5)])
        let sameDay = [prior, morning, evening]
        let sameDayCounts = analysisPRCounts(
            sessions: sameDay, allSessions: sameDay)
        XCTAssertEqual(sameDayCounts[morning.persistentModelID], 1)
        XCTAssertEqual(sameDayCounts[evening.persistentModelID], 1)
    }

    // Patch 678: one history engine — Philosopher,
    // long-press, Previous, exercise history, and PR read
    // the same entries: canonical id only, duplicate cards
    // merged, future excluded, one date cutoff.
    func testExerciseHistoryEnginePatch678() {
        func session(
            daysAgo: Int, name: String = "Push",
            cards: [[(weight: Double, reps: Int, complete: Bool)]],
            exerciseId: String = "bench",
            exerciseName: String = "Bench"
        ) -> WorkoutSession {
            WorkoutSession(
                date: Date().addingTimeInterval(-Double(daysAgo) * 86400),
                workoutName: name, durationMinutes: 60,
                exercises: cards.map { sets in
                    LoggedExercise(
                        exerciseId: exerciseId,
                        exerciseName: exerciseName,
                        sets: sets.map {
                            LoggedSet(
                                weight: $0.weight, reps: $0.reps,
                                isComplete: $0.complete)
                        })
                })
        }
        let older = session(daysAgo: 14, cards: [[(100, 5, true)]])
        // Duplicate cards in one session read together.
        let duplicateCards = session(
            daysAgo: 7, cards: [[(100, 6, true)], [(105, 5, true)]])
        // A future session is not history yet, however heavy.
        let future = session(daysAgo: -3, cards: [[(200, 5, true)]])
        // Same name, different lift: not this lift's history.
        let namesake = session(
            daysAgo: 1, cards: [[(300, 5, true)]],
            exerciseId: "bench-custom-copy")
        // Nothing ticked: never Previous, never hides older.
        let unticked = session(daysAgo: 0, cards: [[(110, 5, false)]])
        let all = [future, namesake, unticked, duplicateCards, older]
        let entries = exerciseHistoryEntries(
            sessions: all, exerciseId: "bench",
            throughDay: exerciseHistoryCutoffDay(contextDay: Date()))
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[1].logged.sets.count, 2)
        let previous = exercisePreviousEntry(entries)
        XCTAssertEqual(previous?.sessionId,
                       duplicateCards.persistentModelID)
        XCTAssertEqual(previous?.logged.sets.map(\.weight), [100, 105])

        // Cutoff is the earlier of context day and today:
        // a future preview reads through today, a past
        // review through its own day.
        let futureDay = Date().addingTimeInterval(7 * 86400)
        XCTAssertEqual(
            exerciseHistoryCutoffDay(contextDay: futureDay),
            Date().dayStart)
        let pastDay = Date().addingTimeInterval(-10 * 86400)
        XCTAssertEqual(
            exerciseHistoryCutoffDay(contextDay: pastDay),
            pastDay.dayStart)
        let throughPast = exerciseHistoryEntries(
            sessions: all, exerciseId: "bench", throughDay: pastDay)
        XCTAssertEqual(throughPast.count, 1)

        // The reviewed session never counts as its own
        // Previous.
        let excluding = exerciseHistoryEntries(
            sessions: all, exerciseId: "bench",
            throughDay: Date(),
            excludingSessionId: duplicateCards.persistentModelID)
        XCTAssertEqual(
            exercisePreviousEntry(excluding)?.sessionId,
            older.persistentModelID)

        // Same-day duplicate sessions: deterministic order
        // (workout name), so every surface picks the same
        // Previous.
        let morning = session(
            daysAgo: 1, name: "Push", cards: [[(100, 6, true)]])
        let evening = session(
            daysAgo: 1, name: "Push B", cards: [[(105, 5, true)]])
        let sameDay = exerciseHistoryEntries(
            sessions: [evening, morning], exerciseId: "bench",
            throughDay: Date())
        XCTAssertEqual(sameDay.map(\.workoutName), ["Push", "Push B"])
        XCTAssertEqual(
            exercisePreviousEntry(sameDay)?.sessionId,
            evening.persistentModelID)
    }

    // Patch 678: a 0-load set on a loaded exercise neither
    // earns nor establishes a PR (Patch 677's fabricated
    // effort-tick sets), so the first real performance is
    // the baseline — not a PR over a phantom 0 lb bar.
    // Bodyweight at zero added weight still counts.
    func testPRLoadedZeroLoadPatch678() {
        XCTAssertTrue(prRequiresLoad(
            canonicalId: "barbell-bench-press-flat"))
        let fabricated = prSession(
            daysAgo: 21, exerciseId: "barbell-bench-press-flat",
            exerciseName: "Barbell Bench Press (flat)",
            sets: [(0, 10)])
        let firstReal = prSession(
            daysAgo: 14, exerciseId: "barbell-bench-press-flat",
            exerciseName: "Barbell Bench Press (flat)",
            sets: [(100, 5)])
        let beat = prSession(
            daysAgo: 7, exerciseId: "barbell-bench-press-flat",
            exerciseName: "Barbell Bench Press (flat)",
            sets: [(100, 6), (0, 20)])
        let all = [fabricated, firstReal, beat]
        let counts = analysisPRCounts(sessions: all, allSessions: all)
        XCTAssertEqual(counts[fabricated.persistentModelID], 0)
        XCTAssertEqual(counts[firstReal.persistentModelID], 0)
        XCTAssertEqual(counts[beat.persistentModelID], 1)
        // The trophy set is the real 100x6, never the 0x20.
        let trophy = prHistory(sessions: all)
            .trophySetIdBySession[beat.persistentModelID]?[
                "barbell-bench-press-flat"]
        XCTAssertEqual(
            trophy, beat.exercises.first?.sets.first?.id)
    }

    // Patch 684: the Quick Optimizations / Progress
    // Reviews best-set readers on the Patch 678 engine —
    // canonical ids, duplicate cards together, future
    // sessions excluded, 0-load never the best on a
    // loaded lift, bodyweight best is most reps.
    func testExerciseBestSetByExercisePatch684() {
        func session(
            daysAgo: Int, name: String = "Push",
            exerciseId: String,
            cards: [[(weight: Double, reps: Int)]]
        ) -> WorkoutSession {
            WorkoutSession(
                date: Date().addingTimeInterval(-Double(daysAgo) * 86400),
                workoutName: name, durationMinutes: 60,
                exercises: cards.map { sets in
                    LoggedExercise(
                        exerciseId: exerciseId,
                        exerciseName: exerciseId,
                        sets: sets.map {
                            LoggedSet(
                                weight: $0.weight, reps: $0.reps,
                                isComplete: true)
                        })
                })
        }
        let sessions = [
            // Merged duplicate id: counts toward canonical.
            session(daysAgo: 14, exerciseId: "low-incline-barbell-press",
                    cards: [[(100, 5)]]),
            // Duplicate cards in one session read together;
            // the fabricated 0-load set is never the best.
            session(daysAgo: 7, exerciseId: "incline-barbell-bench-press",
                    cards: [[(0, 20)], [(105, 5)]]),
            // Future: not history yet, however heavy.
            session(daysAgo: -3, exerciseId: "incline-barbell-bench-press",
                    cards: [[(200, 5)]]),
            // Another workout's sessions are out of scope.
            session(daysAgo: 1, name: "Pull",
                    exerciseId: "incline-barbell-bench-press",
                    cards: [[(300, 5)]]),
            // Bodyweight: most reps at zero added weight.
            session(daysAgo: 2, exerciseId: "push-up-bodyweight",
                    cards: [[(0, 12), (0, 15), (0, 10)]]),
        ]
        let bests = exerciseBestSetByExercise(
            sessions: sessions, workoutName: "Push")
        XCTAssertEqual(bests["incline-barbell-bench-press"]?.weight, 105)
        XCTAssertEqual(bests["incline-barbell-bench-press"]?.reps, 5)
        XCTAssertNil(bests["low-incline-barbell-press"])
        XCTAssertEqual(bests["push-up-bodyweight"]?.weight, 0)
        XCTAssertEqual(bests["push-up-bodyweight"]?.reps, 15)
    }

    // Patch 678: re-saving a check-in never drops its
    // frozen Estimated TDEE line.
    func testCheckInFrozenTDEEPreservedPatch678() {
        let frozen = "Compared: prior 7 days. Estimated TDEE ~2,839 Cal. Suggested step +100 Cal/day."
        // New snapshot without a TDEE line: frozen line
        // carried over verbatim.
        XCTAssertEqual(
            checkInEvidenceSnapshotPreservingFrozenTDEE(
                existing: frozen, new: "Compared: prior 7 days."),
            "Compared: prior 7 days. Estimated TDEE ~2,839 Cal.")
        // New snapshot with its own TDEE line wins.
        XCTAssertEqual(
            checkInEvidenceSnapshotPreservingFrozenTDEE(
                existing: frozen,
                new: "Evidence. Estimated TDEE ~1,888 Cal."),
            "Evidence. Estimated TDEE ~1,888 Cal.")
        // No frozen line anywhere: new stands as-is.
        XCTAssertEqual(
            checkInEvidenceSnapshotPreservingFrozenTDEE(
                existing: "Old evidence.", new: "New evidence."),
            "New evidence.")
        XCTAssertNil(
            checkInEvidenceSnapshotPreservingFrozenTDEE(
                existing: nil, new: nil))
        // Empty new snapshot keeps the frozen line alone.
        XCTAssertEqual(
            checkInEvidenceSnapshotPreservingFrozenTDEE(
                existing: frozen, new: nil),
            "Estimated TDEE ~2,839 Cal.")
    }

    // Patch 284: visual check-in due window + slot resolver.
    func testVisualCheckInDue() throws {
        let end = try makeTestDate(year: 2026, month: 12, day: 17)
        XCTAssertTrue(visualCheckInDue(photoSetDates: [], windowEnd: end))
        XCTAssertFalse(visualCheckInDue(
            photoSetDates: [try addingDays(end, -6)], windowEnd: end))
        XCTAssertTrue(visualCheckInDue(
            photoSetDates: [try addingDays(end, -7)], windowEnd: end))
        // A set after the window does not satisfy this week.
        XCTAssertTrue(visualCheckInDue(
            photoSetDates: [try addingDays(end, 1)], windowEnd: end))
    }

    func testProgressPhotoFilenameSlots() {
        // Named slots win over position: Side-only set.
        XCTAssertEqual(progressPhotoFilename(
            slot: "Side", filenames: ["a.jpg"], slotsRaw: "Side"), "a.jpg")
        XCTAssertNil(progressPhotoFilename(
            slot: "Front", filenames: ["a.jpg"], slotsRaw: "Side"))
        // Legacy empty slots = Front/Side/Back order.
        XCTAssertEqual(progressPhotoFilename(
            slot: "Back", filenames: ["a.jpg", "b.jpg", "c.jpg"], slotsRaw: ""), "c.jpg")
        XCTAssertNil(progressPhotoFilename(
            slot: "Back", filenames: ["a.jpg"], slotsRaw: ""))
    }

    // Patch 286: calendar export expansion + ICS, cycle trend.
    func testCalendarWorkoutEventsAndICS() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // Thursday 2026-12-17 12:00 UTC.
        let now = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 17, hour: 12))!
        let days = [
            CalendarScheduleDay(weekday: 5, workoutName: "Push, Heavy; Day",
                                isRest: false, detailLines: ["Bench — 4 sets"]),
            CalendarScheduleDay(weekday: 6, workoutName: "Rest", isRest: true),
            CalendarScheduleDay(weekday: 2, workoutName: "Pull", isRest: false),
        ]
        let events = calendarWorkoutEvents(
            days: days, programName: "Test", weeks: 2, hour: 17, minute: 0,
            durationMinutes: 60, now: now, calendar: calendar)
        // Thu 17 + Mon 21 + Thu 24 + Mon 28; rest Fridays skipped.
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events.first?.title, "Push, Heavy; Day")
        let ics = icsCalendar(events: events, stamp: now)
        XCTAssertTrue(ics.hasPrefix("BEGIN:VCALENDAR\r\n"))
        XCTAssertTrue(ics.contains("SUMMARY:Push\\, Heavy\\; Day"))
        XCTAssertTrue(ics.contains("DTSTART:20261217T170000Z"))
        XCTAssertTrue(ics.hasSuffix("END:VCALENDAR\r\n"))
        // Past start time today is skipped.
        let late = calendarWorkoutEvents(
            days: days, programName: "Test", weeks: 1, hour: 9, minute: 0,
            durationMinutes: 60, now: now, calendar: calendar)
        XCTAssertEqual(late.map(\.title), ["Pull"])
    }

    func testCycleTrendWindow() {
        let calendar = Calendar(identifier: .gregorian)
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d))!
        }
        let starts = [day(2026, 10, 1), day(2026, 10, 29), day(2026, 11, 24)]
        let trend = cycleTrend(starts: starts, today: day(2026, 12, 1))
        XCTAssertEqual(trend?.intervalsDays, [28, 26])
        XCTAssertEqual(trend?.averageDays, 27)
        XCTAssertEqual(trend?.shortestDays, 26)
        XCTAssertEqual(trend?.longestDays, 28)
        XCTAssertEqual(trend?.predictedEarliest, day(2026, 12, 20))
        XCTAssertEqual(trend?.predictedLatest, day(2026, 12, 22))
        XCTAssertNil(cycleTrend(starts: [day(2026, 11, 24)], today: day(2026, 12, 1)))
    }

    // MARK: - Patch 341: philosopher answers from app data

    func testPhilosopherYesterdayFood() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let yesterday = cal.date(byAdding: .day, value: -1, to: now)!
        var data = PhilosopherData()
        data.food = [
            FoodEntry(date: yesterday, meal: .breakfast, foodName: "Eggs",
                      calories: 200, protein: 18, carbs: 2, fat: 14,
                      servingAmount: 2, servingUnit: "egg"),
            FoodEntry(date: yesterday, meal: .lunch, foodName: "Rice bowl",
                      calories: 600, protein: 40, carbs: 70, fat: 15,
                      servingAmount: 1, servingUnit: "bowl"),
            FoodEntry(date: now, meal: .breakfast, foodName: "Toast",
                      calories: 150, protein: 5, carbs: 28, fat: 2,
                      servingAmount: 1, servingUnit: "slice"),
        ]
        let answer = PhilosopherEngine.answer(
            question: "How much did I eat yesterday?", data: data, now: now)
        XCTAssertTrue(answer.contains("800 Cal"), answer)
        XCTAssertTrue(answer.contains("58g protein"), answer)
        XCTAssertTrue(answer.contains("Eggs"), answer)
        XCTAssertFalse(answer.contains("Toast"), answer)
    }

    func testPhilosopherProteinThisWeekAndEmptyDay() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        var data = PhilosopherData()
        data.food = [
            FoodEntry(date: now, meal: .dinner, foodName: "Chicken",
                      calories: 300, protein: 55, carbs: 0, fat: 7,
                      servingAmount: 1, servingUnit: "serving"),
        ]
        let protein = PhilosopherEngine.answer(
            question: "How much protein this week?", data: data, now: now)
        XCTAssertTrue(protein.contains("55g of protein"), protein)
        let empty = PhilosopherEngine.answer(
            question: "How much did I eat yesterday?", data: data, now: now)
        XCTAssertTrue(empty.contains("Nothing is logged"), empty)
    }

    func testPhilosopherWeightTrendAndLastWorkout() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        var data = PhilosopherData()
        data.weighIns = [
            WeighIn(date: cal.date(byAdding: .day, value: -10, to: now)!, weightLbs: 150),
            WeighIn(date: cal.date(byAdding: .day, value: -2, to: now)!, weightLbs: 148),
        ]
        data.sessions = [
            WorkoutSession(
                date: cal.date(byAdding: .day, value: -1, to: now)!,
                workoutName: "Pull",
                durationMinutes: 60,
                exercises: [LoggedExercise(
                    exerciseId: "row", exerciseName: "Barbell Row",
                    sets: [LoggedSet(weight: 135, reps: 8, isComplete: true)])])
        ]
        let weight = PhilosopherEngine.answer(
            question: "What is my weight trend?", data: data, now: now)
        XCTAssertTrue(weight.contains("148.0 lbs"), weight)
        let workout = PhilosopherEngine.answer(
            question: "What was my last workout?", data: data, now: now)
        XCTAssertTrue(workout.contains("Pull"), workout)
        XCTAssertTrue(workout.contains("Barbell Row"), workout)
    }

    func testPhilosopherPainRoutesFirst() {
        let answer = PhilosopherEngine.answer(
            question: "My shoulder pain hurts when I lift, what did I eat yesterday?",
            data: PhilosopherData(), now: Date())
        XCTAssertTrue(answer.contains("clinician"), answer)
    }

    // MARK: - Patch 630: status report, detailed, basic routing

    func testPhilosopherStatusReportLast8Days() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        var data = PhilosopherData()
        data.food = (0..<8).map { offset in
            FoodEntry(date: cal.date(byAdding: .day, value: -offset, to: now)!,
                      meal: .lunch, foodName: "Chicken",
                      calories: 1950, protein: 160, carbs: 200, fat: 55,
                      servingAmount: 1, servingUnit: "serving")
        }
        data.weighIns = [
            WeighIn(date: cal.date(byAdding: .day, value: -7, to: now)!, weightLbs: 147),
            WeighIn(date: now, weightLbs: 146),
        ]
        data.hydration = [
            HydrationEntry(date: now, drinkName: "Water", amountOz: 96)
        ]
        let answer = PhilosopherEngine.answer(
            question: "I want you to give me a status report of the last 8 days",
            data: data, now: now)
        XCTAssertTrue(answer.contains("Status report"), answer)
        XCTAssertTrue(answer.contains("last 8 days"), answer)
        XCTAssertTrue(answer.contains("160g protein"), answer)
        XCTAssertTrue(answer.contains("Weight"), answer)
        XCTAssertTrue(answer.contains("Water"), answer)
        XCTAssertFalse(answer.contains("could not match"), answer)
    }

    func testPhilosopherBeDetailedExpandsPreviousTopic() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        var data = PhilosopherData()
        data.food = (0..<8).map { offset in
            FoodEntry(date: cal.date(byAdding: .day, value: -offset, to: now)!,
                      meal: .lunch, foodName: "Chicken",
                      calories: 1950, protein: 160, carbs: 200, fat: 55,
                      servingAmount: 1, servingUnit: "serving")
        }
        for followUp in ["Be detailed", "More detail", "Explain more",
                         "Break it down", "Tell me more"] {
            let answer = PhilosopherEngine.answer(
                question: followUp, data: data, now: now,
                previousQuestion: "How much protein did I eat in the last 8 days?")
            XCTAssertTrue(answer.contains("day by day"), "\(followUp): \(answer)")
            XCTAssertTrue(answer.contains("160g protein"), "\(followUp): \(answer)")
            XCTAssertFalse(answer.contains("could not match"), "\(followUp): \(answer)")
        }
    }

    // Patch 631: ChatGPT-style presentation.
    func testPhilosopherStatusReportFormatting() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        var data = PhilosopherData()
        data.food = (0..<8).map { offset in
            FoodEntry(date: cal.date(byAdding: .day, value: -offset, to: now)!,
                      meal: .lunch, foodName: "Chicken",
                      calories: 2190, protein: 144, carbs: 251, fat: 56,
                      servingAmount: 1, servingUnit: "serving")
        }
        let answer = PhilosopherEngine.answer(
            question: "Give me a status report of the last 8 days",
            data: data, now: now)
        XCTAssertTrue(answer.hasPrefix("**Status report"), answer)
        XCTAssertTrue(answer.contains("**Verdict**"), answer)
        XCTAssertTrue(answer.contains("\n\n**Food**"), answer)
        XCTAssertTrue(answer.contains("| Calories | **2190 Cal** |"), answer)
        XCTAssertTrue(answer.contains("**Workouts**"), answer)
        XCTAssertFalse(answer.contains("• Food: logged"), answer)
        let guidance = PhilosopherEngine.answer(
            question: "What is progressive overload?",
            data: PhilosopherData(), now: now)
        XCTAssertTrue(guidance.hasPrefix("**Progressive overload**"), guidance)
        XCTAssertTrue(guidance.contains("\n• "), guidance)
    }

    // Patch 632: meta honesty, requested sections,
    // fiber/micros, weigh-in list. Patch 647: the food
    // section counts complete logged days only, so the
    // 8 seeded days (today included) list 7/7 foods; the
    // weigh-in list still shows all 8 window days.
    func testPhilosopherMetaAndRequestedSections() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        var data = PhilosopherData()
        data.food = (0..<8).map { offset in
            FoodEntry(date: cal.date(byAdding: .day, value: -offset, to: now)!,
                      meal: .lunch, foodName: "Chicken",
                      calories: 1950, protein: 160, carbs: 200, fat: 55,
                      fiber: 24, sugar: 30, sodium: 1800,
                      servingAmount: 1, servingUnit: "serving",
                      calcium: 900, iron: 12, potassium: 3200)
        }
        data.weighIns = (0..<8).map { offset in
            WeighIn(date: cal.date(byAdding: .day, value: -offset, to: now)!,
                    weightLbs: 146 + Double(offset) * 0.1)
        }
        let meta = PhilosopherEngine.answer(
            question: "Why didn’t you give me the response exactly how I asked it?",
            data: data, now: now)
        XCTAssertTrue(meta.contains("keyword router"), meta)
        XCTAssertFalse(meta.contains("didn’t catch"), meta)
        for q in ["What can you do?", "What are your limitations?", "Are you ChatGPT?"] {
            let a = PhilosopherEngine.answer(question: q, data: data, now: now)
            XCTAssertTrue(a.contains("on this phone") || a.contains("On-device"), "\(q): \(a)")
        }
        let report = PhilosopherEngine.answer(
            question: "Status report last 8 days: Weight, Nutrition macros, Fiber, micronutrients",
            data: data, now: now)
        XCTAssertTrue(report.contains("**Weight**"), report)
        XCTAssertTrue(report.contains("| Fiber | **24g** |"), report)
        XCTAssertTrue(report.contains("**Fiber & micronutrients**"), report)
        XCTAssertTrue(report.contains("| Potassium | **3200 mg** | 7/7 |"), report)
        XCTAssertTrue(report.contains("| Vitamin D | not listed | 0/7 |"), report)
        XCTAssertFalse(report.contains("**Workouts**"), report)
        XCTAssertFalse(report.contains("**Water**"), report)
        XCTAssertFalse(report.contains("**Verdict**"), report)
        // Each weigh-in listed: 8 dated rows.
        XCTAssertEqual(report.components(separatedBy: " lbs** |").count - 1, 8, report)
    }

    // Patch 647: average calories = last 7 COMPLETE logged
    // days (Patch 609) everywhere. Distinct per-day values
    // with today different from the day that falls out —
    // the flat-rate seeds above could never catch the
    // one-day window shift Michael saw Dec 29, 2026
    // (Progress 2,216 over Dec 22-28 vs philosopher 2,237
    // over Dec 23-29 including today).
    func testAverageCaloriesCompleteLoggedDaysDec29() {
        let cal = Calendar.current
        func day(_ dayOfMonth: Int, _ calories: Double) -> FoodEntry {
            FoodEntry(
                date: cal.date(from: DateComponents(
                    year: 2026, month: 12, day: dayOfMonth, hour: 12))!,
                meal: .lunch, foodName: "Chicken",
                calories: calories, protein: 160, carbs: 200, fat: 55,
                servingAmount: 1, servingUnit: "serving")
        }
        let now = cal.date(from: DateComponents(
            year: 2026, month: 12, day: 29, hour: 12))!
        let food = [day(22, 1903), day(23, 1856), day(24, 2705),
                    day(25, 1851), day(26, 3199), day(27, 2091),
                    day(28, 1907), day(29, 2050)]

        // Shared helper: 15,512 / 7 = 2,216 exactly.
        var totals: [Date: Double] = [:]
        for entry in food {
            totals[cal.startOfDay(for: entry.date), default: 0]
                += entry.calories
        }
        let selection = lastCompleteLoggedDays(
            dayTotals: totals, today: now, count: 7, calendar: cal)
        XCTAssertEqual(selection.days, 7)
        XCTAssertEqual(selection.totalCalories, 15512, accuracy: 0.001)
        XCTAssertEqual(selection.averageCalories ?? 0,
                       15512.0 / 7.0, accuracy: 0.001)
        XCTAssertEqual(selection.dates.first,
                       cal.startOfDay(for: day(22, 0).date))
        XCTAssertEqual(selection.dates.last,
                       cal.startOfDay(for: day(28, 0).date))
        XCTAssertFalse(selection.dates.contains(cal.startOfDay(for: now)))

        // Status report: verdict and Food table both 2216,
        // never 2237, Food section names Dec 22-28. Today's
        // workout and water still appear (header window).
        var data = PhilosopherData()
        data.food = food
        data.sessions = [WorkoutSession(
            date: now, workoutName: "Push", durationMinutes: 60,
            exercises: [LoggedExercise(
                exerciseId: "bench", exerciseName: "Bench Press",
                sets: [LoggedSet(weight: 135, reps: 8, isComplete: true)])])]
        data.hydration = [
            HydrationEntry(date: now, drinkName: "Water", amountOz: 96)]
        let report = PhilosopherEngine.answer(
            question: "Give me a status report for the last 7 days",
            data: data, now: now)
        XCTAssertTrue(report.contains("2216 Cal"), report)
        XCTAssertTrue(report.contains("| Calories | **2216 Cal** |"), report)
        XCTAssertFalse(report.contains("2237"), report)
        XCTAssertTrue(report.contains(
            "Last 7 complete logged days (Dec 22, 2026 – Dec 28, 2026; today not counted"),
            report)
        XCTAssertTrue(report.contains("Push"), report)
        XCTAssertTrue(report.contains("96 oz"), report)

        // Explicit calendar questions are unchanged, and a
        // trailing-span food question prints its dates with
        // "including today so far" (2,237 there is correct
        // for Dec 23-29 and now labelled as such).
        let today = PhilosopherEngine.answer(
            question: "How much did I eat today?", data: data, now: now)
        XCTAssertTrue(today.contains("2050 Cal"), today)
        let yesterday = PhilosopherEngine.answer(
            question: "How much did I eat yesterday?", data: data, now: now)
        XCTAssertTrue(yesterday.contains("1907 Cal"), yesterday)
        let trailing = PhilosopherEngine.answer(
            question: "How many calories in the last 7 days?",
            data: data, now: now)
        XCTAssertTrue(trailing.contains("2237 Cal per logged day"), trailing)
        XCTAssertTrue(trailing.contains(
            "Dec 23, 2026 – Dec 29, 2026, including today so far"), trailing)
    }

    func testCompleteLoggedDaysGapZeroAndFewer() {
        let cal = Calendar.current
        func date(_ dayOfMonth: Int) -> Date {
            cal.date(from: DateComponents(
                year: 2026, month: 12, day: dayOfMonth, hour: 12))!
        }
        let now = date(29)
        // Gap: Dec 25 unlogged reaches back to Dec 21, still
        // 7 days, denominator 7 not 6.
        let gap: [Date: Double] = [
            date(21): 1871, date(22): 1903, date(23): 1856,
            date(24): 2705, date(26): 3199, date(27): 2091,
            date(28): 1907, date(29): 2050]
        let gapSelection = lastCompleteLoggedDays(
            dayTotals: gap, today: now, count: 7, calendar: cal)
        XCTAssertEqual(gapSelection.days, 7)
        XCTAssertEqual(gapSelection.dates.first, cal.startOfDay(for: date(21)))
        XCTAssertEqual(gapSelection.totalCalories,
                       1871 + 1903 + 1856 + 2705 + 3199 + 2091 + 1907,
                       accuracy: 0.001)
        // Zero-Cal day: Dec 28 totals 0, so it is skipped and
        // Dec 21 is selected instead.
        var zero = gap
        zero[date(25)] = 1851
        zero[date(28)] = 0
        let zeroSelection = lastCompleteLoggedDays(
            dayTotals: zero, today: now, count: 7, calendar: cal)
        XCTAssertEqual(zeroSelection.days, 7)
        XCTAssertFalse(zeroSelection.dates.contains(
            cal.startOfDay(for: date(28))))
        XCTAssertEqual(zeroSelection.dates.first,
                       cal.startOfDay(for: date(21)))
        // Fewer than 7: average of what exists, label says 3.
        var data = PhilosopherData()
        data.food = [(26, 3199.0), (27, 2091.0), (28, 1907.0)].map {
            FoodEntry(date: date($0.0), meal: .lunch, foodName: "Chicken",
                      calories: $0.1, protein: 160, carbs: 200, fat: 55,
                      servingAmount: 1, servingUnit: "serving")
        }
        let report = PhilosopherEngine.answer(
            question: "Give me a status report for the last 7 days",
            data: data, now: now)
        XCTAssertTrue(report.contains("Last 3 complete logged days"), report)
        XCTAssertTrue(report.contains("2399 Cal"), report)
    }

    func testPhilosopherBasicPhrasingsNeverHitTheWall() {
        let now = Date()
        let questions = [
            "Hello", "What can you do?", "Thanks",
            "How am I doing this week?", "Recap my week",
            "Am I on track?", "Show me everything",
            "What should I train today?",
            "How many workouts this week?",
            "Am I drinking enough water?",
            "How much water should I drink?",
            "When should I deload?", "What is maintenance?",
            "Good morning", "Summary of the last 7 days",
        ]
        for question in questions {
            let answer = PhilosopherEngine.answer(
                question: question, data: PhilosopherData(), now: now)
            XCTAssertFalse(answer.contains("could not match"),
                           "\(question): \(answer)")
            XCTAssertFalse(answer.isEmpty, question)
        }
    }
}


// Patch 420 science fixes.
final class Patch420ScienceTests: XCTestCase {
    func testCalibrationFiresWhenCentreTooHigh() {
        // Centre 2,840, eating 1,800 stable: old 80% gate
        // gave zero eligible days.
        let intake = (0..<28).map { (daysAgo: $0, kcal: 1800.0) }
        let cal = checkInCalibration(
            dailyIntake: intake, currentCentre: 2840, priorTDEE: 2840,
            goal: .maintain, paceLbsPerWeek: 0, ratePerWeek: 0)
        XCTAssertNotNil(cal)
        XCTAssertEqual(cal?.eligibleDays, 28)
        XCTAssertEqual(cal?.averageIntake ?? 0, 1800, accuracy: 1)
    }
    func testCalibrationExcludesPartialLogs() {
        var intake = (0..<28).map { (daysAgo: $0, kcal: 2000.0) }
        intake[0] = (daysAgo: 0, kcal: 300)
        intake[1] = (daysAgo: 1, kcal: 350)
        let cal = checkInCalibration(
            dailyIntake: intake, currentCentre: 2000, priorTDEE: 2000,
            goal: .maintain, paceLbsPerWeek: 0, ratePerWeek: 0)
        XCTAssertEqual(cal?.eligibleDays, 26)
    }
    func testKeepBandAndStepShrinkage() {
        XCTAssertEqual(checkInKeepBand(weighInDaysPerWindow: 7), 0.35)
        XCTAssertEqual(checkInKeepBand(weighInDaysPerWindow: 3), 0.65)
        // Inside noise band: no step.
        XCTAssertEqual(checkInComputedStepKcal(
            ratePerWeek: -0.5, targetRateLbsPerWeek: 0,
            keepBandLbsPerWeek: 0.65, weighInDaysPerWindow: 3), 0)
        // Sparse data caps at 150.
        XCTAssertLessThanOrEqual(abs(checkInComputedStepKcal(
            ratePerWeek: -3, targetRateLbsPerWeek: 0,
            keepBandLbsPerWeek: 0.65, weighInDaysPerWindow: 3)), 150)
    }
    func testMinSeparationClamp() {
        // 0.5 lb over 1-day centres must not read 3.5/week.
        XCTAssertEqual(checkInWeeklyRate(
            lastWeekMedian: 150.5, priorWeekMedian: 150, separationDays: 1),
            0.7, accuracy: 0.001)
    }
    func testRampOverloadTerm() {
        XCTAssertEqual(singleRepTarget(
            baselineBestReps: 12, repRange: 8...12, repsPct: 1, overloadReps: 1), 13)
    }
    func testPacePercentBodyWeight() {
        XCTAssertEqual(paceCeilingLbsPerWeek(for: .loseFat, weightLbs: 110), 1.1, accuracy: 0.001)
        XCTAssertEqual(paceCeilingLbsPerWeek(for: .leanBulk, weightLbs: 110), 0.55, accuracy: 0.001)
        XCTAssertEqual(recommendedCalorieFloor(sex: .male), 1500)
        XCTAssertEqual(recommendedCalorieFloor(sex: .female), 1200)
    }
    func testLeanProteinScaling() {
        // 300 lb, 180 lb lean, cut: lean-scaled below 315 g.
        let point = recommendedMacroTargets(
            calorieCenter: 2500, weightLbs: 300, goal: .loseFat, leanMassLbs: 180)
        XCTAssertEqual(point.protein, 216)
    }
    func testVolumeAudit() {
        // Patch 710: primary muscle only — Triceps here is
        // secondary-only, so it earns no sets and cannot
        // read over the band (was 12 half-credit sets).
        let outside = weeklyVolumeAudit(exercises: [
            (primaryMuscles: ["Chest"], secondaryMuscles: ["Triceps"], sets: 24),
            (primaryMuscles: ["Back"], secondaryMuscles: [], sets: 12),
        ])
        XCTAssertEqual(outside.map(\.muscle), ["Chest"])
    }
    func testPercentageIncrement() {
        XCTAssertEqual(overloadIncrement(kind: .machine, weight: 20), 5)
        XCTAssertEqual(overloadIncrement(kind: .barbell, weight: 500), 25)
        XCTAssertEqual(overloadIncrement(kind: .dumbbell, weight: 50), 2.5)
    }
}

// Patch 462 phase transition / reverse.
final class Patch462TransitionTests: XCTestCase {
    func testCutToMaintainReversesUp100() throws {
        let plan = try XCTUnwrap(goalTransitionPlan(
            origin: .loseFat, destination: .maintain,
            currentCentre: 1800, destinationCentre: 1950,
            historyDays: 90))
        XCTAssertEqual(plan.firstCentre, 1900)
        XCTAssertEqual(plan.weeklyStep, 100)
        XCTAssertEqual(plan.estimatedWeeks, 2)
    }
    func testBulkToMaintainStepsDown100() throws {
        let plan = try XCTUnwrap(goalTransitionPlan(
            origin: .leanBulk, destination: .maintain,
            currentCentre: 2800, destinationCentre: 2550,
            historyDays: 60))
        XCTAssertEqual(plan.firstCentre, 2700)
        XCTAssertEqual(plan.weeklyStep, -100)
        XCTAssertEqual(plan.estimatedWeeks, 3)
    }
    func testShortHistoryAndSmallGapPriceDirectly() {
        XCTAssertNil(goalTransitionPlan(
            origin: .loseFat, destination: .maintain,
            currentCentre: 1800, destinationCentre: 2100,
            historyDays: 27))
        XCTAssertNil(goalTransitionPlan(
            origin: .loseFat, destination: .maintain,
            currentCentre: 1900, destinationCentre: 2000,
            historyDays: 90))
        // Wrong-side destination: estimate disagrees with the
        // phase story, nothing forced.
        XCTAssertNil(goalTransitionPlan(
            origin: .loseFat, destination: .maintain,
            currentCentre: 2100, destinationCentre: 1900,
            historyDays: 90))
        XCTAssertNil(goalTransitionPlan(
            origin: .maintain, destination: .maintain,
            currentCentre: 1800, destinationCentre: 2100,
            historyDays: 90))
    }
    func testTrendGuardHoldsSteps() throws {
        // Reverse: already climbing past the band holds.
        let heldUp = try XCTUnwrap(goalTransitionNextCentre(
            origin: .loseFat, currentCentre: 1900,
            destinationCentre: 2100, ratePerWeek: 0.5,
            keepBandLbsPerWeek: 0.35))
        XCTAssertEqual(heldUp.centre, 1900)
        XCTAssertFalse(heldUp.completes)
        // Flat trend steps up.
        let stepped = try XCTUnwrap(goalTransitionNextCentre(
            origin: .loseFat, currentCentre: 1900,
            destinationCentre: 2100, ratePerWeek: 0.1,
            keepBandLbsPerWeek: 0.35))
        XCTAssertEqual(stepped.centre, 2000)
        XCTAssertFalse(stepped.completes)
        // Final partial step lands on destination.
        let landed = try XCTUnwrap(goalTransitionNextCentre(
            origin: .loseFat, currentCentre: 2000,
            destinationCentre: 2050, ratePerWeek: -0.2,
            keepBandLbsPerWeek: 0.35))
        XCTAssertEqual(landed.centre, 2050)
        XCTAssertTrue(landed.completes)
        // Step down: already falling past the band holds.
        let heldDown = try XCTUnwrap(goalTransitionNextCentre(
            origin: .leanBulk, currentCentre: 2700,
            destinationCentre: 2500, ratePerWeek: -0.6,
            keepBandLbsPerWeek: 0.35))
        XCTAssertEqual(heldDown.centre, 2700)
        XCTAssertFalse(heldDown.completes)
        // No rate, no step proposal.
        XCTAssertNil(goalTransitionNextCentre(
            origin: .loseFat, currentCentre: 1900,
            destinationCentre: 2100, ratePerWeek: nil,
            keepBandLbsPerWeek: 0.35))
    }
}


// MARK: - Patch 539 notification actions

final class Patch539NotificationTests: XCTestCase {
    // The cold-launch pending flag: unset reads false, set
    // reads true exactly once, then false again.
    func testWeighInPendingOpenConsumedOnce() {
        _ = WeighInReminderService.consumePendingOpen()
        XCTAssertFalse(WeighInReminderService.consumePendingOpen())
        WeighInReminderService.markPendingOpen()
        XCTAssertTrue(WeighInReminderService.consumePendingOpen())
        XCTAssertFalse(WeighInReminderService.consumePendingOpen())
    }

    // Category/action identifiers are distinct, so a rest
    // action can never be read as a weigh-in action.
    func testNotificationIdentifiersDistinct() {
        let ids = [
            WeighInReminderService.requestIdentifier,
            WeighInReminderService.categoryIdentifier,
            WeighInReminderService.logWeightActionIdentifier,
            RestTimerNotificationService.requestIdentifier,
            RestTimerNotificationService.categoryIdentifier,
            RestTimerNotificationService.extendActionIdentifier,
            RestTimerNotificationService.doneActionIdentifier,
        ]
        XCTAssertEqual(Set(ids).count, ids.count)
    }
}


// MARK: - Patch 540 multi-select

final class Patch540SelectionTests: XCTestCase {
    func testToggleSelection() {
        var selection: Set<Int> = []
        selection = platonToggledSelection(selection, toggling: 1)
        selection = platonToggledSelection(selection, toggling: 2)
        XCTAssertEqual(selection, [1, 2])
        selection = platonToggledSelection(selection, toggling: 1)
        XCTAssertEqual(selection, [2])
        selection = platonToggledSelection(selection, toggling: 2)
        XCTAssertTrue(selection.isEmpty)
    }
}


// MARK: - Patch 541 A-Z rail

final class Patch541LetterRailTests: XCTestCase {
    func testFirstLetter() {
        XCTAssertEqual(ExerciseLetterRail.firstLetter(of: "Barbell Squat"), "B")
        XCTAssertEqual(ExerciseLetterRail.firstLetter(of: "  cable row"), "C")
        XCTAssertEqual(ExerciseLetterRail.firstLetter(of: "3D Press"), "#")
        XCTAssertNil(ExerciseLetterRail.firstLetter(of: "   "))
    }

    func testLettersInOrderUnique() {
        XCTAssertEqual(
            ExerciseLetterRail.letters(in: ["Ab crunch", "Arnold press", "Bench", "Curl", "Cable fly"]),
            ["A", "B", "C"])
    }

    func testLetterAtY() {
        let letters = ["A", "B", "C", "D"]
        XCTAssertEqual(ExerciseLetterRail.letter(atY: 0, height: 400, letters: letters), "A")
        XCTAssertEqual(ExerciseLetterRail.letter(atY: 150, height: 400, letters: letters), "B")
        XCTAssertEqual(ExerciseLetterRail.letter(atY: 399, height: 400, letters: letters), "D")
        XCTAssertEqual(ExerciseLetterRail.letter(atY: 9999, height: 400, letters: letters), "D")
        XCTAssertNil(ExerciseLetterRail.letter(atY: 10, height: 0, letters: letters))
        XCTAssertNil(ExerciseLetterRail.letter(atY: 10, height: 400, letters: []))
    }
}


// MARK: - Patch 542 chart annotations

final class Patch542DeloadIntervalTests: XCTestCase {
    // Anchor Mon Mar 1 2027, 5 hard weeks + 1 deload:
    // deload Apr 5-12, next cycle Apr 12, deload May 17-24.
    func testDeloadIntervalsRepeat() throws {
        let anchor = try makeTestDate(year: 2027, month: 3, day: 1)
        let intervals = mesocycleDeloadIntervals(
            startDate: anchor, hardWeeks: 5,
            rangeStart: try makeTestDate(year: 2027, month: 3, day: 1),
            rangeEnd: try makeTestDate(year: 2027, month: 6, day: 1))
        XCTAssertEqual(intervals.count, 2)
        XCTAssertEqual(intervals[0].start, try makeTestDate(year: 2027, month: 4, day: 5).dayStart)
        XCTAssertEqual(intervals[0].end, try makeTestDate(year: 2027, month: 4, day: 12).dayStart)
        XCTAssertEqual(intervals[1].start, try makeTestDate(year: 2027, month: 5, day: 17).dayStart)
    }

    func testDeloadIntervalsClampAndEmpty() throws {
        let anchor = try makeTestDate(year: 2027, month: 3, day: 1)
        // Range inside the deload clamps to the range.
        let clamped = mesocycleDeloadIntervals(
            startDate: anchor, hardWeeks: 5,
            rangeStart: try makeTestDate(year: 2027, month: 4, day: 7),
            rangeEnd: try makeTestDate(year: 2027, month: 4, day: 9))
        XCTAssertEqual(clamped.count, 1)
        XCTAssertEqual(clamped[0].start, try makeTestDate(year: 2027, month: 4, day: 7))
        XCTAssertEqual(clamped[0].end, try makeTestDate(year: 2027, month: 4, day: 9))
        // Before the anchor / hard weeks only: none.
        XCTAssertTrue(mesocycleDeloadIntervals(
            startDate: anchor, hardWeeks: 5,
            rangeStart: try makeTestDate(year: 2027, month: 2, day: 1),
            rangeEnd: try makeTestDate(year: 2027, month: 3, day: 20)).isEmpty)
        XCTAssertTrue(mesocycleDeloadIntervals(
            startDate: anchor, hardWeeks: 0,
            rangeStart: anchor,
            rangeEnd: try makeTestDate(year: 2027, month: 6, day: 1)).isEmpty)
    }

    // Extension weeks stretch only the first deload.
    func testDeloadExtensionFirstCycleOnly() throws {
        let anchor = try makeTestDate(year: 2027, month: 3, day: 1)
        let intervals = mesocycleDeloadIntervals(
            startDate: anchor, hardWeeks: 5, extraDeloadWeeks: 1,
            rangeStart: anchor,
            rangeEnd: try makeTestDate(year: 2027, month: 6, day: 15))
        XCTAssertEqual(intervals.count, 2)
        XCTAssertEqual(intervals[0].end, try makeTestDate(year: 2027, month: 4, day: 19).dayStart)
        // Second cycle starts Apr 19; its plain deload is
        // May 24-31 (no extension).
        XCTAssertEqual(intervals[1].start, try makeTestDate(year: 2027, month: 5, day: 24).dayStart)
        XCTAssertEqual(intervals[1].end, try makeTestDate(year: 2027, month: 5, day: 31).dayStart)
    }

    // Patch 547: same-day twin labels — first plain,
    // later ordinal, display only.
    // Patch 552: one plain display name per muscle;
    // canonical/internal names untouched.
    func testMuscleDisplayName() {
        XCTAssertEqual(muscleDisplayName("anterior deltoid"), "Front delts")
        XCTAssertEqual(muscleDisplayName("lateral deltoid"), "Side delts")
        XCTAssertEqual(muscleDisplayName("posterior deltoid"), "Rear delts")
        XCTAssertEqual(muscleDisplayName("pec major"), "Chest")
        XCTAssertEqual(muscleDisplayName("rectus abdominis"), "Abs")
        XCTAssertEqual(muscleDisplayName("transverse abdominis"), "Deep core")
        XCTAssertEqual(muscleDisplayName("gluteus medius"), "Side glutes")
        XCTAssertEqual(muscleDisplayName("spinal erectors"), "Lower back")
        XCTAssertEqual(muscleDisplayName("biceps"), "Biceps")
        XCTAssertEqual(muscleDisplayName("glutes"), "Glutes")
        XCTAssertEqual(muscleDisplayName("quadriceps"), "Quadriceps")
        XCTAssertEqual(muscleDisplayName("rhomboids"), "Rhomboids")
        XCTAssertEqual(muscleDisplayName("— (recovery/mobility, not a strength exercise)"), "Recovery")
        // Patch 597: thumbnail-chip Title Case + group codes.
        XCTAssertEqual(muscleDisplayName("Pec Major"), "Chest")
        XCTAssertEqual(muscleDisplayName("Anterior Deltoid"), "Front delts")
        XCTAssertEqual(muscleDisplayName("Recovery / Mobility"), "Recovery")
        XCTAssertEqual(muscleDisplayName("Forearm Flexors"), "Forearms")
        XCTAssertEqual(muscleDisplayName("ABS / CORE"), "Abs / Core")
        XCTAssertEqual(muscleDisplayName("SHOULDERS"), "Shoulders")
    }

    // Patch 653: set edits join the save-scope ask. Net
    // change vs the seeded baseline applies to the stored
    // program count; deload seeds and net-zero never move it.
    func testFutureSetCounts() {
        // Dead Hang: program 3, seeded 3, deleted to 1.
        XCTAssertEqual(
            ExerciseReorder.futureSetCounts(
                baselineIds: ["dead-hang"], baselineCounts: [3],
                liveIds: ["dead-hang"], liveCounts: [1],
                programIds: ["dead-hang"], programCounts: [3],
                linkedWithNext: [false]),
            [1])
        // Deload: program 3 seeds 2, delete one more to 1
        // offers 3 -> 2, not 3 -> 1. Untouched deload: 3.
        XCTAssertEqual(
            ExerciseReorder.futureSetCounts(
                baselineIds: ["dead-hang"], baselineCounts: [2],
                liveIds: ["dead-hang"], liveCounts: [1],
                programIds: ["dead-hang"], programCounts: [3],
                linkedWithNext: [false]),
            [2])
        XCTAssertEqual(
            ExerciseReorder.futureSetCounts(
                baselineIds: ["dead-hang"], baselineCounts: [2],
                liveIds: ["dead-hang"], liveCounts: [2],
                programIds: ["dead-hang"], programCounts: [3],
                linkedWithNext: [false]),
            [3])
        // Net zero: add then delete back to seeded 3.
        XCTAssertEqual(
            ExerciseReorder.futureSetCounts(
                baselineIds: ["curl"], baselineCounts: [3],
                liveIds: ["curl"], liveCounts: [3],
                programIds: ["curl"], programCounts: [3],
                linkedWithNext: [false]),
            [3])
        // Added set sticks; added exercise keeps live count.
        XCTAssertEqual(
            ExerciseReorder.futureSetCounts(
                baselineIds: ["curl"], baselineCounts: [3],
                liveIds: ["curl", "row"], liveCounts: [4, 2],
                programIds: ["curl"], programCounts: [3],
                linkedWithNext: [false, false]),
            [4, 2])
        // Superset round deleted: stored 2-vs-3 seeded 3/3,
        // live 2/2 lands 2/2 on both members.
        XCTAssertEqual(
            ExerciseReorder.futureSetCounts(
                baselineIds: ["lat", "curl"], baselineCounts: [3, 3],
                liveIds: ["lat", "curl"], liveCounts: [2, 2],
                programIds: ["lat", "curl"], programCounts: [2, 3],
                linkedWithNext: [true, false]),
            [2, 2])
        // Duplicates stay apart by occurrence.
        XCTAssertEqual(
            ExerciseReorder.futureSetCounts(
                baselineIds: ["curl", "curl"], baselineCounts: [3, 2],
                liveIds: ["curl", "curl"], liveCounts: [3, 1],
                programIds: ["curl", "curl"], programCounts: [3, 2],
                linkedWithNext: [false, false]),
            [3, 1])
    }

    func testSameDayWorkoutLabel() {
        XCTAssertEqual(SameDayWorkoutLabel.label(name: "Push", occurrence: 1), "Push")
        XCTAssertEqual(SameDayWorkoutLabel.label(name: "Push", occurrence: 2), "Push · 2nd workout")
        XCTAssertEqual(SameDayWorkoutLabel.label(name: "Push", occurrence: 3), "Push · 3rd workout")
        XCTAssertEqual(SameDayWorkoutLabel.ordinal(11), "11th")
        XCTAssertEqual(SameDayWorkoutLabel.ordinal(21), "21st")
    }

    // Patch 650: superset seeding is rounds — a stored
    // 2-vs-3 group (Lateral 2, Curl 3) seeds 3/3 live,
    // matching Preview's round label; singles untouched.
    func testEqualizedSupersetSetCounts() {
        XCTAssertEqual(
            ExerciseReorder.equalizedSupersetSetCounts(
                linkedWithNext: [true, false], setCounts: [2, 3]),
            [3, 3])
        XCTAssertEqual(
            ExerciseReorder.equalizedSupersetSetCounts(
                linkedWithNext: [true, false], setCounts: [3, 2]),
            [3, 3])
        XCTAssertEqual(
            ExerciseReorder.equalizedSupersetSetCounts(
                linkedWithNext: [false, true, false, false],
                setCounts: [4, 2, 3, 1]),
            [4, 3, 3, 1])
        XCTAssertEqual(
            ExerciseReorder.equalizedSupersetSetCounts(
                linkedWithNext: [true, true, false],
                setCounts: [2, 4, 3]),
            [4, 4, 4])
        XCTAssertEqual(
            ExerciseReorder.equalizedSupersetSetCounts(
                linkedWithNext: [false, false], setCounts: [2, 3]),
            [2, 3])
    }

    // Patch 674: cuts land on ROUNDS. Equalize first,
    // then deload/readiness cut — the shorter member
    // never gains a set back at equalize, and every
    // fresh-seed surface (program day, Preview,
    // accessory, repeat, second) reads this one rule.
    func testSeededSetCountsCutRounds() {
        // Stored A2/B4, no cut: 4 rounds seeded.
        XCTAssertEqual(
            ExerciseReorder.seededSetCounts(
                linkedWithNext: [true, false], setCounts: [2, 4],
                deloadSetsPct: nil, readinessCut: false),
            [4, 4])
        // A2/B4 at 67% deload: 4 rounds cut to 3/3 —
        // a cut from the seeded rounds, not A gaining
        // from its stored 2 via cut-then-equalize.
        XCTAssertEqual(
            ExerciseReorder.seededSetCounts(
                linkedWithNext: [true, false], setCounts: [2, 4],
                deloadSetsPct: 0.67, readinessCut: false),
            [3, 3])
        // Readiness −1 cuts the rounds too.
        XCTAssertEqual(
            ExerciseReorder.seededSetCounts(
                linkedWithNext: [true, false], setCounts: [2, 4],
                deloadSetsPct: nil, readinessCut: true),
            [3, 3])
        // Deload + readiness stack on the rounds:
        // 4 → 3 → 2.
        XCTAssertEqual(
            ExerciseReorder.seededSetCounts(
                linkedWithNext: [true, false], setCounts: [2, 4],
                deloadSetsPct: 0.67, readinessCut: true),
            [2, 2])
        // Singles cut exactly as before (67% table).
        XCTAssertEqual(
            ExerciseReorder.seededSetCounts(
                linkedWithNext: [false, false, false, false],
                setCounts: [3, 4, 5, 2],
                deloadSetsPct: 0.67, readinessCut: false),
            [2, 3, 3, 1])
        // Minimum 1 under both cuts, group and single.
        XCTAssertEqual(
            ExerciseReorder.seededSetCounts(
                linkedWithNext: [true, false, false],
                setCounts: [1, 1, 1],
                deloadSetsPct: 0.5, readinessCut: true),
            [1, 1, 1])
        // A group beside singles: only the group
        // equalizes; cuts land everywhere.
        XCTAssertEqual(
            ExerciseReorder.seededSetCounts(
                linkedWithNext: [false, true, false, false],
                setCounts: [4, 2, 3, 1],
                deloadSetsPct: 0.67, readinessCut: false),
            [3, 2, 2, 1])
    }

    // Patch 674: kebab "Add a set" inside a superset
    // adds one full round — every member — never the
    // tapped member alone.
    func testAddSetTargetIndices() {
        XCTAssertEqual(
            ExerciseReorder.addSetTargetIndices(
                linkedWithNext: [true, false, false], at: 0),
            [0, 1])
        XCTAssertEqual(
            ExerciseReorder.addSetTargetIndices(
                linkedWithNext: [true, false, false], at: 1),
            [0, 1])
        XCTAssertEqual(
            ExerciseReorder.addSetTargetIndices(
                linkedWithNext: [true, true, false], at: 2),
            [0, 1, 2])
        XCTAssertEqual(
            ExerciseReorder.addSetTargetIndices(
                linkedWithNext: [true, false, false], at: 2),
            [2])
        XCTAssertEqual(
            ExerciseReorder.addSetTargetIndices(
                linkedWithNext: [true, false], at: 5),
            [])
    }

    // Patch 674: round delete removes the position
    // from every holder, a ragged tail from its holder
    // alone, and never leaves a holder with zero sets.
    func testRoundDeleteTargetIndices() {
        // Even round: both members.
        XCTAssertEqual(
            ExerciseReorder.roundDeleteTargetIndices(
                memberIndices: [0, 1], setCounts: [3, 3], position: 1),
            [0, 1])
        // Ragged tail (A3/B2, position 3): A alone.
        XCTAssertEqual(
            ExerciseReorder.roundDeleteTargetIndices(
                memberIndices: [0, 1], setCounts: [3, 2], position: 2),
            [0])
        // Last set protection: B would empty.
        XCTAssertNil(
            ExerciseReorder.roundDeleteTargetIndices(
                memberIndices: [0, 1], setCounts: [3, 1], position: 0))
        // Nobody holds that position.
        XCTAssertNil(
            ExerciseReorder.roundDeleteTargetIndices(
                memberIndices: [0, 1], setCounts: [2, 2], position: 2))
        // Out-of-range member indices are ignored, not
        // crashed on.
        XCTAssertEqual(
            ExerciseReorder.roundDeleteTargetIndices(
                memberIndices: [0, 9], setCounts: [3, 3], position: 0),
            [0])
    }
}

// MARK: - Patch 660 exercise search ranking

final class Patch660ExerciseSearchTests: XCTestCase {

    private func entry(
        _ id: String, _ name: String,
        equipment: String = "Bodyweight",
        primaryMuscles: [String] = ["quadriceps"],
        aliases: [String]? = nil,
        isCustom: Bool? = nil
    ) -> ExerciseEntry {
        ExerciseEntry(
            id: id, name: name, group: "BACK",
            primaryMuscles: primaryMuscles, secondaryMuscles: [],
            equipment: equipment, instructions: ["x"],
            repRange: nil, isCustom: isCustom, aliases: aliases)
    }

    private func searchNames(
        _ entries: [ExerciseEntry], _ query: String
    ) -> [String] {
        rankedExerciseEntries(
            entries.map {
                (entry: $0, haystack: exerciseSearchHaystack(for: $0))
            },
            query: query).map(\.name)
    }

    /// "leg press" is the 45-degree leg press, not the calf
    /// raise on it: head-before-comma exact (tier 1) beats
    /// phrase prefix (tier 2), and a plain exact name beats
    /// both.
    func testLegPressHeadExactBeatsPhrasePrefix() {
        let results = ExerciseLibrary.search("leg press")
        XCTAssertEqual(
            results.first?.name,
            "Leg Press, 45-Degree, Standard Foot Placement (machine)")
        XCTAssertEqual(
            results.dropFirst().first?.name,
            "Leg Press Calf Raise (machine)")

        XCTAssertEqual(
            searchNames([
                entry("calf", "Leg Press Calf Raise (machine)"),
                entry("45", "Leg Press, 45-Degree (machine)"),
                entry("plain", "Leg Press"),
            ], "leg press"),
            ["Leg Press",
             "Leg Press, 45-Degree (machine)",
             "Leg Press Calf Raise (machine)"])
    }

    /// A single-character token is word-prefix only, in the
    /// name or an alias — never a substring, never the
    /// haystack. "leg e" is the leg extensions, not every
    /// leg exercise whose name/equipment contains an e, and
    /// "t-bar row" is the T-Bar rows, not every row working
    /// a t-muscle.
    func testSingleCharacterTokenIsWordPrefixOnly() {
        XCTAssertEqual(
            ExerciseLibrary.search("leg e").map(\.name),
            ["Leg Extensions Isometric",
             "Seated Leg Extensions",
             "Single-Leg Extension"])

        XCTAssertEqual(
            searchNames([
                entry("barbell-row", "Barbell Row",
                      equipment: "Barbell",
                      primaryMuscles: ["triceps"]),
                entry("chest-t", "Chest-Supported T-Bar Row"),
                entry("t-bar", "T-Bar Row"),
            ], "t-bar row"),
            ["T-Bar Row", "Chest-Supported T-Bar Row"])
    }

    /// "row" has more than 40 matches: no cap cuts T-Bar
    /// Row off the end, every real row ranks above the
    /// substring-only Crow/Throw, and those two stay
    /// findable, last.
    func testRowHasNoCapAndSubstringMatchesRankLast() {
        let results = ExerciseLibrary.search("row")
        XCTAssertGreaterThan(results.count, 40)
        let names = results.map(\.name)
        let tBar = names.firstIndex(of: "T-Bar Row")
        XCTAssertNotNil(tBar)
        XCTAssertLessThan(
            tBar ?? .max, names.firstIndex(of: "Crow Pose") ?? .max)
        XCTAssertLessThan(
            tBar ?? .max,
            names.firstIndex(of: "Medicine Ball Side Throw") ?? .max)
        XCTAssertEqual(
            Array(names.suffix(2)),
            ["Crow Pose", "Medicine Ball Side Throw"])
    }

    /// Customs lead their own rank, and only their rank: a
    /// bundled exact name still beats a custom word-prefix
    /// match, and a bundled real row still beats a custom
    /// substring match.
    func testCustomBoostStaysWithinRank() {
        XCTAssertEqual(
            searchNames([
                entry("alpha", "Alpha Row"),
                entry("zulu", "Zulu Row", isCustom: true),
            ], "row"),
            ["Zulu Row", "Alpha Row"])

        XCTAssertEqual(
            searchNames([
                entry("zulu", "Zulu Row", isCustom: true),
                entry("plain", "Row"),
            ], "row"),
            ["Row", "Zulu Row"])

        XCTAssertEqual(
            searchNames([
                entry("crow", "Crow Pose", isCustom: true),
                entry("alpha", "Alpha Row"),
            ], "row"),
            ["Alpha Row", "Crow Pose"])
    }

    /// Alias regressions: an exact old/alternate name
    /// surfaces its exercise first, and an alias match never
    /// beats a visible exact name.
    func testAliasSearchRegressions() {
        XCTAssertEqual(
            ExerciseLibrary.search("EZ-Bar Lying Tricep Extension")
                .first?.id,
            "skull-crusher-lying-ez-bar-triceps-extension")
        XCTAssertEqual(
            ExerciseLibrary.search("Low Incline Smith Machine Press")
                .first?.id,
            "smith-machine-incline-bench-press")
        XCTAssertEqual(
            ExerciseLibrary.search("dumbbell flyes").first?.name,
            "Dumbbell Fly (flat bench)")
        XCTAssertEqual(
            ExerciseLibrary.search("chin-up").first?.name,
            "Chin-Up (bodyweight)")
        XCTAssertEqual(
            ExerciseLibrary.search("lat focused cable row").first?.name,
            "Seated Cable Row (lat focused)")

        XCTAssertEqual(
            searchNames([
                entry("other", "Other Curl", aliases: ["Spider Curl"]),
                entry("spider", "Spider Curl"),
            ], "spider curl"),
            ["Spider Curl", "Other Curl"])
    }

    /// Word-prefix tokens: consecutive beats in-order beats
    /// any-order (names are reverse-alphabetical on purpose,
    /// so only the subrank can produce this order); an
    /// exact-word anchor beats a pure substring match.
    func testConsecutiveBonusAndExactWordTier() {
        XCTAssertEqual(
            searchNames([
                entry("any", "Aardvark Row Cable"),
                entry("in-order", "Alpha Cable Seated Row"),
                entry("consecutive", "Zulu Seated Cable Row"),
            ], "cable row"),
            ["Zulu Seated Cable Row",
             "Alpha Cable Seated Row",
             "Aardvark Row Cable"])

        XCTAssertEqual(
            searchNames([
                entry("substring", "Alpha Leg Pressing"),
                entry("exact-word", "Zulu Leg Press"),
            ], "eg press"),
            ["Zulu Leg Press", "Alpha Leg Pressing"])

        // Word order stays free.
        XCTAssertTrue(
            ExerciseLibrary.search("press leg")
                .contains { $0.name.hasPrefix("Leg Press, 45-Degree") })
    }

    /// Equipment is in the pick haystack now (tier 6), below
    /// every name match; an empty query ranks nothing (the
    /// callers own their no-query lists).
    func testEquipmentHaystackAndEmptyQuery() {
        XCTAssertEqual(
            searchNames([
                entry("pushdown", "Alpha Pushdown",
                      equipment: "Cable machine"),
                entry("curl", "Zulu Cable Curl",
                      equipment: "Cable machine"),
            ], "cable"),
            ["Zulu Cable Curl", "Alpha Pushdown"])

        XCTAssertEqual(
            searchNames([entry("row", "T-Bar Row")], "  "), [])
    }
}

/// Patch 679: Navy estimate pin + Workout week jump.
final class Patch679Tests: XCTestCase {
    /// His numbers: waist 28.4, neck 13.4, height
    /// 6'1" (73 in), male reads 7.4% at one decimal —
    /// and must produce an estimate at all (the
    /// Simulator form showed none when the height
    /// carried smart quotes / a placeholder).
    func testNavyEstimatePatch679() {
        let estimate = navyBodyFatPercent(
            waist: 28.4, neck: 13.4, height: 73,
            hip: nil, isFemale: false)
        XCTAssertNotNil(estimate)
        XCTAssertEqual(
            String(format: "%.1f", estimate ?? 0), "7.4")
    }

    /// Week jump: same week 0, last week -1, three
    /// weeks back -3, future capped at 0 (Monday
    /// week start; Dec 30, 2026 is a Wednesday).
    func testWorkoutWeekOffsetPatch679() throws {
        let today = try makeTestDate(year: 2026, month: 12, day: 30)
        XCTAssertEqual(workoutWeekOffset(
            pickedDay: try makeTestDate(year: 2026, month: 12, day: 29),
            today: today, weekStart: .monday), 0)
        XCTAssertEqual(workoutWeekOffset(
            pickedDay: try makeTestDate(year: 2026, month: 12, day: 24),
            today: today, weekStart: .monday), -1)
        XCTAssertEqual(workoutWeekOffset(
            pickedDay: try makeTestDate(year: 2026, month: 12, day: 10),
            today: today, weekStart: .monday), -3)
        XCTAssertEqual(workoutWeekOffset(
            pickedDay: try makeTestDate(year: 2027, month: 1, day: 6),
            today: today, weekStart: .monday), 0)
    }
}
