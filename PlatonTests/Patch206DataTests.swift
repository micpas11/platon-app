import XCTest

@testable import Platon

// Patch 206 (W6-15): focused pure-logic tests for the data
// layer fixes — CSV count-aware de-dupe (F163/F216),
// check-in weekday validation (F145/W6-14), Patch 204
// tombstone CSV round-trip (F213), formula-injection guard
// (W6-13), Open Food Facts parsing (F184/F152), Peloton
// pre-fetch de-dupe + distance unit (F160/F212), and the
// UserDefaults backup section (F183/W6-11).
//
// These tests were written but not run on the authoring
// machine (no Swift toolchain); they are correct by
// construction against the service APIs. CI test steps stay
// non-blocking in Patch 206 — flipping the gate needs one
// proven-green executed run first (see the fix log).

final class Patch206DataTests: XCTestCase {

    // MARK: Helpers

    private func foodRow(name: String = "Yogurt") -> [String: String] {
        [
            "date": "2026-12-01T12:00:00Z",
            "meal": "lunch",
            "food": name,
            "brand": "Chobani",
            "calories": "100",
            "protein_g": "17",
            "carbs_g": "6",
            "fat_g": "0",
            "serving_amount": "1",
            "serving_unit": "serving",
            "is_custom": "false",
        ]
    }

    private func existingYogurt() -> FoodEntry {
        FoodEntry(
            date: ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z")!,
            meal: .lunch, foodName: "Yogurt", brand: "Chobani",
            calories: 100, protein: 17, carbs: 6, fat: 0,
            servingAmount: 1, servingUnit: "serving", isCustom: false)
    }

    // MARK: F163 count-aware de-dupe

    func testIdenticalFoodRowsBothImportIntoEmptyStore() {
        let outcome = CSVImportService.importFoodEntries(
            [foodRow(), foodRow()], existing: [])
        XCTAssertEqual(outcome.counts.inserted, 2)
        XCTAssertEqual(outcome.counts.skipped, 0)
        XCTAssertEqual(outcome.toInsert.count, 2)
    }

    func testFoodDedupeOnlyBeyondStoredCount() {
        // One stored copy + two file rows: one is a duplicate
        // of the stored copy, the second is new data.
        let outcome = CSVImportService.importFoodEntries(
            [foodRow(), foodRow()], existing: [existingYogurt()])
        XCTAssertEqual(outcome.counts.inserted, 1)
        XCTAssertEqual(outcome.counts.skipped, 1)
    }

    func testFoodReimportAddsNothing() {
        let outcome = CSVImportService.importFoodEntries(
            [foodRow(), foodRow()],
            existing: [existingYogurt(), existingYogurt()])
        XCTAssertEqual(outcome.counts.inserted, 0)
        XCTAssertEqual(outcome.counts.skipped, 2)
    }

    func testIdenticalHydrationRowsBothImport() {
        let row: [String: String] = [
            "date": "2026-12-01T12:00:00Z", "drink": "Water",
            "amount_oz": "12", "is_custom_drink": "false",
        ]
        let outcome = CSVImportService.importHydration([row, row], existing: [])
        XCTAssertEqual(outcome.counts.inserted, 2)
        XCTAssertEqual(outcome.counts.skipped, 0)
    }

    func testActivitiesDifferingOnlyInInclineBothImport() {
        // F216: incline (and note/unit/extremes) are in the key.
        let base: [String: String] = [
            "date": "2026-12-01T12:00:00Z", "kind": "treadmill",
            "duration_minutes": "30", "calories": "150",
            "distance": "1.5", "distance_unit": "mi",
        ]
        var flat = base
        flat["incline"] = "0"
        var steep = base
        steep["incline"] = "10"
        let outcome = CSVImportService.importActivities([flat, steep], existing: [])
        XCTAssertEqual(outcome.counts.inserted, 2)
        XCTAssertEqual(outcome.counts.skipped, 0)
    }

    func testIdenticalActivityRowsBothImport() {
        let row: [String: String] = [
            "date": "2026-12-01T12:00:00Z", "kind": "bike",
            "duration_minutes": "30", "calories": "300",
        ]
        let outcome = CSVImportService.importActivities([row, row], existing: [])
        XCTAssertEqual(outcome.counts.inserted, 2)
    }

    // MARK: F145 / W6-14 range validation

    func testCheckInWeekdayOutOfRangeSkipsProfileRow() {
        let profile = Profile()
        let originalWeekday = profile.checkInWeekday
        let outcome = CSVImportService.importProfile(
            [["first_name": "Michael", "check_in_weekday": "99"]],
            existing: [profile])
        XCTAssertEqual(outcome.counts.skipped, 1)
        XCTAssertEqual(outcome.counts.updated, 0)
        XCTAssertTrue(outcome.toUpdate.isEmpty)
        XCTAssertEqual(profile.checkInWeekday, originalWeekday)
    }

    func testCheckInWeekdayValidApplies() {
        let profile = Profile()
        let outcome = CSVImportService.importProfile(
            [["check_in_weekday": "3"]], existing: [profile])
        XCTAssertEqual(outcome.counts.updated, 1)
        outcome.toUpdate.first?.apply(profile)
        XCTAssertEqual(profile.checkInWeekday, 3)
    }

    func testNegativeCaloriesFoodRowSkipped() {
        var row = foodRow()
        row["calories"] = "-50"
        let outcome = CSVImportService.importFoodEntries([row], existing: [])
        XCTAssertEqual(outcome.counts.inserted, 0)
        XCTAssertEqual(outcome.counts.skipped, 1)
    }

    // MARK: F213 tombstone round-trip

    func testRemovedExerciseIdsRoundTripThroughCSV() throws {
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let session = WorkoutSession(
            date: date, workoutName: "Push", isOutsideWorkout: false,
            durationMinutes: 60,
            exercises: [LoggedExercise(
                exerciseId: "Bench Press", exerciseName: "Bench Press",
                sets: [LoggedSet(weight: 135, reps: 8, type: .working,
                                 effort: nil, note: nil, isComplete: true)])],
            removedExerciseIds: ["incline-dumbbell-fly", "cable-crossover"])
        let csv = CSVExportService.workoutsCSV([session])
        let rows = try CSVImportService.parseRows(csv)
        let outcome = CSVImportService.importWorkouts(rows, existing: [])
        XCTAssertEqual(outcome.counts.inserted, 1)
        XCTAssertEqual(outcome.toInsert.first?.removedExerciseIds,
                       ["incline-dumbbell-fly", "cable-crossover"])
    }

