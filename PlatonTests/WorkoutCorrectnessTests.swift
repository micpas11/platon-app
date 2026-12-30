import XCTest

@testable import Platon

// MARK: - Workout correctness (Patch 20)
//
// Hand-computed expectations for the Patch 20 workout fixes.
// No Swift toolchain exists on this Linux box, so these tests
// were written but never run; CI is the gate (same status as
// LogicTests.swift). Epley values below are hand-computed:
// estimated1RM = weight * (1 + reps / 30) for reps > 1.
//
// View-private behaviour (Previous-column scoping, rest-timer
// guards, effort-completes, Add Activity validation, fatigue
// @AppStorage, silhouette shapes, video hints) is NOT covered
// here: it needs SwiftUI/SwiftData views and a device tap-test.
// What IS covered: the Logic plateau rule, the file-scope
// helpers the views rely on, the call-site completeness filter
// pattern, the best-vs-last comparison, and the C-5 seam helpers.

final class WorkoutCorrectnessTests: XCTestCase {

    // MARK: Plateau at exactly 4 completions (H-10, split-half)

    // Bench over 4 completions: 100, 102 | 101, 99.
    // Prior half (1-2) max = 102. Recent half (3-4) max = 101.
    // 101 <= 102, so plateaued under the split-half rule.
    func testPlateauAtExactlyFourCompletionsSplitHalf() {
        let completions: [[ExerciseBest]] = [
            [(exerciseId: "bench", bestSet1RM: 100, completionIndex: 0)],
            [(exerciseId: "bench", bestSet1RM: 102, completionIndex: 1)],
            [(exerciseId: "bench", bestSet1RM: 101, completionIndex: 2)],
            [(exerciseId: "bench", bestSet1RM: 99, completionIndex: 3)],
        ]
        let result = plateauedExercises(completions: completions)
        XCTAssertEqual(result, PlateauResult(plateaued: ["bench"], buildingData: []))
    }

    // Bench over 4 completions: 100, 100 | 110, 110.
    // Recent half max 110 > prior half max 100: improving, so
    // neither plateaued nor building data.
    func testExactlyFourCompletionsImprovingIsNeitherList() {
        let completions: [[ExerciseBest]] = [
            [(exerciseId: "bench", bestSet1RM: 100, completionIndex: 0)],
            [(exerciseId: "bench", bestSet1RM: 100, completionIndex: 1)],
            [(exerciseId: "bench", bestSet1RM: 110, completionIndex: 2)],
            [(exerciseId: "bench", bestSet1RM: 110, completionIndex: 3)],
        ]
        let result = plateauedExercises(completions: completions)
        XCTAssertEqual(result, PlateauResult(plateaued: [], buildingData: []))
    }

    // Bench over 4 completions: 100, 110 | 105, 108.
    // Prior half max 110, recent half max 108: 108 <= 110.
    func testPlateauAtExactlyFourCompletionsSecondHalfDips() {
        let completions: [[ExerciseBest]] = [
            [(exerciseId: "bench", bestSet1RM: 100, completionIndex: 0)],
            [(exerciseId: "bench", bestSet1RM: 110, completionIndex: 1)],
            [(exerciseId: "bench", bestSet1RM: 105, completionIndex: 2)],
            [(exerciseId: "bench", bestSet1RM: 108, completionIndex: 3)],
        ]
        let result = plateauedExercises(completions: completions)
        XCTAssertEqual(result, PlateauResult(plateaued: ["bench"], buildingData: []))
    }

    // Three completions: too little history, building data only.
    func testThreeCompletionsIsBuildingData() {
        let completions: [[ExerciseBest]] = [
            [(exerciseId: "bench", bestSet1RM: 100, completionIndex: 0)],
            [(exerciseId: "bench", bestSet1RM: 100, completionIndex: 1)],
            [(exerciseId: "bench", bestSet1RM: 100, completionIndex: 2)],
        ]
        let result = plateauedExercises(completions: completions)
        XCTAssertEqual(result, PlateauResult(plateaued: [], buildingData: ["bench"]))
    }

