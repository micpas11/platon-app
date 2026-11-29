import XCTest

@testable import Platon

// MARK: - Nutrition / Hydration pure-logic tests (Patch 20)
//
// Only pure helpers are tested here: the view-layer grouping,
// ranking, dedupe, and validation functions added in Patch 20.
// SwiftUI views, SwiftData queries, and bundle loading are not
// exercised. No Swift toolchain exists on the Linux box these were
// written on, so these tests were written but never run; CI is the
// gate (as with LogicTests.swift).

private enum NHDateError: Error {
    case invalidComponents
}

/// Noon in America/New_York, so daylight-saving transitions cannot
/// move a date across a day boundary. Distinct name from
/// LogicTests' `makeTestDate` on purpose (separate file, no clash).
private func nhDate(year: Int, month: Int, day: Int) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York") ?? calendar.timeZone
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 12
    guard let date = calendar.date(from: components) else {
        throw NHDateError.invalidComponents
    }
    return date
}

private func nhFoodItem(
    id: String? = nil,
    name: String,
    brand: String?,
    barcode: String? = nil,
    source: String = "Bundled database"
) -> FoodItem {
    if let id {
        return FoodItem(
            id: id, name: name, brand: brand,
            serving: 1, servingUnit: "serving",
            calories: 100, protein: 1, carbs: 1, fat: 1,
            fiber: nil, sugar: nil, sodium: nil,
            barcode: barcode, source: source, servingWeightGrams: nil
        )
    }
    return FoodItem(
        name: name, brand: brand,
        serving: 1, servingUnit: "serving",
        calories: 100, protein: 1, carbs: 1, fat: 1,
        fiber: nil, sugar: nil, sodium: nil,
        barcode: barcode, source: source, servingWeightGrams: nil
    )
}

final class NutritionHydrationTests: XCTestCase {

    // MARK: - Cardio calories by day (H-3)

