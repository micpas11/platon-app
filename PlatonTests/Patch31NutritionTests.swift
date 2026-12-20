import XCTest

@testable import Platon

// MARK: - Patch 31: Nutrition / Hydration / Progress pure-logic tests
//
// Only pure helpers changed or added in Patch 31 are tested
// here: the saved-meal duplicate-name check, the
// collision-resistant custom-food merge, the empty-barcode
// favorite key, the Hydration discard-guard predicates, the
// uniform active-day rule, and the Progress volume trend.
// SwiftUI views, SwiftData queries, and bundle loading are not
// exercised. No Swift toolchain exists on the Linux box these
// were written on, so these tests were written but never run;
// CI is the gate (as with the other test files).

private enum Patch31DateError: Error {
    case invalidComponents
}

/// Noon in America/New_York, so daylight-saving transitions
/// cannot move a date across a day boundary. Distinct name from
/// the other test files' builders on purpose (no clash).
private func patch31Date(year: Int, month: Int, day: Int) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York") ?? calendar.timeZone
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 12
    guard let date = calendar.date(from: components) else {
        throw Patch31DateError.invalidComponents
    }
    return date
}

private func patch31FoodItem(
    id: String? = nil,
    name: String,
    brand: String? = nil,
    barcode: String? = nil,
    source: String = "Custom food",
    serving: Double = 1,
    calories: Double = 100,
    protein: Double = 1
) -> FoodItem {
    if let id {
        return FoodItem(
            id: id, name: name, brand: brand,
            serving: serving, servingUnit: "serving",
            calories: calories, protein: protein, carbs: 1, fat: 1,
            fiber: nil, sugar: nil, sodium: nil,
            barcode: barcode, source: source, servingWeightGrams: nil
        )
    }
    return FoodItem(
        name: name, brand: brand,
        serving: serving, servingUnit: "serving",
        calories: calories, protein: protein, carbs: 1, fat: 1,
        fiber: nil, sugar: nil, sodium: nil,
        barcode: barcode, source: source, servingWeightGrams: nil
    )
}

final class Patch31NutritionTests: XCTestCase {

    // MARK: - Saved-meal duplicate names (SN-3c)

    func testIsDuplicateSavedMealName() {
        XCTAssertTrue(isDuplicateSavedMealName("Lunch Bowl", existingNames: ["Lunch Bowl", "Dinner"]))
        XCTAssertTrue(isDuplicateSavedMealName("lunch bowl", existingNames: ["Lunch Bowl"]))
        XCTAssertTrue(isDuplicateSavedMealName("  Lunch Bowl  ", existingNames: ["lunch bowl"]))
        XCTAssertTrue(isDuplicateSavedMealName("Dinner", existingNames: [" dinner "]))
        XCTAssertFalse(isDuplicateSavedMealName("Snack", existingNames: ["Lunch Bowl", "Dinner"]))
        XCTAssertFalse(isDuplicateSavedMealName("", existingNames: ["Lunch Bowl"]))
        XCTAssertFalse(isDuplicateSavedMealName("   ", existingNames: ["Lunch Bowl"]))
        XCTAssertFalse(isDuplicateSavedMealName("Lunch Bowl", existingNames: []))
    }

    // MARK: - Custom-food merge (SN-3a)