    // Five completions with a real prior block: prior max 105
    // (completion 0), recent-4 max 95. Plateaued under the normal
    // rule — the split-half path must not change this case.
    func testFiveCompletionsStillUsesPriorBlock() {
        let completions: [[ExerciseBest]] = [
            [(exerciseId: "bench", bestSet1RM: 105, completionIndex: 0)],
            [(exerciseId: "bench", bestSet1RM: 95, completionIndex: 1)],
            [(exerciseId: "bench", bestSet1RM: 95, completionIndex: 2)],
            [(exerciseId: "bench", bestSet1RM: 95, completionIndex: 3)],
            [(exerciseId: "bench", bestSet1RM: 95, completionIndex: 4)],
        ]
        let result = plateauedExercises(completions: completions)
        XCTAssertEqual(result, PlateauResult(plateaued: ["bench"], buildingData: []))
    }

    // Row appears 4 times over 6 completions but misses recent
    // completions (present at 0, 1, 2, 5 only): neither list.
    // Guards the "improving" fix: absence from the recent block
    // is not improvement.
    func testMissingRecentCompletionIsNeitherList() {
        let completions: [[ExerciseBest]] = [
            [(exerciseId: "row", bestSet1RM: 80, completionIndex: 0)],
            [(exerciseId: "row", bestSet1RM: 82, completionIndex: 1)],
            [(exerciseId: "row", bestSet1RM: 84, completionIndex: 2)],
            [(exerciseId: "squat", bestSet1RM: 100, completionIndex: 3)],
            [(exerciseId: "squat", bestSet1RM: 100, completionIndex: 4)],
            [(exerciseId: "row", bestSet1RM: 83, completionIndex: 5),
             (exerciseId: "squat", bestSet1RM: 100, completionIndex: 5)],
        ]
        let result = plateauedExercises(completions: completions)
        XCTAssertFalse(result.plateaued.contains("row"))
        XCTAssertFalse(result.buildingData.contains("row"))
    }

    // MARK: Deload set seeding (M-11)

    // 67% (the deload sets default), rounded like deloadReps:
    // 3 -> 2.01 -> 2; 4 -> 2.68 -> 3; 5 -> 3.35 -> 3;
    // 2 -> 1.34 -> 1; 1 -> 0.67 -> 1 (minimum 1).
    func testDeloadSetCountAtSixtySevenPercent() {
        XCTAssertEqual(deloadSetCount(programSets: 3, setsPct: 0.67), 2)
        XCTAssertEqual(deloadSetCount(programSets: 4, setsPct: 0.67), 3)
        XCTAssertEqual(deloadSetCount(programSets: 5, setsPct: 0.67), 3)
        XCTAssertEqual(deloadSetCount(programSets: 2, setsPct: 0.67), 1)
        XCTAssertEqual(deloadSetCount(programSets: 1, setsPct: 0.67), 1)
    }

    func testDeloadSetCountAtFullPercentIsUnchanged() {
        XCTAssertEqual(deloadSetCount(programSets: 4, setsPct: 1.0), 4)
        XCTAssertEqual(deloadSetCount(programSets: 6, setsPct: 0.5), 3)
    }

    // MARK: Largest-remainder shares (M-21)

    // Weights [2, 1, 1] (total 4): exact 50, 25, 25 — no leftover.
    func testLargestRemainderExactCase() {
        XCTAssertEqual(largestRemainderPercents(exactPercents: [50, 25, 25]), [50, 25, 25])
    }

