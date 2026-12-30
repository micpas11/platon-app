import Foundation
import XCTest

@testable import Platon

// MARK: - Profile setup (Patch 24)
//
// Pure-logic coverage for the setup rebuild in
// ProfileSetupView.swift. No Swift toolchain exists on this Linux
// box, so these tests were written but never run; CI is the gate.
//
// Covered here (all reachable without constructing SwiftUI views
// or SwiftData models):
// - `SetupRecommendation.resolve` parses the entered draft texts
//   ONLY: a blank, non-numeric, or out-of-range field resolves to
//   nil instead of silently reusing an old stored value. There is
//   no stored-profile input to the function at all, which is the
//   point — the nil-on-blank tests below are the regression cover
//   for the blank-keeps-stored path.
// - `SetupRecommendation.compute` is picker-only by construction
//   (Mifflin-St Jeor BMR x activity-picker factor, then
//   `calorieTargetCenter`, then macro ranges; the measured-activity
//   blend is never called). The TDEE formulas themselves are
//   unchanged and are covered by LogicTests.swift.
// - `ProfileSetupView.recordFirstRunCompletion` sets the
//   "platon.firstRunNeedsProgram" wizard-handoff flag in first-run
//   mode only, and is a no-op in edit mode.
//
// NOT covered here (view-bound, verify by code inspection + tap
// the exact flows on a phone): the label-left/field-right row
// layout, the "Set up your profile" title + no-prefill text, the
// removal of "Set up later" / Cancel in first-run mode,
// `.interactiveDismissDisabled(true)` on first-run setup, the
// onAppear prefill gate (`!isFirstRun`), the single primary
// "Use recommended" + "Pick my own" macros actions with no
// duplicated second button, and the toolbar back chevron.
//
// Pickup: project.yml lists the PlatonTests target sources as the
// whole `PlatonTests` folder, so this new file is picked up
// automatically by XcodeGen — no merge into an existing test file
// is needed.

final class Patch24SetupTests: XCTestCase {

    /// Resolve with valid imperial defaults (male, 35, 6 ft 1 in,
    /// 142 lb, Maintain, moderately active); override one field
    /// per test to probe a single failure.
    private func resolve(
        sex: Sex? = .male,
        ageText: String = "35",
        feetText: String = "6",
        inchesText: String = "1",
        heightCmText: String = "",
        weightText: String = "142",
        goal: Goal = .maintain,
        paceText: String = "0.5",
        activityLevel: ActivityLevel? = .moderate,
        useMetricLength: Bool = false,
        unitsWeight: UnitPreference = .pounds
    ) -> SetupDraftInputs? {
        SetupRecommendation.resolve(
            sex: sex,
            ageText: ageText,
            feetText: feetText,
            inchesText: inchesText,
            heightCmText: heightCmText,
            weightText: weightText,
            goal: goal,
            paceText: paceText,
            activityLevel: activityLevel,
            useMetricLength: useMetricLength,
            unitsWeight: unitsWeight
        )
    }

    // MARK: - Resolve: valid drafts

    func testResolveImperialValid() {
        let inputs = resolve()
        XCTAssertNotNil(inputs)
        XCTAssertEqual(inputs?.ageYears, 35)
        XCTAssertEqual(inputs?.heightInches, 73)
        XCTAssertEqual(inputs?.weightLbs, 142)
        XCTAssertEqual(inputs?.goal, .maintain)
        XCTAssertEqual(inputs?.paceLbsPerWeek, 0)
        XCTAssertEqual(inputs?.activityLevel, .moderate)
    }

    func testResolveHeightInchesOnly() {
        // Feet blank + inches entered is a complete height (5'10").
        let inputs = resolve(feetText: "", inchesText: "70")
        XCTAssertEqual(inputs?.heightInches, 70)
    }

    func testResolveHeightFeetOnly() {
        // Feet entered + inches blank is a complete height (6'0").
        let inputs = resolve(feetText: "6", inchesText: "")
        XCTAssertEqual(inputs?.heightInches, 72)
    }

