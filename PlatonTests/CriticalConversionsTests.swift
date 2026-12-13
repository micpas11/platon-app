import XCTest

@testable import Platon

// MARK: - Food amount scale (C-1 / C-2)
//
// Hand-computed cases for `scaleForAmount`, the single code path
// `AddFoodView.scale` delegates to. Nutrients are per ONE listed
// serving, and `servingWeightGrams` is the grams in ONE listed
// serving, so the mass branch returns `servingsForGrams` directly —
// dividing again by `serving` under-scaled mass amounts ~100x for
// 100 g servings. These tests were written but never run: no Swift
// toolchain exists on this Linux box; CI is the gate.

final class CriticalConversionsTests: XCTestCase {

    /// Weight-unit table matching AddFoodView's table (grams per unit).
    private let gramsPerUnit: [String: Double] = [
        "g": 1, "oz": 28.3495, "lb": 453.592, "kg": 1000,
    ]

    // MARK: Serving-unit branch

    // OFF food: serving 100, unit "g", serving weight 100 g.
    // 99 g is 99/100 = 0.99 listed servings.
    func testScaleServingUnitBranchOffFood() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 99, selectedUnit: "g", serving: 100, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: gramsPerUnit["g"]))
        XCTAssertEqual(scale, 0.99, accuracy: 0.000001)
    }

    // 1 slice of a 2-slice listed serving is half a serving.
    func testScaleServingUnitBranchCustomFood() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 1, selectedUnit: "slice", serving: 2, servingUnit: "slice",
            servingWeightGrams: 60, gramsPerUnit: nil))
        XCTAssertEqual(scale, 0.5, accuracy: 0.000001)
    }

    // MARK: Mass branch (servingsForGrams directly, no second division)

    // Custom food: serving 2 slices weighing 60 g in total.
    // 60 g is 60/60 = 1.0 listed serving (NOT 1.0/2 = 0.5).
    func testScaleMassBranchCustomFoodFullServing() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 60, selectedUnit: "g", serving: 2, servingUnit: "slice",
            servingWeightGrams: 60, gramsPerUnit: gramsPerUnit["g"]))
        XCTAssertEqual(scale, 1.0, accuracy: 0.000001)
    }

    // Same food, half the weight: 30/60 = 0.5 listed servings.
    func testScaleMassBranchCustomFoodHalfServing() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 30, selectedUnit: "g", serving: 2, servingUnit: "slice",
            servingWeightGrams: 60, gramsPerUnit: gramsPerUnit["g"]))
        XCTAssertEqual(scale, 0.5, accuracy: 0.000001)
    }

    // OFF food in ounces: 3.5 oz = 3.5 * 28.3495 = 99.22325 g;
    // 99.22325/100 = 0.9922325 listed servings (NOT /100 again).
    func testScaleMassBranchOffFoodOunces() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 3.5, selectedUnit: "oz", serving: 100, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: gramsPerUnit["oz"]))
        XCTAssertEqual(scale, 0.9922325, accuracy: 0.0000001)
    }

    // 1 lb = 453.592 g; 453.592/100 = 4.53592 listed servings.
    func testScaleMassBranchPounds() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 1, selectedUnit: "lb", serving: 100, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: gramsPerUnit["lb"]))
        XCTAssertEqual(scale, 4.53592, accuracy: 0.000001)
    }

    // No serving weight listed: mass conversion is honestly
    // unavailable, never guessed.
    func testScaleMassBranchMissingServingWeightIsNil() {
        XCTAssertNil(scaleForAmount(
            amount: 60, selectedUnit: "g", serving: 2, servingUnit: "slice",
            servingWeightGrams: nil, gramsPerUnit: gramsPerUnit["g"]))
    }

    func testScaleMassBranchNonPositiveServingWeightIsNil() {
        XCTAssertNil(scaleForAmount(
            amount: 60, selectedUnit: "g", serving: 2, servingUnit: "slice",
            servingWeightGrams: 0, gramsPerUnit: gramsPerUnit["g"]))
        XCTAssertNil(scaleForAmount(
            amount: 60, selectedUnit: "g", serving: 2, servingUnit: "slice",
            servingWeightGrams: -5, gramsPerUnit: gramsPerUnit["g"]))
    }

    // MARK: Volume branch

    // 1 cup of a food whose listed serving is 1 cup: 1.0.
    func testScaleVolumeBranchOneCupServing() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 1, selectedUnit: "cup", serving: 1, servingUnit: "cup",
            servingWeightGrams: nil, gramsPerUnit: nil))
        XCTAssertEqual(scale, 1.0, accuracy: 0.000001)
    }

    // 1 cup of a 2-cup listed serving: half a serving.
    // (1 * 236.588 / 236.588) / 2 = 0.5.
    func testScaleVolumeBranchHalfOfTwoCupServing() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 1, selectedUnit: "cup", serving: 2, servingUnit: "cup",
            servingWeightGrams: nil, gramsPerUnit: nil))
        XCTAssertEqual(scale, 0.5, accuracy: 0.000001)
    }

    // 500 ml of a 250 ml listed serving: 2.0.
    func testScaleVolumeBranchMillilitres() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 500, selectedUnit: "ml", serving: 250, servingUnit: "ml",
            servingWeightGrams: nil, gramsPerUnit: nil))
        XCTAssertEqual(scale, 2.0, accuracy: 0.000001)
    }

    // MARK: Unavailable conversions

    // Volume unit against a weight serving (density unknown), and
    // a non-convertible unit, are both honestly unavailable.
    func testScaleUnavailableConversionsAreNil() {
        XCTAssertNil(scaleForAmount(
            amount: 1, selectedUnit: "cup", serving: 100, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: nil))
        XCTAssertNil(scaleForAmount(
            amount: 1, selectedUnit: "bottle", serving: 100, servingUnit: "g",
            servingWeightGrams: nil, gramsPerUnit: nil))
    }

    // MARK: Zero / non-positive / non-finite guards (C-2)

    func testScaleZeroServingIsNilInEveryBranch() {
        // Serving-unit branch (the Bubly case: serving 0.0, "bottle").
        XCTAssertNil(scaleForAmount(
            amount: 1, selectedUnit: "bottle", serving: 0, servingUnit: "bottle",
            servingWeightGrams: nil, gramsPerUnit: nil))
        // Mass branch.
        XCTAssertNil(scaleForAmount(
            amount: 60, selectedUnit: "g", serving: 0, servingUnit: "slice",
            servingWeightGrams: 60, gramsPerUnit: gramsPerUnit["g"]))
        // Volume branch.
        XCTAssertNil(scaleForAmount(
            amount: 1, selectedUnit: "cup", serving: 0, servingUnit: "cup",
            servingWeightGrams: nil, gramsPerUnit: nil))
    }

    func testScaleNegativeAndNonFiniteServingIsNil() {
        XCTAssertNil(scaleForAmount(
            amount: 1, selectedUnit: "g", serving: -100, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: gramsPerUnit["g"]))
        XCTAssertNil(scaleForAmount(
            amount: 1, selectedUnit: "g", serving: .infinity, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: gramsPerUnit["g"]))
        XCTAssertNil(scaleForAmount(
            amount: 1, selectedUnit: "g", serving: .nan, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: gramsPerUnit["g"]))
    }

    func testScaleNonPositiveAndNonFiniteAmountIsNil() {
        XCTAssertNil(scaleForAmount(
            amount: 0, selectedUnit: "g", serving: 100, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: gramsPerUnit["g"]))
        XCTAssertNil(scaleForAmount(
            amount: -5, selectedUnit: "g", serving: 100, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: gramsPerUnit["g"]))
        XCTAssertNil(scaleForAmount(
            amount: .infinity, selectedUnit: "g", serving: 100, servingUnit: "g",
            servingWeightGrams: 100, gramsPerUnit: gramsPerUnit["g"]))
    }

    // A result that overflows to infinity is nil, never +inf:
    // 1e308 g against a 1e-300 g serving weight.
    func testScaleOverflowingResultIsNil() {
        XCTAssertNil(scaleForAmount(
            amount: 1e308, selectedUnit: "g", serving: 100, servingUnit: "g",
            servingWeightGrams: 1e-300, gramsPerUnit: gramsPerUnit["g"]))
    }
}