    // Weights [2, 2, 1, 1, 1] (total 7): exact 28.571..., 28.571...,
    // 14.285... x3. Floors sum to 98; leftover 2 goes to the two
    // largest remainders (the 28.57s) -> 29, 29, 14, 14, 14 = 100.
    func testLargestRemainderSumsToOneHundred() {
        let exact = [200.0 / 7, 200.0 / 7, 100.0 / 7, 100.0 / 7, 100.0 / 7]
        let percents = largestRemainderPercents(exactPercents: exact)
        XCTAssertEqual(percents, [29, 29, 14, 14, 14])
        XCTAssertEqual(percents.reduce(0, +), 100)
    }

    // Three equal shares: exact 33.333... each. Floors sum to 99;
    // leftover 1 goes to the first (stable order) -> 34, 33, 33.
    func testLargestRemainderThreeEqualShares() {
        let percents = largestRemainderPercents(exactPercents: [100.0 / 3, 100.0 / 3, 100.0 / 3])
        XCTAssertEqual(percents, [34, 33, 33])
        XCTAssertEqual(percents.reduce(0, +), 100)
    }

    // MARK: Muscle-region mapping (M-21)

    // Every muscle the sweep found unmapped, on its correct
    // figure. (Coordinates are not asserted: placement is a
    // visual/device check.)
    func testRegionMappingsForPreviouslyMissingMuscles() {
        XCTAssertEqual(region(for: "brachialis")?.figure, .front)
        XCTAssertEqual(region(for: "brachioradialis")?.figure, .front)
        XCTAssertEqual(region(for: "brachioradialis/forearms")?.figure, .front)
        XCTAssertEqual(region(for: "gastrocnemius")?.figure, .back)
        XCTAssertEqual(region(for: "soleus")?.figure, .back)
        XCTAssertEqual(region(for: "forearm flexors/grip")?.figure, .front)
        XCTAssertEqual(region(for: "grip")?.figure, .front)
        XCTAssertEqual(region(for: "finger flexors")?.figure, .front)
        XCTAssertEqual(region(for: "wrist flexors/extensors")?.figure, .front)
        XCTAssertEqual(region(for: "neck flexors (sternocleidomastoid, scalenes, longus colli/capitis)")?.figure, .front)
        XCTAssertEqual(region(for: "neck extensors (splenius, semispinalis capitis, upper traps)")?.figure, .back)
        XCTAssertEqual(region(for: "deep cervical stabilisers")?.figure, .back)
        XCTAssertEqual(region(for: "levator scapulae")?.figure, .back)
        XCTAssertEqual(region(for: "serratus")?.figure, .front)
        XCTAssertEqual(region(for: "serratus/shoulders")?.figure, .front)
        XCTAssertEqual(region(for: "teres major")?.figure, .back)
        XCTAssertEqual(region(for: "infraspinatus/teres minor")?.figure, .back)
        XCTAssertEqual(region(for: "posterior deltoids")?.figure, .back)
        XCTAssertEqual(region(for: "rear delts")?.figure, .back)
        XCTAssertEqual(region(for: "anterior deltoids")?.figure, .front)
        XCTAssertEqual(region(for: "calves")?.figure, .back)
        XCTAssertEqual(region(for: "calves (incline)")?.figure, .back)
        XCTAssertEqual(region(for: "peroneals")?.figure, .back)
        XCTAssertEqual(region(for: "adductor magnus")?.figure, .front)
        XCTAssertEqual(region(for: "pectineus")?.figure, .front)
        XCTAssertEqual(region(for: "gracilis")?.figure, .front)
        XCTAssertEqual(region(for: "hip abductors")?.figure, .back)
        XCTAssertEqual(region(for: "hip flexors")?.figure, .front)
        XCTAssertEqual(region(for: "erector spinae")?.figure, .back)
        XCTAssertEqual(region(for: "spinal erectors")?.figure, .back)
        XCTAssertEqual(region(for: "rotator cuff")?.figure, .back)
        XCTAssertEqual(region(for: "supraspinatus")?.figure, .back)
        XCTAssertEqual(region(for: "pec major")?.figure, .front)
        XCTAssertEqual(region(for: "lower pecs")?.figure, .front)
        XCTAssertEqual(region(for: "sternal pecs")?.figure, .front)
        XCTAssertEqual(region(for: "anconeus")?.figure, .back)
        XCTAssertEqual(region(for: "semimembranosus")?.figure, .back)
        XCTAssertEqual(region(for: "biceps femoris")?.figure, .back)
        XCTAssertEqual(region(for: "quadratus lumborum")?.figure, .back)
        XCTAssertEqual(region(for: "tensor fasciae latae")?.figure, .front)
        XCTAssertEqual(region(for: "lower/sternal fibres")?.figure, .front)
        XCTAssertEqual(region(for: "sternal/lower fibres")?.figure, .front)
    }

