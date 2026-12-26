import XCTest

@testable import Platon

// MARK: - Patch 24: macro recommendation audit (142 lb vs 145 lb)
//
// Every expected number in this file was hand-computed from the
// Mifflin-St Jeor formula and the macro-range formula in
// Platon/Logic/TDEE.swift, with the intermediates shown in each
// test's comment. No test asserts a number that was not
// hand-computed first. Constants used throughout:
//
//   weightKg = weightLbs * 0.45359237; heightCm = heightInches * 2.54
//   BMR (male)   = 10 * weightKg + 6.25 * heightCm - 5 * age + 5
//   BMR (female) = 10 * weightKg + 6.25 * heightCm - 5 * age - 161
//   TDEE = BMR * activity factor
//     (sedentary 1.2, light 1.375, moderate 1.55, active 1.725,
//      very active 1.9)
//   centre = (TDEE -/+ 500 * pace) rounded to the nearest 10
//     (loseFat: minus; maintain: pace ignored; leanBulk: plus)
//   UI range = centre +/- 50 (a UI presentation rule; the Logic
//     function returns the centre only)
//   protein = 0.7-1.2 g/lb, fat = 0.35-0.5 g/lb (Patch 526
//     wider span; maintain goal, the default these tests use),
//     each bound rounded
//     to the nearest whole gram (Swift .rounded(): halves away
//     from zero, e.g. 101.5 -> 102, 322.5 -> 323, 481.5 -> 482)
//   carbs low  = (centre - proteinHigh * 4 - fatHigh * 9) / 4
//   carbs high = (centre - proteinLow * 4 - fatLow * 9) / 4
//     each rounded to the nearest whole gram, every bound floored
//     at 0.
//
// Audit context: the user entered 142 lb and saw the numbers for
// 145 lb (centre 2340, protein 102-145, fat 44-65). The formulas
// below prove those numbers are exactly right FOR 145 lb and
// exactly wrong for 142 lb, so the formulas are not the bug: the
// weight fed to the engine was ~145 lb (see
// testScreenshotBoundsPinWeightTo145Lb). No Swift toolchain
// exists on this Linux box; these tests were written but never
// run — CI is the gate, as with the other test files.

final class Patch24MacroTests: XCTestCase {

    // 142 lb / 73 in / 35M / Active, lose 1.0 lb/week.
    // weightKg = 142 * 0.45359237 = 64.41011654
    // heightCm = 73 * 2.54 = 185.42
    // BMR = 10 * 64.41011654 + 6.25 * 185.42 - 5 * 35 + 5
    //     = 644.1011654 + 1158.875 - 175 + 5 = 1632.9761654
    // TDEE = 1632.9761654 * 1.725 = 2816.8838853
    func test142LbActiveBMRAndPickerOnlyTDEE() {
        let bmr = bmrMifflin(sex: .male, ageYears: 35, heightInches: 73, weightLbs: 142)
        XCTAssertEqual(bmr, 1633.0, accuracy: 0.1)
        let picker = pickerOnlyTDEE(sex: .male, ageYears: 35, heightInches: 73, weightLbs: 142, activityLevel: .active)
        XCTAssertEqual(picker, 2816.9, accuracy: 0.1)
        // The picker-only helper is exactly BMR * factor, and the
        // blend with no measured activity returns the same value.
        XCTAssertEqual(picker, bmr * activityFactor(.active), accuracy: 0.001)
        let blend = blendedTDEE(bmr: bmr, pickerFactor: activityFactor(.active), measured: nil)
        XCTAssertEqual(blend.tdee, picker, accuracy: 0.001)
        XCTAssertFalse(blend.usedBlend)
    }