// MARK: - cleanNumber (C-2)

final class CleanNumberTests: XCTestCase {

    func testCleanNumberNonFiniteIsPlaceholder() {
        XCTAssertEqual(Double.infinity.cleanNumber, "—")
        XCTAssertEqual((-Double.infinity).cleanNumber, "—")
        XCTAssertEqual(Double.nan.cleanNumber, "—")
    }

    func testCleanNumberFiniteValues() {
        XCTAssertEqual(100.0.cleanNumber, "100")
        XCTAssertEqual(0.0.cleanNumber, "0")
        XCTAssertEqual(2.5.cleanNumber, "2.5")
        XCTAssertEqual(1.26.cleanNumber, "1.3")
    }
}

// MARK: - remainingText (Patch 22 DESIGN-CONSISTENCY decision)
//
// `remainingText` formats amounts with `Double.cleanNumber`
// (whole or one decimal), matching every neighbouring number on
// the Nutrition cards. The previous two-decimal format was
// deliberate formatting, not an accidental bug, but it diverged
// from `cleanNumber` on the same cards ("2508.82", "0.75").
// Every expected value below is hand-computed from the
// subtraction plus `cleanNumber`: whole numbers print without a
// decimal part, otherwise `%.1f` (one decimal).
//
// Reconciled in Patch 22: `LogicTests.swift` `testRemainingText`
// now asserts "0.8 g remaining" for a 0.75 difference, matching
// this class (verified in-tree by the coordinator).