    // Non-muscles get no highlight rather than a faked one.
    // ("Circulation" must stay nil: it contains the substring
    // "lat" and would otherwise highlight the lats.)
    func testRegionReturnsNilForNonMuscleStrings() {
        XCTAssertNil(region(for: "— (recovery/mobility, not a strength exercise)"))
        XCTAssertNil(region(for: "circulation"))
        XCTAssertNil(region(for: "circulation"))
        XCTAssertNil(region(for: "coordination"))
        XCTAssertNil(region(for: "flexibility"))
    }

    // Previously-mapped muscles keep their sides.
    func testRegionMappingsForKnownMusclesUnchanged() {
        XCTAssertEqual(region(for: "chest")?.figure, .front)
        XCTAssertEqual(region(for: "pectoralis major")?.figure, .front)
        XCTAssertEqual(region(for: "Lats")?.figure, .back)
        XCTAssertEqual(region(for: "Quadriceps")?.figure, .front)
        XCTAssertEqual(region(for: "Hamstrings")?.figure, .back)
        XCTAssertEqual(region(for: "Glutes")?.figure, .back)
        XCTAssertEqual(region(for: "biceps brachii")?.figure, .front)
        XCTAssertEqual(region(for: "triceps")?.figure, .back)
        XCTAssertEqual(region(for: "Rectus abdominis")?.figure, .front)
        XCTAssertEqual(region(for: "obliques")?.figure, .front)
    }

    // MARK: Completeness filtering at call sites (H-9)

    // bestWorkingSet's tuple has no isComplete field, so call
    // sites filter first. Session: 200x10 UNticked + 100x10
    // ticked + 50x10 warmup ticked. After the call-site filter
    // (completed, then bestWorkingSet's working/drop rule):
    // volume = 1000, best = 100x10. The unticked 200x10 must
    // count for nothing.
    func testCallSiteFilterExcludesUntickedSets() {
        let logged = [
            LoggedSet(weight: 200, reps: 10, type: .working, isComplete: false),
            LoggedSet(weight: 100, reps: 10, type: .working, isComplete: true),
            LoggedSet(weight: 50, reps: 10, type: .warmup, isComplete: true),
        ]
        let completed = logged.filter(\.isComplete)
        let tuples = completed.map { (weight: $0.weight, reps: $0.reps, type: $0.type) }
        XCTAssertEqual(workingVolume(sets: tuples), 1000, accuracy: 0.001)
        guard let best = bestWorkingSet(sets: tuples) else {
            XCTFail("Expected a best working set")
            return
        }
        XCTAssertEqual(best.weight, 100, accuracy: 0.001)
        XCTAssertEqual(best.reps, 10)
    }

    // MARK: Best set vs last set (M-22)