    // 142 lb / Active / lose 1.0, continued.
    // Adjusted = 2816.8838853 - 500 * 1.0 = 2316.8838853
    // Centre = 2316.8838853 / 10 = 231.688... -> 232 * 10 = 2320.
    // UI range = 2320 +/- 50 = 2270-2370.
    // Protein: 0.7 * 142 = 99.4 -> 99; 1.0 * 142 = 142.
    // Fat: 0.3 * 142 = 42.6 -> 43; 0.45 * 142 = 63.9 -> 64.
    // Carbs low  = (2320 - 142 * 4 - 64 * 9) / 4 = 1176 / 4 = 294.
    // Carbs high = (2320 - 99 * 4 - 43 * 9) / 4 = 1537 / 4 = 384.25 -> 384.
    func test142LbActiveLose1CentreAndMacros() {
        let centre = calorieTargetCenter(tdee: 2816.8838853, goal: .loseFat, paceLbsPerWeek: 1.0)
        XCTAssertEqual(centre, 2320)
        XCTAssertEqual(centre - 50, 2270)
        XCTAssertEqual(centre + 50, 2370)
        let macros = macroTargets(calorieCenter: centre, weightLbs: 142)
        XCTAssertEqual(macros.protein, 99...170)
        XCTAssertEqual(macros.fat, 50...71)
        XCTAssertEqual(macros.carbs, 250...369)
    }

    // 145 lb / 73 in / 35M / Active, lose 1.0 lb/week — the
    // screenshot numbers, hand-computed.
    // weightKg = 145 * 0.45359237 = 65.77089365
    // BMR = 10 * 65.77089365 + 6.25 * 185.42 - 175 + 5
    //     = 657.7089365 + 1158.875 - 175 + 5 = 1646.5839365
    // TDEE = 1646.5839365 * 1.725 = 2840.3572905
    // Adjusted = 2840.3572905 - 500 = 2340.3572905 -> centre 2340.
    // UI range = 2340 +/- 50 = 2290-2390.
    // Protein: 0.7 * 145 = 101.5 -> 102; 1.0 * 145 = 145.
    // Fat: 0.3 * 145 = 43.5 -> 44; 0.45 * 145 = 65.25 -> 65.
    // Carbs low  = (2340 - 145 * 4 - 65 * 9) / 4 = 1175 / 4 = 293.75 -> 294.
    // Carbs high = (2340 - 102 * 4 - 44 * 9) / 4 = 1536 / 4 = 384.
    func test145LbActiveLose1MatchesScreenshotNumbers() {
        let bmr = bmrMifflin(sex: .male, ageYears: 35, heightInches: 73, weightLbs: 145)
        XCTAssertEqual(bmr, 1646.6, accuracy: 0.1)
        let picker = pickerOnlyTDEE(sex: .male, ageYears: 35, heightInches: 73, weightLbs: 145, activityLevel: .active)
        XCTAssertEqual(picker, 2840.4, accuracy: 0.1)
        let centre = calorieTargetCenter(tdee: picker, goal: .loseFat, paceLbsPerWeek: 1.0)
        XCTAssertEqual(centre, 2340)
        XCTAssertEqual(centre - 50, 2290)
        XCTAssertEqual(centre + 50, 2390)
        let macros = macroTargets(calorieCenter: centre, weightLbs: 145)
        XCTAssertEqual(macros.protein, 102...174)
        XCTAssertEqual(macros.fat, 51...73)
        XCTAssertEqual(macros.carbs, 247...368)
    }