final class RemainingTextTests: XCTestCase {

    // Screenshot values: 2650 - 141.2 = 2508.8 -> "2508.8";
    // 142 - 16.5 = 125.5 -> "125.5".
    func testRemainingTextScreenshotValuesUseOneDecimal() {
        XCTAssertEqual(
            remainingText(consumed: 141.2, top: 2650, unit: "calories"),
            "2508.8 calories remaining")
        XCTAssertEqual(
            remainingText(consumed: 16.5, top: 142, unit: "g"),
            "125.5 g remaining")
    }

    // Over: 1800 - 1770 = 30 (whole); 101.26 - 100 = 1.26 -> "1.3".
    func testRemainingTextOverCase() {
        XCTAssertEqual(
            remainingText(consumed: 1800, top: 1770, unit: "cal"),
            "30 cal over")
        XCTAssertEqual(
            remainingText(consumed: 101.26, top: 100, unit: "g"),
            "1.3 g over")
    }

    // Exactly at the top keeps the exact "0 <unit> remaining" text.
    func testRemainingTextExactTopCase() {
        XCTAssertEqual(
            remainingText(consumed: 1770, top: 1770, unit: "cal"),
            "0 cal remaining")
        XCTAssertEqual(
            remainingText(consumed: 142, top: 142, unit: "g"),
            "0 g remaining")
    }

    // Two-decimal differences round to one decimal, as `cleanNumber`
    // does: 100 - 99.25 = 0.75 -> "0.8" (NOT "0.75");
    // 1.26 - 0 = 1.26 -> "1.3"; 100 - 87.66 = 12.34 -> "12.3".
    func testRemainingTextTwoDecimalDifferencesRoundToOneDecimal() {
        XCTAssertEqual(
            remainingText(consumed: 99.25, top: 100, unit: "g"),
            "0.8 g remaining")
        XCTAssertEqual(
            remainingText(consumed: 0, top: 1.26, unit: "g"),
            "1.3 g remaining")
        XCTAssertEqual(
            remainingText(consumed: 87.66, top: 100, unit: "g"),
            "12.3 g remaining")
    }

    // Tiny difference: 100 - 99.996 = 0.004 -> `%.1f` is "0.0",
    // so `cleanNumber` gives "0.0", NOT "0". (The Patch 22 task
    // brief's example "0.004 -> 0" does not hold under
    // `cleanNumber`; see Sweep 10 §4, which records clean "0.0"
    // for 0.004. If "0" is wanted, `cleanNumber` itself — used
    // at ~60 call sites — must change, which is out of scope.)
    func testRemainingTextTinyDifferenceFormatsAsZeroPointZero() {
        XCTAssertEqual(
            remainingText(consumed: 99.996, top: 100, unit: "g"),
            "0.0 g remaining")
    }
}