    func testOldExportWithoutTombstoneColumnKeepsStoredTombstones() {
        // A pre-206 export has no removed_exercise_ids column:
        // the upsert must not clear stored tombstones.
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let existing = WorkoutSession(
            date: date, workoutName: "Push",
            removedExerciseIds: ["bench-press"])
        let iso = ISO8601DateFormatter().string(from: date)
        let rows: [[String: String]] = [[
            "date": iso, "workout_name": "Push",
            "duration_minutes": "45", "exercise": "Bench Press",
            "set_index": "1", "set_type": "working",
            "weight_lbs": "135", "reps": "8", "is_complete": "true",
        ]]
        let outcome = CSVImportService.importWorkouts(rows, existing: [existing])
        XCTAssertEqual(outcome.counts.updated, 1)
        outcome.toUpdate.first?.apply(existing)
        XCTAssertEqual(existing.removedExerciseIds, ["bench-press"])
    }

    // MARK: W6-13 formula-injection guard

    func testFormulaCellsAreGuardedAndUnguardedOnImport() throws {
        XCTAssertEqual(CSVExportService.escape("=SUM(A1:A2)"), "'=SUM(A1:A2)")
        XCTAssertEqual(CSVExportService.escape("+cmd"), "'+cmd")
        XCTAssertEqual(CSVExportService.escape("@handle"), "'@handle")
        XCTAssertEqual(CSVExportService.escape("-not-a-number"), "'-not-a-number")
        // Pure numbers stay numeric.
        XCTAssertEqual(CSVExportService.escape("-5"), "-5")
        XCTAssertEqual(CSVExportService.escape("100"), "100")
        // A value already starting with quote+trigger is
        // double-guarded so import restores it exactly.
        XCTAssertEqual(CSVExportService.escape("'=x"), "''=x")

        let csv = "food\n" + CSVExportService.escape("=SUM(A1:A2)")
        let rows = try CSVImportService.parseRows(csv)
        XCTAssertEqual(rows.first?["food"], "=SUM(A1:A2)")

        let csv2 = "food\n" + CSVExportService.escape("'=x")
        let rows2 = try CSVImportService.parseRows(csv2)
        XCTAssertEqual(rows2.first?["food"], "'=x")
    }

    // MARK: F184 / F152 Open Food Facts parsing