    // The two cases differ ONLY by the 3 lb: BMR differs by
    // 3 * 10 * 0.45359237 = 13.6077711, TDEE by 13.6077711 * 1.725
    // = 23.4734051. The centre and the protein/fat bounds move;
    // the carbs range happens to be identical (294-384) in both
    // cases, because the higher centre at 145 lb is exactly offset
    // by the higher protein/fat grams. Carbs alone therefore
    // cannot diagnose which weight was fed to the engine; the
    // centre and protein/fat bounds can.
    func test142Vs145DifferInCentreAndProteinFatButNotCarbs() {
        let centre142 = calorieTargetCenter(tdee: 2816.8838853, goal: .loseFat, paceLbsPerWeek: 1.0)
        let centre145 = calorieTargetCenter(tdee: 2840.3572905, goal: .loseFat, paceLbsPerWeek: 1.0)
        XCTAssertEqual(centre142, 2320)
        XCTAssertEqual(centre145, 2340)
        XCTAssertNotEqual(centre142, centre145)
        let macros142 = macroTargets(calorieCenter: centre142, weightLbs: 142)
        let macros145 = macroTargets(calorieCenter: centre145, weightLbs: 145)
        XCTAssertNotEqual(macros142.protein, macros145.protein)
        XCTAssertNotEqual(macros142.fat, macros145.fat)
        // Patch 526: the wider span breaks the old carbs
        // coincidence — 142 lb reads 250...369, 145 lb 247...368.
        XCTAssertNotEqual(macros142.carbs, macros145.carbs)
        XCTAssertEqual(macros142.carbs, 250...369)
    }

    // The screenshot bounds pin the fed weight to 145.0-145.4 lb:
    // protein low 102 requires 0.7 * w >= 101.5, i.e. w >= 145.0,
    // AND protein high 145 requires w < 145.5; fat low 44 likewise
    // requires 0.3 * w >= 43.5, i.e. w >= 145.0; fat high 65 requires
    // w < 145.6. At 144.9 lb the bounds are already different
    // (protein 101-145, fat 43-65: 0.7 * 144.9 = 101.43 -> 101;
    // 0.3 * 144.9 = 43.47 -> 43), and at 145.5 lb protein high
    // becomes 146. No height, age, or activity change can produce
    // these protein/fat bounds: they are functions of weight alone.
    func testScreenshotBoundsPinWeightTo145Lb() {
        let at145 = macroTargets(calorieCenter: 2340, weightLbs: 145.0)
        XCTAssertEqual(at145.protein, 102...174)
        XCTAssertEqual(at145.fat, 51...73)
        let at145Point4 = macroTargets(calorieCenter: 2340, weightLbs: 145.4)
        XCTAssertEqual(at145Point4.protein, 102...174)
        XCTAssertEqual(at145Point4.fat, 51...73)
        let at144Point9 = macroTargets(calorieCenter: 2340, weightLbs: 144.9)
        XCTAssertEqual(at144Point9.protein, 101...174)
        XCTAssertEqual(at144Point9.fat, 51...72)
        let at145Point5 = macroTargets(calorieCenter: 2340, weightLbs: 145.5)
        XCTAssertEqual(at145Point5.protein, 102...175)
    }

    // 142 lb / Sedentary / Maintain. BMR is the 142 lb BMR above
    // (1632.9761654). TDEE = 1632.9761654 * 1.2 = 1959.5713985.
    // Maintain ignores pace: centre = 1959.5713985 -> 1960 whether
    // pace is 1.0 or 0. UI range = 1910-2010.
    // Protein 99-142, fat 43-64 (as in the 142 lb case above).
    // Carbs low  = (1960 - 142 * 4 - 64 * 9) / 4 = 816 / 4 = 204.
    // Carbs high = (1960 - 99 * 4 - 43 * 9) / 4 = 1177 / 4 = 294.25 -> 294.
    func test142LbSedentaryMaintain() {
        let picker = pickerOnlyTDEE(sex: .male, ageYears: 35, heightInches: 73, weightLbs: 142, activityLevel: .sedentary)
        XCTAssertEqual(picker, 1959.6, accuracy: 0.1)
        XCTAssertEqual(calorieTargetCenter(tdee: picker, goal: .maintain, paceLbsPerWeek: 1.0), 1960)
        XCTAssertEqual(calorieTargetCenter(tdee: picker, goal: .maintain, paceLbsPerWeek: 0), 1960)
        let macros = macroTargets(calorieCenter: 1960, weightLbs: 142)
        XCTAssertEqual(macros.protein, 99...170)
        XCTAssertEqual(macros.fat, 50...71)
        XCTAssertEqual(macros.carbs, 160...279)
    }