// MARK: - FoodItem optionality (M-9)

final class FoodItemOptionalMacrosTests: XCTestCase {

    // A bundled-style entry with null carbs/fat must decode with
    // those fields nil — not be dropped, and not zero-filled.
    // (The 34 screenshot-derived entries in foods.json have exactly
    // this shape: null carbs/fat, calories and protein present.)
    func testFoodItemDecodesWithNullCarbsAndFat() throws {
        let json = """
        {"name":"Test Food","brand":"Test","serving":2,"servingUnit":"slice","calories":70,"protein":10,"carbs":null,"fat":null,"fiber":null,"sugar":null,"sodium":null,"barcode":null,"source":"User app screenshot","servingWeightGrams":null}
        """
        let item = try XCTUnwrap(JSONDecoder().decode(FoodItem.self, from: Data(json.utf8)))
        XCTAssertNil(item.carbs)
        XCTAssertNil(item.fat)
        XCTAssertEqual(item.calories, 70)
        XCTAssertEqual(item.protein, 10)
        XCTAssertEqual(item.serving, 2)
    }

    // The zero-serving bundled food (Bubly Burst Peach Mango,
    // barcode 0810055455201) still decodes, so it stays findable;
    // the scale guard above is what keeps it from producing an
    // infinite entry. foods.json itself is untouched.
    func testFoodItemDecodesWithZeroServing() throws {
        let json = """
        {"name":"Bubly Burst Peach Mango","brand":"Sodastream","serving":0.0,"servingUnit":"bottle","calories":5,"protein":0.0,"carbs":1.0,"fat":0.0,"fiber":null,"sugar":0.0,"sodium":65,"barcode":"0810055455201","source":"Bundled database","servingWeightGrams":null}
        """
        let item = try XCTUnwrap(JSONDecoder().decode(FoodItem.self, from: Data(json.utf8)))
        XCTAssertEqual(item.serving, 0)
        XCTAssertEqual(item.barcode, "0810055455201")
        XCTAssertNil(scaleForAmount(
            amount: 1, selectedUnit: item.servingUnit, serving: item.serving,
            servingUnit: item.servingUnit, servingWeightGrams: item.servingWeightGrams,
            gramsPerUnit: nil))
    }

    // Encoding a nil-macros item omits the keys, and decoding the
    // result round-trips the nils.
    func testFoodItemEncodeDecodeRoundTripPreservesNilMacros() throws {
        let item = FoodItem(
            name: "Test Food", brand: nil, serving: 2, servingUnit: "slice",
            calories: 70, protein: 10, carbs: nil, fat: nil,
            fiber: nil, sugar: nil, sodium: nil, barcode: nil,
            source: "Test", servingWeightGrams: nil)
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(FoodItem.self, from: data)
        XCTAssertNil(decoded.carbs)
        XCTAssertNil(decoded.fat)
    }

    // MARK: Household-unit pivot (Patch 93.1, G1)

    // Jif Crunchy (OFF record, barcode 0051500255605): serving
    // 2 tbsp, 36 g per serving, 18 g per tablespoon. 36 g and
    // 2 tbsp are the same physical amount: identical scales.
    func testScaleHouseholdPivotGramsEqualsTablespoons() throws {
        let weights = ["tbsp": 18.0]
        let grams = try XCTUnwrap(scaleForAmount(
            amount: 36, selectedUnit: "g", serving: 2, servingUnit: "tbsp",
            servingWeightGrams: 36, gramsPerUnit: gramsPerUnit["g"],
            unitWeightsGrams: weights))
        let tbsp = try XCTUnwrap(scaleForAmount(
            amount: 2, selectedUnit: "tbsp", serving: 2, servingUnit: "tbsp",
            servingWeightGrams: 36, gramsPerUnit: nil,
            unitWeightsGrams: weights))
        XCTAssertEqual(grams, 1.0, accuracy: 0.000001)
        XCTAssertEqual(tbsp, 1.0, accuracy: 0.000001)
        let halfGrams = try XCTUnwrap(scaleForAmount(
            amount: 18, selectedUnit: "g", serving: 2, servingUnit: "tbsp",
            servingWeightGrams: 36, gramsPerUnit: gramsPerUnit["g"],
            unitWeightsGrams: weights))
        let halfTbsp = try XCTUnwrap(scaleForAmount(
            amount: 1, selectedUnit: "tbsp", serving: 2, servingUnit: "tbsp",
            servingWeightGrams: 36, gramsPerUnit: nil,
            unitWeightsGrams: weights))
        XCTAssertEqual(halfGrams, 0.5, accuracy: 0.000001)
        XCTAssertEqual(halfTbsp, 0.5, accuracy: 0.000001)
    }