    func testResolveMetricHeightAndKilograms() {
        // 185 cm -> 72.8346... in; 70 kg -> 154.3236... lb, using
        // the shared Logic conversion factors, not rounded literals.
        let inputs = resolve(
            sex: .female,
            ageText: "30",
            feetText: "",
            inchesText: "",
            heightCmText: "185",
            weightText: "70",
            goal: .loseFat,
            paceText: "0.5",
            activityLevel: .light,
            useMetricLength: true,
            unitsWeight: .kilograms
        )
        XCTAssertEqual(inputs?.heightInches ?? 0, 185 / 2.54, accuracy: 0.001)
        XCTAssertEqual(inputs?.weightLbs ?? 0, 70 / 0.45359237, accuracy: 0.001)
    }

    func testResolvePaceClampedToTwo() {
        let inputs = resolve(goal: .loseFat, paceText: "3")
        XCTAssertEqual(inputs?.paceLbsPerWeek, 2.0)
    }

    func testResolveMaintainPaceIgnored() {
        // Maintain has no pace: blank and even outlandish pace
        // text both resolve to the 0 sentinel, matching
        // calorieTargetCenter (which ignores pace for Maintain).
        XCTAssertEqual(resolve(goal: .maintain, paceText: "")?.paceLbsPerWeek, 0)
        XCTAssertEqual(resolve(goal: .maintain, paceText: "9")?.paceLbsPerWeek, 0)
    }

    // MARK: - Resolve: blank / missing / invalid drafts resolve to nil

    func testResolveBlankAgeReturnsNil() {
        XCTAssertNil(resolve(ageText: ""))
        XCTAssertNil(resolve(ageText: "   "))
    }

    func testResolveBlankHeightReturnsNil() {
        XCTAssertNil(resolve(feetText: "", inchesText: ""))
        XCTAssertNil(resolve(heightCmText: "", useMetricLength: true))
    }

    func testResolveBlankWeightReturnsNil() {
        XCTAssertNil(resolve(weightText: ""))
    }

    func testResolveMissingSexReturnsNil() {
        XCTAssertNil(resolve(sex: nil))
    }

    func testResolveMissingActivityReturnsNil() {
        // No activity level selected (the first-run starting state)
        // must not resolve to a default level.
        XCTAssertNil(resolve(activityLevel: nil))
    }

    func testResolveAgeOutOfRangeReturnsNil() {
        XCTAssertNil(resolve(ageText: "0"))
        XCTAssertNil(resolve(ageText: "121"))
    }

    func testResolveAgeNonNumericReturnsNil() {
        XCTAssertNil(resolve(ageText: "thirty-five"))
        XCTAssertNil(resolve(ageText: "35.5"))
    }

    func testResolveHeightOutOfRangeReturnsNil() {
        XCTAssertNil(resolve(feetText: "10", inchesText: "0"))
        XCTAssertNil(resolve(feetText: "1", inchesText: "0"))
    }

    func testResolveHeightNonNumericReturnsNil() {
        XCTAssertNil(resolve(feetText: "abc", inchesText: "70"))
        XCTAssertNil(resolve(feetText: "6", inchesText: "one"))
    }

    func testResolveNegativeHeightReturnsNil() {
        XCTAssertNil(resolve(feetText: "-6", inchesText: "1"))
    }

    func testResolveWeightOutOfRangeReturnsNil() {
        XCTAssertNil(resolve(weightText: "40"))
        XCTAssertNil(resolve(weightText: "601"))
        XCTAssertNil(resolve(weightText: "abc"))
    }

    func testResolveInvalidPaceReturnsNil() {
        XCTAssertNil(resolve(goal: .loseFat, paceText: ""))
        XCTAssertNil(resolve(goal: .loseFat, paceText: "0"))
        XCTAssertNil(resolve(goal: .loseFat, paceText: "-0.5"))
        XCTAssertNil(resolve(goal: .loseFat, paceText: "fast"))
    }

    // MARK: - Compute: picker-only recommendation