    // Sets: 110x10, 110x9, 90x12 drop. Epley: 110x10 = 146.67,
    // 110x9 = 143.00, 90x12 = 126.00. Best is the FIRST set, not
    // the last (a back-off last set must not read as regression).
    func testBestWorkingSetIsNotTheLastSet() {
        let sets: [(weight: Double, reps: Int, type: SetType)] = [
            (weight: 110, reps: 10, type: .working),
            (weight: 110, reps: 9, type: .working),
            (weight: 90, reps: 12, type: .drop),
        ]
        guard let best = bestWorkingSet(sets: sets) else {
            XCTFail("Expected a best working set")
            return
        }
        XCTAssertEqual(best.weight, 110, accuracy: 0.001)
        XCTAssertEqual(best.reps, 10)
        XCTAssertEqual(estimated1RM(weight: 110, reps: 10), 146.6666667, accuracy: 0.001)
        XCTAssertEqual(estimated1RM(weight: 90, reps: 12), 126, accuracy: 0.001)
    }

    // First-logged-best rule: no prior best (0) and a current
    // best above 0 is a record in its own right.
    func testFirstLoggedBestCondition() {
        let priorBest = 0.0
        let currentBest = estimated1RM(weight: 110, reps: 10)
        XCTAssertTrue(currentBest > 0)
        XCTAssertTrue(priorBest == 0 && currentBest > 0)
    }

    // MARK: Review-consumed markers (C-5 seam)

    func testReviewBlockKeyFormat() {
        XCTAssertEqual(reviewBlockKey(workoutName: "Push", count: 4), "Push#4")
        XCTAssertEqual(reviewBlockKey(workoutName: "  Push  ", count: 8), "Push#8")
    }

    func testReviewConsumedMarkers() {
        // Unique name per run so parallel/previous runs cannot
        // collide in the shared UserDefaults store.
        let name = "SeamTest-\(UUID().uuidString)"
        XCTAssertFalse(isReviewConsumed(workoutName: name, count: 4))
        markReviewConsumed(workoutName: name, count: 4)
        XCTAssertTrue(isReviewConsumed(workoutName: name, count: 4))
        // Marking twice stays consumed and stores the key once.
        markReviewConsumed(workoutName: name, count: 4)
        XCTAssertTrue(isReviewConsumed(workoutName: name, count: 4))
        // A different count is a different block.
        XCTAssertFalse(isReviewConsumed(workoutName: name, count: 8))
    }

    // MARK: Region substring collisions (Patch 22, F1)

    // "Hip abductors" contains "ab"; "tensor fasciae latae"
    // contains "lat"; "biceps femoris" contains "bicep";
    // "ankle stabilisers" contains "ab" in "stabilisers".
    // Specific checks must run before the generic ones, and
    // "lateral" must not put deltoids/triceps on the torso.
    func testRegionMappingsForSubstringCollisions() {
        XCTAssertEqual(region(for: "Hip abductors")?.figure, .back)
        XCTAssertEqual(region(for: "tensor fasciae latae")?.figure, .front)
        XCTAssertEqual(region(for: "biceps femoris")?.figure, .back)
        XCTAssertEqual(region(for: "ankle stabilisers")?.figure, .back)
        XCTAssertEqual(region(for: "lateral deltoids")?.figure, .front)
        XCTAssertEqual(region(for: "lateral delts")?.figure, .front)
        XCTAssertEqual(region(for: "anterior/lateral deltoids")?.figure, .front)
        XCTAssertEqual(region(for: "triceps (lateral head, contracted position)")?.figure, .back)
        XCTAssertEqual(region(for: "brachioradialis (stabiliser)")?.figure, .front)
        XCTAssertEqual(region(for: "biceps (stabilising)")?.figure, .front)
    }

    // MARK: Improving summary uses the global recent block (Patch 22, F2)