    func testMergeCustomFoodsKeepsDistinctSameNameRecords() {
        // Two distinct records sharing name+brand (same derived
        // id "Soup|") but different calories: both kept.
        let first = patch31FoodItem(name: "Soup", brand: nil, calories: 100)
        let second = patch31FoodItem(name: "Soup", brand: nil, calories: 120)
        XCTAssertEqual(first.id, second.id)
        let merged = mergeCustomFoods([first, second], into: [])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.map(\.calories).sorted(), [100, 120])
    }

    func testMergeCustomFoodsKeepsDistinctServingRecords() {
        let first = patch31FoodItem(name: "Soup", brand: nil, serving: 1, calories: 100)
        let second = patch31FoodItem(name: "Soup", brand: nil, serving: 2, calories: 100)
        XCTAssertEqual(mergeCustomFoods([first, second], into: []).count, 2)
    }

    func testMergeCustomFoodsMergesExactDuplicates() {
        let first = patch31FoodItem(name: "Soup", brand: nil, calories: 100)
        let duplicate = patch31FoodItem(name: "Soup", brand: nil, calories: 100)
        XCTAssertEqual(mergeCustomFoods([first, duplicate], into: []).count, 1)
    }

    func testMergeCustomFoodsExcludesBundledIds() {
        let bundled = patch31FoodItem(id: "111", name: "Soup", brand: nil, source: "Bundled database")
        let overlapping = patch31FoodItem(id: "111", name: "Soup", brand: nil)
        let other = patch31FoodItem(name: "Stew", brand: nil)
        let merged = mergeCustomFoods([overlapping, other], into: [bundled])
        XCTAssertEqual(merged.map(\.name), ["Stew"])
    }

    // MARK: - Empty-barcode favorite key (UN-2i)

    func testAddFoodFavoriteKeyMatchesFoodItemKey() {
        // The helper must agree with FoodItem.foodKey for every
        // barcode shape, including the empty-barcode edge.
        for barcode in [nil, "", "123", "  "] as [String?] {
            let item = patch31FoodItem(name: "Cola", brand: "Brand", barcode: barcode, source: "Bundled database")
            XCTAssertEqual(
                addFoodFavoriteKey(barcode: barcode, source: "Bundled database", name: "Cola"),
                item.foodKey
            )
        }
        XCTAssertEqual(addFoodFavoriteKey(barcode: nil, source: "Custom food", name: "Soup"), "Custom food:Soup")
        XCTAssertEqual(addFoodFavoriteKey(barcode: "", source: "Custom food", name: "Soup"), "Custom food:Soup")
        XCTAssertEqual(addFoodFavoriteKey(barcode: "456", source: "Custom food", name: "Soup"), "456")
    }

    // MARK: - Hydration discard guards (UM-18)

    func testHydrationEditHasUnsavedChanges() {
        // Reopened value, untouched: not dirty.
        XCTAssertFalse(hydrationEditHasUnsavedChanges(amountText: "16.9", unit: "oz", storedAmountOz: 16.9))
        // Display rounding: a stored 16.8999… reopens as "16.9".
        XCTAssertFalse(hydrationEditHasUnsavedChanges(amountText: "16.9", unit: "oz", storedAmountOz: 16.8999))
        // Changed amount: dirty.
        XCTAssertTrue(hydrationEditHasUnsavedChanges(amountText: "20", unit: "oz", storedAmountOz: 16.9))
        // Equivalent value in another unit: not dirty.
        XCTAssertFalse(hydrationEditHasUnsavedChanges(amountText: "1", unit: "cups", storedAmountOz: 8))
        // Non-equivalent value in another unit: dirty.
        XCTAssertTrue(hydrationEditHasUnsavedChanges(amountText: "500", unit: "ml", storedAmountOz: 16.9))
        // Unparseable typed text: dirty (a draft worth guarding).
        XCTAssertTrue(hydrationEditHasUnsavedChanges(amountText: "abc", unit: "oz", storedAmountOz: 16.9))
        // Empty field holds no draft content: not dirty.
        XCTAssertFalse(hydrationEditHasUnsavedChanges(amountText: "", unit: "oz", storedAmountOz: 16.9))
    }

    func testHydrationGoalHasUnsavedChanges() {
        XCTAssertFalse(hydrationGoalHasUnsavedChanges(goalText: "128", storedGoalOz: 128))
        XCTAssertFalse(hydrationGoalHasUnsavedChanges(goalText: "128.0", storedGoalOz: 128))
        XCTAssertTrue(hydrationGoalHasUnsavedChanges(goalText: "135", storedGoalOz: 128))
        XCTAssertTrue(hydrationGoalHasUnsavedChanges(goalText: "abc", storedGoalOz: 128))
        XCTAssertFalse(hydrationGoalHasUnsavedChanges(goalText: "", storedGoalOz: 128))
    }

    func testNewDrinkHasUnsavedChanges() {
        XCTAssertFalse(newDrinkHasUnsavedChanges(name: "", amountText: "", unit: "oz"))
        XCTAssertFalse(newDrinkHasUnsavedChanges(name: "   ", amountText: "  ", unit: "oz"))
        XCTAssertTrue(newDrinkHasUnsavedChanges(name: "Tea", amountText: "", unit: "oz"))
        XCTAssertTrue(newDrinkHasUnsavedChanges(name: "", amountText: "12", unit: "oz"))
        XCTAssertTrue(newDrinkHasUnsavedChanges(name: "", amountText: "", unit: "ml"))
    }

    // MARK: - Uniform active-day rule (SM-5)

    func testUniformActiveDayStartsIncludesActivityOnlyDays() throws {
        let weighIn = try patch31Date(year: 2026, month: 11, day: 20)
        let food = try patch31Date(year: 2026, month: 11, day: 21)
        let session = try patch31Date(year: 2026, month: 11, day: 22)
        let activity = try patch31Date(year: 2026, month: 11, day: 23)
        let days = uniformActiveDayStarts(
            weighInDates: [weighIn],
            foodEntryDates: [food],
            sessionDates: [session],
            activityDates: [activity]
        )
        XCTAssertEqual(days.count, 4)
        XCTAssertTrue(days.contains(activity.dayStart))
    }

    func testUniformActiveDayStartsCollapsesSameDay() throws {
        let morning = try patch31Date(year: 2026, month: 11, day: 20)
        let evening = morning.addingTimeInterval(6 * 60 * 60)
        let days = uniformActiveDayStarts(
            weighInDates: [morning],
            foodEntryDates: [evening],
            sessionDates: [],
            activityDates: [morning]
        )
        XCTAssertEqual(days.count, 1)
        XCTAssertTrue(uniformActiveDayStarts(weighInDates: [], foodEntryDates: [], sessionDates: [], activityDates: []).isEmpty)
    }

    // MARK: - Volume trend (SM-3)

    func testWorkoutVolumeTrendPairsSameWorkoutOnly() throws {
        let first = try patch31Date(year: 2026, month: 11, day: 1)
        let second = try patch31Date(year: 2026, month: 11, day: 8)
        let other = try patch31Date(year: 2026, month: 11, day: 15)
        let trend = workoutVolumeTrend(sessions: [
            (date: first, workoutName: "Upper", volume: 1000),
            (date: second, workoutName: "Upper", volume: 1200),
            (date: other, workoutName: "Lower", volume: 900),
        ])
        XCTAssertEqual(trend.count, 2)
        // Newest workout first.
        XCTAssertEqual(trend[0].workoutName, "Lower")
        XCTAssertNil(trend[0].previousVolume)
        XCTAssertNil(trend[0].previousDate)
        XCTAssertEqual(trend[1].workoutName, "Upper")
        XCTAssertEqual(trend[1].latestVolume, 1200)
        XCTAssertEqual(trend[1].previousVolume, 1000)
        XCTAssertEqual(trend[1].previousDate, second)
    }

    func testWorkoutVolumeTrendUsesLatestTwoSessions() throws {
        let dates = try [1, 8, 15].map { try patch31Date(year: 2026, month: 11, day: $0) }
        let trend = workoutVolumeTrend(sessions: [
            (date: dates[0], workoutName: "Upper", volume: 800),
            (date: dates[1], workoutName: "Upper", volume: 1000),
            (date: dates[2], workoutName: "Upper", volume: 1100),
        ])
        XCTAssertEqual(trend.count, 1)
        XCTAssertEqual(trend[0].latestVolume, 1100)
        XCTAssertEqual(trend[0].previousVolume, 1000)
        XCTAssertTrue(workoutVolumeTrend(sessions: []).isEmpty)
    }

    func testVolumeChangeText() {
        XCTAssertEqual(volumeChangeText(0), "No change vs. previous")
        XCTAssertEqual(volumeChangeText(150), "+150 lbs·reps vs. previous")
        XCTAssertEqual(volumeChangeText(-50), "-50 lbs·reps vs. previous")
        XCTAssertEqual(volumeChangeText(12.5), "+12.5 lbs·reps vs. previous")
    }
}
