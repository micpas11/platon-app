import XCTest

@testable import Platon

// Patch 283 (QA W13): custom-exercise creation. Every test
// writes to its own UserDefaults suite — the real store is
// never touched, so the bundled-library count/vocabulary
// tests keep seeing the bundled library alone.

final class Patch283CustomExerciseTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "com.platon.Patch283CustomExerciseTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testCreatePersistsAndRoundTrips() throws {
        let result = ExerciseLibrary.createCustomExercise(
            name: "  Cable   Y Raise ",
            primaryMuscle: "lateral deltoid",
            equipment: "Cable machine",
            type: .weightReps,
            defaults: defaults)
        let entry = try result.get()
        XCTAssertEqual(entry.name, "Cable Y Raise")
        XCTAssertTrue(entry.isCustomExercise)
        XCTAssertEqual(entry.customType, .weightReps)
        XCTAssertEqual(entry.group, "SHOULDERS")
        XCTAssertEqual(entry.primaryMuscles, ["lateral deltoid"])
        XCTAssertEqual(entry.equipment, "Cable machine")
        XCTAssertTrue(entry.id.hasPrefix("custom-cable-y-raise-"))
        XCTAssertNil(entry.videoURL)
        XCTAssertTrue(entry.instructions.isEmpty)

        // Persisted: a fresh decode of the store carries it,
        // and the duplicate check sees it.
        let stored = try XCTUnwrap(
            defaults.data(forKey: ExerciseLibrary.customExercisesDefaultsKey))
        let decoded = try JSONDecoder().decode([ExerciseEntry].self, from: stored)
        XCTAssertEqual(decoded, [entry])
        XCTAssertEqual(
            ExerciseLibrary.existingExercise(named: "cable y raise", defaults: defaults)?.id,
            entry.id)
    }

    func testDuplicateNamesBlockedPlainly() throws {
        // Against the bundled library, case/space-insensitive.
        let bundled = try XCTUnwrap(ExerciseLibrary.loadAll().first)
        let againstBundled = ExerciseLibrary.createCustomExercise(
            name: "  \(bundled.name.uppercased()) ",
            primaryMuscle: "biceps",
            equipment: "Dumbbell",
            type: .weightReps,
            defaults: defaults)
        XCTAssertEqual(againstBundled, .failure(.duplicateName(bundled.name)))

        // Against an earlier custom.
        _ = try ExerciseLibrary.createCustomExercise(
            name: "Sled Push Variation",
            primaryMuscle: "quadriceps",
            equipment: "Sled",
            type: .weightReps,
            defaults: defaults).get()
        let againstCustom = ExerciseLibrary.createCustomExercise(
            name: "sled push variation",
            primaryMuscle: "glutes",
            equipment: "Sled",
            type: .bodyweight,
            defaults: defaults)
        XCTAssertEqual(againstCustom, .failure(.duplicateName("Sled Push Variation")))

        // Nothing extra was saved by the refused creates.
        let stored = try XCTUnwrap(
            defaults.data(forKey: ExerciseLibrary.customExercisesDefaultsKey))
        XCTAssertEqual(
            try JSONDecoder().decode([ExerciseEntry].self, from: stored).count, 1)
    }

    func testValidation() {
        XCTAssertEqual(
            ExerciseLibrary.createCustomExercise(
                name: "   ", primaryMuscle: "biceps",
                equipment: "Dumbbell", type: .weightReps, defaults: defaults),
            .failure(.emptyName))
        XCTAssertEqual(
            ExerciseLibrary.createCustomExercise(
                name: "New Move", primaryMuscle: "delts",
                equipment: "Dumbbell", type: .weightReps, defaults: defaults),
            .failure(.invalidMuscle))
        XCTAssertEqual(
            ExerciseLibrary.createCustomExercise(
                name: "New Move", primaryMuscle: "biceps",
                equipment: "Dumbbells", type: .weightReps, defaults: defaults),
            .failure(.invalidEquipment))
        XCTAssertNil(defaults.data(forKey: ExerciseLibrary.customExercisesDefaultsKey))
    }

    func testPickerVocabulariesAreCanonical() {
        XCTAssertTrue(ExerciseLibrary.customExerciseMuscles.allSatisfy {
            ExerciseLibrary.canonicalMuscles.contains($0)
        })
        XCTAssertFalse(ExerciseLibrary.customExerciseMuscles.contains("circulation"))
        XCTAssertEqual(
            Set(ExerciseLibrary.customExerciseEquipment),
            ExerciseLibrary.canonicalEquipment)
        // Every offered muscle derives a real library group.
        for muscle in ExerciseLibrary.customExerciseMuscles {
            XCTAssertNotEqual(
                ExerciseLibrary.group(forPrimaryMuscle: muscle), "FUNCTIONAL", muscle)
        }
    }

    func testTimedCustomIsATimedHold() throws {
        let entry = try ExerciseLibrary.createCustomExercise(
            name: "Wall Sit Variation",
            primaryMuscle: "quadriceps",
            equipment: "Bodyweight",
            type: .timed,
            defaults: defaults).get()
        // The name carries no bundled hold keyword; the picked
        // type alone makes it a hold, with no rep range.
        XCTAssertFalse(isTimedHold(name: entry.name))
        XCTAssertTrue(isTimedHold(entry: entry))
        XCTAssertNil(defaultRepRange(for: entry))

        let weighted = try ExerciseLibrary.createCustomExercise(
            name: "Wall Sit Press",
            primaryMuscle: "quadriceps",
            equipment: "Dumbbell",
            type: .weightReps,
            defaults: defaults).get()
        XCTAssertFalse(isTimedHold(entry: weighted))
        XCTAssertNotNil(defaultRepRange(for: weighted))
    }

    // Patch 312: the user's standard rep range stores,
    // round-trips, and drives the default target for
    // weight-and-reps and bodyweight alike; timed never
    // carries one.
    func testStandardRepRangeStoresAndDrivesTarget() throws {
        let weighted = try ExerciseLibrary.createCustomExercise(
            name: "Cable Y Raise Variation",
            primaryMuscle: "lateral deltoid",
            equipment: "Cable machine",
            type: .weightReps,
            repRange: 8...12,
            defaults: defaults).get()
        XCTAssertEqual(weighted.standardRepRange, 8...12)
        XCTAssertEqual(defaultRepRange(for: weighted), 8...12)

        let bodyweight = try ExerciseLibrary.createCustomExercise(
            name: "Deficit Push-Up Variation",
            primaryMuscle: "pec major",
            equipment: "Bodyweight",
            type: .bodyweight,
            repRange: 15...25,
            defaults: defaults).get()
        XCTAssertEqual(bodyweight.standardRepRange, 15...25)
        XCTAssertEqual(defaultRepRange(for: bodyweight), 15...25)

        // Editing the standard replaces it in place.
        let edited = try ExerciseLibrary.updateCustomExercise(
            id: weighted.id,
            name: weighted.name,
            primaryMuscle: "lateral deltoid",
            equipment: "Cable machine",
            type: .weightReps,
            repRange: 6...10,
            defaults: defaults).get()
        XCTAssertEqual(edited.standardRepRange, 6...10)
        XCTAssertEqual(defaultRepRange(for: edited), 6...10)

        // Timed stores no range even if one is passed.
        let timed = try ExerciseLibrary.createCustomExercise(
            name: "Wall Sit Standard",
            primaryMuscle: "quadriceps",
            equipment: "Bodyweight",
            type: .timed,
            repRange: 8...12,
            defaults: defaults).get()
        XCTAssertNil(timed.standardRepRange)
        XCTAssertNil(defaultRepRange(for: timed))

        // Out-of-bounds is refused, nothing saved.
        XCTAssertEqual(
            ExerciseLibrary.createCustomExercise(
                name: "Too Many Reps",
                primaryMuscle: "biceps",
                equipment: "Dumbbell",
                type: .weightReps,
                repRange: 8...200,
                defaults: defaults),
            .failure(.invalidRepRange))
    }

    func testBundledEntriesDecodeWithoutCustomFields() throws {
        // The bundled JSON has no isCustom/exerciseType keys;
        // both must decode as nil, never fail the entry.
        let json = """
        {"id":"x","name":"X","group":"CHEST","primaryMuscles":["pec major"],
         "secondaryMuscles":[],"equipment":"Barbell","instructions":["a"],
         "videoURL":null,"isVerifiedVideo":false,"repRange":null}
        """
        let entry = try JSONDecoder().decode(
            ExerciseEntry.self, from: Data(json.utf8))
        XCTAssertFalse(entry.isCustomExercise)
        XCTAssertNil(entry.customType)
    }
}
