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
    source: String = "Bundled database",
    calories: Double = 100,
    protein: Double = 1
) -> FoodItem {
    if let id {
        return FoodItem(
            id: id, name: name, brand: brand,
            serving: 1, servingUnit: "serving",
            calories: calories, protein: protein, carbs: 1, fat: 1,
            fiber: nil, sugar: nil, sodium: nil,
            barcode: barcode, source: source, servingWeightGrams: nil
        )
    }
    return FoodItem(
        name: name, brand: brand,
        serving: 1, servingUnit: "serving",
        calories: calories, protein: protein, carbs: 1, fat: 1,
        fiber: nil, sugar: nil, sodium: nil,
        barcode: barcode, source: source, servingWeightGrams: nil
    )
}

private func nhEntry(name: String, key: String, meal: Meal, date: Date) -> FoodEntry {
    FoodEntry(
        date: date, meal: meal, foodName: name,
        calories: 100, protein: 1, carbs: 1, fat: 1,
        servingAmount: 1, servingUnit: "serving", foodKey: key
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

    // MARK: - Search-order passthrough (Patch 137: the engine owns the merged order; the view layer must not re-sort)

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

    func testOrderSearchResultsDoesNotReSortFavoritesOrGenerics() {
        // Patch 137 (F71): orderSearchResults is the identity — the
        // engine's merged order (favorites, log-count boost,
        // often-logged, tier, within-tier key) flows through unchanged.
        // This function must NOT lift the favorite first or the generic
        // exact-name match ahead of the branded exact-name match; any
        // re-sort here would defeat the merged order the engine produced.
        let favorite = nhFoodItem(name: "Egg Whites", brand: "Egg Beaters")
        let genericExact = nhFoodItem(name: "Eggs", brand: "Generic")
        let brandedExact = nhFoodItem(name: "Eggs", brand: "Bayview Farms")
        let favoriteKeys: Set<String> = [favorite.foodKey]
        let ordered = orderSearchResults(
            [brandedExact, genericExact, favorite],
            query: "eggs",
            favoriteKeys: favoriteKeys
        )
        XCTAssertEqual(ordered.map(\.name), ["Eggs", "Eggs", "Egg Whites"])
        XCTAssertEqual(ordered[0].brand, "Bayview Farms")
        XCTAssertEqual(ordered[1].brand, "Generic")
        XCTAssertEqual(ordered[2].brand, "Egg Beaters")
    }

    func testOrderSearchResultsDoesNotLiftGenericContainsOverBrandedExact() {
        // Patch 137 (F71): no generic tier in this function — the
        // generic contains-match must stay behind the branded
        // exact-name match it was handed after, i.e. input order
        // preserved. (The engine's merged sort has no generic term;
        // see the Patch 137 companion, §1.)
        let brandedExact = nhFoodItem(name: "Bagel", brand: "Big Y")
        let genericContains = nhFoodItem(name: "Sesame Seed Bagels", brand: "Generic")
        let ordered = orderSearchResults(
            [brandedExact, genericContains],
            query: "bagel",
            favoriteKeys: []
        )
        XCTAssertEqual(ordered.map(\.name), ["Bagel", "Sesame Seed Bagels"])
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

    // MARK: - Patch 258 starred-first ranking

    func testMergeRankedStarredStrongBeatsExactPin() {
        // Dec 15 screenshot: "chobani" — starred Zero Sugar
        // (strong: token in brand) must lead exact-name rows.
        let exact = nhFoodItem(name: "Chobani", brand: "Coffee yogurt")
        let starred = nhFoodItem(name: "Zero sugar Greek yogurt, vanilla", brand: "Chobani", barcode: "111")
        let ordered = mergeRankedResults(
            bundled: [exact, starred], customs: [nhFoodItem(name: "Chobani snack", brand: "Chobani")],
            favorites: [starred.foodKey], boost: [:], oftenLogged: [], query: "chobani")
        XCTAssertEqual(ordered.first?.name, "Zero sugar Greek yogurt, vanilla")
        // Exact pin still leads among non-favorites.
        XCTAssertEqual(ordered[1].name, "Chobani")
    }

    func testMergeRankedFuzzyFavoriteStaysBelowStrong() {
        let strong = nhFoodItem(name: "Turkey Bacon", brand: "Butterball")
        let fuzzyFav = nhFoodItem(name: "Cookie Butter", brand: "Biscoff", barcode: "222")
        let ordered = mergeRankedResults(
            bundled: [fuzzyFav, strong], customs: [nhFoodItem(name: "Turkey snack", brand: "Butterball")],
            favorites: [fuzzyFav.foodKey], boost: [:], oftenLogged: [], query: "butterball turkey bacon")
        XCTAssertEqual(ordered.first?.name, "Turkey Bacon")
    }

    func testMergeRankedDedupesSameFoodKey() {
        let a = nhFoodItem(name: "Zero sugar Greek yogurt, vanilla", brand: "Chobani", barcode: "111")
        let dup = nhFoodItem(name: "Zero sugar Greek yogurt, vanilla", brand: "Chobani", barcode: "111")
        let ordered = mergeRankedResults(
            bundled: [a, dup], customs: [], favorites: [a.foodKey],
            boost: [:], oftenLogged: [], query: "chobani")
        XCTAssertEqual(ordered.count, 1)
    }

    // MARK: - Patch 680 plain generic exact + identical-display dedupe

    func testMergeRankedPlainGenericExactTopsBrandedExactAndBoost() {
        // "chicken breast": the plain generic exact row
        // leads the strong group even when a branded exact
        // row is heavily logged (boost), but a starred
        // strong match still leads it (Patch 258 preserved).
        let brandedExact = nhFoodItem(name: "Chicken breast", brand: "Perdue", barcode: "111")
        let plainExact = nhFoodItem(name: "Chicken breast", brand: "Generic", barcode: "222")
        let starred = nhFoodItem(name: "Chicken breast strips", brand: "Tyson", barcode: "333")
        let ordered = mergeRankedResults(
            bundled: [brandedExact, plainExact, starred],
            customs: [nhFoodItem(name: "Chicken breast snack", brand: "Deli")],
            favorites: [starred.foodKey],
            boost: [brandedExact.foodKey: 9],
            oftenLogged: [brandedExact.foodKey],
            query: "chicken breast")
        XCTAssertEqual(ordered[0].brand, "Tyson")
        XCTAssertEqual(ordered[1].brand, "Generic")
        XCTAssertEqual(ordered[2].brand, "Perdue")
    }

    func testMergeRankedDedupesIdenticalDisplayDifferentBarcode() {
        // Same shown row under two barcodes shows once;
        // a different serving or different calories is a
        // different shown row and stays.
        let first = nhFoodItem(name: "Chicken", brand: "Perdue", barcode: "111")
        let twin = nhFoodItem(name: "chicken", brand: "Perdue", barcode: "222")
        var biggerServing = nhFoodItem(name: "Chicken", brand: "Perdue", barcode: "333")
        biggerServing.serving = 2
        let moreCalories = nhFoodItem(name: "Chicken", brand: "Perdue", barcode: "444", calories: 200)
        let ordered = mergeRankedResults(
            bundled: [first, twin, biggerServing, moreCalories],
            customs: [nhFoodItem(name: "Chicken snack", brand: "Deli")],
            favorites: [], boost: [:], oftenLogged: [], query: "chicken")
        let chickens = ordered.filter { $0.name.lowercased() == "chicken" }
        XCTAssertEqual(chickens.count, 3)
        XCTAssertEqual(chickens.first?.barcode, "111")
    }

    func testRankSearchIndexPlainGenericExactAfterFavorite() {
        let branded = nhFoodItem(name: "Coffee", brand: "Starbucks", barcode: "111")
        let plain = nhFoodItem(name: "Coffee", brand: nil, barcode: "222")
        let favorite = nhFoodItem(name: "Coffee", brand: "Nescafe", barcode: "333")
        let matched = rankSearchIndex(
            [branded, plain, favorite].map { IndexedFood(item: $0) },
            query: "coffee",
            favorites: [favorite.foodKey],
            oftenLogged: [])
        XCTAssertEqual(matched.map { $0.brand ?? "plain" }, ["Nescafe", "plain", "Starbucks"])
    }

    func testTokenMatchingPlainExactAndDisplayDedupe() {
        let branded = nhFoodItem(name: "Coffee", brand: "Starbucks", barcode: "111")
        let plain = nhFoodItem(name: "Coffee", brand: nil, barcode: "222")
        let plainTwin = nhFoodItem(name: "coffee", brand: nil, barcode: "333")
        let favorite = nhFoodItem(name: "Iced coffee", brand: "Deli", barcode: "444")
        let matched = tokenMatchingItems(
            [branded, plainTwin, plain, favorite],
            query: "coffee",
            favorites: [favorite.foodKey],
            oftenLogged: [])
        XCTAssertEqual(matched.map(\.name), ["Iced coffee", "coffee", "Coffee"])
        XCTAssertNil(matched[1].brand)
    }

    func testPlainGenericExactAndDrinkDisplayKeysPatch680() {
        XCTAssertTrue(isPlainGenericExact(foldedName: "water", foldedQuery: "water", brand: nil))
        XCTAssertTrue(isPlainGenericExact(foldedName: "water", foldedQuery: "water", brand: "Generic"))
        XCTAssertFalse(isPlainGenericExact(foldedName: "water", foldedQuery: "water", brand: "Aquafina"))
        XCTAssertFalse(isPlainGenericExact(foldedName: "sparkling water", foldedQuery: "water", brand: nil))
        // The 99 identical unbranded Water rows (and the 4
        // plain Coffee rows) collapse to one shown row;
        // branded or different-ounce rows stay distinct.
        let waters = ["Water", "water", "WATER"].map {
            drinkDisplayDedupeKey(name: $0, brand: nil, category: "Water", amountOz: 12)
        }
        XCTAssertEqual(Set(waters).count, 1)
        XCTAssertNotEqual(
            drinkDisplayDedupeKey(name: "Water", brand: "Aquafina", category: "Water", amountOz: 12),
            waters[0])
        XCTAssertNotEqual(
            drinkDisplayDedupeKey(name: "Water", brand: nil, category: "Water", amountOz: 16),
            waters[0])
        let coffees = (0..<4).map { _ in
            drinkDisplayDedupeKey(name: "Coffee", brand: nil, category: "Coffee", amountOz: 8)
        }
        XCTAssertEqual(dedupedByDisplayKey(coffees) { $0 }.count, 1)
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
        // Patch 295: zero calories is valid (diet soda);
        // infinite/absurd is not.
        XCTAssertNil(quickLogValidationError(name: "Diet soda", caloriesText: "0"))
        XCTAssertNotNil(quickLogValidationError(name: "Soup", caloriesText: "inf"))
        XCTAssertNotNil(quickLogValidationError(name: "Soup", caloriesText: "99999999"))
        XCTAssertNotNil(quickLogValidationError(name: "Soup", caloriesText: "250", proteinText: "inf"))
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
        // Patch 295: zero-calorie custom food is valid.
        XCTAssertNil(customFoodValidationError(name: "Black coffee", servingAmount: "1", servingUnit: "cup", servingWeight: "", calories: "0"))
        XCTAssertNotNil(customFoodValidationError(name: "Soup", servingAmount: "inf", servingUnit: "serving", servingWeight: "", calories: "100"))
        XCTAssertNotNil(customFoodValidationError(name: "Soup", servingAmount: "1", servingUnit: "serving", servingWeight: "", calories: "inf"))
        XCTAssertNil(customFoodValidationError(name: "Soup", servingAmount: "1", servingUnit: "serving", servingWeight: "", calories: "100"))
        XCTAssertNil(customFoodValidationError(name: "Soup", servingAmount: "1", servingUnit: "serving", servingWeight: "60", calories: "100"))
    }

    // MARK: - Amount prefill, exact text, last-used amounts (Patch 22)

    func testExactNumberTextRoundTripsWithoutDisplayRounding() {
        XCTAssertEqual(exactNumberText(200), "200")
        XCTAssertEqual(exactNumberText(0.33), "0.33")
        XCTAssertEqual(exactNumberText(1.25), "1.25")
        XCTAssertEqual(exactNumberText(0.75), "0.75")
        XCTAssertEqual(exactNumberText(0), "0")
        XCTAssertEqual(exactNumberText(Double.infinity), "")
        XCTAssertEqual(exactNumberText(Double.nan), "")
        // Parsing the text back yields the stored Double exactly
        // (the 1-decimal cleanNumber form would drift 0.33 -> 0.3).
        XCTAssertEqual(Double(exactNumberText(0.33)), 0.33)
        XCTAssertEqual(Double(exactNumberText(1.25)), 1.25)
    }

    func testPrefillAmountAndUnitEditWinsOverLastUsed() {
        let resolved = prefillAmountAndUnit(
            serving: 100, servingUnit: "g",
            existingAmount: 0.33, existingUnit: "g",
            lastUsed: LastUsedServing(amount: 200, unit: "g"),
            allowedUnits: ["g", "oz"]
        )
        XCTAssertEqual(resolved.amountText, "0.33")
        XCTAssertEqual(resolved.unit, "g")
    }

    func testPrefillAmountAndUnitLastUsedBeatsListedServing() {
        let resolved = prefillAmountAndUnit(
            serving: 100, servingUnit: "g",
            existingAmount: nil, existingUnit: nil,
            lastUsed: LastUsedServing(amount: 200, unit: "g"),
            allowedUnits: ["g", "oz"]
        )
        XCTAssertEqual(resolved.amountText, "200")
        XCTAssertEqual(resolved.unit, "g")
    }

    func testPrefillAmountAndUnitInvalidLastUsedFallsBackToListedServing() {
        let allowed = ["g", "oz"]
        // Zero / negative / non-finite amounts are not history.
        for bad in [0.0, -5.0, Double.infinity, Double.nan] {
            let resolved = prefillAmountAndUnit(
                serving: 1.25, servingUnit: "serving",
                existingAmount: nil, existingUnit: nil,
                lastUsed: LastUsedServing(amount: bad, unit: "serving"),
                allowedUnits: allowed + ["serving"]
            )
            XCTAssertEqual(resolved.amountText, "1.25")
            XCTAssertEqual(resolved.unit, "serving")
        }
        // A unit the picker cannot show is ignored.
        let unresolved = prefillAmountAndUnit(
            serving: 100, servingUnit: "g",
            existingAmount: nil, existingUnit: nil,
            lastUsed: LastUsedServing(amount: 200, unit: "slice"),
            allowedUnits: allowed
        )
        XCTAssertEqual(unresolved.amountText, "100")
        XCTAssertEqual(unresolved.unit, "g")
    }

    func testPrefillAmountAndUnitZeroServingPrefillsBlank() {
        let resolved = prefillAmountAndUnit(
            serving: 0, servingUnit: "bottle",
            existingAmount: nil, existingUnit: nil,
            lastUsed: nil,
            allowedUnits: ["bottle", "g"]
        )
        XCTAssertEqual(resolved.amountText, "")
        XCTAssertEqual(resolved.unit, "bottle")
    }

    func testDecodeLastUsedAmountsDropsInvalidRecords() throws {
        let json = """
        {"good": {"amount": 200, "unit": "g"}, "zero": {"amount": 0, "unit": "g"}, "negative": {"amount": -5, "unit": "g"}, "blankUnit": {"amount": 10, "unit": "  "}}
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let decoded = decodeLastUsedAmounts(data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded["good"], LastUsedServing(amount: 200, unit: "g"))
        XCTAssertTrue(decodeLastUsedAmounts(nil).isEmpty)
        XCTAssertTrue(decodeLastUsedAmounts("not json".data(using: .utf8)).isEmpty)
    }

    func testLastUsedAmountsEncodeDecodeRoundTrip() throws {
        let stored: [String: LastUsedServing] = [
            "123": LastUsedServing(amount: 7, unit: "oz"),
            "Custom food:Soup": LastUsedServing(amount: 1.5, unit: "cup"),
        ]
        let data = try XCTUnwrap(JSONEncoder().encode(stored))
        XCTAssertEqual(decodeLastUsedAmounts(data), stored)
    }

    func testGramsPerMassUnit() {
        XCTAssertEqual(gramsPerMassUnit("g"), 1)
        XCTAssertEqual(gramsPerMassUnit("oz"), 28.3495)
        XCTAssertEqual(gramsPerMassUnit("lb"), 453.592)
        XCTAssertEqual(gramsPerMassUnit("kg"), 1000)
        XCTAssertNil(gramsPerMassUnit("cup"))
        XCTAssertNil(gramsPerMassUnit("serving"))
        XCTAssertNil(gramsPerMassUnit(""))
    }

    func testEditNormalizedScaleHandComputed() {
        // Sweep N1 worked example, edit-normalised form: a food
        // listed at 100 g / 141.2 cal, logged at 200 g (282.4 cal).
        // Per one gram: 282.4 / 200 = 1.412 cal/g. Editing to
        // 7 oz = 7 x 28.3495 = 198.4465 g must give ~280.2 cal,
        // not the un-normalised ~559 cal (198.4465 x 282.4
        // totals). The scale below is the normalised form
        // (serving 1 g, weight 1 g per serving).
        let scale = scaleForAmount(
            amount: 7, selectedUnit: "oz",
            serving: 1, servingUnit: "g",
            servingWeightGrams: 1, gramsPerUnit: gramsPerMassUnit("oz")
        )
        XCTAssertEqual(scale ?? 0, 198.4465, accuracy: 0.0001)
        XCTAssertEqual((scale ?? 0) * 1.412, 280.19, accuracy: 0.01)
        // Saving without changing amount/unit reproduces the
        // entry totals exactly: 200 g x 1.412 cal/g = 282.4.
        let unchanged = scaleForAmount(
            amount: 200, selectedUnit: "g",
            serving: 1, servingUnit: "g",
            servingWeightGrams: 1, gramsPerUnit: gramsPerMassUnit("g")
        )
        XCTAssertEqual((unchanged ?? 0) * 1.412, 282.4, accuracy: 0.001)
    }

    // MARK: - Token matching for Describe (Patch 22)

    func testDescriptionTokens() {
        XCTAssertEqual(descriptionTokens("Grilled Chicken Sandwich!"), ["grilled", "chicken", "sandwich"])
        XCTAssertEqual(descriptionTokens("chicken with rice"), ["chicken", "rice"])
        XCTAssertEqual(descriptionTokens("  "), [])
        XCTAssertEqual(descriptionTokens("with the"), [])
    }

    func testMatchesDescriptionTokensAnyOrderAndBrand() {
        let tokens = descriptionTokens("grilled chicken sandwich")
        XCTAssertTrue(matchesDescriptionTokens(name: "Chicken Sandwich, Grilled", brand: nil, tokens: tokens))
        XCTAssertTrue(matchesDescriptionTokens(name: "Sandwich", brand: "Grilled Chicken Co", tokens: tokens))
        XCTAssertFalse(matchesDescriptionTokens(name: "Chicken Sandwich", brand: nil, tokens: tokens))
        XCTAssertTrue(matchesDescriptionTokens(name: "Eggs", brand: nil, tokens: ["egg"]))
    }

    func testTokenMatchingItemsFavoritesFirst() {
        let favorite = nhFoodItem(name: "Chicken Sandwich, Grilled", brand: "Deli")
        let other = nhFoodItem(name: "Grilled Chicken Sandwich", brand: "Generic")
        let unmatched = nhFoodItem(name: "Chicken Soup", brand: "Generic")
        let matched = tokenMatchingItems(
            [unmatched, other, favorite],
            query: "grilled chicken sandwich",
            favorites: [favorite.foodKey],
            oftenLogged: []
        )
        XCTAssertEqual(matched.map(\.name), ["Chicken Sandwich, Grilled", "Grilled Chicken Sandwich"])
        XCTAssertTrue(tokenMatchingItems([other], query: "   ", favorites: [], oftenLogged: []).isEmpty)
    }

    // MARK: - Indexed search (Patch 51, speed-first)

    func testRankSearchIndexWordOrderMatches() {
        let items = [
            nhFoodItem(name: "Grilled Chicken Breast", brand: "Generic"),
            nhFoodItem(name: "Chicken Soup", brand: "Generic"),
            nhFoodItem(name: "Beef Steak", brand: "Generic"),
        ]
        let matched = rankSearchIndex(
            items.map { IndexedFood(item: $0) },
            query: "chicken breast grilled",
            favorites: [],
            oftenLogged: []
        )
        XCTAssertEqual(matched.map(\.name), ["Grilled Chicken Breast"])
    }

    func testRankSearchIndexBagelShapeExactFirst() {
        let items = [
            nhFoodItem(name: "Sesame Seed Bagels", brand: "Generic"),
            nhFoodItem(name: "Egg Bagels", brand: "Deli"),
            nhFoodItem(name: "Bagel", brand: "Big Y"),
        ]
        let matched = rankSearchIndex(
            items.map { IndexedFood(item: $0) },
            query: "bagel",
            favorites: [],
            oftenLogged: []
        )
        XCTAssertEqual(matched.map(\.name), ["Bagel", "Egg Bagels", "Sesame Seed Bagels"])
    }

    func testRankSearchIndexDiacritics() {
        let items = [
            nhFoodItem(name: "Café au Lait", brand: "Generic"),
            nhFoodItem(name: "Coffee", brand: "Generic"),
        ]
        let matched = rankSearchIndex(
            items.map { IndexedFood(item: $0) },
            query: "cafe",
            favorites: [],
            oftenLogged: []
        )
        XCTAssertEqual(matched.map(\.name), ["Café au Lait"])
        XCTAssertEqual(descriptionTokens("café"), ["cafe"])
        XCTAssertTrue(matchesDescriptionTokens(name: "Café au Lait", brand: nil, tokens: ["cafe"]))
    }

    func testRankSearchIndexEmptyQueryReturnsEmpty() {
        let items = [nhFoodItem(name: "Eggs", brand: "Generic")]
        let index = items.map { IndexedFood(item: $0) }
        XCTAssertTrue(rankSearchIndex(index, query: "", favorites: [], oftenLogged: []).isEmpty)
        XCTAssertTrue(rankSearchIndex(index, query: "   ", favorites: [], oftenLogged: []).isEmpty)
    }

    func testRankSearchIndexRankBeatsFavoriteTieBreak() {
        // Rank wins across ranks; favorites only break ties within
        // a rank. (Patch 137: orderSearchResults is the identity, so
        // the engine's merged order flows through unchanged; this
        // pins the index layer's order.)
        let exact = nhFoodItem(name: "Grilled Chicken", brand: "Deli")
        let favorite = nhFoodItem(name: "Chicken Soup, Grilled", brand: "Deli")
        let matched = rankSearchIndex(
            [favorite, exact].map { IndexedFood(item: $0) },
            query: "grilled chicken",
            favorites: [favorite.foodKey],
            oftenLogged: []
        )
        XCTAssertEqual(matched.map(\.name), ["Grilled Chicken", "Chicken Soup, Grilled"])
    }

    func testTokenMatchingItemsGenericsTier() {
        let favorite = nhFoodItem(name: "Chicken Salad, Grilled", brand: "Deli")
        let generic = nhFoodItem(name: "Grilled Chicken Sandwich", brand: "Generic")
        let branded = nhFoodItem(name: "Grilled Chicken Wrap", brand: "Deli")
        let matched = tokenMatchingItems(
            [branded, generic, favorite],
            query: "grilled chicken",
            favorites: [favorite.foodKey],
            oftenLogged: []
        )
        XCTAssertEqual(
            matched.map(\.name),
            ["Chicken Salad, Grilled", "Grilled Chicken Sandwich", "Grilled Chicken Wrap"]
        )
    }

    // MARK: - Live dedupe and custom merge (Patch 22)

    func testDedupeLiveResultsBarcodeLessNameBrandIdentity() {
        let existing = nhFoodItem(id: "bundled-1", name: "Cola", brand: "Brand", barcode: nil)
        // Same barcode-less product repeated: dropped.
        let repeatLive = nhFoodItem(id: "live-1", name: "Cola", brand: "Brand", barcode: nil)
        // Same name/brand, different protein: a different food, kept.
        let variant = nhFoodItem(id: "live-2", name: "Cola", brand: "Brand", barcode: nil, protein: 5)
        let kept = dedupeLiveResults([repeatLive, variant], against: [existing])
        XCTAssertEqual(kept.map(\.id), ["live-2"])
    }

    func testDedupeLiveResultsTrimsBarcodes() {
        let bundled = nhFoodItem(name: "Cola", brand: "Brand", barcode: "123")
        let livePadded = nhFoodItem(id: "live-1", name: "Cola", brand: "Brand", barcode: " 123 ")
        XCTAssertTrue(dedupeLiveResults([livePadded], against: [bundled]).isEmpty)
    }

    func testMergeCustomFoodsDedupesAndExcludesBundled() {
        let bundled = nhFoodItem(id: "111", name: "Soup", brand: nil)
        let customA = nhFoodItem(id: "Soup|", name: "Soup", brand: nil, source: "Custom food")
        let customDup = nhFoodItem(id: "Soup|", name: "Soup", brand: nil, source: "Custom food")
        let customNew = nhFoodItem(id: "Stew|", name: "Stew", brand: nil, source: "Custom food")
        let merged = mergeCustomFoods([customA, customDup, customNew], into: [bundled])
        XCTAssertEqual(merged.map(\.id), ["Soup|", "Stew|"])
        // A custom id already present in the bundled list is excluded.
        let overlapping = nhFoodItem(id: "111", name: "Soup", brand: nil, source: "Custom food")
        XCTAssertTrue(mergeCustomFoods([overlapping], into: [bundled]).isEmpty)
    }

    // MARK: - Quick Log / Custom Food validation, macros and weight (Patch 22)

    func testQuickLogValidationErrorRejectsNegativeAndGarbageMacros() {
        XCTAssertNotNil(quickLogValidationError(name: "Soup", caloriesText: "100", proteinText: "-5"))
        XCTAssertNotNil(quickLogValidationError(name: "Soup", caloriesText: "100", carbsText: "abc"))
        XCTAssertNotNil(quickLogValidationError(name: "Soup", caloriesText: "100", fatText: "-0.5"))
        XCTAssertNil(quickLogValidationError(name: "Soup", caloriesText: "100", proteinText: "", carbsText: "0", fatText: "12.5"))
    }

    func testCustomFoodValidationErrorRejectsNonPositiveWeightAndBadMicros() {
        let base = (name: "Soup", servingAmount: "1", servingUnit: "serving", calories: "100")
        XCTAssertNotNil(customFoodValidationError(name: base.name, servingAmount: base.servingAmount, servingUnit: base.servingUnit, servingWeight: "0", calories: base.calories))
        XCTAssertNotNil(customFoodValidationError(name: base.name, servingAmount: base.servingAmount, servingUnit: base.servingUnit, servingWeight: "-5", calories: base.calories))
        XCTAssertNotNil(customFoodValidationError(name: base.name, servingAmount: base.servingAmount, servingUnit: base.servingUnit, servingWeight: "", calories: base.calories, fiberText: "-1"))
        XCTAssertNotNil(customFoodValidationError(name: base.name, servingAmount: base.servingAmount, servingUnit: base.servingUnit, servingWeight: "", calories: base.calories, sodiumText: "abc"))
        XCTAssertNotNil(customFoodValidationError(name: base.name, servingAmount: base.servingAmount, servingUnit: base.servingUnit, servingWeight: "", calories: base.calories, proteinText: "-2"))
        XCTAssertNil(customFoodValidationError(name: base.name, servingAmount: base.servingAmount, servingUnit: base.servingUnit, servingWeight: "60", calories: base.calories, fiberText: "2", sugarText: "", sodiumText: "100"))
    }

    func testNonNegativeMacroValue() {
        XCTAssertEqual(nonNegativeMacroValue(""), 0)
        XCTAssertEqual(nonNegativeMacroValue("  "), 0)
        XCTAssertEqual(nonNegativeMacroValue("5"), 5)
        XCTAssertEqual(nonNegativeMacroValue(" 3.5 "), 3.5)
        XCTAssertEqual(nonNegativeMacroValue("0"), 0)
        XCTAssertNil(nonNegativeMacroValue("-5"))
        XCTAssertNil(nonNegativeMacroValue("abc"))
    }

    // MARK: - Target-top guard and ranking over live items (Patch 22)

    func testPositiveTargetTop() {
        XCTAssertNil(positiveTargetTop(nil))
        XCTAssertNil(positiveTargetTop(0))
        XCTAssertNil(positiveTargetTop(-12))
        XCTAssertNil(positiveTargetTop(Double.nan))
        XCTAssertNil(positiveTargetTop(Double.infinity))
        XCTAssertEqual(positiveTargetTop(142), 142)
        XCTAssertEqual(positiveTargetTop(0.5), 0.5)
    }

    func testOrderSearchResultsDoesNotReSortLiveSourceItems() {
        // Patch 137 (F71): source and favorite status do not re-sort
        // here either — the live favorite and the live generic stay in
        // the input order behind the bundled row, exactly as handed in.
        // The merged order is the engine's, not this function's.
        let favoriteLive = nhFoodItem(name: "Oats", brand: "Brand X", source: "Open Food Facts")
        let genericLive = nhFoodItem(name: "Oats", brand: "Generic", source: "Open Food Facts")
        let brandedBundled = nhFoodItem(name: "Oats", brand: "Brand Y")
        let ordered = orderSearchResults(
            [brandedBundled, genericLive, favoriteLive],
            query: "oats",
            favoriteKeys: [favoriteLive.foodKey]
        )
        XCTAssertEqual(ordered.map(\.brand), ["Brand Y", "Generic", "Brand X"])
    }

    // MARK: - SavedMealItem serving weight (Patch 22)

    func testSavedMealItemDecodesOldSnapshotWithoutServingWeight() throws {
        let json = """
        {"id": "00000000-0000-0000-0000-000000000001", "name": "Soup", "calories": 100, "protein": 5, "carbs": 10, "fat": 2, "servingAmount": 1, "servingUnit": "serving", "brand": "Deli", "foodKey": "Custom food:Soup"}
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let item = try JSONDecoder().decode(SavedMealItem.self, from: data)
        XCTAssertNil(item.servingWeightGrams)
        XCTAssertEqual(item.brand, "Deli")
        XCTAssertEqual(item.foodKey, "Custom food:Soup")
    }

    func testSavedMealItemDecodesServingWeightWhenPresent() throws {
        let json = """
        {"id": "00000000-0000-0000-0000-000000000002", "name": "Soup", "calories": 100, "protein": 5, "carbs": 10, "fat": 2, "servingAmount": 100, "servingUnit": "g", "servingWeightGrams": 100}
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let item = try JSONDecoder().decode(SavedMealItem.self, from: data)
        XCTAssertEqual(item.servingWeightGrams, 100)
    }

    // Patch 93.1 (G1): snapshots saved before `unitWeightsGrams`
    // existed still decode (missing key -> nil), and the field
    // decodes when present.
    func testSavedMealItemDecodesUnitWeightsGrams() throws {
        let legacy = """
        {"id": "00000000-0000-0000-0000-000000000003", "name": "Soup", "calories": 100, "protein": 5, "carbs": 10, "fat": 2, "servingAmount": 1, "servingUnit": "serving"}
        """
        let legacyData = try XCTUnwrap(legacy.data(using: .utf8))
        let legacyItem = try JSONDecoder().decode(SavedMealItem.self, from: legacyData)
        XCTAssertNil(legacyItem.unitWeightsGrams)
        let weighted = """
        {"id": "00000000-0000-0000-0000-000000000004", "name": "PB", "calories": 190, "protein": 7, "carbs": 8, "fat": 16, "servingAmount": 2, "servingUnit": "tbsp", "unitWeightsGrams": {"tbsp": 18}}
        """
        let weightedData = try XCTUnwrap(weighted.data(using: .utf8))
        let weightedItem = try JSONDecoder().decode(SavedMealItem.self, from: weightedData)
        XCTAssertEqual(weightedItem.unitWeightsGrams, ["tbsp": 18.0])
    }

    // MARK: - Patch 92 (C): paired foods from log history

    func testPairedFoodItemsRanksCoOccurrenceAndExcludesOtherMeals() throws {
        let day1 = try nhDate(year: 2026, month: 12, day: 1)
        let day2 = try nhDate(year: 2026, month: 12, day: 2)
        let bundled = [
            nhFoodItem(name: "Bacon", brand: nil),
            nhFoodItem(name: "Eggs", brand: nil),
            nhFoodItem(name: "Cheese", brand: nil),
            nhFoodItem(name: "Toast", brand: nil),
        ]
        let history = [
            nhEntry(name: "Bacon", key: "Bundled database:Bacon", meal: .breakfast, date: day1),
            nhEntry(name: "Eggs", key: "Bundled database:Eggs", meal: .breakfast, date: day1),
            nhEntry(name: "Cheese", key: "Bundled database:Cheese", meal: .breakfast, date: day1),
            nhEntry(name: "Bacon", key: "Bundled database:Bacon", meal: .breakfast, date: day2),
            nhEntry(name: "Eggs", key: "Bundled database:Eggs", meal: .breakfast, date: day2),
            // Same day, different meal: must not count for breakfast.
            nhEntry(name: "Bacon", key: "Bundled database:Bacon", meal: .lunch, date: day1),
            nhEntry(name: "Toast", key: "Bundled database:Toast", meal: .lunch, date: day1),
        ]
        let paired = pairedFoodItems(
            queuedKeys: ["Bundled database:Bacon"], history: history,
            meal: .breakfast, bundled: bundled, customs: []
        )
        XCTAssertEqual(paired.map(\.name), ["Eggs", "Cheese"])
    }

    func testPairedFoodItemsReturnsEmptyWithNoCoOccurrence() throws {
        // Patch 92.1 (F2): the meal-frequency fallback is REMOVED.
        // The queued food never appears in history, so no section
        // shows at all — the merely-frequent foods stay hidden.
        let day1 = try nhDate(year: 2026, month: 12, day: 1)
        let day2 = try nhDate(year: 2026, month: 12, day: 2)
        let bundled = [
            nhFoodItem(name: "Bacon", brand: nil),
            nhFoodItem(name: "Eggs", brand: nil),
            nhFoodItem(name: "Cheese", brand: nil),
        ]
        let history = [
            nhEntry(name: "Eggs", key: "Bundled database:Eggs", meal: .breakfast, date: day1),
            nhEntry(name: "Eggs", key: "Bundled database:Eggs", meal: .breakfast, date: day2),
            nhEntry(name: "Eggs", key: "Bundled database:Eggs", meal: .breakfast, date: day2),
            nhEntry(name: "Cheese", key: "Bundled database:Cheese", meal: .breakfast, date: day1),
        ]
        let paired = pairedFoodItems(
            queuedKeys: ["Bundled database:Bacon"], queuedNames: ["Bacon"], history: history,
            meal: .breakfast, bundled: bundled, customs: []
        )
        XCTAssertTrue(paired.isEmpty)
    }

    func testPairedFoodItemsRanksTogetherOverMerelyFrequent() throws {
        // Patch 92.1 (F2), the user's bagel rule: cream cheese
        // co-occurs with the bagel twice; oatmeal is logged for
        // breakfast five times but never WITH the bagel. Only
        // co-occurrence ranks — oatmeal must not appear.
        let day1 = try nhDate(year: 2026, month: 12, day: 1)
        let day2 = try nhDate(year: 2026, month: 12, day: 2)
        let day3 = try nhDate(year: 2026, month: 12, day: 3)
        let day4 = try nhDate(year: 2026, month: 12, day: 4)
        let day5 = try nhDate(year: 2026, month: 12, day: 5)
        let bundled = [
            nhFoodItem(name: "Bagel", brand: nil),
            nhFoodItem(name: "Cream Cheese", brand: nil),
            nhFoodItem(name: "Jam", brand: nil),
            nhFoodItem(name: "Oatmeal", brand: nil),
        ]
        let history = [
            nhEntry(name: "Bagel", key: "Bundled database:Bagel", meal: .breakfast, date: day1),
            nhEntry(name: "Cream Cheese", key: "Bundled database:Cream Cheese", meal: .breakfast, date: day1),
            nhEntry(name: "Bagel", key: "Bundled database:Bagel", meal: .breakfast, date: day2),
            nhEntry(name: "Cream Cheese", key: "Bundled database:Cream Cheese", meal: .breakfast, date: day2),
            nhEntry(name: "Bagel", key: "Bundled database:Bagel", meal: .breakfast, date: day3),
            nhEntry(name: "Jam", key: "Bundled database:Jam", meal: .breakfast, date: day3),
            nhEntry(name: "Oatmeal", key: "Bundled database:Oatmeal", meal: .breakfast, date: day1),
            nhEntry(name: "Oatmeal", key: "Bundled database:Oatmeal", meal: .breakfast, date: day2),
            nhEntry(name: "Oatmeal", key: "Bundled database:Oatmeal", meal: .breakfast, date: day3),
            nhEntry(name: "Oatmeal", key: "Bundled database:Oatmeal", meal: .breakfast, date: day4),
            nhEntry(name: "Oatmeal", key: "Bundled database:Oatmeal", meal: .breakfast, date: day5),
        ]
        let paired = pairedFoodItems(
            queuedKeys: ["Bundled database:Bagel"], queuedNames: ["Bagel"], history: history,
            meal: .breakfast, bundled: bundled, customs: []
        )
        XCTAssertEqual(paired.map(\.name), ["Cream Cheese", "Jam"])
    }

    func testPairedFoodItemsMatchesKeylessEntriesByName() throws {
        // Entries logged before keys were stored carry a nil
        // key: they must still count as the queued food, by
        // name, or co-occurrence silently never fires.
        let day1 = try nhDate(year: 2026, month: 12, day: 1)
        let bundled = [
            nhFoodItem(name: "Bagel", brand: nil),
            nhFoodItem(name: "Cream Cheese", brand: nil),
        ]
        let history = [
            FoodEntry(date: day1, meal: .breakfast, foodName: "Bagel", calories: 100, protein: 1, carbs: 1, fat: 1, servingAmount: 1, servingUnit: "serving"),
            FoodEntry(date: day1, meal: .breakfast, foodName: "Cream Cheese", calories: 100, protein: 1, carbs: 1, fat: 1, servingAmount: 1, servingUnit: "serving"),
        ]
        let paired = pairedFoodItems(
            queuedKeys: ["Bundled database:Bagel"], queuedNames: ["Bagel"], history: history,
            meal: .breakfast, bundled: bundled, customs: []
        )
        XCTAssertEqual(paired.map(\.name), ["Cream Cheese"])
    }

    func testPairedFoodItemsExcludesQueuedFoods() throws {
        let day1 = try nhDate(year: 2026, month: 12, day: 1)
        let bundled = [
            nhFoodItem(name: "Bacon", brand: nil),
            nhFoodItem(name: "Eggs", brand: nil),
        ]
        let history = [
            nhEntry(name: "Bacon", key: "Bundled database:Bacon", meal: .breakfast, date: day1),
            nhEntry(name: "Eggs", key: "Bundled database:Eggs", meal: .breakfast, date: day1),
        ]
        let paired = pairedFoodItems(
            queuedKeys: ["Bundled database:Bacon", "Bundled database:Eggs"],
            history: history, meal: .breakfast, bundled: bundled, customs: []
        )
        XCTAssertTrue(paired.isEmpty)
    }

    func testPairedFoodItemsBreaksTiesByMostRecent() throws {
        let day1 = try nhDate(year: 2026, month: 12, day: 1)
        let day2 = try nhDate(year: 2026, month: 12, day: 2)
        let bundled = [
            nhFoodItem(name: "Bacon", brand: nil),
            nhFoodItem(name: "Eggs", brand: nil),
            nhFoodItem(name: "Cheese", brand: nil),
        ]
        let history = [
            nhEntry(name: "Bacon", key: "Bundled database:Bacon", meal: .breakfast, date: day1),
            nhEntry(name: "Cheese", key: "Bundled database:Cheese", meal: .breakfast, date: day1),
            nhEntry(name: "Bacon", key: "Bundled database:Bacon", meal: .breakfast, date: day2),
            nhEntry(name: "Eggs", key: "Bundled database:Eggs", meal: .breakfast, date: day2),
        ]
        let paired = pairedFoodItems(
            queuedKeys: ["Bundled database:Bacon"], history: history,
            meal: .breakfast, bundled: bundled, customs: []
        )
        XCTAssertEqual(paired.map(\.name), ["Eggs", "Cheese"])
    }

    // MARK: - Patch 92.1 (F3): portion units filtered to convertible ones

    func testPortionUnitOptionsOnlyConvertibleUnits() {
        // No serving weight, non-volume serving: the serving
        // unit alone. Grams used to be offered here and 0'd
        // the entry.
        XCTAssertEqual(portionUnitOptions(servingUnit: "slice", servingWeightGrams: nil), ["slice"])
        XCTAssertEqual(portionUnitOptions(servingUnit: "g", servingWeightGrams: nil), ["g"])
        // Serving weight present: mass units join.
        XCTAssertEqual(
            portionUnitOptions(servingUnit: "serving", servingWeightGrams: 100),
            ["serving", "g", "oz", "lb", "kg"]
        )
        // Volume serving, no weight: volume units join, mass
        // units do not (no density data exists).
        XCTAssertEqual(
            portionUnitOptions(servingUnit: "cup", servingWeightGrams: nil),
            ["cup", "ml", "fl oz", "tbsp", "tsp"]
        )
        // Volume serving with weight: both families join, plus
        // the "serving" unit (Patch 197).
        XCTAssertEqual(
            portionUnitOptions(servingUnit: "cup", servingWeightGrams: 240),
            ["cup", "g", "oz", "lb", "kg", "serving", "ml", "fl oz", "tbsp", "tsp"]
        )
    }

    // MARK: - Patch 92.1 (F6): GTIN zero-padding in barcode lookup

    func testNormalizedBarcodeStripsGTINPadding() {
        // Stored 13-digit zero-padded form vs the 12-digit
        // form a scanner / package digits deliver.
        XCTAssertEqual(FoodDatabase.normalizedBarcode("0233841036611"), "233841036611")
        XCTAssertEqual(FoodDatabase.normalizedBarcode("233841036611"), "233841036611")
        XCTAssertEqual(FoodDatabase.normalizedBarcode("  00123  "), "123")
        XCTAssertEqual(FoodDatabase.normalizedBarcode("93980555"), "93980555")
        XCTAssertEqual(FoodDatabase.normalizedBarcode("000"), "")
        XCTAssertEqual(FoodDatabase.normalizedBarcode(""), "")
    }
}

// MARK: - Patch 99: Full Breakdown micro targets

final class MicroTargetsTests: XCTestCase {

    private func value(_ targets: [MicroTarget], for key: MicroKey) -> Double? {
        targets.first { $0.key == key }?.value ?? nil
    }

    func testMale35Targets() {
        let targets = microTargets(sex: .male, ageYears: 35, calorieCenter: 1785)
        XCTAssertEqual(value(targets, for: .vitaminC), 90)
        XCTAssertEqual(value(targets, for: .vitaminD), 15)
        XCTAssertEqual(targets.first { $0.key == .vitaminD }?.displayTarget, "600 IU")
        XCTAssertEqual(value(targets, for: .vitaminB12), 2.4)
        XCTAssertEqual(value(targets, for: .calcium), 1000)
        XCTAssertEqual(value(targets, for: .iron), 8)
        XCTAssertEqual(value(targets, for: .magnesium), 420)
        XCTAssertEqual(value(targets, for: .potassium), 3400)
        XCTAssertEqual(value(targets, for: .zinc), 11)
        XCTAssertEqual(value(targets, for: .cholesterol), 300)
        XCTAssertEqual(value(targets, for: .sodium), 2300)
        XCTAssertEqual(value(targets, for: .fiber), 25)
        XCTAssertEqual(targets.first { $0.key == .fiber }?.displayTarget, "25g+")
        XCTAssertEqual(targets.first { $0.key == .sugar }?.kind, .none)
    }

    func testFemaleAgeBands() {
        let young = microTargets(sex: .female, ageYears: 35, calorieCenter: nil)
        XCTAssertEqual(value(young, for: .vitaminC), 75)
        XCTAssertEqual(value(young, for: .iron), 18)
        XCTAssertEqual(value(young, for: .magnesium), 320)
        XCTAssertEqual(value(young, for: .potassium), 2600)
        XCTAssertEqual(value(young, for: .zinc), 8)
        XCTAssertEqual(value(young, for: .calcium), 1000)

        let midlife = microTargets(sex: .female, ageYears: 55, calorieCenter: nil)
        XCTAssertEqual(value(midlife, for: .calcium), 1200)
        XCTAssertEqual(value(midlife, for: .iron), 8)
        let midlifeMale = microTargets(sex: .male, ageYears: 55, calorieCenter: nil)
        XCTAssertEqual(value(midlifeMale, for: .calcium), 1000)

        let older = microTargets(sex: .male, ageYears: 75, calorieCenter: nil)
        XCTAssertEqual(value(older, for: .vitaminD), 20)
        XCTAssertEqual(older.first { $0.key == .vitaminD }?.displayTarget, "800 IU")
        XCTAssertEqual(value(older, for: .calcium), 1200)

        XCTAssertEqual(value(microTargets(sex: .male, ageYears: 25, calorieCenter: nil), for: .magnesium), 400)
        XCTAssertEqual(value(microTargets(sex: .male, ageYears: 31, calorieCenter: nil), for: .magnesium), 420)
        XCTAssertEqual(value(microTargets(sex: .female, ageYears: 30, calorieCenter: nil), for: .magnesium), 310)
        XCTAssertEqual(value(microTargets(sex: .female, ageYears: 31, calorieCenter: nil), for: .magnesium), 320)
    }

    func testMissingInputsYieldNilTargets() {
        let noSex = microTargets(sex: nil, ageYears: 35, calorieCenter: 2000)
        XCTAssertNil(value(noSex, for: .vitaminC))
        XCTAssertNil(value(noSex, for: .potassium))
        XCTAssertNil(value(noSex, for: .zinc))
        // Constants need no inputs.
        XCTAssertEqual(value(noSex, for: .vitaminB12), 2.4)
        XCTAssertEqual(value(noSex, for: .cholesterol), 300)
        XCTAssertEqual(value(noSex, for: .sodium), 2300)

        let noAge = microTargets(sex: .male, ageYears: nil, calorieCenter: nil)
        XCTAssertNil(value(noAge, for: .vitaminD))
        XCTAssertNil(value(noAge, for: .calcium))
        XCTAssertNil(value(noAge, for: .iron))
        XCTAssertNil(value(noAge, for: .magnesium))
        XCTAssertNil(value(noAge, for: .fiber))

        // Under 19: no adult DRI bands.
        let teen = microTargets(sex: .male, ageYears: 16, calorieCenter: nil)
        XCTAssertNil(value(teen, for: .vitaminD))
        XCTAssertNil(value(teen, for: .calcium))
        XCTAssertNil(value(teen, for: .vitaminC)) // Patch 206 (W2-13): no adult targets under 19
    }

    // MARK: - Patch 295 label OCR + unit aliases

    func testLabelOCRThousandsFractionAndPriority() {
        let prefill = LabelOCRParser.parse(lines: [
            "Nutrition Facts",
            "Serving size 2/3 cup (55g)",
            "Calories from Fat 90",
            "Calories 230",
            "Saturated Fat 3g",
            "Total Fat 8g",
            "Added Sugars 5g",
            "Total Sugars 12g",
            "Sodium 1,200mg",
            "Protein 10g",
        ])
        XCTAssertEqual(prefill.calories, "230")
        XCTAssertEqual(prefill.fat, "8")
        XCTAssertEqual(prefill.sugar, "12")
        XCTAssertEqual(prefill.sodium, "1200")
        XCTAssertEqual(prefill.servingUnit, "cup")
        XCTAssertEqual(Double(prefill.servingAmount) ?? 0, 2.0 / 3.0, accuracy: 0.01)
        XCTAssertEqual(prefill.servingWeight, "55")
    }

    func testLabelOCRMixedNumberAndKilojoules() {
        let mixed = LabelOCRParser.parse(lines: ["Serving size 1 1/2 cup (240g)"])
        XCTAssertEqual(mixed.servingAmount, "1.5")
        let kj = LabelOCRParser.parse(lines: ["Energy 836 kJ", "Protein 5g"])
        XCTAssertEqual(Double(kj.calories) ?? 0, 200, accuracy: 1)
    }

    func testMassUnitAliasesConvert() {
        XCTAssertEqual(gramsPerMassUnit("oza"), gramsPerMassUnit("oz"))
        XCTAssertEqual(gramsPerMassUnit("gr"), 1)
        XCTAssertEqual(gramsPerMassUnit("gm"), 1)
    }

    func testMicroDaySumsNilNeverZero() {
        let sums = microDaySums(entries: [
            (fiber: 5.0, sugar: nil, sodium: 300.0, cholesterol: nil, vitaminC: 20.0, vitaminD: nil, vitaminB12: nil, calcium: nil, iron: 2.0, magnesium: nil, potassium: nil, zinc: nil),
            (fiber: nil, sugar: 10.0, sodium: 200.0, cholesterol: nil, vitaminC: nil, vitaminD: nil, vitaminB12: nil, calcium: nil, iron: nil, magnesium: nil, potassium: nil, zinc: nil),
        ])
        XCTAssertEqual(sums[.fiber] ?? nil, 5)
        XCTAssertEqual(sums[.sugar] ?? nil, 10)
        XCTAssertEqual(sums[.sodium] ?? nil, 500)
        XCTAssertEqual(sums[.vitaminC] ?? nil, 20)
        XCTAssertNil(sums[.cholesterol] ?? nil)
        XCTAssertNil(sums[.calcium] ?? nil)
        XCTAssertNil(sums[.zinc] ?? nil)
        XCTAssertEqual(microDaySums(entries: []).count, 12)
    }
}

// MARK: - Patch 335: Describe meal estimate parser

final class DescribeMealParserTests: XCTestCase {
    func testParsesMealIntoItemsWithPortions() {
        let components = parseDescribedMeal(
            "2 eggs, toast with butter and a cup of coffee"
        )
        XCTAssertEqual(components.count, 4)
        XCTAssertEqual(components[0].quantity, 2)
        XCTAssertNil(components[0].unit)
        XCTAssertEqual(components[0].foodQuery, "eggs")
        XCTAssertEqual(components[1].foodQuery, "toast")
        XCTAssertNil(components[1].quantity)
        XCTAssertEqual(components[2].foodQuery, "butter")
        XCTAssertEqual(components[3].quantity, 1)
        XCTAssertEqual(components[3].unit, "cup")
        XCTAssertEqual(components[3].foodQuery, "coffee")
    }

    func testQuantitiesUnitsAndCompounds() {
        let components = parseDescribedMeal(
            "200g grilled chicken breast, 1 1/2 cups rice and mac and cheese"
        )
        XCTAssertEqual(components.count, 3)
        XCTAssertEqual(components[0].quantity, 200)
        XCTAssertEqual(components[0].unit, "g")
        XCTAssertEqual(components[0].foodQuery, "grilled chicken breast")
        XCTAssertEqual(components[1].quantity, 1.5)
        XCTAssertEqual(components[1].unit, "cup")
        XCTAssertEqual(components[1].foodQuery, "rice")
        XCTAssertEqual(components[2].foodQuery, "mac and cheese")
    }

    func testTrailingAmountsAndNumberWords() {
        let components = parseDescribedMeal(
            "chicken 200g, two slices of toast, half a cup of oats"
        )
        XCTAssertEqual(components.count, 3)
        XCTAssertEqual(components[0].quantity, 200)
        XCTAssertEqual(components[0].unit, "g")
        XCTAssertEqual(components[0].foodQuery, "chicken")
        XCTAssertEqual(components[1].quantity, 2)
        XCTAssertEqual(components[1].unit, "slice")
        XCTAssertEqual(components[1].foodQuery, "toast")
        XCTAssertEqual(components[2].quantity, 0.5)
        XCTAssertEqual(components[2].unit, "cup")
        XCTAssertEqual(components[2].foodQuery, "oats")
    }

    func testBlankAndOccasionOnlyParseEmpty() {
        XCTAssertTrue(parseDescribedMeal("   ").isEmpty)
        XCTAssertTrue(parseDescribedMeal("for breakfast").isEmpty)
    }
}

// MARK: - Patch 351: database micros for recipe ingredients

final class Patch351DatabaseMicrosTests: XCTestCase {
    private func bananaFood() -> FoodItem {
        FoodItem(
            name: "Banana", brand: nil, serving: 100, servingUnit: "g",
            calories: 89, protein: 1.1, carbs: 22.8, fat: 0.3,
            fiber: 2.6, sugar: 12.2, sodium: 1,
            barcode: nil, source: "test", servingWeightGrams: 100,
            vitaminC: 8.7, calcium: 5, iron: 0.26,
            magnesium: 27, potassium: 358, zinc: 0.15)
    }

    func testMissingMicrosScaleByGramWeight() {
        // 240 g of banana, micros blank (the imported shape);
        // zinc carries the shifted-file gram weight.
        let item = SavedMealItem(
            name: "Banana", calories: 214, protein: 3, carbs: 55,
            fat: 1, servingAmount: 240, servingUnit: "g",
            fiber: 6.2, sugar: 29.3, sodium: 2.4, zinc: 240)
        let filled = item.fillingMissingNutrients(from: bananaFood())
        XCTAssertEqual(filled.potassium ?? 0, 358 * 2.4, accuracy: 0.001)
        XCTAssertEqual(filled.magnesium ?? 0, 27 * 2.4, accuracy: 0.001)
        XCTAssertEqual(filled.vitaminC ?? 0, 8.7 * 2.4, accuracy: 0.001)
        // Shifted zinc (240 = gram weight) is replaced, not kept.
        XCTAssertEqual(filled.zinc ?? 0, 0.15 * 2.4, accuracy: 0.001)
        // Listed values win over the database.
        XCTAssertEqual(filled.fiber ?? 0, 6.2, accuracy: 0.001)
        XCTAssertEqual(filled.sodium ?? 0, 2.4, accuracy: 0.001)
    }

    func testUnitWeightBridgeScales() {
        // 2 eggs at 50 g each against a 50 g database serving.
        let egg = FoodItem(
            name: "Egg", brand: nil, serving: 1, servingUnit: "egg",
            calories: 72, protein: 6.3, carbs: 0.4, fat: 5,
            fiber: 0, sugar: 0.2, sodium: 71,
            barcode: nil, source: "test", servingWeightGrams: 50,
            cholesterol: 186, vitaminD: 1.1, calcium: 28, iron: 0.9)
        let item = SavedMealItem(
            name: "Egg", calories: 144, protein: 12.6, carbs: 0.8,
            fat: 10, servingAmount: 2, servingUnit: "egg",
            weightPerServingUnit: 50)
        let filled = item.fillingMissingNutrients(from: egg)
        XCTAssertEqual(filled.cholesterol ?? 0, 372, accuracy: 0.001)
        XCTAssertEqual(filled.iron ?? 0, 1.8, accuracy: 0.001)
    }

    // Patch 544: Sola Cinnamon & Raisin Bagels — listed
    // 119.85 Cal / 14 P / 37 C / 3 F / 29 fiber. The label
    // prices fiber at ~0 (14*4 + 8*4 + 3*9 = 115); the
    // Patch 417 overlay rewrote it to 173 (115 + 2*29).
    // That rewrite must be skipped so row, Item log and
    // Add food all read the box value.
    func testOverlayFiberPricedRewriteSkipped() {
        XCTAssertTrue(FoodDatabase.overlayCaloriesOverrideListedLabel(
            listedCalories: 119.85, overlayCalories: 173,
            protein: 14, carbs: 37, fat: 3, fiber: 29))
    }

    func testOverlayRealCorrectionStillApplies() {
        // Snack Pack shape: listed 0, overlay 5 — not a
        // fiber rewrite, correction stands.
        XCTAssertFalse(FoodDatabase.overlayCaloriesOverrideListedLabel(
            listedCalories: 0, overlayCalories: 5,
            protein: 0, carbs: 1, fat: 0, fiber: 0))
        // Basis correction (per-100 g stored on a serving):
        // overlay far below listed, never skipped.
        XCTAssertFalse(FoodDatabase.overlayCaloriesOverrideListedLabel(
            listedCalories: 384.62, overlayCalories: 13.12,
            protein: 0, carbs: 99.7, fat: 0, fiber: 0))
        // Label does not explain itself even at fiber-zero:
        // listed 300 vs label energy 115 — overlay stands.
        XCTAssertFalse(FoodDatabase.overlayCaloriesOverrideListedLabel(
            listedCalories: 300, overlayCalories: 173,
            protein: 14, carbs: 37, fat: 3, fiber: 29))
    }

    func testNoHonestScaleLeavesMissing() {
        // No gram bridge and no calories to price by: the
        // values stay missing rather than being invented.
        let item = SavedMealItem(
            name: "Mystery", calories: 0, protein: 0, carbs: 0,
            fat: 0, servingAmount: 1, servingUnit: "packet")
        let filled = item.fillingMissingNutrients(from: bananaFood())
        XCTAssertNil(filled.potassium)
        XCTAssertNil(filled.zinc)
    }

    // Patch 545: hydration drag order rides the backup in
    // the append-only sort_order column; older exports
    // without it import as 0 (log-time order).
    func testHydrationSortOrderRoundTrips() {
        let entry = HydrationEntry(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            drinkName: "EAA Water", amountOz: 20)
        entry.sortOrder = 2
        let csv = CSVExportService.hydrationCSV([entry])
        XCTAssertTrue(csv.hasPrefix("date,drink,amount_oz,is_custom_drink,sort_order"))
        XCTAssertTrue(csv.contains(",2.0"))
    }

    func testHydrationImportReadsSortOrder() {
        let row = [
            "date": "2026-12-26T11:57:00Z", "drink": "EAA Water",
            "amount_oz": "20", "is_custom_drink": "false",
            "sort_order": "2",
        ]
        let outcome = CSVImportService.importHydration([row], existing: [])
        XCTAssertEqual(outcome.toInsert.first?.sortOrder, 2)
        var legacy = row
        legacy.removeValue(forKey: "sort_order")
        let legacyOutcome = CSVImportService.importHydration([legacy], existing: [])
        XCTAssertEqual(legacyOutcome.toInsert.first?.sortOrder, 0)
    }
}