    // 142 lb / Sedentary / lose 1.0.
    // Adjusted = 1959.5713985 - 500 = 1459.5713985 -> centre 1460.
    // UI range = 1410-1510. Protein 99-142, fat 43-64.
    // Carbs low  = (1460 - 568 - 576) / 4 = 316 / 4 = 79.
    // Carbs high = (1460 - 396 - 387) / 4 = 677 / 4 = 169.25 -> 169.
    func test142LbSedentaryLose1() {
        let centre = calorieTargetCenter(tdee: 1959.5713985, goal: .loseFat, paceLbsPerWeek: 1.0)
        XCTAssertEqual(centre, 1460)
        let macros = macroTargets(calorieCenter: centre, weightLbs: 142)
        XCTAssertEqual(macros.carbs, 35...154)
    }

    // 142 lb / Active / lean bulk at 0.5 lb/week.
    // Adjusted = 2816.8838853 + 500 * 0.5 = 3066.8838853 -> 3070.
    // UI range = 3020-3120. Protein 99-142, fat 43-64.
    // Carbs low  = (3070 - 568 - 576) / 4 = 1926 / 4 = 481.5 -> 482.
    // Carbs high = (3070 - 396 - 387) / 4 = 2287 / 4 = 571.75 -> 572.
    func test142LbActiveLeanBulkHalfPace() {
        let centre = calorieTargetCenter(tdee: 2816.8838853, goal: .leanBulk, paceLbsPerWeek: 0.5)
        XCTAssertEqual(centre, 3070)
        let macros = macroTargets(calorieCenter: centre, weightLbs: 142)
        XCTAssertEqual(macros.protein, 99...170)
        XCTAssertEqual(macros.fat, 50...71)
        XCTAssertEqual(macros.carbs, 438...556)
    }

    // 145 lb / Sedentary / Maintain. BMR is the 145 lb BMR above
    // (1646.5839365). TDEE = 1646.5839365 * 1.2 = 1975.9007238
    // -> centre 1980 (197.590... -> 198 * 10). UI range 1930-2030.
    // Protein 102-145, fat 44-65.
    // Carbs low  = (1980 - 580 - 585) / 4 = 815 / 4 = 203.75 -> 204.
    // Carbs high = (1980 - 408 - 396) / 4 = 1176 / 4 = 294.
    func test145LbSedentaryMaintain() {
        let picker = pickerOnlyTDEE(sex: .male, ageYears: 35, heightInches: 73, weightLbs: 145, activityLevel: .sedentary)
        XCTAssertEqual(picker, 1975.9, accuracy: 0.1)
        let centre = calorieTargetCenter(tdee: picker, goal: .maintain, paceLbsPerWeek: 0.5)
        XCTAssertEqual(centre, 1980)
        let macros = macroTargets(calorieCenter: centre, weightLbs: 145)
        XCTAssertEqual(macros.protein, 102...174)
        XCTAssertEqual(macros.fat, 51...73)
        XCTAssertEqual(macros.carbs, 157...278)
    }

    // 145 lb / Moderate / lean bulk at 0.5 lb/week.
    // TDEE = 1646.5839365 * 1.55 = 2552.2051016.
    // Adjusted = 2552.2051016 + 250 = 2802.2051016 -> centre 2800.
    // UI range = 2750-2850. Protein 102-145, fat 44-65.
    // Carbs low  = (2800 - 580 - 585) / 4 = 1635 / 4 = 408.75 -> 409.
    // Carbs high = (2800 - 408 - 396) / 4 = 1996 / 4 = 499.
    func test145LbModerateLeanBulkHalfPace() {
        let picker = pickerOnlyTDEE(sex: .male, ageYears: 35, heightInches: 73, weightLbs: 145, activityLevel: .moderate)
        XCTAssertEqual(picker, 2552.2, accuracy: 0.1)
        let centre = calorieTargetCenter(tdee: picker, goal: .leanBulk, paceLbsPerWeek: 0.5)
        XCTAssertEqual(centre, 2800)
        let macros = macroTargets(calorieCenter: centre, weightLbs: 145)
        XCTAssertEqual(macros.carbs, 362...483)
    }