    // Weights alone (no explicit serving weight): grams per
    // serving derives from the weighted serving unit — 2 tbsp
    // at 16 g per tablespoon is 32 g per serving, so 32 g is
    // one listed serving.
    func testScaleHouseholdPivotWithoutServingWeight() throws {
        let scale = try XCTUnwrap(scaleForAmount(
            amount: 32, selectedUnit: "g", serving: 2, servingUnit: "tbsp",
            servingWeightGrams: nil, gramsPerUnit: gramsPerUnit["g"],
            unitWeightsGrams: ["tbsp": 16.0]))
        XCTAssertEqual(scale, 1.0, accuracy: 0.000001)
    }

    // No verified weights and no serving weight: a household
    // unit still cannot convert to grams — honestly nil, never
    // guessed from a generic density.
    func testScaleHouseholdPivotWeightlessFoodIsNil() {
        XCTAssertNil(scaleForAmount(
            amount: 60, selectedUnit: "g", serving: 2, servingUnit: "slice",
            servingWeightGrams: nil, gramsPerUnit: gramsPerUnit["g"],
            unitWeightsGrams: nil))
        XCTAssertNil(scaleForAmount(
            amount: 1, selectedUnit: "tbsp", serving: 2, servingUnit: "slice",
            servingWeightGrams: nil, gramsPerUnit: nil,
            unitWeightsGrams: nil))
    }

    // A serving expressed in a mass unit needs no stored
    // weight: 100 g is 100 g, so 50 g is half a serving and
    // 3.5 oz converts exactly. (Behaviour change, Patch 93.1:
    // this used to be nil without servingWeightGrams.)
    func testScaleMassServingDerivesGramsPerServing() throws {
        let half = try XCTUnwrap(scaleForAmount(
            amount: 50, selectedUnit: "g", serving: 100, servingUnit: "g",
            servingWeightGrams: nil, gramsPerUnit: gramsPerUnit["g"]))
        XCTAssertEqual(half, 0.5, accuracy: 0.000001)
        let ounces = try XCTUnwrap(scaleForAmount(
            amount: 3.5, selectedUnit: "oz", serving: 100, servingUnit: "g",
            servingWeightGrams: nil, gramsPerUnit: gramsPerUnit["oz"]))
        XCTAssertEqual(ounces, 0.9922325, accuracy: 0.0000001)
    }

    // An explicit serving weight wins over the derivation.
    func testGramsPerListedServingExplicitWeightWins() {
        XCTAssertEqual(
            gramsPerListedServing(serving: 100, servingUnit: "g", servingWeightGrams: 90),
            90)
        XCTAssertEqual(
            gramsPerListedServing(serving: 2, servingUnit: "tbsp", servingWeightGrams: 36, unitWeightsGrams: ["tbsp": 16.0]),
            36)
        XCTAssertEqual(
            gramsPerListedServing(serving: 2, servingUnit: "tbsp", servingWeightGrams: nil, unitWeightsGrams: ["tbsp": 16.0]),
            32)
        XCTAssertNil(
            gramsPerListedServing(serving: 2, servingUnit: "slice", servingWeightGrams: nil, unitWeightsGrams: nil))
    }

