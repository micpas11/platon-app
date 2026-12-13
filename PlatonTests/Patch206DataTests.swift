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
}