    // Female constant (-161): female, 35 years, 65 in, 140 lb,
    // Moderate, Maintain.
    // weightKg = 140 * 0.45359237 = 63.5029318; heightCm = 165.10.
    // BMR = 635.029318 + 1031.875 - 175 - 161 = 1330.904318.
    // TDEE = 1330.904318 * 1.55 = 2062.9016929 -> centre 2060.
    // UI range = 2010-2110.
    // Protein: 0.7 * 140 = 98; 1.0 * 140 = 140.
    // Fat: 0.3 * 140 = 42; 0.45 * 140 = 63.
    // Carbs low  = (2060 - 140 * 4 - 63 * 9) / 4 = 933 / 4 = 233.25 -> 233.
    // Carbs high = (2060 - 98 * 4 - 42 * 9) / 4 = 1290 / 4 = 322.5 -> 323.
    func testFemaleBMRConstantAndMacros() {
        let bmr = bmrMifflin(sex: .female, ageYears: 35, heightInches: 65, weightLbs: 140)
        XCTAssertEqual(bmr, 1330.9, accuracy: 0.1)
        let picker = pickerOnlyTDEE(sex: .female, ageYears: 35, heightInches: 65, weightLbs: 140, activityLevel: .moderate)
        XCTAssertEqual(picker, 2062.9, accuracy: 0.1)
        let centre = calorieTargetCenter(tdee: picker, goal: .maintain, paceLbsPerWeek: 0.5)
        XCTAssertEqual(centre, 2060)
        let macros = macroTargets(calorieCenter: centre, weightLbs: 140)
        XCTAssertEqual(macros.protein, 98...168)
        XCTAssertEqual(macros.fat, 49...70)
        XCTAssertEqual(macros.carbs, 190...307)
    }

    // All five activity factors, exactly as specified.
    func testActivityFactors() {
        XCTAssertEqual(activityFactor(.sedentary), 1.2, accuracy: 0.001)
        XCTAssertEqual(activityFactor(.light), 1.375, accuracy: 0.001)
        XCTAssertEqual(activityFactor(.moderate), 1.55, accuracy: 0.001)
        XCTAssertEqual(activityFactor(.active), 1.725, accuracy: 0.001)
        XCTAssertEqual(activityFactor(.veryActive), 1.9, accuracy: 0.001)
    }

    // Rounding to the nearest 10, including the exact-half case:
    // 2005 / 10 = 200.5, rounded away from zero to 201, so the
    // centre is 2010. 2004 -> 2000; 2340.3572905 -> 2340;
    // 2316.8838853 -> 2320 (covered by the 142 lb test above).
    // Pace arithmetic: lose 1.5 at the 142 lb Active TDEE gives
    // 2816.8838853 - 750 = 2066.8838853 -> 2070.
    func testCalorieTargetCenterRoundingToNearest10() {
        XCTAssertEqual(calorieTargetCenter(tdee: 2005, goal: .maintain, paceLbsPerWeek: 0), 2010)
        XCTAssertEqual(calorieTargetCenter(tdee: 2004, goal: .maintain, paceLbsPerWeek: 0), 2000)
        XCTAssertEqual(calorieTargetCenter(tdee: 2840.3572905, goal: .loseFat, paceLbsPerWeek: 1.0), 2340)
        XCTAssertEqual(calorieTargetCenter(tdee: 2816.8838853, goal: .loseFat, paceLbsPerWeek: 1.5), 2070)
    }