    // Per-unit weight lookup: case-insensitive, trimmed, and a
    // non-positive stored weight is ignored, never used.
    func testGramsPerHouseholdUnitMatching() {
        XCTAssertEqual(gramsPerHouseholdUnit("tbsp", unitWeightsGrams: ["Tbsp": 16.0]), 16.0)
        XCTAssertEqual(gramsPerHouseholdUnit(" tbsp ", unitWeightsGrams: ["tbsp": 16.0]), 16.0)
        XCTAssertNil(gramsPerHouseholdUnit("tbsp", unitWeightsGrams: ["tbsp": 0.0]))
        XCTAssertNil(gramsPerHouseholdUnit("tbsp", unitWeightsGrams: ["tbsp": -3.0]))
        XCTAssertNil(gramsPerHouseholdUnit("tbsp", unitWeightsGrams: nil))
        XCTAssertNil(gramsPerHouseholdUnit("cup", unitWeightsGrams: ["tbsp": 16.0]))
    }

    // The picker offers exactly the convertible units: the
    // serving unit first, mass units (weights known), then the
    // volume units (the serving is itself a volume). Patch 197:
    // the "serving" unit joins whenever the serving weight is
    // known, between the mass and volume families.
    func testPortionUnitOptionsWeightedTablespoonFood() {
        XCTAssertEqual(
            portionUnitOptions(servingUnit: "tbsp", servingWeightGrams: 36, unitWeightsGrams: ["tbsp": 18.0]),
            ["tbsp", "g", "oz", "lb", "kg", "serving", "ml", "fl oz", "cup", "tsp"])
    }

    func testPortionUnitOptionsMassServingWithoutWeight() {
        XCTAssertEqual(
            portionUnitOptions(servingUnit: "g", servingWeightGrams: nil),
            ["g", "oz", "lb", "kg"])
    }

    func testPortionUnitOptionsWeightlessSlice() {
        XCTAssertEqual(
            portionUnitOptions(servingUnit: "slice", servingWeightGrams: nil),
            ["slice"])
    }

    // MARK: - Patch 197: "serving" unit, custom units, suggestions

    func testServingUnitOfferedForBread() {
        // The worked example: 28 g serving, no unit map — the
        // menu gains exactly "serving" after the mass units.
        XCTAssertEqual(
            portionUnitOptions(servingUnit: "g", servingWeightGrams: 28, unitWeightsGrams: nil),
            ["g", "oz", "lb", "kg", "serving"])
    }

    func testServingScaleThreeServings() {
        let scale = scaleForAmount(
            amount: 3, selectedUnit: "serving",
            serving: 28, servingUnit: "g", servingWeightGrams: 28,
            gramsPerUnit: gramsPerMassUnit("serving"), unitWeightsGrams: nil)
        XCTAssertEqual(scale, 3)
    }

    func testServingScaleDerivesFromMassServing() {
        // No explicit serving weight, but the listed serving IS
        // 28 g: grams-per-listed-serving derives exactly, so the
        // engine converts. (The menu offer stays gated on the
        // explicit weight; the engine never guesses either way.)
        let scale = scaleForAmount(
            amount: 3, selectedUnit: "serving",
            serving: 28, servingUnit: "g", servingWeightGrams: nil,
            gramsPerUnit: nil, unitWeightsGrams: nil)
        XCTAssertEqual(scale, 3)
    }

    func testServingScaleNilWithoutAnyBridge() {
        XCTAssertNil(scaleForAmount(
            amount: 3, selectedUnit: "serving",
            serving: 1, servingUnit: "slice", servingWeightGrams: nil,
            gramsPerUnit: nil, unitWeightsGrams: nil))
    }

    func testServingDoesNotShadowMapServingWeight() {
        // A verified map "serving" weight keeps its own pivot:
        // 2 servings x 30 g / 28 g per listed serving.
        let scale = scaleForAmount(
            amount: 2, selectedUnit: "serving",
            serving: 28, servingUnit: "g", servingWeightGrams: 28,
            gramsPerUnit: nil, unitWeightsGrams: ["serving": 30])
        XCTAssertEqual(scale ?? 0, 60.0 / 28.0, accuracy: 0.0001)
    }

    func testReconvertedGramsToServings() {
        // 84 g of the 28 g-serving bread reconverts to 3 servings.
        let converted = reconvertedAmount(
            amount: 84, fromUnit: "g", toUnit: "serving",
            serving: 28, servingUnit: "g", servingWeightGrams: 28,
            unitWeightsGrams: nil)
        XCTAssertEqual(converted, 3)
    }

