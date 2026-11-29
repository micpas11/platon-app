import XCTest

@testable import Platon

// MARK: - Patch 24: merged days step + equipment selection
//
// Hand-computed expectations. Exercise entries below copy the real
// id/name/equipment strings from exercises.json for the pool ids
// they stand in for, so equipmentTags() behaves as in production.
// No Swift toolchain exists on this Linux box, so these tests were
// written but never run; see the handoff report.

private func patch24TestEntry(id: String, name: String, equipment: String, muscles: [String]) -> ExerciseEntry {
    ExerciseEntry(
        id: id, name: name, group: "STRENGTH", primaryMuscles: muscles,
        secondaryMuscles: [], equipment: equipment, instructions: [],
        videoURL: nil, isVerifiedVideo: false, repRange: nil
    )
}

/// The Push pool, with the real equipment strings from
/// exercises.json. Tag derivation (by hand, from equipmentTags):
/// bench {barbell, bench}; incline-dumbbell {dumbbell, bench};
/// shoulder-press {dumbbell, bench}; lateral-raise {dumbbell};
/// rope-pushdown {cable}; overhead-rope {cable};
/// chest-dip {pullup}; cable-crossover {cable};
/// machine-shoulder-press {machine}; incline-barbell {barbell, bench}.
private func patch24PushPoolEntries() -> [ExerciseEntry] {
    [
        patch24TestEntry(id: "barbell-bench-press-flat", name: "Barbell Bench Press (flat)", equipment: "Barbell, flat bench, rack", muscles: ["pectoralis major (sternal/mid)"]),
        patch24TestEntry(id: "incline-dumbbell-bench-press", name: "Incline Dumbbell Bench Press", equipment: "Dumbbells, incline bench 30–45°", muscles: ["pec major", "clavicular head"]),
        patch24TestEntry(id: "seated-dumbbell-shoulder-press", name: "Seated Dumbbell Shoulder Press", equipment: "Dumbbells, upright bench", muscles: ["anterior/lateral deltoids"]),
        patch24TestEntry(id: "dumbbell-lateral-raise", name: "Dumbbell Lateral Raise", equipment: "Dumbbells", muscles: ["lateral deltoids"]),
        patch24TestEntry(id: "rope-pushdown", name: "Rope Pushdown", equipment: "Cable, high pulley, rope", muscles: ["triceps (lateral/medial)"]),
        patch24TestEntry(id: "overhead-rope-triceps-extension", name: "Overhead Rope Triceps Extension", equipment: "Cable, rope, low pulley (or high pulley, back to stack)", muscles: ["triceps long head"]),
        patch24TestEntry(id: "chest-dip-parallel-bars", name: "Chest Dip (parallel bars)", equipment: "Parallel bars/dip station; dip belt optional", muscles: ["pec major (lower/sternal)"]),
        patch24TestEntry(id: "cable-crossover-high-to-low", name: "Cable Crossover (high-to-low)", equipment: "Dual cable station, D-handles", muscles: ["pec major", "lower/sternal fibres"]),
        patch24TestEntry(id: "machine-shoulder-press", name: "Machine Shoulder Press", equipment: "Seated shoulder-press machine", muscles: ["anterior/lateral deltoids"]),
        patch24TestEntry(id: "incline-barbell-bench-press", name: "Incline Barbell Bench Press", equipment: "Barbell, incline bench ~30°, rack", muscles: ["pec major", "clavicular (upper) head"]),
    ]
}

