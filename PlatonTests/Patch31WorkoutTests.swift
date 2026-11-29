import XCTest

@testable import Platon

// MARK: - Patch 31 workout fixes (Worker 3)
//
// Hand-computed expectations for the file-scope helpers the
// Patch 31 workout changes rely on. UI behaviour (rest-timer
// survival across pushes, wrap-up/QO sequencing, Grid layout,
// placeholders on device, chrome) is NOT covered here: it needs
// SwiftUI views and a device tap-test. CI is the gate.

final class Patch31WorkoutTests: XCTestCase {

    // MARK: UM-24 — set-field parsing

    func testParseSetWeightBlankIsZero() {
        XCTAssertEqual(parseSetWeight(""), 0)
        XCTAssertEqual(parseSetWeight("   "), 0)
    }

    func testParseSetWeightValidNumbers() {
        XCTAssertEqual(parseSetWeight("100"), 100)
        XCTAssertEqual(parseSetWeight("2.5"), 2.5)
        XCTAssertEqual(parseSetWeight(" 45 "), 45)
    }

    func testParseSetWeightNegativeClampsToZero() {
        XCTAssertEqual(parseSetWeight("-5"), 0)
        XCTAssertEqual(parseSetWeight("-0.5"), 0)
    }

    func testParseSetWeightInvalidIsNil() {
        XCTAssertNil(parseSetWeight("abc"))
        XCTAssertNil(parseSetWeight("12a"))
        XCTAssertNil(parseSetWeight("inf"))
    }

    func testParseSetRepsBlankIsZero() {
        XCTAssertEqual(parseSetReps(""), 0)
        XCTAssertEqual(parseSetReps("   "), 0)
    }

    func testParseSetRepsValidNumbers() {
        XCTAssertEqual(parseSetReps("12"), 12)
        XCTAssertEqual(parseSetReps(" 8 "), 8)
    }

    func testParseSetRepsNegativeClampsToZero() {
        XCTAssertEqual(parseSetReps("-3"), 0)
    }

    func testParseSetRepsNonIntegerIsNil() {
        XCTAssertNil(parseSetReps("2.5"))
        XCTAssertNil(parseSetReps("abc"))
    }

    // MARK: SM-6 — blank-exercise rule for finish()

    private func exercise(
        sets: [LoggedSet],
        note: String? = nil
    ) -> LoggedExercise {
        LoggedExercise(exerciseId: "bench", exerciseName: "Bench Press", sets: sets, note: note)
    }

    func testBlankZeroSetsAreBlank() {
        XCTAssertTrue(exerciseIsBlankOnFinish(exercise(sets: [LoggedSet(), LoggedSet()])))
    }

    func testNoSetsIsBlank() {
        XCTAssertTrue(exerciseIsBlankOnFinish(exercise(sets: [])))
    }

    func testNotedExerciseIsKeptEvenAtZero() {
        XCTAssertFalse(exerciseIsBlankOnFinish(exercise(sets: [LoggedSet()], note: "Felt heavy")))
    }

    func testWhitespaceOnlyNoteIsBlank() {
        XCTAssertTrue(exerciseIsBlankOnFinish(exercise(sets: [LoggedSet()], note: "  ")))
    }

    func testTickedZeroSetIsKept() {
        XCTAssertFalse(exerciseIsBlankOnFinish(exercise(sets: [LoggedSet(isComplete: true)])))
    }

    func testEffortRatedZeroSetIsKept() {
        XCTAssertFalse(exerciseIsBlankOnFinish(exercise(sets: [LoggedSet(effort: .ideal)])))
    }

    func testWeightedSetIsKept() {
        XCTAssertFalse(exerciseIsBlankOnFinish(exercise(sets: [LoggedSet(weight: 100, reps: 8)])))
        XCTAssertFalse(exerciseIsBlankOnFinish(exercise(sets: [LoggedSet(weight: 0, reps: 5)])))
    }

    func testMixedSetsWithOneKeptSetIsKept() {
        XCTAssertFalse(exerciseIsBlankOnFinish(exercise(sets: [LoggedSet(), LoggedSet(effort: .max)])))
    }

    // MARK: UM-21 — fatigue condition keying

    func testFatigueConditionKeyIsStableForSameInputs() {
        let first = fatigueConditionKey(suggestion: .extendDeload, soreness: 4, sleep: "Poor")
        let second = fatigueConditionKey(suggestion: .extendDeload, soreness: 4, sleep: "Poor")
        XCTAssertEqual(first, second)
    }

    func testFatigueConditionKeyChangesWithAnyInput() {
        let base = fatigueConditionKey(suggestion: .extendDeload, soreness: 4, sleep: "Poor")
        XCTAssertNotEqual(base, fatigueConditionKey(suggestion: .extendDeload, soreness: 5, sleep: "Poor"))
        XCTAssertNotEqual(base, fatigueConditionKey(suggestion: .extendDeload, soreness: 4, sleep: "Good"))
        XCTAssertNotEqual(base, fatigueConditionKey(suggestion: .bringDeloadForward, soreness: 4, sleep: "Poor"))
    }
}