    // 6 completions. "row" appears at indices 0, 1, 2, 5 with
    // bests 80, 82, 84, 83 (Epley: 60x10 = 80, 61.5x10 = 82,
    // 63x10 = 84, 62.25x10 = 83). "squat" fills indices 3, 4, 5
    // at 100 (75x10). The global recent block is indices
    // 2, 3, 4, 5; "row" misses 3 and 4, so plateauedExercises
    // puts it in neither list — and the summary must not count
    // it as improving (its own-indices split-half, prior max 82
    // vs recent max 84, would have said so). "bench" appears in
    // all 6: prior max 100 (75x10), recent max 110 (82.5x10),
    // so exactly 1 exercise is clearly improving.
    func testImprovingSummaryIgnoresExerciseMissingRecentBlock() {
        func session(index: Int, sets: [(id: String, weight: Double)]) -> WorkoutSession {
            WorkoutSession(
                date: Date(timeIntervalSince1970: Double(index * 86_400)),
                workoutName: "Test",
                exercises: sets.map { LoggedExercise(
                    exerciseId: $0.id, exerciseName: $0.id,
                    sets: [LoggedSet(weight: $0.weight, reps: 10, type: .working, isComplete: true)]
                )}
            )
        }
        let sessions = [
            session(index: 0, sets: [(id: "row", weight: 60), (id: "bench", weight: 75)]),
            session(index: 1, sets: [(id: "row", weight: 61.5), (id: "bench", weight: 75)]),
            session(index: 2, sets: [(id: "row", weight: 63), (id: "bench", weight: 82.5)]),
            session(index: 3, sets: [(id: "squat", weight: 75), (id: "bench", weight: 82.5)]),
            session(index: 4, sets: [(id: "squat", weight: 75), (id: "bench", weight: 82.5)]),
            session(index: 5, sets: [(id: "row", weight: 62.25), (id: "squat", weight: 75), (id: "bench", weight: 82.5)]),
        ]
        let review = plateauReviewRows(workoutName: "Test", priorSessions: sessions, currentExercises: [], program: nil)
        XCTAssertEqual(review.summary, "1 exercise is clearly improving. No changes needed.")
        // Only the building-data row (squat, 3 appearances, info
        // only) remains; "row" has no row at all.
        XCTAssertEqual(review.rows.map(\.exerciseId), ["squat"])
        XCTAssertFalse(review.rows[0].showsDecisionButtons)
    }

    // MARK: Zero-best exercises are never plateaued (Patch 22, N-3)

    // Bodyweight work: every best is 0 (Epley of 0 lb), even
    // though reps rose 8 -> 15. Best 1RM 0 at all 4 completions
    // must land in neither list, not plateaued.
    func testZeroBestExerciseIsNeverPlateaued() {
        let completions: [[ExerciseBest]] = (0..<4).map { [(exerciseId: "pushup", bestSet1RM: 0, completionIndex: $0)] }
        let result = plateauedExercises(completions: completions)
        XCTAssertEqual(result, PlateauResult(plateaued: [], buildingData: []))
        // Control: the same shape with positive bests and a flat
        // recent half is plateaued (split-half: prior max 102,
        // recent max 101).
        let weighted: [[ExerciseBest]] = [
            [(exerciseId: "bench", bestSet1RM: 100, completionIndex: 0)],
            [(exerciseId: "bench", bestSet1RM: 102, completionIndex: 1)],
            [(exerciseId: "bench", bestSet1RM: 101, completionIndex: 2)],
            [(exerciseId: "bench", bestSet1RM: 99, completionIndex: 3)],
        ]
        XCTAssertEqual(plateauedExercises(completions: weighted).plateaued, ["bench"])
    }

    // MARK: Empty-Finish guard (Patch 22, N-7)

    // Zero completed sets needs confirmation; one completed set
    // does not; an already-confirmed empty finish does not ask
    // again; no exercises at all is also an empty finish.
    func testFinishNeedsEmptyConfirmation() {
        let unticked = LoggedExercise(exerciseId: "bench", exerciseName: "Bench", sets: [LoggedSet(weight: 100, reps: 10, type: .working, isComplete: false)])
        XCTAssertTrue(finishNeedsEmptyConfirmation(exercises: [unticked], confirmedEmptyFinish: false))
        let ticked = LoggedExercise(exerciseId: "bench", exerciseName: "Bench", sets: [LoggedSet(weight: 100, reps: 10, type: .working, isComplete: true)])
        XCTAssertFalse(finishNeedsEmptyConfirmation(exercises: [ticked], confirmedEmptyFinish: false))
        XCTAssertTrue(finishNeedsEmptyConfirmation(exercises: [], confirmedEmptyFinish: false))
        XCTAssertFalse(finishNeedsEmptyConfirmation(exercises: [unticked], confirmedEmptyFinish: true))
    }
    // MARK: Target Muscles ordering + truncation (Patch 665)