    func testSuggestedHouseholdUnit() {
        XCTAssertEqual(suggestedHouseholdUnit(foodName: "Healthy Life Hawaiian Keto Bread"), "slice")
        XCTAssertEqual(suggestedHouseholdUnit(foodName: "Flour Tortillas"), "tortilla")
        XCTAssertEqual(suggestedHouseholdUnit(foodName: "Egg"), "egg")
        XCTAssertNil(suggestedHouseholdUnit(foodName: "Crackers"))
        XCTAssertNil(suggestedHouseholdUnit(foodName: "Bread Pudding"))
        XCTAssertNil(suggestedHouseholdUnit(foodName: "Eggplant Parmesan"))
        XCTAssertNil(suggestedHouseholdUnit(foodName: "Egg Roll"))
        XCTAssertNil(suggestedHouseholdUnit(foodName: "Peanut Butter"))
        XCTAssertNil(suggestedHouseholdUnit(foodName: ""))
    }

    func testHasNamedHouseholdUnit() {
        XCTAssertFalse(hasNamedHouseholdUnit(nil))
        XCTAssertFalse(hasNamedHouseholdUnit([:]))
        XCTAssertFalse(hasNamedHouseholdUnit(["serving": 55]))
        XCTAssertTrue(hasNamedHouseholdUnit(["tortilla": 62]))
        XCTAssertTrue(hasNamedHouseholdUnit(["slice": 28]))
    }

    func testCustomUnitsDecodeDropsInvalid() {
        let json = """
        {"0024126018312": {"slice": 28, "g": 5, "": 10, "bad": -3}}
        """.data(using: .utf8)
        XCTAssertEqual(decodeCustomFoodUnits(json), ["0024126018312": ["slice": 28]])
    }

    func testMergeUnitWeightsStoredWinsCaseInsensitively() {
        XCTAssertEqual(
            mergeUnitWeights(base: ["tbsp": 18, "slice": 25], overlay: ["Slice": 28]),
            ["tbsp": 18, "Slice": 28])
        XCTAssertNil(mergeUnitWeights(base: nil, overlay: [:]))
    }

    func testCustomUnitsStoreLoadRoundTrip() {
        let suite = "test.patch197.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        storeCustomUnit(foodKey: "0024126018312", unitName: "slice", grams: 28, in: defaults)
        XCTAssertEqual(loadCustomUnits(foodKey: "0024126018312", from: defaults), ["slice": 28])
        // Reserved names and bad weights never write.
        storeCustomUnit(foodKey: "0024126018312", unitName: "g", grams: 1, in: defaults)
        storeCustomUnit(foodKey: "0024126018312", unitName: "serving", grams: 1, in: defaults)
        storeCustomUnit(foodKey: "0024126018312", unitName: "chunk", grams: 0, in: defaults)
        XCTAssertEqual(loadCustomUnits(foodKey: "0024126018312", from: defaults), ["slice": 28])
        // Redefining the same name (any case) replaces it.
        storeCustomUnit(foodKey: "0024126018312", unitName: "SLICE", grams: 30, in: defaults)
        XCTAssertEqual(loadCustomUnits(foodKey: "0024126018312", from: defaults), ["SLICE": 30])
        XCTAssertEqual(
            effectiveUnitWeights(base: ["tbsp": 18], foodKey: "0024126018312", from: defaults),
            ["tbsp": 18, "SLICE": 30])
        XCTAssertEqual(effectiveUnitWeights(base: ["tbsp": 18], foodKey: nil, from: defaults), ["tbsp": 18])
    }

