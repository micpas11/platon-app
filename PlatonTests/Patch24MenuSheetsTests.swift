import XCTest

@testable import Platon

// MARK: - Patch 24 menu unification: food-search push navigation
//
// No Swift toolchain exists on this Linux box, so these tests were
// written but never run; CI is the gate (same caveat as the other
// test files in this target). The module name Platon comes from
// the XcodeGen target name in project.yml.
//
// What is tested here is the only new pure logic Patch 24 adds in
// Worker E's files: the NavigationStack path rules for the food
// search flow (one sheet per flow; detail pages push, never a
// second sheet). The view layer itself (pill field, card rows,
// toolbar chrome) is not unit-testable without instantiating
// SwiftUI views and their SwiftData @Query state, and is verified
// by device / CI review instead: tap search -> row -> Add Food
// (Back returns to search with the query intact), barcode -> Add
// (Back returns to search, not barcode), Describe -> Add (same),
// not-found -> custom food (prefilled name), and the single
// Export share sheet.
//
// Ranking (favorites -> generics -> rest), exact conversions,
// amount prefill, QO logic, export contents, legal text, and the
// photo/philosopher stub wording are deliberately NOT re-tested
// here: they are unchanged by Patch 24 and already covered by
// NutritionHydrationTests / LogicTests / ProgramProgressTests.
// Duplicating them would only add a second place to keep in sync.

private func patch24FoodItem(id: String, name: String) -> FoodItem {
    FoodItem(
        id: id, name: name, brand: "Generic",
        serving: 100, servingUnit: "g",
        calories: 100, protein: 10,
        carbs: 10, fat: 5, fiber: nil, sugar: nil, sodium: nil,
        barcode: nil, source: "Test", servingWeightGrams: 100
    )
}

final class FoodSearchPathTests: XCTestCase {

    // MARK: - Pushing (rows, tiles, toolbar)

    func testPushingOntoEmptyPathShowsSearchPlusDestination() {
        let path = foodSearchPathPushing([], .quickLog)
        XCTAssertEqual(path, [.quickLog])
    }

    func testPushingAppendsPreservingExistingOrder() {
        let path = foodSearchPathPushing([.quickLog, .itemLog], .customFood(initialName: "", openAddFoodAfterSave: false, prefill: nil))
        XCTAssertEqual(path, [.quickLog, .itemLog, .customFood(initialName: "", openAddFoodAfterSave: false, prefill: nil)])
    }

    func testPushingAddFoodKeepsSearchBelowIt() {
        let item = patch24FoodItem(id: "apple", name: "Apple")
        let path = foodSearchPathPushing([], .addFood(item))
        XCTAssertEqual(path, [.addFood(item)])
    }

    func testPushingDoesNotMutateTheInputPath() {
        let original: [FoodSearchDestination] = [.quickLog]
        let pushed = foodSearchPathPushing(original, .itemLog)
        XCTAssertEqual(original, [.quickLog])
        XCTAssertEqual(pushed, [.quickLog, .itemLog])
    }

    // MARK: - Replacing the top page (barcode / Describe -> detail)

    func testReplacingTopOfEmptyPathAppends() {
        let item = patch24FoodItem(id: "apple", name: "Apple")
        XCTAssertEqual(
            foodSearchPathReplacingTop([], .addFood(item)),
            [.addFood(item)]
        )
    }

    func testReplacingTopSwapsBarcodeForAddFood() {
        // Barcode -> Add Food: Back from Add Food must return to
        // search, not to the barcode page. The path holds only
        // the search root (implicit) plus the new top entry, so
        // replacing the single entry is the whole contract.
        let item = patch24FoodItem(id: "apple", name: "Apple")
        let path = foodSearchPathReplacingTop([.quickLog], .addFood(item))
        XCTAssertEqual(path, [.addFood(item)])
    }

    func testReplacingTopSwapsDescribeForAddFood() {
        let item = patch24FoodItem(id: "apple", name: "Apple")
        let path = foodSearchPathReplacingTop([.itemLog], .addFood(item))
        XCTAssertEqual(path, [.addFood(item)])
    }

    func testReplacingTopPreservesEntriesBelowTheTop() {
        let item = patch24FoodItem(id: "apple", name: "Apple")
        let path = foodSearchPathReplacingTop([.itemLog, .quickLog], .addFood(item))
        XCTAssertEqual(path, [.itemLog, .addFood(item)])
    }

    func testReplacingTopTwiceKeepsOnlyTheLatestDestination() {
        let item = patch24FoodItem(id: "apple", name: "Apple")
        let once = foodSearchPathReplacingTop([.quickLog], .customFood(initialName: "", openAddFoodAfterSave: false, prefill: nil))
        let twice = foodSearchPathReplacingTop(once, .addFood(item))
        XCTAssertEqual(twice, [.addFood(item)])
    }

    func testReplacingTopForBarcodeCustomFoodCarriesEmptyPrefill() {
        // The barcode "Add as a custom food" path carries no
        // prefilled name (unlike the not-found search path).
        let path = foodSearchPathReplacingTop([.quickLog], .customFood(initialName: "", openAddFoodAfterSave: false, prefill: nil))
        XCTAssertEqual(path, [.customFood(initialName: "", openAddFoodAfterSave: false, prefill: nil)])
    }

    func testReplacingTopForNotFoundSearchCarriesSearchedName() {
        let path = foodSearchPathReplacingTop([], .customFood(initialName: "bagel", openAddFoodAfterSave: true, prefill: nil))
        XCTAssertEqual(path, [.customFood(initialName: "bagel", openAddFoodAfterSave: true, prefill: nil)])
    }

    // MARK: - Destination identity (Hashable / Equatable)

    func testSameCaseDestinationsAreEqual() {
        XCTAssertEqual(FoodSearchDestination.quickLog, .quickLog)
        XCTAssertEqual(FoodSearchDestination.itemLog, .itemLog)
        XCTAssertEqual(FoodSearchDestination.quickLog, .quickLog)
    }

    func testCustomFoodDestinationsDifferByPrefillName() {
        // The flag is held equal here so the test isolates the
        // prefill-name difference (production: the not-found
        // search entry passes true, the barcode entry false).
        XCTAssertNotEqual(
            FoodSearchDestination.customFood(initialName: "bagel", openAddFoodAfterSave: false, prefill: nil),
            .customFood(initialName: "", openAddFoodAfterSave: false, prefill: nil)
        )
        XCTAssertEqual(
            FoodSearchDestination.customFood(initialName: "bagel", openAddFoodAfterSave: false, prefill: nil),
            .customFood(initialName: "bagel", openAddFoodAfterSave: false, prefill: nil)
        )
    }

    func testAddFoodDestinationsDifferByFoodItem() {
        let apple = patch24FoodItem(id: "apple", name: "Apple")
        let pear = patch24FoodItem(id: "pear", name: "Pear")
        XCTAssertNotEqual(
            FoodSearchDestination.addFood(apple),
            .addFood(pear)
        )
        XCTAssertEqual(
            FoodSearchDestination.addFood(apple),
            .addFood(patch24FoodItem(id: "apple", name: "Apple"))
        )
    }

    func testDifferentCasesAreNotEqual() {
        XCTAssertNotEqual(FoodSearchDestination.quickLog, .itemLog)
        XCTAssertNotEqual(
            FoodSearchDestination.quickLog,
            .addFood(patch24FoodItem(id: "apple", name: "Apple"))
        )
    }
}