    // Weights (total 10): glutes 2, quadriceps 2, and six
    // muscles at 1 — exact 20/20/10x6, no remainder points.
    // Percent-descending, ties in fixed anatomical order
    // (glutes before quadriceps; then pec major, lats,
    // biceps, core, hamstrings, calves head-to-toe), and
    // ALL eight returned — the old prefix(4) silently hid
    // the rest.
    func testRankedDayTargetMuscleSharesOrderAndAllReturned() {
        let ranked = rankedDayTargetMuscleShares(
            weights: ["calves": 1, "core": 1, "quadriceps": 2,
                      "biceps": 1, "hamstrings": 1, "lats": 1,
                      "glutes": 2, "pec major": 1],
            firstExercise: ["glutes": "hip-thrust"])
        XCTAssertEqual(ranked.map(\.name),
                       ["glutes", "quadriceps", "pec major", "lats",
                        "biceps", "core", "hamstrings", "calves"])
        XCTAssertEqual(ranked.map(\.percent),
                       [20, 20, 10, 10, 10, 10, 10, 10])
        XCTAssertEqual(ranked.map(\.percent).reduce(0, +), 100)
        XCTAssertEqual(ranked.first?.exerciseId, "hip-thrust")
    }

    // Three equal weights: exact 33.333... each, one
    // largest-remainder point. It goes to the anatomically
    // first muscle (pec major), not the first-seen /
    // first-inserted one (calves here) — so reordering a
    // day's exercises cannot move the point or reshuffle
    // the row.
    func testRankedDayTargetMuscleSharesTiedRemainderIsAnatomical() {
        let ranked = rankedDayTargetMuscleShares(
            weights: ["calves": 1, "biceps": 1, "pec major": 1],
            firstExercise: [:])
        XCTAssertEqual(ranked.map(\.name),
                       ["pec major", "biceps", "calves"])
        XCTAssertEqual(ranked.map(\.percent), [34, 33, 33])
    }

    // A muscle with no anatomical slot (future/custom
    // bucket) sorts after every listed muscle, and unlisted
    // names order alphabetically between themselves —
    // fixed either way, never first-seen.
    func testRankedDayTargetMuscleSharesUnknownNamesLastAlphabetical() {
        let ranked = rankedDayTargetMuscleShares(
            weights: ["zebra muscle": 1, "aardvark muscle": 1,
                      "biceps": 2],
            firstExercise: [:])
        XCTAssertEqual(ranked.map(\.name),
                       ["biceps", "aardvark muscle", "zebra muscle"])
        XCTAssertEqual(ranked.map(\.percent), [50, 25, 25])
    }

    func testRankedDayTargetMuscleSharesEmptyAndZero() {
        XCTAssertTrue(rankedDayTargetMuscleShares(
            weights: [:], firstExercise: [:]).isEmpty)
        XCTAssertTrue(rankedDayTargetMuscleShares(
            weights: ["biceps": 0], firstExercise: [:]).isEmpty)
    }

    // Every canonical muscle has an anatomical slot, and
    // the order list has no duplicates — a new canonical
    // muscle must be given a slot here, not fall through
    // to the alphabetical tail by accident.
    func testTargetMuscleAnatomicalOrderCoversCanonicalMuscles() {
        for muscle in ExerciseLibrary.canonicalMuscles {
            XCTAssertTrue(targetMuscleAnatomicalOrder.contains(muscle),
                          "\(muscle) has no anatomical-order slot")
        }
        XCTAssertEqual(Set(targetMuscleAnatomicalOrder).count,
                       targetMuscleAnatomicalOrder.count)
    }