    // Dataset: male, 35 years, 73 in, 142 lb, moderately active
    // (factor 1.55), Maintain.
    // Arithmetic: weightKg = 142 * 0.45359237 = 64.4101;
    // heightCm = 73 * 2.54 = 185.42.
    // BMR = 10 * 64.4101 + 6.25 * 185.42 - 5 * 35 + 5 = 1632.98.
    // TDEE = 1632.98 * 1.55 = 2531.11; centre = 2530 (nearest 10).
    // Protein 0.7-1.0 g/lb -> 99-142 g; fat 0.3-0.45 g/lb -> 43-64 g.
    // Carbs: low = (2530 - 142*4 - 64*9) / 4 = 346.5 -> 347 and
    // high = (2530 - 99*4 - 43*9) / 4 = 436.75 -> 437, with Swift
    // .rounded() (half away from zero).
    func testComputePickerOnlyMaintain() {
        guard let inputs = resolve() else {
            return XCTFail("Valid drafts must resolve")
        }
        let rec = SetupRecommendation.compute(from: inputs)
        XCTAssertEqual(rec.tdee, 2531.11, accuracy: 0.5)
        XCTAssertEqual(rec.center, 2530)
        XCTAssertEqual(rec.ranges.protein, 99...142)
        XCTAssertEqual(rec.ranges.fat, 43...64)
        XCTAssertEqual(rec.ranges.carbs, 347...437)
    }

    func testComputeEqualsBmrTimesPickerFactor() {
        // Picker-only identity: the TDEE is exactly BMR x the
        // activity-picker factor, with no measured-activity blend
        // mixed in (any blend would move it off this value whenever
        // measured data existed; resolve/compute take no measured
        // data at all).
        guard let inputs = resolve() else {
            return XCTFail("Valid drafts must resolve")
        }
        let expected = bmrMifflin(
            sex: .male,
            ageYears: 35,
            heightInches: 73,
            weightLbs: 142
        ) * activityFactor(.moderate)
        let rec = SetupRecommendation.compute(from: inputs)
        XCTAssertEqual(rec.tdee, expected, accuracy: 0.001)
    }

    // Dataset: female, 30 years, 65 in, 140 lb, sedentary
    // (factor 1.2), Lose fat at 0.5 lb/week.
    // BMR = 10 * 63.5029 + 6.25 * 165.10 - 150 - 161 = 1355.90.
    // TDEE = 1627.09; centre = 1627.09 - 250 = 1377.09 -> 1380.
    // Protein 98-140 g; fat 42-63 g; carbs 63-153 g
    // (high: (1380 - 98*4 - 42*9) / 4 = 152.5 -> 153).
    func testComputeLoseFatFemale() {
        guard let inputs = resolve(
            sex: .female,
            ageText: "30",
            feetText: "5",
            inchesText: "5",
            weightText: "140",
            goal: .loseFat,
            paceText: "0.5",
            activityLevel: .sedentary
        ) else {
            return XCTFail("Valid drafts must resolve")
        }
        let rec = SetupRecommendation.compute(from: inputs)
        XCTAssertEqual(rec.tdee, 1627.09, accuracy: 0.5)
        XCTAssertEqual(rec.center, 1380)
        XCTAssertEqual(rec.ranges.protein, 98...140)
        XCTAssertEqual(rec.ranges.fat, 42...63)
        XCTAssertEqual(rec.ranges.carbs, 63...153)
    }

    func testComputeLeanBulkCenter() {
        // Same male dataset, Lean bulk at 0.5 lb/week:
        // centre = 2531.11 + 250 = 2781.11 -> 2780.
        guard let inputs = resolve(goal: .leanBulk, paceText: "0.5") else {
            return XCTFail("Valid drafts must resolve")
        }
        let rec = SetupRecommendation.compute(from: inputs)
        XCTAssertEqual(rec.center, 2780)
    }

    // MARK: - First-run wizard handoff flag