/// The Full Body A/B/C pools, with the real equipment strings from
/// exercises.json. Every entry is usable under a full gym, so each
/// day gets its 5-exercise count from the first 5 pool entries.
private func patch24FullBodyPoolEntries() -> [ExerciseEntry] {
    [
        patch24TestEntry(id: "barbell-back-squat", name: "Barbell Back Squat", equipment: "Barbell, plates, rack with safeties", muscles: ["quadriceps", "gluteus maximus"]),
        patch24TestEntry(id: "barbell-bench-press-flat", name: "Barbell Bench Press (flat)", equipment: "Barbell, flat bench, rack", muscles: ["pectoralis major (sternal/mid)"]),
        patch24TestEntry(id: "bent-over-barbell-row", name: "Bent-Over Barbell Row", equipment: "Barbell, plates", muscles: ["lats", "rhomboids", "mid traps"]),
        patch24TestEntry(id: "seated-dumbbell-shoulder-press", name: "Seated Dumbbell Shoulder Press", equipment: "Dumbbells, upright bench", muscles: ["anterior/lateral deltoids"]),
        patch24TestEntry(id: "barbell-curl", name: "Barbell Curl", equipment: "Straight barbell, plates", muscles: ["biceps brachii"]),
        patch24TestEntry(id: "standing-calf-raise-machine", name: "Standing Calf Raise (machine)", equipment: "Standing calf raise machine", muscles: ["gastrocnemius"]),
        patch24TestEntry(id: "conventional-barbell-deadlift", name: "Conventional Barbell Deadlift", equipment: "Barbell, plates, flat floor", muscles: ["glutes", "hamstrings", "spinal erectors"]),
        patch24TestEntry(id: "incline-dumbbell-bench-press", name: "Incline Dumbbell Bench Press", equipment: "Dumbbells, incline bench 30–45°", muscles: ["pec major", "clavicular head"]),
        patch24TestEntry(id: "wide-grip-lat-pulldown", name: "Wide-Grip Lat Pulldown", equipment: "Lat pulldown machine, wide bar", muscles: ["lats"]),
        patch24TestEntry(id: "dumbbell-lateral-raise", name: "Dumbbell Lateral Raise", equipment: "Dumbbells", muscles: ["lateral deltoids"]),
        patch24TestEntry(id: "rope-pushdown", name: "Rope Pushdown", equipment: "Cable, high pulley, rope", muscles: ["triceps (lateral/medial)"]),
        patch24TestEntry(id: "seated-leg-curls", name: "Seated Leg Curls", equipment: "Seated leg-curl machine", muscles: ["Hamstrings", "biceps femoris", "semitendinosus", "semimembranosus"]),
        patch24TestEntry(id: "bulgarian-split-squat-dumbbell", name: "Bulgarian Split Squat (dumbbell)", equipment: "Two dumbbells, bench/box knee height", muscles: ["quadriceps", "gluteus maximus"]),
        patch24TestEntry(id: "chest-dip-parallel-bars", name: "Chest Dip (parallel bars)", equipment: "Parallel bars/dip station; dip belt optional", muscles: ["pec major (lower/sternal)"]),
        patch24TestEntry(id: "single-arm-dumbbell-row", name: "Single-Arm Dumbbell Row", equipment: "Dumbbell, bench for support", muscles: ["lats", "rhomboids/mid traps"]),
        patch24TestEntry(id: "machine-shoulder-press", name: "Machine Shoulder Press", equipment: "Seated shoulder-press machine", muscles: ["anterior/lateral deltoids"]),
        patch24TestEntry(id: "hammer-curl-dumbbell", name: "Hammer Curl (dumbbell)", equipment: "Dumbbells", muscles: ["brachialis", "brachioradialis"]),
        patch24TestEntry(id: "barbell-hip-thrust", name: "Barbell Hip Thrust", equipment: "Barbell, plates, bar pad, flat bench", muscles: ["gluteus maximus/medius"]),
    ]
}

final class Patch24WizardTests: XCTestCase {