    // `unitWeightsGrams` decodes when present and stays nil
    // when absent (additive: older JSON still decodes).
    func testFoodItemDecodesUnitWeightsGrams() throws {
        let json = """
        {"name":"PB","brand":"Jif","serving":2,"servingUnit":"tbsp","calories":190,"protein":7.0,"carbs":8.0,"fat":16.0,"fiber":null,"sugar":null,"sodium":null,"barcode":"0051500255605","source":"Open Food Facts","servingWeightGrams":36,"unitWeightsGrams":{"tbsp":18}}
        """
        let item = try XCTUnwrap(JSONDecoder().decode(FoodItem.self, from: Data(json.utf8)))
        XCTAssertEqual(item.servingWeightGrams, 36)
        XCTAssertEqual(item.unitWeightsGrams, ["tbsp": 18.0])
        let legacy = """
        {"name":"PB","brand":"Jif","serving":2,"servingUnit":"tbsp","calories":190,"protein":7.0,"carbs":8.0,"fat":16.0,"fiber":null,"sugar":null,"sodium":null,"barcode":"0051500255605","source":"Open Food Facts","servingWeightGrams":null}
        """
        let legacyItem = try XCTUnwrap(JSONDecoder().decode(FoodItem.self, from: Data(legacy.utf8)))
        XCTAssertNil(legacyItem.unitWeightsGrams)
    }
}

// MARK: - Picker-only recommendation helpers (C-4)

final class RecommendationHelperTests: XCTestCase {

    // Dataset: male, 30 years, 73 in, 180 lb, moderate activity,
    // lose fat at 1.0 lb/week, with an override active (centre 9999
    // and tops of 999). The recommendation helpers must return the
    // computed values and ignore the override, while the existing
    // calorieCenter/macroTargets keep returning the override.
    // BMR arithmetic (see the existing TDEE tests): weightKg =
    // 180 * 0.45359237 = 81.6466; heightCm = 73 * 2.54 = 185.42;
    // BMR = 10 * 81.6466 + 6.25 * 185.42 - 150 + 5 = 1830.34.
    // Picker TDEE = 1830.34 * 1.55 = 2837.03; centre =
    // 2837.03 - 500 = 2337.03 -> 2340 (nearest 10).
    private func profileWithOverride() -> Profile {
        let profile = Profile(
            sex: .male, ageYears: 30, heightInches: 73, weightLbs: 180,
            goal: .loseFat, paceLbsPerWeek: 1.0, activityLevel: .moderate)
        profile.customCalorieCenter = 9999
        profile.customProteinTop = 999
        profile.customCarbsTop = 999
        profile.customFatTop = 999
        return profile
    }

    func testRecommendationCalorieCenterIgnoresOverride() {
        let profile = profileWithOverride()
        XCTAssertEqual(PlatonTargets.calorieCenter(profile: profile, weightLbs: profile.weightLbs), 9999)
        XCTAssertEqual(PlatonTargets.recommendationCalorieCenter(profile: profile, weightLbs: profile.weightLbs), 2340)
    }

    func testRecommendationMacroTargetsIgnoresOverride() throws {
        let profile = profileWithOverride()
        let customs = try XCTUnwrap(PlatonTargets.macroTargets(profile: profile, weightLbs: profile.weightLbs))
        XCTAssertEqual(customs.protein, 999)
        let recommendation = try XCTUnwrap(PlatonTargets.recommendationMacroTargets(profile: profile, weightLbs: profile.weightLbs))
        let center = try XCTUnwrap(PlatonTargets.recommendationCalorieCenter(profile: profile, weightLbs: profile.weightLbs))
        let ranges = Platon.macroTargets(calorieCenter: Int(center.rounded()), weightLbs: 180)
        XCTAssertEqual(recommendation.protein, Double(ranges.protein.upperBound))
        XCTAssertEqual(recommendation.carbs, Double(ranges.carbs.upperBound))
        XCTAssertEqual(recommendation.fat, Double(ranges.fat.upperBound))
        XCTAssertNotEqual(recommendation.protein, 999)
    }

    func testRecommendationHelpersReturnNilWhenProfileIncomplete() {
        let blank = Profile()
        XCTAssertNil(PlatonTargets.recommendationCalorieCenter(profile: blank, weightLbs: blank.weightLbs))
        XCTAssertNil(PlatonTargets.recommendationMacroTargets(profile: blank, weightLbs: blank.weightLbs))
        // Sex present but no weight: TDEE cannot be computed.
        let noWeight = Profile(sex: .male, ageYears: 30, heightInches: 73)
        XCTAssertNil(PlatonTargets.recommendationCalorieCenter(profile: noWeight, weightLbs: noWeight.weightLbs))
        XCTAssertNil(PlatonTargets.recommendationMacroTargets(profile: noWeight, weightLbs: noWeight.weightLbs))
    }
}