    private func makeIsolatedDefaults() throws -> UserDefaults {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "com.platon.Patch24SetupTests"))
        defaults.removeObject(forKey: ProfileSetupView.firstRunNeedsProgramKey)
        return defaults
    }

    func testRecordFirstRunCompletionSetsFlag() throws {
        let defaults = try makeIsolatedDefaults()
        ProfileSetupView.recordFirstRunCompletion(isFirstRun: true, defaults: defaults)
        XCTAssertTrue(defaults.bool(forKey: ProfileSetupView.firstRunNeedsProgramKey))
        XCTAssertEqual(ProfileSetupView.firstRunNeedsProgramKey, "platon.firstRunNeedsProgram")
        defaults.removeObject(forKey: ProfileSetupView.firstRunNeedsProgramKey)
    }

    func testRecordFirstRunCompletionEditModeIsNoop() throws {
        let defaults = try makeIsolatedDefaults()
        ProfileSetupView.recordFirstRunCompletion(isFirstRun: false, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: ProfileSetupView.firstRunNeedsProgramKey))
    }

    func testRecordFirstRunCompletionEditModeDoesNotClearFlag() throws {
        // A pre-existing flag (set by an earlier first run, awaiting
        // the wizard) must survive an edit-mode save: editing
        // neither sets nor clears it.
        let defaults = try makeIsolatedDefaults()
        defaults.set(true, forKey: ProfileSetupView.firstRunNeedsProgramKey)
        ProfileSetupView.recordFirstRunCompletion(isFirstRun: false, defaults: defaults)
        XCTAssertTrue(defaults.bool(forKey: ProfileSetupView.firstRunNeedsProgramKey))
        defaults.removeObject(forKey: ProfileSetupView.firstRunNeedsProgramKey)
    }

    // MARK: - Patch 342: one height field, 6'1"

    func testHeightFormat() {
        XCTAssertEqual(formatHeightFeetInches(totalInches: 73), "6'1\"")
        XCTAssertEqual(formatHeightFeetInches(totalInches: 73.5), "6'1.5\"")
        XCTAssertEqual(formatHeightFeetInches(totalInches: 71.96), "6'0\"")
        XCTAssertEqual(formatHeightFeetInches(totalInches: 60), "5'0\"")
    }

    func testHeightParse() {
        XCTAssertEqual(parseHeightFeetInches("6'1\"")?.feet, "6")
        XCTAssertEqual(parseHeightFeetInches("6'1\"")?.inches, "1")
        XCTAssertEqual(parseHeightFeetInches("6'1")?.inches, "1")
        XCTAssertEqual(parseHeightFeetInches("6 1")?.inches, "1")
        XCTAssertEqual(parseHeightFeetInches("6ft 1in")?.feet, "6")
        XCTAssertEqual(parseHeightFeetInches("6 feet 1 inch")?.inches, "1")
        XCTAssertEqual(parseHeightFeetInches("6\u{2019}1\u{201D}")?.inches, "1")
        // Patch 679: opening smart quotes parse too —
        // they were rejected while closing ones worked.
        XCTAssertEqual(parseHeightFeetInches("6\u{2018}1\u{201C}")?.feet, "6")
        XCTAssertEqual(parseHeightFeetInches("6\u{2018}1\u{201C}")?.inches, "1")
        XCTAssertEqual(parseHeightFeetInches("6\u{2032}1\u{2033}")?.inches, "1")
        XCTAssertEqual(parseHeightFeetInches("6`1")?.inches, "1")
        XCTAssertEqual(parseHeightFeetInches("73")?.feet, "6")
        XCTAssertEqual(parseHeightFeetInches("73")?.inches, "1")
        XCTAssertEqual(parseHeightFeetInches("6")?.feet, "6")
        XCTAssertEqual(parseHeightFeetInches("6")?.inches, "")
        XCTAssertEqual(parseHeightFeetInches("")?.feet, "")
        XCTAssertEqual(parseHeightFeetInches("5'13\"")?.inches, "13")
        XCTAssertNil(parseHeightFeetInches("tall"))
        XCTAssertNil(parseHeightFeetInches("15"))
    }
}