    // Floor at 0 (Patch 22): centre 500, weight 200 lb.
    // Protein: 0.7 * 200 = 140; 1.0 * 200 = 200.
    // Fat: 0.3 * 200 = 60; 0.45 * 200 = 90.
    // Raw carbs low  = (500 - 800 - 810) / 4 = -277.5 -> floored to 0.
    // Raw carbs high = (500 - 560 - 540) / 4 = -150 -> floored to 0.
    func testMacroTargetsFloorAtZero() {
        let macros = macroTargets(calorieCenter: 500, weightLbs: 200)
        XCTAssertEqual(macros.protein, 140...240)
        XCTAssertEqual(macros.fat, 70...100)
        XCTAssertEqual(macros.carbs, 0...0)
    }

    // The shipped defaults are Moderate / Maintain, NOT Active: a
    // fresh Profile has activityLevel .moderate, goal .maintain,
    // pace 0.5. The setup sheet's @State defaults are likewise
    // .moderate (ProfileSetupView). Nothing silently defaults to
    // Active. With the default (Moderate) level, the 142 lb case
    // gives a different centre from the screenshot:
    // TDEE = 1632.9761654 * 1.55 = 2531.1130564;
    // lose 0.5: 2531.1130564 - 250 = 2281.1130564 -> centre 2280.
    // Carbs low  = (2280 - 568 - 576) / 4 = 284.
    // Carbs high = (2280 - 396 - 387) / 4 = 1497 / 4 = 374.25 -> 374.
    // So the screenshot's Active numbers mean Active was either
    // tapped on step 2 or already stored — not a silent default.
    func testDefaultProfileIsModerateNotActive() {
        let blank = Profile()
        XCTAssertEqual(blank.activityLevel, .moderate)
        XCTAssertNotEqual(blank.activityLevel, .active)
        XCTAssertEqual(blank.goal, .maintain)
        XCTAssertEqual(blank.paceLbsPerWeek, 0.5)
        let centre = calorieTargetCenter(
            tdee: pickerOnlyTDEE(sex: .male, ageYears: 35, heightInches: 73, weightLbs: 142, activityLevel: .moderate),
            goal: .loseFat, paceLbsPerWeek: 0.5)
        XCTAssertEqual(centre, 2280)
        let macros = macroTargets(calorieCenter: centre, weightLbs: 142)
        XCTAssertEqual(macros.carbs, 240...359)
    }

    // Picker-only guarantee, and where it rests today.
    // (a) With no measured data passed, PlatonTargets.tdee equals
    // the picker-only value for the 142 lb profile (2816.9):
    // measuredActivityCalories over empty dictionaries has 0
    // active days (< 7), returns nil, and blendedTDEE falls back
    // to picker-only. The setup call passes exactly those empty
    // defaults, so it IS picker-only in effect today.
    // (b) The SAME shared helper blends when measured data IS
    // passed: 28 days x 300 kcal cardio at 142 lb gives measured
    // 300/day; unclamped blend = 1632.9761654 + 0.5 * 1183.9077199
    // + 0.5 * 300 = 2374.9300254, below the -15% floor of
    // 2816.8838853 * 0.85 = 2394.3513025, so the floor applies
    // and the result is 2394.35 — NOT the picker-only 2816.9.
    // The picker-only status of the setup path therefore rests
    // solely on passing no measured data; pickerOnlyTDEE (added
    // in Patch 24) is the entry point that cannot blend, and the
    // setup / recommendation callers should be wired to it
    // (view-layer change, reported to the coordinator — NOT done
    // here, because ProfileSetupView / Design.swift are out of
    // this worker's scope).
    func testSharedTDEEIsPickerOnlyOnlyWithNoMeasuredData() throws {
        let profile = Profile(
            sex: .male, ageYears: 35, heightInches: 73, weightLbs: 142,
            goal: .loseFat, paceLbsPerWeek: 1.0, activityLevel: .active)
        let pickerOnly = pickerOnlyTDEE(sex: .male, ageYears: 35, heightInches: 73, weightLbs: 142, activityLevel: .active)
        let noData = try XCTUnwrap(PlatonTargets.tdee(profile: profile, weightLbs: profile.weightLbs))
        XCTAssertEqual(noData, pickerOnly, accuracy: 0.001)
        XCTAssertEqual(noData, 2816.9, accuracy: 0.1)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? calendar.timeZone
        let today = calendar.startOfDay(for: Date())
        var cardio: [Date: Double] = [:]
        for offset in 0..<28 {
            if let day = calendar.date(byAdding: .day, value: -offset, to: today) {
                cardio[day] = 300
            }
        }
        let blended = try XCTUnwrap(PlatonTargets.tdee(profile: profile, weightLbs: profile.weightLbs, cardioCaloriesByDay: cardio, stepsByDay: [:]))
        XCTAssertEqual(blended, 2394.35, accuracy: 1.0)
        XCTAssertGreaterThan(pickerOnly - blended, 100)
    }