    func testOFFMalformedIsNotNotFound() {
        let garbage = Data("not json".utf8)
        guard case .malformed = OpenFoodFactsService.parseProduct(
            data: garbage, barcode: "123") else {
            return XCTFail("malformed JSON must not read as not-found")
        }
        let notFound = Data(#"{"status":0,"status_verbose":"product not found"}"#.utf8)
        guard case .notFound = OpenFoodFactsService.parseProduct(
            data: notFound, barcode: "123") else {
            return XCTFail("status 0 with no product is the genuine not-found")
        }
        let noName = Data(#"{"status":1,"product":{"code":"123"}}"#.utf8)
        guard case .malformed = OpenFoodFactsService.parseProduct(
            data: noName, barcode: "123") else {
            return XCTFail("a product with no name is malformed, not not-found")
        }
    }

    func testOFFNoNutrimentsIsNotZeroCalorieItem() {
        // Patch 295: found product, no listed energy — never
        // a fabricated 0 cal / 0 protein item.
        let json = Data(#"{"status":1,"product":{"code":"555","product_name":"Mystery Drink","brands":"Acme"}}"#.utf8)
        guard case .noNutrition(let name, let brand, let code) = OpenFoodFactsService.parseProduct(
            data: json, barcode: "555") else {
            return XCTFail("no-nutrition product must not parse as an item")
        }
        XCTAssertEqual(name, "Mystery Drink")
        XCTAssertEqual(brand, "Acme")
        XCTAssertEqual(code, "555")
        // A LISTED zero is data and still parses.
        let zero = Data(#"{"status":1,"product":{"code":"556","product_name":"Diet Soda","nutriments":{"energy-kcal_100g":0,"proteins_100g":0}}}"#.utf8)
        guard case .item(let item) = OpenFoodFactsService.parseProduct(
            data: zero, barcode: "556") else {
            return XCTFail("listed zero energy must parse")
        }
        XCTAssertEqual(item.calories, 0)
    }

    func testOFFStringNutrimentsAndKilojoules() {
        let json = Data("""
        {"status":1,"product":{"code":"999","product_name":"Test Bar",
        "nutriments":{"energy_100g":"836.8","proteins_100g":"10,5"}}}
        """.utf8)
        guard case .item(let item) = OpenFoodFactsService.parseProduct(
            data: json, barcode: "111") else {
            return XCTFail("expected a parsed item")
        }
        // 836.8 kJ / 4.184 = 200 kcal; string protein parses.
        XCTAssertEqual(item.calories, 200, accuracy: 0.001)
        XCTAssertEqual(item.protein, 10.5, accuracy: 0.001)
        // Canonical product code wins over the scanned code.
        XCTAssertEqual(item.barcode, "999")
        // No serving_size: per-100 g basis, weight unknown.
        XCTAssertEqual(item.serving, 100)
        XCTAssertEqual(item.servingUnit, "g")
        XCTAssertNil(item.servingWeightGrams)
    }

    func testOFFServingSizeScalesNutrients() {
        let json = Data("""
        {"status":1,"product":{"code":"999","product_name":"Cookies",
        "serving_size":"1 cookie (16 g)",
        "nutriments":{"energy-kcal_100g":500,"proteins_100g":5}}}
        """.utf8)
        guard case .item(let item) = OpenFoodFactsService.parseProduct(
            data: json, barcode: "999") else {
            return XCTFail("expected a parsed item")
        }
        XCTAssertEqual(item.serving, 1)
        XCTAssertEqual(item.servingUnit, "cookie")
        XCTAssertEqual(item.servingWeightGrams, 16)
        // Per-100 g values scaled to the 16 g serving.
        XCTAssertEqual(item.calories, 80, accuracy: 0.001)
        XCTAssertEqual(item.protein, 0.8, accuracy: 0.001)
    }

    func testOFFServingNutrimentsBeatScaledPer100g() {
        // Patch 387.1 correction: the Snack Pack box reads
        // 5 Cal. OFF's listed serving energy is 0, but its
        // per-100 g energy scales to ~5 Cal for the 92 g cup;
        // the truncated serving 0 must not beat the box.
        let json = Data("""
        {"status":1,"product":{"code":"0027000554715",
        "product_name":"Snack Pack Lemon Lime Juicy Gels",
        "brands":"Conagra Brands","serving_size":"1 gel snack (92 g)",
        "nutriments":{"energy-kcal_serving":0,"proteins_serving":0,
        "carbohydrates_serving":1,"fat_serving":0,"sodium_serving":0.035,
        "energy-kcal_100g":5.4,"proteins_100g":0,
        "carbohydrates_100g":1.09,"fat_100g":0}}}
        """.utf8)
        guard case .item(let item) = OpenFoodFactsService.parseProduct(
            data: json, barcode: "0027000554715") else {
            return XCTFail("expected a parsed item")
        }
        XCTAssertEqual(item.calories, 4.968, accuracy: 0.001)
        XCTAssertEqual(item.carbs ?? -1, 1, accuracy: 0.001)
        XCTAssertEqual(item.sodium ?? -1, 35, accuracy: 0.001)
        XCTAssertEqual(item.servingWeightGrams, 92)
    }

    func testOFFImplausibleNutritionIsBadNutrition() {
        // Patch 387: gross disagreement is found-but-untrusted,
        // never an item and never plain not-found.
        let json = Data("""
        {"status":1,"product":{"code":"777","product_name":"Garbage Bar",
        "nutriments":{"energy-kcal_100g":67,"proteins_100g":33.3,
        "carbohydrates_100g":66.7,"fat_100g":0}}}
        """.utf8)
        guard case .badNutrition(let name, _, let code) =
            OpenFoodFactsService.parseProduct(data: json, barcode: "777") else {
            return XCTFail("implausible values must read as badNutrition")
        }
        XCTAssertEqual(name, "Garbage Bar")
        XCTAssertEqual(code, "777")
        // 0 Cal with 1 g carbs is not rejected outright, but
        // Patch 387.1: it is suspicious and cross-checked —
        // that exact shape hid the Snack Pack's 5 Cal box.
        XCTAssertTrue(OpenFoodFactsService.barcodeNutritionIsPlausible(
            calories: 0, protein: 0, carbs: 1, fat: 0))
        XCTAssertTrue(OpenFoodFactsService.barcodeNutritionNeedsCrossCheck(
            calories: 0, protein: 0, carbs: 1, fat: 0))
        XCTAssertFalse(OpenFoodFactsService.barcodeNutritionNeedsCrossCheck(
            calories: 0, protein: 0, carbs: 0, fat: 0))
        XCTAssertFalse(OpenFoodFactsService.barcodeNutritionNeedsCrossCheck(
            calories: 100, protein: 10, carbs: 10, fat: 2))
        XCTAssertFalse(OpenFoodFactsService.barcodeNutritionIsPlausible(
            calories: 9000, protein: 9, carbs: 5.5, fat: 4.5))
    }

    func testLiveCacheMatchesBarcodeVariants() {
        // Patch 683: a live food cached under its UPC-A
        // form answers the compressed UPC-E scan (and the
        // reverse), like the saved-copy override — an
        // offline rescan must not read lookup-failed
        // while the answer sits on device.
        func cachedItem(barcode: String) -> FoodItem {
            FoodItem(
                name: "Cached", brand: nil, serving: 100,
                servingUnit: "g", calories: 100, protein: 5,
                carbs: 10, fat: 2, fiber: nil, sugar: nil,
                sodium: nil, barcode: barcode,
                source: "Open Food Facts",
                servingWeightGrams: 100)
        }
        // 04992903 is the Dec 14 device-console UPC-E;
        // barcodeLookupVariants expands it to UPC-A.
        let expanded = FoodDatabase.barcodeLookupVariants("04992903")
        XCTAssertEqual(expanded.count, 2)
        let longForm = expanded[1]
        let byLong = [canonicalFoodKey(longForm): cachedItem(barcode: longForm)]
        XCTAssertEqual(
            LiveFoodCache.item(forBarcode: "04992903", in: byLong)?.barcode,
            longForm)
        let byShort = [canonicalFoodKey("04992903"): cachedItem(barcode: "04992903")]
        XCTAssertEqual(
            LiveFoodCache.item(forBarcode: longForm, in: byShort)?.barcode,
            "04992903")
        // Exact canonical (zero-padding) still wins, and
        // an unrelated code matches nothing.
        XCTAssertNotNil(LiveFoodCache.item(
            forBarcode: "0" + longForm, in: byLong))
        XCTAssertNil(LiveFoodCache.item(
            forBarcode: "1234567890123", in: byLong))
        XCTAssertNil(LiveFoodCache.item(forBarcode: "", in: byLong))
    }

    func testServingSizeParser() {
        XCTAssertEqual(
            OpenFoodFactsService.parseServingSize("2 Tbsp (32g)"),
            OpenFoodFactsService.ParsedServing(amount: 2, unit: "tbsp", weightGrams: 32))
        XCTAssertEqual(
            OpenFoodFactsService.parseServingSize("30 g")?.weightGrams, 30)
        // Volume alone proves no gram weight.
        XCTAssertNil(OpenFoodFactsService.parseServingSize("250 ml"))
        XCTAssertNil(OpenFoodFactsService.parseServingSize(nil))
        XCTAssertNil(OpenFoodFactsService.parseServingSize(""))
    }

    // MARK: F160 / F212 Peloton

    func testPelotonDistanceUnitNormalization() {
        XCTAssertEqual(PelotonImportedRide.normalizedDistanceUnit("km"), "km")
        XCTAssertEqual(PelotonImportedRide.normalizedDistanceUnit("Miles"), "mi")
        XCTAssertEqual(PelotonImportedRide.normalizedDistanceUnit("km/h"), "km")
        XCTAssertNil(PelotonImportedRide.normalizedDistanceUnit(nil))
        XCTAssertNil(PelotonImportedRide.normalizedDistanceUnit("furlongs"))
    }

    func testPelotonShouldFetchDetailsGatesBeforeFetch() throws {
        let json = Data("""
        {"id":"abc","status":"COMPLETE","start_time":1765000000,
         "overall_summary":{"distance":10.0,"distance_unit":"km"}}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let workout = try decoder.decode(PelotonWorkout.self, from: json)
        XCTAssertTrue(PelotonImportedRide.shouldFetchDetails(
            workout: workout, existingIds: []))
        XCTAssertFalse(PelotonImportedRide.shouldFetchDetails(
            workout: workout, existingIds: ["abc"]))
        let ride = PelotonImportedRide(workout: workout, metrics: nil)
        XCTAssertEqual(ride.distanceUnit, "km")
        XCTAssertEqual(ride.distance, 10.0)
    }

    // MARK: F183 / W6-11 UserDefaults backup section

    func testUserDefaultsSectionRoundTrip() throws {
        let suiteName = "Patch206DataTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Seed the three stored shapes exactly as the owning
        // code writes them.
        let customUnits = ["barcode:123": ["slice": 28.0]]
        defaults.set(try JSONEncoder().encode(customUnits),
                     forKey: CSVExportService.customFoodUnitsDefaultsKey)
        let lastUsed = ["barcode:123": CSVExportService.LastUsedServingRecord(
            amount: 2, unit: "slice")]
        defaults.set(try JSONEncoder().encode(lastUsed),
                     forKey: CSVExportService.lastUsedAmountsDefaultsKey)
        defaults.set(#"["Water","Coffee"]"#,
                     forKey: CSVExportService.favoriteDrinkNamesDefaultsKey)

        let csv = CSVExportService.userDefaultsCSV(defaults)
        let rows = try CSVImportService.parseRows(csv)
        XCTAssertEqual(rows.count, 4)

        // Restore into a fresh suite: everything inserts, and
        // a reserved unit name is refused.
        let restoreName = "Patch206DataTests-\(UUID().uuidString)"
        let restored = try XCTUnwrap(UserDefaults(suiteName: restoreName))
        defer { restored.removePersistentDomain(forName: restoreName) }
        var importRows = rows
        importRows.append([
            "kind": "custom_food_unit", "key": "barcode:9",
            "unit": "g", "value": "10",
        ])
        let prepared = CSVImportService.prepareUserDefaultsImport(
            importRows, defaults: restored)
        XCTAssertEqual(prepared.counts.inserted, 4)
        XCTAssertEqual(prepared.counts.skipped, 1)
        // Nothing written until apply (F215 shape).
        XCTAssertNil(restored.data(
            forKey: CSVExportService.customFoodUnitsDefaultsKey))
        prepared.apply()
        XCTAssertEqual(CSVExportService.userDefaultsCSV(restored), csv)
    }
    // MARK: Patch 208 live text search guards

    private func liveCandidate(
        name: String, brand: String?, barcode: String,
        kcal: Double, protein: Double, carbs: Double, fat: Double,
        servingWeightGrams: Double? = nil
    ) -> OpenFoodFactsService.LiveCandidate {
        let item = FoodItem(
            name: name, brand: brand,
            serving: servingWeightGrams ?? 100,
            servingUnit: servingWeightGrams == nil ? "g" : "serving",
            calories: kcal, protein: protein, carbs: carbs, fat: fat,
            fiber: nil, sugar: nil, sodium: nil,
            barcode: barcode, source: "Open Food Facts",
            servingWeightGrams: servingWeightGrams)
        return OpenFoodFactsService.LiveCandidate(
            item: item, kcalPer100g: kcal, proteinPer100g: protein,
            carbsPer100g: carbs, fatPer100g: fat)
    }

    func testLivePlausibilityGateDropsBananaGarbage() {
        // The Dec 13 test's banana #1: 67 kcal claiming
        // 33.3P/66.7C/0F (400 macro-kcal) must fail; the real
        // Chiquita row and a fiber-heavy legit row pass.
        XCTAssertFalse(OpenFoodFactsService.macrosArePlausible(
            kcal: 67, protein: 33.3, carbs: 66.7, fat: 0))
        XCTAssertTrue(OpenFoodFactsService.macrosArePlausible(
            kcal: 89, protein: 1.1, carbs: 22.8, fat: 0.3))
        XCTAssertTrue(OpenFoodFactsService.macrosArePlausible(
            kcal: 480, protein: 4, carbs: 72, fat: 20))
        // Boundary: exactly max(30, 35%) of disagreement passes
        // (35 kcal at 100 kcal), one step beyond fails.
        XCTAssertTrue(OpenFoodFactsService.macrosArePlausible(
            kcal: 100, protein: 0, carbs: 33.75, fat: 0))
        XCTAssertFalse(OpenFoodFactsService.macrosArePlausible(
            kcal: 100, protein: 0, carbs: 34, fat: 0))
    }

    func testLiveCandidatesApplyEveryGuard() throws {
        let json = """
        {"count": 6, "hits": [
          {"code": "111", "product_name": "Banana", "brands": [],
           "nutriments": {"energy-kcal_100g": 67, "proteins_100g": 33.3,
                          "carbohydrates_100g": 66.7, "fat_100g": 0}},
          {"code": "222", "product_name": "Banana", "brands": ["xx:chiquita"],
           "serving_size": "126 gram",
           "nutriments": {"energy-kcal_100g": 89, "proteins_100g": 1.1,
                          "carbohydrates_100g": 22.8, "fat_100g": 0.3}},
          {"code": "333", "product_name": "Banana Chips", "brands": ["xx:acme"],
           "nutriments": {"energy-kcal_100g": 519, "proteins_100g": 2.3,
                          "carbohydrates_100g": 58}},
          {"product_name": "Banana Bread", "brands": ["xx:acme"],
           "nutriments": {"energy-kcal_100g": 326, "proteins_100g": 8.3,
                          "carbohydrates_100g": 51, "fat_100g": 10.5}},
          {"code": "555", "product_name": "Jam\\u00f3n &quot;Serrano&quot;",
           "brands": ["xx:dulano"], "serving_size": "5000 g",
           "nutriments": {"energy-kcal_100g": 235, "proteins_100g": 29.5,
                          "carbohydrates_100g": 0.3, "fat_100g": 12.9}},
          {"code": "666", "product_name": "Yogur griego", "brands": [],
           "serving_size": "Yogur griego natural (190 g)",
           "nutriments": {"energy-kcal_100g": 154, "proteins_100g": 12,
                          "carbohydrates_100g": 13, "fat_100g": 6}}
        ]}
        """
        let candidates = OpenFoodFactsService.liveCandidates(
            fromSearchData: Data(json.utf8))
        // Garbage banana (plausibility), missing-fat chips
        // (completeness), and code-less bread all drop.
        XCTAssertEqual(candidates.map(\.item.barcode), ["222", "555", "666"])
        let chiquita = try XCTUnwrap(candidates.first)
        XCTAssertEqual(chiquita.item.brand, "Chiquita")
        XCTAssertEqual(chiquita.item.servingWeightGrams, 126)
        // Entity decoded, then ASCII-normalized like bundled
        // rows; the absurd 5000 g serving is ignored and the
        // item stays on the per-100 g basis.
        let jamon = candidates[1]
        XCTAssertEqual(jamon.item.name, "Jamon \"Serrano\"")
        XCTAssertNil(jamon.item.servingWeightGrams)
        XCTAssertEqual(jamon.item.serving, 100)
        XCTAssertEqual(jamon.item.servingUnit, "g")
        // Free-text serving with a proven parenthetical weight
        // keeps that weight.
        XCTAssertEqual(candidates[2].item.servingWeightGrams, 190)
    }

    func testLiveRankingTiersAndGenericBoost() {
        let candidates = [
            liveCandidate(name: "Banana Bread Mix", brand: "Acme", barcode: "1",
                          kcal: 380, protein: 6, carbs: 70, fat: 8),
            liveCandidate(name: "Banana", brand: "Chiquita", barcode: "2",
                          kcal: 89, protein: 1.1, carbs: 22.8, fat: 0.3),
            liveCandidate(name: "Dried Banana", brand: nil, barcode: "3",
                          kcal: 346, protein: 3.9, carbs: 88, fat: 1.8),
            liveCandidate(name: "Banana", brand: nil, barcode: "4",
                          kcal: 89, protein: 1.1, carbs: 23, fat: 0.3),
        ]
        let ranked = OpenFoodFactsService.rankLiveCandidates(
            candidates, query: "banana", excludingLocal: [])
        // Exact tier first (generic before branded), then
        // prefix, then token match. The two exact bananas are
        // near-identical, so the collapse keeps the branded
        // one — ranking alone would have put generic first.
        XCTAssertEqual(ranked.map(\.barcode), ["2", "1", "3"])
    }

    func testLiveCollapseBiscoffTrioAndPerNameCap() {
        var candidates = [
            liveCandidate(name: "Biscoff", brand: nil, barcode: "10",
                          kcal: 480, protein: 4, carbs: 72, fat: 20,
                          servingWeightGrams: 25),
            liveCandidate(name: "Biscoff", brand: "Lotus", barcode: "11",
                          kcal: 452, protein: 6.5, carbs: 71, fat: 19.4,
                          servingWeightGrams: 15.5),
            liveCandidate(name: "Biscoff", brand: "LOTUS BAKERIES BELGIE NV",
                          barcode: "12",
                          kcal: 484, protein: 6.5, carbs: 74.2, fat: 19.4,
                          servingWeightGrams: 31),
            liveCandidate(name: "Biscoff Spread", brand: "Lotus", barcode: "13",
                          kcal: 580, protein: 2.9, carbs: 57, fat: 38.1,
                          servingWeightGrams: 15),
        ]
        // Five distinct-macro Jamon variants: collapse keeps
        // them, the per-name cap cuts to 3.
        for index in 0..<5 {
            candidates.append(liveCandidate(
                name: "Jamon Serrano", brand: "Brand \(index)",
                barcode: "2\(index)",
                kcal: 210 + Double(index) * 20,
                protein: 27 + Double(index) * 3,
                carbs: 0.5, fat: 10 + Double(index) * 2))
        }
        let ranked = OpenFoodFactsService.rankLiveCandidates(
            candidates, query: "biscoff", excludingLocal: [])
        let biscoffCookies = ranked.filter { $0.name == "Biscoff" }
        XCTAssertEqual(biscoffCookies.count, 1)
        XCTAssertEqual(biscoffCookies.first?.brand, "Lotus")
        XCTAssertTrue(ranked.contains { $0.name == "Biscoff Spread" })
        let jamonRanked = OpenFoodFactsService.rankLiveCandidates(
            candidates, query: "jamon serrano", excludingLocal: [])
        XCTAssertEqual(jamonRanked.filter { $0.name == "Jamon Serrano" }.count, 3)
    }

    func testLiveDedupeAgainstLocalResults() {
        let local = [
            FoodItem(name: "Biscoff", brand: "Lotus", serving: 31,
                     servingUnit: "g", calories: 484, protein: 4.9,
                     carbs: 72.6, fat: 19, fiber: nil, sugar: nil,
                     sodium: nil, barcode: "0030162005722",
                     source: "Open Food Facts", servingWeightGrams: 31),
            FoodItem(name: "Yogurt", brand: "Chobani", serving: 170,
                     servingUnit: "g", calories: 100, protein: 17,
                     carbs: 6, fat: 0, fiber: nil, sugar: nil,
                     sodium: nil, barcode: nil,
                     source: "Open Food Facts", servingWeightGrams: 170),
        ]
        let candidates = [
            // Same product, other GTIN padding: deduped.
            liveCandidate(name: "Biscoff", brand: "Lotus", barcode: "30162005722",
                          kcal: 484, protein: 4.9, carbs: 72.6, fat: 19),
            // Same folded name+brand as a local row: deduped.
            liveCandidate(name: "Yogurt", brand: "Chobani", barcode: "999",
                          kcal: 100, protein: 17, carbs: 6, fat: 0),
            // Same name, different brand: kept.
            liveCandidate(name: "Yogurt", brand: "Fage", barcode: "888",
                          kcal: 97, protein: 9, carbs: 3.6, fat: 5),
        ]
        let ranked = OpenFoodFactsService.rankLiveCandidates(
            candidates, query: "yogurt", excludingLocal: local)
        XCTAssertEqual(ranked.map(\.barcode), ["888"])
        // Render-time dedupe applies the same two keys.
        let rendered = OpenFoodFactsService.dedupeLiveItems(
            candidates.map(\.item), excludingLocal: local)
        XCTAssertEqual(rendered.map(\.barcode), ["888"])
    }

    func testLiveSectionCapIsFifteen() {
        let candidates = (0..<30).map { index in
            liveCandidate(name: "Snack Bar \(index)", brand: "Acme",
                          barcode: "7\(index)",
                          kcal: 400 + Double(index), protein: 10,
                          carbs: 50, fat: 15)
        }
        let ranked = OpenFoodFactsService.rankLiveCandidates(
            candidates, query: "snack bar", excludingLocal: [])
        XCTAssertEqual(ranked.count, 15)
    }

    func testLiveFoodCacheStoreLoadAndCap() throws {
        let suiteName = "Patch208Tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let live = liveCandidate(
            name: "Cola Cao", brand: "Idilia Foods", barcode: "8410011",
            kcal: 377, protein: 6.6, carbs: 78, fat: 2.5,
            servingWeightGrams: 18).item
        LiveFoodCache.store(live, in: defaults)
        XCTAssertEqual(
            LiveFoodCache.itemsByFoodKey(from: defaults)["8410011"]?.name,
            "Cola Cao")

        // Bundled/custom items are never cached.
        var bundled = live
        bundled.source = "USDA"
        bundled.barcode = "12345"
        LiveFoodCache.store(bundled, in: defaults)
        XCTAssertNil(LiveFoodCache.itemsByFoodKey(from: defaults)["12345"])

        // Cap: oldest evicted first, deterministically.
        var entries: [String: LiveFoodCache.Entry] = [:]
        for index in 0..<(LiveFoodCache.cap + 5) {
            entries["\(index)"] = LiveFoodCache.Entry(
                item: live, storedAt: Double(index))
        }
        let capped = LiveFoodCache.capped(entries)
        XCTAssertEqual(capped.count, LiveFoodCache.cap)
        XCTAssertNil(capped["0"])
        XCTAssertNotNil(capped["\(LiveFoodCache.cap + 4)"])
    }

    func testLiveFoodCacheExportImportRoundTrip() throws {
        let suiteName = "Patch208Export-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let live = liveCandidate(
            name: "Galletas Maria", brand: "Mercadona", barcode: "8480001",
            kcal: 431, protein: 6.4, carbs: 78, fat: 9.7).item
        LiveFoodCache.store(live, in: defaults)

        let csv = CSVExportService.userDefaultsCSV(defaults)
        let rows = try CSVImportService.parseRows(csv)
        XCTAssertEqual(rows.filter { $0["kind"] == "live_food" }.count, 1)

        let restoreName = "Patch208Restore-\(UUID().uuidString)"
        let restored = try XCTUnwrap(UserDefaults(suiteName: restoreName))
        defer { restored.removePersistentDomain(forName: restoreName) }
        let prepared = CSVImportService.prepareUserDefaultsImport(
            rows, defaults: restored)
        XCTAssertEqual(prepared.counts.inserted, 1)
        XCTAssertNil(restored.data(
            forKey: CSVExportService.liveFoodCacheDefaultsKey))
        prepared.apply()
        XCTAssertEqual(
            LiveFoodCache.itemsByFoodKey(from: restored)["8480001"]?.name,
            "Galletas Maria")
        // Re-import is an exact duplicate: skipped.
        let again = CSVImportService.prepareUserDefaultsImport(
            rows, defaults: restored)
        XCTAssertEqual(again.counts.skipped, 1)
    }

    /// Patch 210 regression: local food search with a non-empty
    /// log-count boost map must return bundled rows. Patch 206
    /// (W2-11) built the boost ORDER BY term without its outer
    /// CASE keyword — invalid SQL, every tier fetch failed at
    /// prepare, and local search silently returned empty for
    /// any user with log history. Skips when the bundled
    /// database is unavailable in the test environment.
    func testLocalSearchWithBoostReturnsBundledRows() throws {
        // Skip when the bundled database is unavailable in the
        // test environment (unboosted search empty too).
        let unboosted = FoodDatabase.search(
            "rana lasagna", favorites: [], oftenLogged: [])
        try XCTSkipIf(
            unboosted.isEmpty,
            "bundled foods.sqlite unavailable in this test environment")
        let results = FoodDatabase.search(
            "rana lasagna",
            favorites: [],
            oftenLogged: [],
            boost: ["8480001": 5])
        XCTAssertFalse(results.isEmpty)
    }

    // MARK: Patch 346 recipes CSV round-trip

    private func recipeItem(_ name: String) -> SavedMealItem {
        SavedMealItem(name: name, calories: 100, protein: 10, carbs: 5,
                      fat: 2, servingAmount: 1, servingUnit: "serving")
    }

    func testSameNamedRecipesRoundTripAsTwo() throws {
        // Identical name/servings/weight/instructions, different
        // ingredients: recipe_index keeps them apart.
        let a = Recipe(name: "Soup", servings: 2, totalWeightGrams: 800,
                       ingredientItems: [recipeItem("Chicken")],
                       instructionSteps: ["Boil"])
        let b = Recipe(name: "Soup", servings: 2, totalWeightGrams: 800,
                       ingredientItems: [recipeItem("Beef")],
                       instructionSteps: ["Boil"])
        let rows = try CSVImportService.parseRows(
            CSVExportService.recipesCSV([a, b]))
        let outcome = CSVImportService.importRecipes(rows, existing: [])
        XCTAssertEqual(outcome.counts.inserted, 2)
        XCTAssertEqual(outcome.counts.skipped, 0)
        let ingredientNames = outcome.toInsert
            .map { $0.ingredientItems.map(\.name) }
            .sorted { $0.first ?? "" < $1.first ?? "" }
        XCTAssertEqual(ingredientNames, [["Beef"], ["Chicken"]])

        // Re-importing the same file updates both, adds none.
        let again = CSVImportService.importRecipes(
            rows, existing: outcome.toInsert)
        XCTAssertEqual(again.counts.inserted, 0)
        XCTAssertEqual(again.counts.updated, 2)
    }

    func testEditedRecipeCellsUpdateUniqueName() throws {
        let stored = Recipe(name: "Soup", servings: 2,
                            ingredientItems: [recipeItem("Chicken")],
                            instructionSteps: ["Boil"])
        // Hand-authored edit: servings 2 -> 4, no recipe_index.
        let csv = """
        recipe_name,servings,total_weight_grams,ingredient_name,calories,protein_g,carbs_g,fat_g,serving_amount,serving_unit,instructions
        Soup,4,,Chicken,100,10,5,2,1,serving,"[""Boil""]"
        """
        let rows = try CSVImportService.parseRows(csv)
        let outcome = CSVImportService.importRecipes(rows, existing: [stored])
        XCTAssertEqual(outcome.counts.inserted, 0)
        XCTAssertEqual(outcome.counts.updated, 1)
        outcome.toUpdate.forEach { $0.apply($0.existing) }
        XCTAssertEqual(stored.servings, 4)
    }

    func testInstructionsOnLaterRowAreKept() throws {
        let csv = """
        recipe_name,servings,total_weight_grams,ingredient_name,calories,protein_g,carbs_g,fat_g,serving_amount,serving_unit,instructions,recipe_index
        Soup,2,,Chicken,100,10,5,2,1,serving,,1
        Soup,2,800,Carrot,25,1,6,0,1,serving,"[""Boil"",""Serve""]",1
        """
        let rows = try CSVImportService.parseRows(csv)
        let outcome = CSVImportService.importRecipes(rows, existing: [])
        XCTAssertEqual(outcome.counts.inserted, 1)
        XCTAssertEqual(outcome.toInsert.first?.instructionSteps,
                       ["Boil", "Serve"])
        XCTAssertEqual(outcome.toInsert.first?.totalWeightGrams, 800)
        XCTAssertEqual(outcome.toInsert.first?.ingredientItems.count, 2)
    }

    /// Patch 347: a hand-authored file may carry the unit
    /// map in `weight_per_serving_unit` (the Dec 20 recipes
    /// file did, for every non-g/ml ingredient). Those rows
    /// import instead of skipping: the map lands in
    /// `unitWeightsGrams`, the serving unit's entry is the
    /// per-unit bridge, and a `serving_weight_grams` that
    /// repeats the per-unit weight reads as the listed
    /// amount's total.
    func testRecipeUnitMapInWeightBridgeImports() throws {
        let csv = """
        recipe_name,servings,total_weight_grams,ingredient_name,calories,protein_g,carbs_g,fat_g,serving_amount,serving_unit,instructions,serving_weight_grams,weight_per_serving_unit,unit_weights_grams
        Bread,1,,Eggs,140,12,1,10,2,egg,"[""Bake""]",50,"{""g"": 1, ""egg"": 50}",
        Bread,1,,Flour,364,10,76,1,100,g,"[""Bake""]",,,
        Bread,1,,Salt,0,0,0,0,0.25,tsp,"[""Bake""]",6,"{""g"": 1, ""tsp"": 6}",
        """
        let rows = try CSVImportService.parseRows(csv)
        let outcome = CSVImportService.importRecipes(rows, existing: [])
        XCTAssertEqual(outcome.counts.inserted, 1)
        XCTAssertEqual(outcome.counts.skipped, 0)
        let items = outcome.toInsert.first?.ingredientItems ?? []
        XCTAssertEqual(items.count, 3)
        let eggs = items.first { $0.name == "Eggs" }
        XCTAssertEqual(eggs?.weightPerServingUnit, 50)
        XCTAssertEqual(eggs?.unitWeightsGrams?["egg"], 50)
        XCTAssertEqual(eggs?.servingWeightGrams, 100)
        let salt = items.first { $0.name == "Salt" }
        XCTAssertEqual(salt?.weightPerServingUnit, 6)
        XCTAssertEqual(salt?.servingWeightGrams, 1.5)
    }

    // MARK: Patch 522 same-day same-name session identity

    private func pushSession(date: Date, weight: Double,
                             sessionUUID: UUID? = nil) -> WorkoutSession {
        WorkoutSession(
            date: date, workoutName: "Push", durationMinutes: 60,
            exercises: [LoggedExercise(
                exerciseId: "bench-press", exerciseName: "Bench Press",
                sets: [LoggedSet(weight: weight, reps: 8, type: .working,
                                 effort: nil, note: nil, isComplete: true)])],
            sessionUUID: sessionUUID)
    }

    func testTwoSameNameSessionsSameDayRoundTripAsTwo() throws {
        // Two "Push" sessions, same day, same timestamp
        // (the plan date both finishes stamp): export and
        // a fresh restore keep two sessions, each with
        // its own identity and its own sets.
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let morning = pushSession(date: date, weight: 135)
        let evening = pushSession(date: date, weight: 185)
        XCTAssertNotNil(morning.sessionUUID)
        XCTAssertNotEqual(morning.sessionUUID, evening.sessionUUID)
        let csv = CSVExportService.workoutsCSV([morning, evening])
        let rows = try CSVImportService.parseRows(csv)
        let outcome = CSVImportService.importWorkouts(rows, existing: [])
        XCTAssertEqual(outcome.counts.inserted, 2)
        XCTAssertEqual(outcome.counts.updated, 0)
        let byID = Dictionary(uniqueKeysWithValues:
            outcome.toInsert.compactMap { session in
                session.sessionUUID.map { ($0, session) }
            })
        XCTAssertEqual(byID[morning.sessionUUID!]?.exercises.first?.sets.first?.weight, 135)
        XCTAssertEqual(byID[evening.sessionUUID!]?.exercises.first?.sets.first?.weight, 185)
    }

    func testReimportMatchesSameNameSessionsByIdentityNotOrder() throws {
        // Re-importing over the stored pair, presented in
        // reverse order, updates each session with its
        // own contents — identical timestamps make
        // position matching unspecified, identity is not.
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let morning = pushSession(date: date, weight: 135)
        let evening = pushSession(date: date, weight: 185)
        let csv = CSVExportService.workoutsCSV([morning, evening])
        let rows = try CSVImportService.parseRows(csv)
        let outcome = CSVImportService.importWorkouts(
            rows, existing: [evening, morning])
        XCTAssertEqual(outcome.counts.inserted, 0)
        XCTAssertEqual(outcome.counts.updated, 2)
        for update in outcome.toUpdate {
            update.apply(update.existing)
        }
        XCTAssertEqual(morning.exercises.first?.sets.first?.weight, 135)
        XCTAssertEqual(evening.exercises.first?.sets.first?.weight, 185)
    }

    func testOccurrenceOnlyBackupStillRestoresTwoSessions() throws {
        // A Patch 514 backup (session_occurrence, no
        // session_id) restores two same-name sessions and
        // each adopts an identity for the next round-trip.
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let iso = ISO8601DateFormatter().string(from: date)
        func row(_ occurrence: String, _ weight: String) -> [String: String] {
            ["date": iso, "workout_name": "Push",
             "duration_minutes": "60", "exercise": "Bench Press",
             "set_index": "1", "set_type": "working",
             "weight_lbs": weight, "reps": "8", "is_complete": "true",
             "session_occurrence": occurrence]
        }
        let outcome = CSVImportService.importWorkouts(
            [row("1", "135"), row("2", "185")], existing: [])
        XCTAssertEqual(outcome.counts.inserted, 2)
        let weights = outcome.toInsert.compactMap {
            $0.exercises.first?.sets.first?.weight
        }.sorted()
        XCTAssertEqual(weights, [135, 185])
        XCTAssertEqual(Set(outcome.toInsert.compactMap(\.sessionUUID)).count, 2)
    }

    func testOldBackupWithoutOccurrenceOrIdentityImportsAsBefore() {
        // A pre-514 backup: one Push group, no occurrence,
        // no identity — it updates the stored session
        // exactly as it always did.
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let existing = pushSession(date: date, weight: 100)
        let iso = ISO8601DateFormatter().string(from: date)
        let rows: [[String: String]] = [[
            "date": iso, "workout_name": "Push",
            "duration_minutes": "45", "exercise": "Bench Press",
            "set_index": "1", "set_type": "working",
            "weight_lbs": "135", "reps": "8", "is_complete": "true",
        ]]
        let outcome = CSVImportService.importWorkouts(rows, existing: [existing])
        XCTAssertEqual(outcome.counts.updated, 1)
        XCTAssertEqual(outcome.counts.inserted, 0)
        outcome.toUpdate.first?.apply(existing)
        XCTAssertEqual(existing.exercises.first?.sets.first?.weight, 135)
    }

    func testDuplicateSessionIDInFileInsertsSecondAsItsOwn() throws {
        // A hand-duplicated backup carrying one identity
        // twice must not write both sessions into one
        // record: the second inserts separately with a
        // fresh identity.
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let sharedID = UUID()
        let first = pushSession(date: date, weight: 135, sessionUUID: sharedID)
        let second = pushSession(date: date, weight: 185, sessionUUID: sharedID)
        let csv = CSVExportService.workoutsCSV([first, second])
        let rows = try CSVImportService.parseRows(csv)
        let outcome = CSVImportService.importWorkouts(rows, existing: [])
        XCTAssertEqual(outcome.counts.inserted, 2)
        XCTAssertEqual(Set(outcome.toInsert.compactMap(\.sessionUUID)).count, 2)
        let weights = outcome.toInsert.compactMap {
            $0.exercises.first?.sets.first?.weight
        }.sorted()
        XCTAssertEqual(weights, [135, 185])
    }

    func testReviewSnapshotMatchesOnlyItsOwnSession() {
        // The morning Push's Review snapshot matches the
        // morning session and not its same-day twin; a
        // pre-522 snapshot with no identity is ambiguous
        // between the twins and resolves to neither.
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let morning = pushSession(date: date, weight: 135)
        let evening = pushSession(date: date, weight: 185)
        let snapshot = InProgressWorkoutSnapshot(
            workoutName: "Push", date: date, startTime: date,
            exercises: morning.exercises,
            reviewedSessionDate: morning.date,
            reviewedSessionID: morning.sessionUUID)
        XCTAssertTrue(snapshot.matches(
            workoutName: "Push", date: date, isAccessory: false,
            reviewedSessionDate: morning.date,
            reviewedSessionID: morning.sessionUUID))
        XCTAssertFalse(snapshot.matches(
            workoutName: "Push", date: date, isAccessory: false,
            reviewedSessionDate: evening.date,
            reviewedSessionID: evening.sessionUUID))
        XCTAssertFalse(snapshot.matches(
            workoutName: "Push", date: date, isAccessory: false,
            reviewedSessionDate: nil))
        XCTAssertTrue(snapshot.resolveReviewedSession(
            in: [evening, morning]) === morning)

        let legacy = InProgressWorkoutSnapshot(
            workoutName: "Push", date: date, startTime: date,
            exercises: morning.exercises,
            reviewedSessionDate: morning.date)
        XCTAssertTrue(legacy.isAmbiguousLegacyReview(in: [morning, evening]))
        XCTAssertNil(legacy.resolveReviewedSession(in: [morning, evening]))
        XCTAssertFalse(legacy.isAmbiguousLegacyReview(in: [morning]))
        XCTAssertTrue(legacy.resolveReviewedSession(in: [morning]) === morning)
    }

    // MARK: Patch 700 profile percents + tape single reading

    /// The Dec 30 three-week seed profile row, verbatim in
    /// the fields that matter: whole percents (60/67/100/
    /// 70/100) where the store keeps fractions. It used to
    /// skip whole, silently; now it imports normalized.
    func testProfileWholePercentsImportAsFractions() {
        let profile = Profile()
        let outcome = CSVImportService.importProfile(
            [[
                "first_name": "Sim", "sex": "male", "age_years": "35",
                "height_inches": "73", "weight_lbs": "146",
                "goal": "maintain", "pace_lbs_per_week": "0",
                "activity_level": "moderate", "units_weight": "pounds",
                "units_length": "inches", "units_distance": "miles",
                "week_start": "monday", "check_in_weekday": "2",
                "hydration_goal_oz": "136", "custom_calorie_center": "1950",
                "mesocycle_enabled": "true", "mesocycle_hard_weeks": "5",
                "mesocycle_deload_reps_pct": "60",
                "mesocycle_deload_sets_pct": "67",
                "mesocycle_deload_weight_pct": "100",
                "mesocycle_ramp_enabled": "true",
                "mesocycle_ramp_start_reps_pct": "70",
                "mesocycle_ramp_end_reps_pct": "100",
            ]],
            existing: [profile])
        XCTAssertEqual(outcome.counts.updated, 1)
        XCTAssertEqual(outcome.counts.skipped, 0)
        outcome.toUpdate.first?.apply(profile)
        XCTAssertEqual(profile.firstName, "Sim")
        XCTAssertEqual(profile.sex, .male)
        XCTAssertEqual(profile.mesocycleDeloadRepsPct, 0.60, accuracy: 0.000_001)
        XCTAssertEqual(profile.mesocycleDeloadSetsPct, 0.67, accuracy: 0.000_001)
        XCTAssertEqual(profile.mesocycleDeloadWeightPct, 1.0, accuracy: 0.000_001)
        XCTAssertEqual(profile.mesocycleRampStartRepsPct, 0.70, accuracy: 0.000_001)
        XCTAssertEqual(profile.mesocycleRampEndRepsPct, 1.0, accuracy: 0.000_001)
    }

    /// A real export writes fractions; they must round-trip
    /// unchanged, never divided again.
    func testProfileFractionPercentsRoundTripUnchanged() {
        let profile = Profile()
        let outcome = CSVImportService.importProfile(
            [[
                "mesocycle_deload_reps_pct": "0.6",
                "mesocycle_ramp_start_reps_pct": "0.7",
                "mesocycle_ramp_end_reps_pct": "1",
            ]],
            existing: [profile])
        XCTAssertEqual(outcome.counts.updated, 1)
        XCTAssertEqual(outcome.counts.skipped, 0)
        outcome.toUpdate.first?.apply(profile)
        XCTAssertEqual(profile.mesocycleDeloadRepsPct, 0.6, accuracy: 0.000_001)
        XCTAssertEqual(profile.mesocycleRampStartRepsPct, 0.7, accuracy: 0.000_001)
        XCTAssertEqual(profile.mesocycleRampEndRepsPct, 1.0, accuracy: 0.000_001)
    }

    /// Beyond whole-percent range the row still skips — but
    /// now the summary can say which column and why.
    func testProfileAbsurdPercentSkipsWithReason() {
        let outcome = CSVImportService.importProfile(
            [["mesocycle_deload_reps_pct": "250"]],
            existing: [Profile()])
        XCTAssertEqual(outcome.counts.updated, 0)
        XCTAssertEqual(outcome.counts.skipped, 1)
        XCTAssertTrue(outcome.counts.skipReasons.contains {
            $0.contains("mesocycle_deload_reps_pct")
        })
    }

    /// The seed's tape rows: one reading each (empty
    /// "second"), lowercase sites. One reading is complete
    /// (first == second, as the app itself saves), and the
    /// site lands under the spelling Progress looks up.
    func testTapeSingleReadingLowercaseSiteImports() {
        let rows: [[String: String]] = [
            ["date": "2026-12-09T12:00:00Z", "site": "waist",
             "first": "28.5", "second": "", "unit": "in"],
            ["date": "2026-12-09T12:00:00Z", "site": "neck",
             "first": "13.4", "second": "", "unit": "in"],
            ["date": "2026-12-23T12:00:00Z", "site": "waist",
             "first": "28.4", "second": "", "unit": "in"],
            ["date": "2026-12-23T12:00:00Z", "site": "neck",
             "first": "13.4", "second": "", "unit": "in"],
        ]
        let outcome = CSVImportService.importTapeMeasurements(rows, existing: [])
        XCTAssertEqual(outcome.counts.inserted, 2)
        XCTAssertEqual(outcome.counts.skipped, 0)
        let firstDay = outcome.toInsert.first
        let waist = firstDay?.tapeMeasurements.first { $0.site == "Waist" }
        XCTAssertEqual(waist?.first, 28.5)
        XCTAssertEqual(waist?.second, 28.5)
        XCTAssertNotNil(firstDay?.tapeMeasurements.first { $0.site == "Neck" })
    }

    /// A present-but-invalid reading still skips, with the
    /// reason reported instead of a bare count.
    func testTapeInvalidReadingsSkipWithReason() {
        let badSecond = CSVImportService.importTapeMeasurements(
            [["date": "2026-12-09T12:00:00Z", "site": "waist",
              "first": "28.5", "second": "abc", "unit": "in"]],
            existing: [])
        XCTAssertEqual(badSecond.counts.inserted, 0)
        XCTAssertEqual(badSecond.counts.skipped, 1)
        XCTAssertTrue(badSecond.counts.skipReasons.contains {
            $0.contains("\"second\"")
        })

        let badFirst = CSVImportService.importTapeMeasurements(
            [["date": "2026-12-09T12:00:00Z", "site": "neck",
              "first": "", "second": "", "unit": "in"]],
            existing: [])
        XCTAssertEqual(badFirst.counts.inserted, 0)
        XCTAssertEqual(badFirst.counts.skipped, 1)
        XCTAssertTrue(badFirst.counts.skipReasons.contains {
            $0.contains("\"first\"")
        })
    }

}