    // Days: daysPerWeek is DERIVED from the selected set, never a
    // separate answer. A contradictory value passed to the
    // initializer is ignored (source-compat shim); the default
    // answers (Mon–Sat) derive 6.
    func testDaysPerWeekIsDerivedFromSelectedDays() {
        let nonContiguous = ProgramAnswers(
            availableWeekdays: [3, 5, 7], daysPerWeek: 99,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        XCTAssertEqual(nonContiguous.daysPerWeek, 3)
        XCTAssertEqual(nonContiguous.availableWeekdays, [3, 5, 7])

        let stale = ProgramAnswers(
            availableWeekdays: [2, 3], daysPerWeek: 5,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        XCTAssertEqual(stale.daysPerWeek, 2)

        XCTAssertEqual(ProgramAnswers().availableWeekdays, [2, 3, 4, 5, 6, 7])
        XCTAssertEqual(ProgramAnswers().daysPerWeek, 6)
    }

    // Days: a non-contiguous selection (Tue + Thu + Sat) gets
    // workouts on EXACTLY those days; every other day is rest.
    // No cap/truncation: the old prefix(daysPerWeek) logic would
    // have needed daysPerWeek == 3 to agree; with a stale 5 it
    // would have trained extra days from a larger set.
    func testNonContiguousSelectionTueThuSat() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [3, 5, 7], daysPerWeek: 5,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "fb3",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: answers.daysPerWeek, workoutType: .noPreference).first { $0.id == "fb3" })
        let generation = generateProgram(answers: answers, entries: patch24FullBodyPoolEntries(), split: split)
        XCTAssertEqual(generation.days.count, 7)
        XCTAssertEqual(generation.days.filter { !$0.isRest }.map(\.weekday), [3, 5, 7])
        XCTAssertEqual(generation.days.filter(\.isRest).map(\.weekday), [1, 2, 4, 6])
        XCTAssertEqual(
            generation.days.filter { !$0.isRest }.map(\.workoutName),
            ["Full Body A", "Full Body B", "Full Body C"]
        )
        XCTAssertEqual(generation.days.filter { !$0.isRest }.map(\.exercises.count), [5, 5, 5])
        XCTAssertEqual(generation.name, "Beginner Phase 1: 3-Day Full Body")
        XCTAssertFalse(generation.notes.contains(where: { $0.contains("first 6") || $0.contains("Only ") }))
    }

    // Days: the 2-day minimum, Mon + Wed.
    func testTwoDaySelectionMonWed() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 4], daysPerWeek: 2,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "fb2",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: answers.daysPerWeek, workoutType: .noPreference).first { $0.id == "fb2" })
        let generation = generateProgram(answers: answers, entries: patch24FullBodyPoolEntries(), split: split)
        XCTAssertEqual(generation.days.filter { !$0.isRest }.map(\.weekday), [2, 4])
        XCTAssertEqual(generation.days.filter(\.isRest).map(\.weekday), [1, 3, 5, 6, 7])
        XCTAssertEqual(
            generation.days.filter { !$0.isRest }.map(\.workoutName),
            ["Full Body A", "Full Body B"]
        )
        XCTAssertEqual(generation.name, "Beginner Phase 1: 2-Day Full Body")
    }

    // Days: the 6-day maximum, Mon–Sat, with repeat letters.
    func testSixDaySelectionMonSat() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3, 4, 5, 6, 7], daysPerWeek: 6,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "ppl6",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: answers.daysPerWeek, workoutType: .noPreference).first { $0.id == "ppl6" })
        let generation = generateProgram(answers: answers, entries: [], split: split)
        XCTAssertEqual(generation.days.filter { !$0.isRest }.map(\.weekday), [2, 3, 4, 5, 6, 7])
        XCTAssertEqual(generation.days.filter(\.isRest).map(\.weekday), [1])
        XCTAssertEqual(
            generation.days.filter { !$0.isRest }.map(\.workoutName),
            ["Push", "Pull", "Legs", "Push B", "Pull B", "Legs B"]
        )
        XCTAssertTrue(generation.name.contains("6-Day"))
    }

    // Days: a direct caller with all 7 days selected is capped at
    // the first 6 Monday-first, said honestly. The wizard itself
    // never allows a 7th selection.
    func testSevenSelectedDaysCapsAtSixWithHonestNote() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [1, 2, 3, 4, 5, 6, 7], daysPerWeek: 6,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "ppl6",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        XCTAssertEqual(answers.daysPerWeek, 6)
        let split = try XCTUnwrap(splitOptions(daysPerWeek: answers.daysPerWeek, workoutType: .noPreference).first { $0.id == "ppl6" })
        let generation = generateProgram(answers: answers, entries: [], split: split)
        XCTAssertEqual(generation.days.filter { !$0.isRest }.map(\.weekday), [2, 3, 4, 5, 6, 7])
        XCTAssertEqual(generation.days.filter(\.isRest).map(\.weekday), [1])
        XCTAssertTrue(generation.notes.contains(where: { $0.contains("first 6") }))
    }

    // Days: split options are computed from the selected count —
    // the first (recommended) option has exactly that many kinds.
    func testSplitOptionsFollowSelectedCount() {
        for count in 2...6 {
            let options = splitOptions(daysPerWeek: count, workoutType: .noPreference)
            XCTAssertFalse(options.isEmpty, "\(count) days")
            XCTAssertEqual(options[0].kinds.count, count, "\(count) days")
        }
    }

    // Equipment: exactly one checklist row per tag equipmentTags()
    // can produce — all 15, each exactly once, no dead tags.
    func testEquipmentChecklistCoversAllFifteenTagsExactlyOnce() {
        let expected: Set<String> = [
            "smith", "cable", "dumbbell", "barbell", "machine",
            "kettlebell", "band", "pullup", "bench", "plate",
            "medball", "ball", "box", "trx", "sled",
        ]
        XCTAssertEqual(customEquipmentChecklist.count, 15)
        XCTAssertEqual(Set(customEquipmentChecklist.map(\.tag)), expected)
        XCTAssertEqual(Set(customEquipmentChecklist.map(\.tag)).count, customEquipmentChecklist.count)
        XCTAssertEqual(Set(customEquipmentChecklist.map(\.label)).count, customEquipmentChecklist.count)
        XCTAssertTrue(customEquipmentChecklist.allSatisfy { !$0.label.isEmpty })
        XCTAssertFalse(Set(customEquipmentChecklist.map(\.tag)).contains("mat"))
    }

    // Equipment: an explicit (non-empty) selection wins over the
    // gym preset for every gym type; empty means the preset (for
    // Custom, bodyweight-only). This is the fix for availableTags
    // ignoring customTags on non-custom gym types.
    func testAvailableTagsExplicitSelectionOverridesPreset() {
        let allTags: Set<String> = [
            "smith", "cable", "dumbbell", "barbell", "machine",
            "kettlebell", "band", "pullup", "bench", "plate",
            "medball", "ball", "box", "trx", "sled",
        ]
        XCTAssertEqual(availableTags(gymType: .fullGym, customTags: ["dumbbell"]), ["dumbbell"])
        XCTAssertEqual(availableTags(gymType: .home, customTags: ["smith"]), ["smith"])
        XCTAssertEqual(availableTags(gymType: .limited, customTags: ["dumbbell", "bench"]), ["dumbbell", "bench"])
        XCTAssertEqual(availableTags(gymType: .custom, customTags: ["dumbbell", "bench"]), ["dumbbell", "bench"])
        XCTAssertEqual(availableTags(gymType: .fullGym, customTags: []), allTags)
        XCTAssertEqual(availableTags(gymType: .custom, customTags: []), [])
        XCTAssertEqual(availableTags(gymType: .bodyweight, customTags: []), [])
        XCTAssertEqual(availableTags(gymType: .limited, customTags: []), allTags.subtracting(["smith", "machine"]))
        XCTAssertEqual(availableTags(gymType: .home, customTags: []), ["dumbbell", "kettlebell", "band", "pullup", "bench", "plate", "medball", "ball", "box"])
    }

    // Equipment: with a restricted tag set and >= 3 usable pool
    // exercises (so the relaxed fallback does NOT fire), the day
    // contains only exercises whose tags are selected — no
    // barbell/cable/machine/pullup work, and no honesty note.
    // Push pool with {dumbbell, bench}: usable, in pool order, are
    // incline-dumbbell, shoulder-press, lateral-raise (3).
    func testRestrictedTagsExcludeUnselectedEquipment() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3, 4], daysPerWeek: 3,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "ppl3",
            gymType: .custom, customEquipmentTags: ["dumbbell", "bench"], injuries: []
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: 3, workoutType: .noPreference).first { $0.id == "ppl3" })
        let generation = generateProgram(answers: answers, entries: patch24PushPoolEntries(), split: split)
        let pushDay = try XCTUnwrap(generation.days.first { !$0.isRest })
        XCTAssertEqual(pushDay.workoutName, "Push")
        XCTAssertEqual(
            pushDay.exercises.map(\.exerciseId),
            ["incline-dumbbell-bench-press", "seated-dumbbell-shoulder-press", "dumbbell-lateral-raise"]
        )
        let byId = Dictionary(patch24PushPoolEntries().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for exercise in pushDay.exercises {
            let entry = try XCTUnwrap(byId[exercise.exerciseId])
            XCTAssertTrue(equipmentTags(for: entry).isSubset(of: ["dumbbell", "bench"]), "\(exercise.exerciseId)")
        }
        XCTAssertFalse(generation.notes.contains(where: { $0.contains("uses equipment outside") }))
    }

    // Equipment: the full tag set does not shrink the pool — the
    // first 5 Push entries, in pool order, are all chosen.
    func testFullTagSetDoesNotShrinkPool() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3, 4], daysPerWeek: 3,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "ppl3",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: 3, workoutType: .noPreference).first { $0.id == "ppl3" })
        let generation = generateProgram(answers: answers, entries: patch24PushPoolEntries(), split: split)
        let pushDay = try XCTUnwrap(generation.days.first { !$0.isRest })
        XCTAssertEqual(
            pushDay.exercises.map(\.exerciseId),
            ["barbell-bench-press-flat", "incline-dumbbell-bench-press", "seated-dumbbell-shoulder-press", "dumbbell-lateral-raise", "rope-pushdown"]
        )
    }

    // Equipment + injuries: under restricted tags WITH a shoulder
    // injury, the fallback relaxes equipment (only 1 usable Push
    // exercise remains) but injury exclusions NEVER relax: no
    // shoulder-excluded exercise appears, and the summary says so
    // honestly. (Equipment exclusion is NOT asserted here — the
    // fallback is the documented, honest behaviour.)
    func testInjuryExclusionsHoldUnderRestrictedTags() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3, 4], daysPerWeek: 3,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "ppl3",
            gymType: .custom, customEquipmentTags: ["dumbbell", "bench"], injuries: [.shoulder]
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: 3, workoutType: .noPreference).first { $0.id == "ppl3" })
        let generation = generateProgram(answers: answers, entries: patch24PushPoolEntries(), split: split)
        let pushDay = try XCTUnwrap(generation.days.first { !$0.isRest })
        let chosenIds = pushDay.exercises.map(\.exerciseId)
        XCTAssertFalse(chosenIds.contains("seated-dumbbell-shoulder-press"))
        XCTAssertFalse(chosenIds.contains("dumbbell-lateral-raise"))
        XCTAssertFalse(chosenIds.contains("overhead-rope-triceps-extension"))
        XCTAssertFalse(chosenIds.contains("machine-shoulder-press"))
        XCTAssertTrue(chosenIds.contains("barbell-bench-press-flat"))
        XCTAssertTrue(generation.notes.contains(where: { $0.contains("uses equipment outside your Custom selection") && $0.contains("still left out") }))
        XCTAssertTrue(generation.notes.contains(where: { $0.contains("Exercises that load the Shoulder were left out") }))
    }

    // Equipment tags: the previously un-offered tags really are
    // produced by equipmentTags() from real library entries, with
    // the real equipment strings from exercises.json.
    func testEquipmentTagsForMedballTrxSledBallKettlebell() {
        let medball = patch24TestEntry(id: "medicine-ball-slam", name: "Medicine Ball Slam", equipment: "Medicine/slam ball", muscles: ["core"])
        XCTAssertEqual(equipmentTags(for: medball), ["medball"])

        let trx = patch24TestEntry(id: "trx-suspension-row", name: "TRX Suspension Row", equipment: "TRX suspension trainer", muscles: ["lats"])
        XCTAssertEqual(equipmentTags(for: trx), ["trx"])

        let sled = patch24TestEntry(id: "sled-push", name: "Sled Push", equipment: "Weighted sled on turf", muscles: ["quadriceps"])
        XCTAssertEqual(equipmentTags(for: sled), ["sled"])

        let ball = patch24TestEntry(id: "stability-ball-crunch", name: "Stability Ball Crunch", equipment: "Stability/exercise ball", muscles: ["rectus abdominis"])
        XCTAssertEqual(equipmentTags(for: ball), ["ball"])

        let kettlebell = patch24TestEntry(id: "kettlebell-swing", name: "Kettlebell Swing", equipment: "One kettlebell, clear floor space", muscles: ["hamstrings"])
        XCTAssertEqual(equipmentTags(for: kettlebell), ["kettlebell"])
    }
}