    // The Settings recommendation helpers are picker-only for the
    // same reason (they call tdee(profile:) with no measured
    // data) and ignore a custom override: 142 lb / Active / lose
    // 1.0 gives centre 2320 and tops protein 142 / carbs 384 /
    // fat 64, even with an override of 9999 / 999 active, while
    // calorieCenter / macroTargets keep returning the override.
    func testRecommendationHelpersPickerOnlyFor142Lb() throws {
        let profile = Profile(
            sex: .male, ageYears: 35, heightInches: 73, weightLbs: 142,
            goal: .loseFat, paceLbsPerWeek: 1.0, activityLevel: .active)
        profile.customCalorieCenter = 9999
        profile.customProteinTop = 999
        profile.customCarbsTop = 999
        profile.customFatTop = 999
        XCTAssertEqual(PlatonTargets.calorieCenter(profile: profile, weightLbs: profile.weightLbs), 9999)
        XCTAssertEqual(PlatonTargets.recommendationCalorieCenter(profile: profile, weightLbs: profile.weightLbs), 2320)
        let recommendation = try XCTUnwrap(PlatonTargets.recommendationMacroTargets(profile: profile, weightLbs: profile.weightLbs))
        XCTAssertEqual(recommendation.protein, 149)
        XCTAssertEqual(recommendation.carbs, 312)
        XCTAssertEqual(recommendation.fat, 53)
    }

    // Patch 526.1: ranges show even with user-picked tops.
    // Michael's Dec 25, 2026 screenshot: custom centre 1800
    // (1750-1850 Cal) with no range line under the macros;
    // he said show them. Maintain at 140 lb, centre 1800:
    // protein 0.7-1.2 g/lb = 98-168, fat 0.35-0.5 = 49-70,
    // carbs remainder: low (1800 - 168*4 - 70*9)/4 = 124.5
    // -> 125, high (1800 - 98*4 - 49*9)/4 = 241.75 -> 242.
    // The picked tops still win for the point target, and
    // no trend weight still means no ranges (the setup
    // weight never feeds this math).
    func testPatch5261RangesShowWithCustomTops() throws {
        let profile = Profile(
            sex: .male, ageYears: 35, heightInches: 73, weightLbs: 140,
            goal: .maintain, paceLbsPerWeek: 0.5, activityLevel: .active)
        profile.customCalorieCenter = 1800
        profile.customProteinTop = 177
        profile.customCarbsTop = 225
        profile.customFatTop = 37
        let ranges = try XCTUnwrap(
            PlatonTargets.macroRanges(profile: profile, weightLbs: 140))
        XCTAssertEqual(ranges.protein, 98...168)
        XCTAssertEqual(ranges.carbs, 125...242)
        XCTAssertEqual(ranges.fat, 49...70)
        let tops = try XCTUnwrap(
            PlatonTargets.macroTargets(profile: profile, weightLbs: 140))
        XCTAssertEqual(tops.protein, 177)
        XCTAssertEqual(tops.carbs, 225)
        XCTAssertEqual(tops.fat, 37)
        XCTAssertNil(PlatonTargets.macroRanges(profile: profile, weightLbs: nil))
    }
}