    // Truncation both surfaces share: top 4 collapsed with
    // the rest counted for the "+N more" chip, everything
    // expanded, and no hidden count at exactly 4 (no chip).
    func testVisibleDayTargetMusclesTruncation() {
        let targets: [(name: String, percent: Int, exerciseId: String)] =
            (1...7).map { (name: "m\($0)", percent: 20 - $0, exerciseId: "") }
        XCTAssertEqual(visibleDayTargetMuscles(targets, expanded: false)
            .map(\.name), ["m1", "m2", "m3", "m4"])
        XCTAssertEqual(hiddenDayTargetMuscleCount(targets, expanded: false), 3)
        XCTAssertEqual(visibleDayTargetMuscles(targets, expanded: true)
            .map(\.name), ["m1", "m2", "m3", "m4", "m5", "m6", "m7"])
        XCTAssertEqual(hiddenDayTargetMuscleCount(targets, expanded: true), 0)

        let four = Array(targets.prefix(4))
        XCTAssertEqual(visibleDayTargetMuscles(four, expanded: false).count, 4)
        XCTAssertEqual(hiddenDayTargetMuscleCount(four, expanded: false), 0)
        XCTAssertEqual(hiddenDayTargetMuscleCount([], expanded: false), 0)
    }
}

// MARK: - Patch 681 volume pill basis

final class Patch681VolumePillTests: XCTestCase {
    func testLargeJumpReadsAsMultipleWithBasis() {
        // +243% of a small previous session: plain
        // multiple + both totals, never a bare percent.
        let text = LastCompletedCardView.volumeChangePillText(
            current: 3430, previous: 1000,
            currentText: "3,430 lbs·reps", previousText: "1,000 lbs·reps")
        XCTAssertEqual(text, "Working volume 3.4× previous · 1,000 lbs·reps → 3,430 lbs·reps")
    }

    func testSmallChangeKeepsPercentWithBasis() {
        let text = LastCompletedCardView.volumeChangePillText(
            current: 1050, previous: 1000,
            currentText: "1,050 lbs·reps", previousText: "1,000 lbs·reps")
        XCTAssertEqual(text, "Working volume +5% vs. previous · 1,000 lbs·reps → 1,050 lbs·reps")
    }

    func testHalvedReadsAsMultiple() {
        let text = LastCompletedCardView.volumeChangePillText(
            current: 400, previous: 1000,
            currentText: "400 lbs·reps", previousText: "1,000 lbs·reps")
        XCTAssertEqual(text, "Working volume 0.4× previous · 1,000 lbs·reps → 400 lbs·reps")
    }

    func testNoPreviousVolumeNoPill() {
        XCTAssertNil(LastCompletedCardView.volumeChangePillText(
            current: 1000, previous: 0,
            currentText: "1,000 lbs·reps", previousText: ""))
    }
}

final class Patch682PartialWeekTests: XCTestCase {
    func testCurrentWeekBoundaries() {
        let calendar = Calendar.current
        let monday = calendar.startOfDay(for: Date())
        // Day one of the week: partial.
        XCTAssertTrue(weightWeekIsCurrent(weekStart: monday, today: monday))
        // Sixth day: still the same partial week.
        let sixth = calendar.date(byAdding: .day, value: 6, to: monday)!
        XCTAssertTrue(weightWeekIsCurrent(weekStart: monday, today: sixth))
        // Seventh day: next week, no longer current.
        let seventh = calendar.date(byAdding: .day, value: 7, to: monday)!
        XCTAssertFalse(weightWeekIsCurrent(weekStart: monday, today: seventh))
        // Before the week starts: not current.
        let before = calendar.date(byAdding: .day, value: -1, to: monday)!
        XCTAssertFalse(weightWeekIsCurrent(weekStart: monday, today: before))
    }
}