    func testCardioCaloriesByDaySumsCardioKindsOnTheSameDay() throws {
        let day = try nhDate(year: 2026, month: 11, day: 28)
        let result = groupCardioCaloriesByDay(activities: [
            (date: day, kind: .bike, calories: 100),
            (date: day, kind: .treadmill, calories: 50),
            (date: day, kind: .soccer, calories: 25),
            (date: day, kind: .otherCardio, calories: 25),
        ])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[Calendar.current.startOfDay(for: day)], 200)
    }

    func testCardioCaloriesByDayExcludesWorkoutKindsAndNilCalories() throws {
        let day = try nhDate(year: 2026, month: 11, day: 28)
        let result = groupCardioCaloriesByDay(activities: [
            (date: day, kind: .bike, calories: 100),
            (date: day, kind: .fullWorkout, calories: 500),
            (date: day, kind: .accessory, calories: 300),
            (date: day, kind: .bike, calories: nil),
        ])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[Calendar.current.startOfDay(for: day)], 100)
    }

    func testCardioCaloriesByDayKeepsDaysSeparate() throws {
        let day1 = try nhDate(year: 2026, month: 11, day: 27)
        let day2 = try nhDate(year: 2026, month: 11, day: 28)
        let result = groupCardioCaloriesByDay(activities: [
            (date: day1, kind: .bike, calories: 100),
            (date: day2, kind: .bike, calories: 200),
        ])
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[Calendar.current.startOfDay(for: day1)], 100)
        XCTAssertEqual(result[Calendar.current.startOfDay(for: day2)], 200)
    }

    // MARK: - Partial nutrient captions (M-28)

    func testNutrientCoverageCaptionPartial() {
        XCTAssertEqual(
            nutrientCoverageCaption(listedCount: 2, totalCount: 5, label: "Fiber"),
            "Partial total — 2 of 5 foods list fiber"
        )
    }

    func testNutrientCoverageCaptionCompleteAndAbsentAreNil() {
        XCTAssertNil(nutrientCoverageCaption(listedCount: 5, totalCount: 5, label: "Fiber"))
        XCTAssertNil(nutrientCoverageCaption(listedCount: 0, totalCount: 5, label: "Fiber"))
        XCTAssertNil(nutrientCoverageCaption(listedCount: 0, totalCount: 0, label: "Fiber"))
    }

    // MARK: - Beverage catalogue decode (M-10)

    func testBeverageCatalogDecodesJsonShapeAndFiltersNonOunceEntries() throws {
        let json = """
        [{"defaultAmountOz":16,"name":"Water","unit":"oz"},{"defaultAmountOz":12,"name":"Sparkling Water","unit":"oz"},{"defaultAmountOz":500,"name":"Metric Drink","unit":"ml"},{"defaultAmountOz":0,"name":"Zero Drink","unit":"oz"}]
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let entries = beverageCatalogEntries(from: data)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].name, "Water")
        XCTAssertEqual(entries[0].amountOz, 16)
        XCTAssertEqual(entries[1].name, "Sparkling Water")
        XCTAssertEqual(entries[1].amountOz, 12)
    }

    func testBeverageCatalogReturnsEmptyForUndecodableData() throws {
        let data = try XCTUnwrap("not json".data(using: .utf8))
        XCTAssertTrue(beverageCatalogEntries(from: data).isEmpty)
    }

    // MARK: - Hydration log amounts (H-15)

    func testHydrationLogOuncesTypedAmounts() {
        XCTAssertEqual(hydrationLogOunces(typedAmountText: "8", defaultOz: 12, unit: "oz"), 8)
        XCTAssertEqual(hydrationLogOunces(typedAmountText: "2", defaultOz: 12, unit: "cups"), 16)
        XCTAssertEqual(
            hydrationLogOunces(typedAmountText: "500", defaultOz: 12, unit: "ml") ?? 0,
            500 / 29.5735,
            accuracy: 0.001
        )
    }

    func testHydrationLogOuncesRejectsInvalidAndNonPositiveTypedAmounts() {
        XCTAssertNil(hydrationLogOunces(typedAmountText: "0", defaultOz: 12, unit: "oz"))
        XCTAssertNil(hydrationLogOunces(typedAmountText: "-8", defaultOz: 12, unit: "oz"))
        XCTAssertNil(hydrationLogOunces(typedAmountText: "abc", defaultOz: 12, unit: "oz"))
        XCTAssertNil(hydrationLogOunces(typedAmountText: "", defaultOz: 12, unit: "oz"))
        XCTAssertNil(hydrationLogOunces(typedAmountText: "   ", defaultOz: 12, unit: "oz"))
    }

    func testHydrationLogOuncesUsesDefaultOnlyWhenPositive() {
        XCTAssertEqual(hydrationLogOunces(typedAmountText: nil, defaultOz: 12, unit: "oz"), 12)
        XCTAssertNil(hydrationLogOunces(typedAmountText: nil, defaultOz: 0, unit: "oz"))
        XCTAssertNil(hydrationLogOunces(typedAmountText: nil, defaultOz: -5, unit: "oz"))
    }

    // MARK: - Custom-drink validation (H-15)

    func testDuplicateCustomDrinkNameIsCaseInsensitiveAndTrimmed() {
        XCTAssertTrue(isDuplicateCustomDrinkName("  LATTE ", existingNames: ["latte"]))
        XCTAssertTrue(isDuplicateCustomDrinkName("Latte", existingNames: ["  LATTE  "]))
        XCTAssertFalse(isDuplicateCustomDrinkName("Latte", existingNames: ["Mocha"]))
        XCTAssertFalse(isDuplicateCustomDrinkName("   ", existingNames: ["Latte"]))
    }

    func testCustomDrinkValidationError() {
        XCTAssertNotNil(customDrinkValidationError(name: "  ", amountText: "8", existingNames: []))
        XCTAssertNotNil(customDrinkValidationError(name: "Latte", amountText: "8", existingNames: ["latte"]))
        XCTAssertNotNil(customDrinkValidationError(name: "Latte", amountText: "0", existingNames: []))
        XCTAssertNotNil(customDrinkValidationError(name: "Latte", amountText: "-8", existingNames: []))
        XCTAssertNotNil(customDrinkValidationError(name: "Latte", amountText: "abc", existingNames: []))
        XCTAssertNil(customDrinkValidationError(name: " Latte ", amountText: "8", existingNames: ["Mocha"]))
    }

    // MARK: - Generic-first ranking (user order: favorites, generics, rest)

    func testIsGenericFoodUsesBrandMarker() {
        XCTAssertTrue(isGenericFood(nhFoodItem(name: "Eggs", brand: "Generic")))
        XCTAssertTrue(isGenericFood(nhFoodItem(name: "Eggs", brand: " generic ")))
        XCTAssertTrue(isGenericFood(nhFoodItem(name: "Eggs", brand: "GENERIC")))
        XCTAssertFalse(isGenericFood(nhFoodItem(name: "Eggs", brand: "Great Value")))
        // "None" is a real brand string in the bundled data, not a
        // missing brand: it is not generic.
        XCTAssertFalse(isGenericFood(nhFoodItem(name: "Chicken breast", brand: "None")))
        // A missing or blank brand means unbranded, treated as generic.
        XCTAssertTrue(isGenericFood(nhFoodItem(name: "Soup", brand: nil)))
        XCTAssertTrue(isGenericFood(nhFoodItem(name: "Soup", brand: "  ")))
    }

    func testOrderSearchResultsFavoritesThenGenericsThenRest() {
        // Favorite (non-exact, branded) must come first; the generic
        // exact-name match must come before the branded exact-name
        // match — exact-name matching must not override the order.
        let favorite = nhFoodItem(name: "Egg Whites", brand: "Egg Beaters")
        let genericExact = nhFoodItem(name: "Eggs", brand: "Generic")
        let brandedExact = nhFoodItem(name: "Eggs", brand: "Bayview Farms")
        let favoriteKeys: Set<String> = [favorite.foodKey]
        let ordered = orderSearchResults(
            [brandedExact, genericExact, favorite],
            query: "eggs",
            favoriteKeys: favoriteKeys
        )
        XCTAssertEqual(ordered.map(\.name), ["Egg Whites", "Eggs", "Eggs"])
        XCTAssertEqual(ordered[1].brand, "Generic")
        XCTAssertEqual(ordered[2].brand, "Bayview Farms")
    }

    func testOrderSearchResultsGenericContainsOutranksBrandedExact() {
        let brandedExact = nhFoodItem(name: "Bagel", brand: "Big Y")
        let genericContains = nhFoodItem(name: "Sesame Seed Bagels", brand: "Generic")
        let ordered = orderSearchResults(
            [brandedExact, genericContains],
            query: "bagel",
            favoriteKeys: []
        )
        XCTAssertEqual(ordered.map(\.name), ["Sesame Seed Bagels", "Bagel"])
    }

    func testOrderSearchResultsPreservesInputOrderWithinATier() {
        let first = nhFoodItem(name: "Apple Pie", brand: "Brand A")
        let second = nhFoodItem(name: "Apple Tart", brand: "Brand B")
        let ordered = orderSearchResults([first, second], query: "apple", favoriteKeys: [])
        XCTAssertEqual(ordered.map(\.name), ["Apple Pie", "Apple Tart"])
    }

    func testOrderSearchResultsEmptyQueryIsUnchanged() {
        let generic = nhFoodItem(name: "Eggs", brand: "Generic")
        let branded = nhFoodItem(name: "Eggs", brand: "Bayview Farms")
        let ordered = orderSearchResults([branded, generic], query: "   ", favoriteKeys: [])
        XCTAssertEqual(ordered.map { $0.brand ?? "" }, ["Bayview Farms", "Generic"])
    }

    // MARK: - Live-result dedupe (M-18)

    func testDedupeLiveResultsByBarcode() {
        let bundled = nhFoodItem(name: "Cola", brand: "Brand", barcode: "1234567890123")
        let liveDuplicate = nhFoodItem(id: "live-uuid-1", name: "Cola", brand: "Brand", barcode: "1234567890123")
        let liveNew = nhFoodItem(id: "live-uuid-2", name: "Lemonade", brand: "Brand", barcode: "9999999999999")
        let kept = dedupeLiveResults([liveDuplicate, liveNew], against: [bundled])
        XCTAssertEqual(kept.map(\.id), ["live-uuid-2"])
    }

    func testDedupeLiveResultsDedupesLiveDuplicatesAndKeepsBarcodeLess() {
        let liveFirst = nhFoodItem(id: "live-uuid-1", name: "Cola", brand: "Brand", barcode: "1234567890123")
        let liveSecond = nhFoodItem(id: "live-uuid-2", name: "Cola", brand: "Brand", barcode: "1234567890123")
        let liveNoBarcode = nhFoodItem(id: "live-uuid-3", name: "Mystery Food", brand: nil)
        let kept = dedupeLiveResults([liveFirst, liveSecond, liveNoBarcode], against: [])
        XCTAssertEqual(kept.map(\.id), ["live-uuid-1", "live-uuid-3"])
    }

    // MARK: - Quick Log / Custom Food validation (H-15)

    func testQuickLogValidationError() {
        XCTAssertNotNil(quickLogValidationError(name: "  ", caloriesText: "250"))
        XCTAssertNotNil(quickLogValidationError(name: "Soup", caloriesText: "0"))
        XCTAssertNotNil(quickLogValidationError(name: "Soup", caloriesText: "-5"))
        XCTAssertNotNil(quickLogValidationError(name: "Soup", caloriesText: "abc"))
        XCTAssertNil(quickLogValidationError(name: " Soup ", caloriesText: "250"))
        XCTAssertNil(quickLogValidationError(name: "Soup", caloriesText: " 250 "))
    }

    func testCustomFoodValidationError() {
        XCTAssertNotNil(customFoodValidationError(name: " ", servingAmount: "1", servingUnit: "serving", servingWeight: "", calories: "100"))
        XCTAssertNotNil(customFoodValidationError(name: "Soup", servingAmount: "0", servingUnit: "serving", servingWeight: "", calories: "100"))
        XCTAssertNotNil(customFoodValidationError(name: "Soup", servingAmount: "-1", servingUnit: "serving", servingWeight: "", calories: "100"))
        XCTAssertNotNil(customFoodValidationError(name: "Soup", servingAmount: "1", servingUnit: "  ", servingWeight: "", calories: "100"))
        XCTAssertNotNil(customFoodValidationError(name: "Soup", servingAmount: "1", servingUnit: "serving", servingWeight: "abc", calories: "100"))
        XCTAssertNotNil(customFoodValidationError(name: "Soup", servingAmount: "1", servingUnit: "serving", servingWeight: "", calories: "0"))
        XCTAssertNil(customFoodValidationError(name: "Soup", servingAmount: "1", servingUnit: "serving", servingWeight: "", calories: "100"))
        XCTAssertNil(customFoodValidationError(name: "Soup", servingAmount: "1", servingUnit: "serving", servingWeight: "60", calories: "100"))
    }
}
