import XCTest

@testable import Platon

// MARK: - Test helpers (Patch 20)
//
// Dates are built at noon in America/New_York with a Gregorian
// calendar, so daylight-saving transitions cannot move a date
// across a day boundary. Exercise entries below copy the real
// id/name/equipment strings from exercises.json for the pool ids
// they stand in for, so equipmentTags() behaves as in production.
// No Swift toolchain exists on this Linux box, so these tests were
// written but never run; see the handoff report.

private enum ProgramProgressTestDateError: Error {
    case invalidComponents
}

private func programProgressTestDate(year: Int, month: Int, day: Int) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York") ?? calendar.timeZone
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 12
    guard let date = calendar.date(from: components) else {
        throw ProgramProgressTestDateError.invalidComponents
    }
    return date
}

private func programTestEntry(id: String, name: String, equipment: String, muscles: [String]) -> ExerciseEntry {
    ExerciseEntry(
        id: id, name: name, group: "STRENGTH", primaryMuscles: muscles,
        secondaryMuscles: [], equipment: equipment, instructions: [],
        repRange: nil
    )
}

/// The Full Body A/B pool entries, with the real equipment strings
/// from exercises.json.
private func fullBodyPoolEntries() -> [ExerciseEntry] {
    [
        programTestEntry(id: "barbell-back-squat", name: "Barbell Back Squat", equipment: "Barbell, plates, rack with safeties", muscles: ["quadriceps", "gluteus maximus"]),
        programTestEntry(id: "barbell-bench-press-flat", name: "Barbell Bench Press (flat)", equipment: "Barbell, flat bench, rack", muscles: ["pectoralis major (sternal/mid)"]),
        programTestEntry(id: "bent-over-barbell-row", name: "Bent-Over Barbell Row", equipment: "Barbell, plates", muscles: ["lats", "rhomboids", "mid traps"]),
        programTestEntry(id: "seated-dumbbell-shoulder-press", name: "Seated Dumbbell Shoulder Press", equipment: "Dumbbells, upright bench", muscles: ["anterior/lateral deltoids"]),
        programTestEntry(id: "barbell-curl", name: "Barbell Curl", equipment: "Straight barbell, plates", muscles: ["biceps brachii"]),
        programTestEntry(id: "standing-calf-raise-machine", name: "Standing Calf Raise (machine)", equipment: "Standing calf raise machine", muscles: ["gastrocnemius"]),
        programTestEntry(id: "conventional-barbell-deadlift", name: "Conventional Barbell Deadlift", equipment: "Barbell, plates, flat floor", muscles: ["glutes", "hamstrings", "spinal erectors"]),
        programTestEntry(id: "incline-dumbbell-bench-press", name: "Incline Dumbbell Bench Press", equipment: "Dumbbells, incline bench 30–45°", muscles: ["pec major", "clavicular head"]),
        programTestEntry(id: "wide-grip-lat-pulldown", name: "Wide-Grip Lat Pulldown", equipment: "Lat pulldown machine, wide bar", muscles: ["lats"]),
        programTestEntry(id: "dumbbell-lateral-raise", name: "Dumbbell Lateral Raise", equipment: "Dumbbells", muscles: ["lateral deltoids"]),
        programTestEntry(id: "rope-pushdown", name: "Rope Pushdown", equipment: "Cable, high pulley, rope", muscles: ["triceps (lateral/medial)"]),
        programTestEntry(id: "seated-leg-curls", name: "Seated Leg Curls", equipment: "Seated leg-curl machine", muscles: ["Hamstrings", "biceps femoris", "semitendinosus", "semimembranosus"]),
    ]
}

// MARK: - Program generation (C-3, H-18, H-19, H-24)

final class ProgramProgressTests: XCTestCase {

    // C-3: back injury + bodyweight gym. The relaxed fallback may
    // use equipment outside the selection, but an injury-excluded
    // exercise (deadlift, bent-over row) must never appear.
    func testGeneratorFallbackKeepsInjuryExclusions() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3], daysPerWeek: 2,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "fb2",
            gymType: .bodyweight, customEquipmentTags: [], injuries: [.back]
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: 2, workoutType: .noPreference).first { $0.id == "fb2" })
        let generation = generateProgram(answers: answers, entries: fullBodyPoolEntries(), split: split)
        let chosenIds = generation.days.flatMap { $0.exercises.map(\.exerciseId) }
        XCTAssertFalse(chosenIds.contains("conventional-barbell-deadlift"))
        XCTAssertFalse(chosenIds.contains("bent-over-barbell-row"))
        XCTAssertFalse(chosenIds.contains(where: { $0.contains("back-extension") || $0.contains("rack-pull") }))
        // Equipment relaxation is honest and allowed: the squat
        // (barbell + plates) may appear on a bodyweight gym, with
        // the note saying so and injury exclusions still applied.
        XCTAssertTrue(chosenIds.contains("barbell-back-squat"))
        XCTAssertTrue(generation.notes.contains(where: { $0.contains("uses equipment outside your Bodyweight selection") && $0.contains("still left out") }))
        XCTAssertTrue(generation.notes.contains(where: { $0.contains("Exercises that load the back were left out") }))
        XCTAssertEqual(generation.days.filter { !$0.isRest }.map(\.workoutName), ["Full Body A", "Full Body B"])
    }

    // C-3, second case: custom gym with dumbbells only + shoulder
    // injury. No shoulder-excluded exercise may appear.
    func testGeneratorFallbackKeepsShoulderExclusionsOnCustomGym() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3], daysPerWeek: 2,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "fb2",
            gymType: .custom, customEquipmentTags: ["dumbbell"], injuries: [.shoulder]
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: 2, workoutType: .noPreference).first { $0.id == "fb2" })
        let generation = generateProgram(answers: answers, entries: fullBodyPoolEntries(), split: split)
        let chosenIds = generation.days.flatMap { $0.exercises.map(\.exerciseId) }
        XCTAssertFalse(chosenIds.contains("seated-dumbbell-shoulder-press"))
        XCTAssertFalse(chosenIds.contains("dumbbell-lateral-raise"))
        XCTAssertTrue(generation.notes.contains(where: { $0.contains("Exercises that load the shoulder were left out") }))
    }

    // H-18: every filtered list (2–6 days × every workout-type
    // preference) has exactly one Recommended option, and it is
    // the first option.
    func testSplitOptionsRecommendedInEveryFilteredList() {
        for days in 2...6 {
            for type in ProgramWorkoutType.allCases {
                let options = splitOptions(daysPerWeek: days, workoutType: type)
                XCTAssertFalse(options.isEmpty, "\(days) days, \(type)")
                XCTAssertEqual(options.filter(\.recommended).count, 1, "\(days) days, \(type)")
                XCTAssertTrue(options[0].recommended, "\(days) days, \(type)")
            }
        }
        XCTAssertEqual(splitOptions(daysPerWeek: 4, workoutType: .fullBody)[0].id, "fb4")
        XCTAssertEqual(splitOptions(daysPerWeek: 2, workoutType: .targeted)[0].id, "ul2")
    }

    // H-24(a): the program name uses actual training days (2
    // available), not the requested 5.
    func testProgramNameUsesActualTrainingDays() {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3], daysPerWeek: 5,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "fb3",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        let split = splitOptions(daysPerWeek: 3, workoutType: .noPreference)[0]
        let generation = generateProgram(answers: answers, entries: [], split: split)
        XCTAssertEqual(generation.name, "Beginner Phase 1: 2-Day Full Body")
        XCTAssertEqual(generation.days.filter { !$0.isRest }.count, 2)
    }

    // H-19: 4-day Full Body reads A / B / C / D (never
    // "Full Body A B"), and push/pull repeats keep label + letter.
    func testFullBodyDayNamesUseOccurrenceLetters() {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3, 4, 5], daysPerWeek: 4,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .fullBody, splitId: "fb4",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        let split = splitOptions(daysPerWeek: 4, workoutType: .fullBody)[0]
        let generation = generateProgram(answers: answers, entries: [], split: split)
        XCTAssertEqual(
            generation.days.filter { !$0.isRest }.map(\.workoutName),
            ["Full Body A", "Full Body B", "Full Body C", "Full Body D"]
        )
    }

    func testPushPullRepeatsKeepLabelPlusLetter() throws {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3, 4, 5, 6], daysPerWeek: 5,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "ppl5",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: 5, workoutType: .noPreference).first { $0.id == "ppl5" })
        let generation = generateProgram(answers: answers, entries: [], split: split)
        XCTAssertEqual(
            generation.days.filter { !$0.isRest }.map(\.workoutName),
            ["Push", "Pull", "Legs", "Push B", "Pull B"]
        )
    }

    // H-24(d): duplicate exercise ids keep the first entry instead
    // of trapping. Proved via prioritize ordering: the first bench
    // entry lists chest muscles, the duplicate lists triceps, so
    // only the first entry can sort the bench to the front of the
    // day under a chest priority.
    func testDuplicateExerciseIdsKeepFirstEntry() throws {
        var entries = fullBodyPoolEntries()
        let firstBench = programTestEntry(id: "barbell-bench-press-flat", name: "Barbell Bench Press (flat)", equipment: "None", muscles: ["pectoralis major (sternal/mid)"])
        let duplicateBench = programTestEntry(id: "barbell-bench-press-flat", name: "Barbell Bench Press (flat)", equipment: "Barbell, flat bench, rack", muscles: ["triceps (lateral/medial)"])
        entries[1] = firstBench
        entries.insert(duplicateBench, at: 2)
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3], daysPerWeek: 2,
            prioritize: .chest, emphasis: .balanced,
            workoutType: .noPreference, splitId: "fb2",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        let split = try XCTUnwrap(splitOptions(daysPerWeek: 2, workoutType: .noPreference).first { $0.id == "fb2" })
        let generation = generateProgram(answers: answers, entries: entries, split: split)
        let firstDay = try XCTUnwrap(generation.days.first { !$0.isRest })
        XCTAssertEqual(firstDay.exercises.first?.exerciseId, "barbell-bench-press-flat")
        // Patch 265: priority muscle's main lift gets +1 set
        // (4 -> 5) wherever it is chosen.
        XCTAssertEqual(firstDay.exercises.first?.sets, 5)
    }

    // H-24(e): an empty split returns all-rest days + a note
    // instead of trapping on the kind-index modulo.
    func testEmptySplitKindsReturnsAllRestDays() {
        let answers = ProgramAnswers(
            availableWeekdays: [2, 3], daysPerWeek: 2,
            prioritize: .balanced, emphasis: .balanced,
            workoutType: .noPreference, splitId: "empty",
            gymType: .fullGym, customEquipmentTags: [], injuries: []
        )
        let empty = SplitOption(id: "empty", title: "Empty", shortTitle: "Empty", kinds: [], recommended: false)
        let generation = generateProgram(answers: answers, entries: fullBodyPoolEntries(), split: empty)
        XCTAssertEqual(generation.days.count, 7)
        XCTAssertTrue(generation.days.allSatisfy { $0.isRest })
        XCTAssertTrue(generation.notes.contains(where: { $0.contains("all rest days") }))
    }

    // H-24(b): plate is required by squat / hip thrust / deadlift /
    // leg press; the pull-up needs only the bar (belt/band is
    // optional); the Romanian deadlift needs a barbell only, with
    // no plate tag — its equipment string lists no plates.
    func testEquipmentTagsPlateAndPullUp() {
        let squat = programTestEntry(id: "barbell-back-squat", name: "Barbell Back Squat", equipment: "Barbell, plates, rack with safeties", muscles: [])
        XCTAssertTrue(equipmentTags(for: squat).contains("plate"))
        XCTAssertTrue(equipmentTags(for: squat).contains("barbell"))
        XCTAssertFalse(equipmentTags(for: squat).contains("band"))

        let hipThrust = programTestEntry(id: "barbell-hip-thrust", name: "Barbell Hip Thrust", equipment: "Barbell, plates, bar pad, flat bench", muscles: [])
        XCTAssertTrue(equipmentTags(for: hipThrust).contains("plate"))

        let deadlift = programTestEntry(id: "conventional-barbell-deadlift", name: "Conventional Barbell Deadlift", equipment: "Barbell, plates, flat floor", muscles: [])
        XCTAssertTrue(equipmentTags(for: deadlift).contains("plate"))

        let legPress = programTestEntry(id: "leg-press-45-degree-standard-foot-placement-machine", name: "Leg Press, 45-Degree, Standard Foot Placement (machine)", equipment: "45° leg press, plates", muscles: [])
        XCTAssertTrue(equipmentTags(for: legPress).contains("plate"))

        let pullUp = programTestEntry(id: "pull-up-bodyweight", name: "Pull-Up (bodyweight)", equipment: "Pull-up bar; belt/band optional", muscles: [])
        XCTAssertEqual(equipmentTags(for: pullUp), ["pullup"])

        let backExtension = programTestEntry(id: "back-extension-hyperextension", name: "Back Extension / Hyperextension", equipment: "45° back-extension bench; plate/dumbbell optional", muscles: [])
        XCTAssertEqual(equipmentTags(for: backExtension), ["bench"])

        let romanianDeadlift = programTestEntry(id: "romanian-deadlift", name: "Romanian Deadlift", equipment: "Barbell", muscles: [])
        XCTAssertEqual(equipmentTags(for: romanianDeadlift), ["barbell"])
    }

    // F3 (Patch 22): "Cable machine" wording must not add a
    // machine tag, and "straight-bar" must not add a barbell tag
    // via the "t-bar" substring. Real equipment strings from
    // exercises.json. A genuine T-bar row keeps its barbell tag.
    func testEquipmentTagsCableMachineAndStraightBar() {
        let facePull = programTestEntry(id: "face-pull-cable-rope", name: "Face Pull (cable, rope)", equipment: "Cable machine, rope attachment, eye-height pulley", muscles: [])
        XCTAssertEqual(equipmentTags(for: facePull), ["cable"])

        let cableCurl = programTestEntry(id: "cable-curl-straight-bar", name: "Cable Curl (straight bar)", equipment: "Cable machine, low pulley, straight bar", muscles: [])
        XCTAssertEqual(equipmentTags(for: cableCurl), ["cable"])

        let pushdown = programTestEntry(id: "straight-bar-pushdown", name: "Straight-Bar Pushdown", equipment: "Cable, high pulley, straight bar", muscles: [])
        XCTAssertFalse(equipmentTags(for: pushdown).contains("barbell"))
        XCTAssertTrue(equipmentTags(for: pushdown).contains("cable"))

        let tBarRow = programTestEntry(id: "t-bar-row", name: "T-Bar Row", equipment: "T-bar machine or landmine + handle, plates", muscles: [])
        XCTAssertTrue(equipmentTags(for: tBarRow).contains("barbell"))
    }

    // N-20 (Patch 22): out-of-range day counts clamp to 2...6
    // instead of silently serving 6-day splits.
    func testSplitOptionsClampsOutOfRangeDayCounts() {
        let twoDay = splitOptions(daysPerWeek: 2, workoutType: .noPreference).map(\.id)
        let sixDay = splitOptions(daysPerWeek: 6, workoutType: .noPreference).map(\.id)
        XCTAssertEqual(splitOptions(daysPerWeek: 1, workoutType: .noPreference).map(\.id), twoDay)
        XCTAssertEqual(splitOptions(daysPerWeek: 0, workoutType: .noPreference).map(\.id), twoDay)
        XCTAssertEqual(splitOptions(daysPerWeek: 7, workoutType: .noPreference).map(\.id), sixDay)
        XCTAssertEqual(sixDay, ["ppl6", "fb6", "ul6"])
    }

    // H-24(b): the custom-equipment checklist offers every tag the
    // pools require (plate included) and no dead mat grant.
    func testCustomEquipmentChecklistCoversPoolTags() {
        let granted = Set(customEquipmentChecklist.map(\.tag))
        XCTAssertTrue(granted.contains("plate"))
        XCTAssertFalse(granted.contains("mat"))
        for tag in ["barbell", "dumbbell", "machine", "cable", "bench", "box", "pullup"] {
            XCTAssertTrue(granted.contains(tag), "checklist must grant \(tag)")
        }
    }
}

// MARK: - Dated weekly medians + gap weeks (H-24 check-in)

final class DatedWeeklyMediansTests: XCTestCase {

    // Weeks of Mon Nov 2 and Mon Nov 16, 2026 (Monday week start):
    // the week of Nov 9 has no weigh-ins, so the two listed weeks
    // are 14 days apart and must NOT be compared as consecutive.
    // Medians: 151 and 149 (two-value weeks: the median is the mean
    // of the two); change -2 lb — a change that spans the gap, not one week.
    func testDatedWeeklyMediansCarryWeekStartsAcrossGapWeek() throws {
        let weighIns: [(date: Date, weightLbs: Double)] = [
            (date: try programProgressTestDate(year: 2026, month: 11, day: 2), weightLbs: 150),
            (date: try programProgressTestDate(year: 2026, month: 11, day: 3), weightLbs: 152),
            (date: try programProgressTestDate(year: 2026, month: 11, day: 16), weightLbs: 148),
            (date: try programProgressTestDate(year: 2026, month: 11, day: 17), weightLbs: 150),
        ]
        let weeks = datedWeeklyMedians(weighIns: weighIns, weekStart: .monday)
        XCTAssertEqual(weeks.count, 2)
        XCTAssertEqual(weeks[0].weekLabel, "Nov 2")
        XCTAssertEqual(weeks[1].weekLabel, "Nov 16")
        XCTAssertEqual(weeks[0].medianLbs, 151, accuracy: 0.001)
        XCTAssertEqual(weeks[1].medianLbs, 149, accuracy: 0.001)
        XCTAssertEqual(weeks[1].changeVsPrior ?? 0, -2, accuracy: 0.001)
        XCTAssertFalse(areAdjacentWeeks(weeks[0].weekStart, weeks[1].weekStart))
        // The undated variant keeps the same values (it is the
        // dated variant without the dates).
        let undated = weeklyMedians(weighIns: weighIns, weekStart: .monday)
        XCTAssertEqual(undated.count, 2)
        XCTAssertEqual(undated[1].medianLbs, 149, accuracy: 0.001)
    }

    // Consecutive weeks (Nov 2 and Nov 9): 7 days apart, adjacent.
    // Second median is the single Nov 9 reading, 148; change -3.
    func testAdjacentWeeksDetected() throws {
        let weighIns: [(date: Date, weightLbs: Double)] = [
            (date: try programProgressTestDate(year: 2026, month: 11, day: 2), weightLbs: 150),
            (date: try programProgressTestDate(year: 2026, month: 11, day: 3), weightLbs: 152),
            (date: try programProgressTestDate(year: 2026, month: 11, day: 9), weightLbs: 148),
        ]
        let weeks = datedWeeklyMedians(weighIns: weighIns, weekStart: .monday)
        XCTAssertEqual(weeks.count, 2)
        XCTAssertTrue(areAdjacentWeeks(weeks[0].weekStart, weeks[1].weekStart))
        XCTAssertEqual(weeks[1].changeVsPrior ?? 0, -3, accuracy: 0.001)
    }
}

// MARK: - SavedMealItem decode compatibility (M-8)

final class SavedMealItemDecodeTests: XCTestCase {

    // A snapshot saved before the optional fields existed (no
    // fiber/sugar/sodium/brand/foodKey keys) still decodes, with
    // the new fields nil.
    func testOldSnapshotWithoutNewFieldsDecodes() throws {
        let json = """
        {"id":"00000000-0000-0000-0000-000000000001","name":"Test meal","calories":100,"protein":10,"carbs":20,"fat":5,"servingAmount":1,"servingUnit":"cup"}
        """
        let item = try JSONDecoder().decode(SavedMealItem.self, from: Data(json.utf8))
        XCTAssertEqual(item.name, "Test meal")
        XCTAssertEqual(item.calories, 100)
        XCTAssertNil(item.fiber)
        XCTAssertNil(item.sugar)
        XCTAssertNil(item.sodium)
        XCTAssertNil(item.brand)
        XCTAssertNil(item.foodKey)
    }

    // A snapshot with the new fields round-trips through encode
    // and decode with the values intact.
    func testNewFieldsRoundTrip() throws {
        let item = SavedMealItem(
            name: "Test meal", calories: 100, protein: 10, carbs: 20, fat: 5,
            servingAmount: 1, servingUnit: "cup",
            fiber: 2.5, sugar: 3, sodium: 120, brand: "TestBrand", foodKey: "test-key"
        )
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(SavedMealItem.self, from: data)
        XCTAssertEqual(decoded.fiber, 2.5)
        XCTAssertEqual(decoded.sugar, 3)
        XCTAssertEqual(decoded.sodium, 120)
        XCTAssertEqual(decoded.brand, "TestBrand")
        XCTAssertEqual(decoded.foodKey, "test-key")
    }
}

// Patch 546: the draft superset link rule shared by the
// +New builder and accessory editor (mockup A). Links are
// `isSupersetWithNext` flags, Edit day's positional rule.
final class Patch546SupersetDraftLinkTests: XCTestCase {

    func testCreateLinksForwardOnly() {
        XCTAssertEqual(
            SupersetDraftLink.toggling([false, false, false], at: 0),
            [true, false, false])
        // Chain of three: group A-B, then B-C.
        XCTAssertEqual(
            SupersetDraftLink.toggling([true, false, false], at: 1),
            [true, true, false])
    }

    func testLastRowCannotCreate() {
        XCTAssertEqual(
            SupersetDraftLink.toggling([false, false], at: 1),
            [false, false])
        XCTAssertEqual(
            SupersetDraftLink.toggling([false], at: 0),
            [false])
    }

    func testRemoveClearsBothAdjacentLinks() {
        // Middle member of a chain leaves two singles.
        XCTAssertEqual(
            SupersetDraftLink.toggling([true, true, false], at: 1),
            [false, false, false])
        // Last member removes via its back link.
        XCTAssertEqual(
            SupersetDraftLink.toggling([true, false], at: 1),
            [false, false])
        // First member removes via its forward link.
        XCTAssertEqual(
            SupersetDraftLink.toggling([true, false], at: 0),
            [false, false])
    }

    func testIsLinkedAndOutOfRange() {
        XCTAssertTrue(SupersetDraftLink.isLinked([true, false], at: 0))
        XCTAssertTrue(SupersetDraftLink.isLinked([true, false], at: 1))
        XCTAssertFalse(SupersetDraftLink.isLinked([false, false], at: 1))
        XCTAssertFalse(SupersetDraftLink.isLinked([], at: 0))
        XCTAssertEqual(SupersetDraftLink.toggling([true, false], at: 5),
                       [true, false])
    }
}

// MARK: - Patch 648 program guardrail

final class Patch648ProgramGuardrailTests: XCTestCase {

    /// Michael's real 6-Day week (Dec 15 CSV): Mon Push,
    /// Tue Pull A, Wed Lower A, Thu Push, Fri Pull B,
    /// Sat Lower B, Sun Rest. Stored Sunday-first order on
    /// purpose — the strip must still read Mon–Sun.
    private func sixDayWeek() -> [ProgramDay] {
        [
            ProgramDay(weekday: 1, workoutName: "", isRest: true),
            ProgramDay(weekday: 2, workoutName: "Push", isRest: false),
            ProgramDay(weekday: 3, workoutName: "Pull A", isRest: false),
            ProgramDay(weekday: 4, workoutName: "Lower A", isRest: false),
            ProgramDay(weekday: 5, workoutName: "Push", isRest: false),
            ProgramDay(weekday: 6, workoutName: "Pull B", isRest: false),
            ProgramDay(weekday: 7, workoutName: "Lower B", isRest: false),
        ]
    }

    /// The Dec 28 card: named 6-Day, stored 4 training days.
    private func fourDayWeek() -> [ProgramDay] {
        [
            ProgramDay(weekday: 2, workoutName: "Chest", isRest: false),
            ProgramDay(weekday: 3, workoutName: "Back", isRest: false),
            ProgramDay(weekday: 4, workoutName: "Chest", isRest: false),
            ProgramDay(weekday: 5, workoutName: "Back", isRest: false),
            ProgramDay(weekday: 6, workoutName: "", isRest: true),
            ProgramDay(weekday: 7, workoutName: "", isRest: true),
            ProgramDay(weekday: 1, workoutName: "", isRest: true),
        ]
    }

    func testWeekStripReadsMondayToSunday() {
        let entries = ProgramGuardrail.weekEntries(days: sixDayWeek())
        XCTAssertEqual(entries.map(\.weekdayLabel),
                       ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"])
        XCTAssertEqual(entries.map(\.dayLabel),
                       ["Push", "Pull A", "Lower A", "Push", "Pull B", "Lower B", "Rest"])
        XCTAssertEqual(entries.map(\.isRest),
                       [false, false, false, false, false, false, true])
        XCTAssertEqual(
            ProgramGuardrail.weekSummary(days: sixDayWeek()),
            "Mon Push · Tue Pull A · Wed Lower A · Thu Push · Fri Pull B · Sat Lower B · Sun Rest")
        XCTAssertEqual(ProgramGuardrail.trainingDayCount(days: sixDayWeek()), 6)
    }

    func testMismatchNamesBothNumbersAndNeverRenames() {
        XCTAssertEqual(
            ProgramGuardrail.mismatchMessage(
                name: "Push Pull Lower (6-Day)", days: fourDayWeek()),
            "Name says 6-Day, this program has 4 training days.")
        // Matching name/week: no line.
        XCTAssertNil(ProgramGuardrail.mismatchMessage(
            name: "Push Pull Lower (6-Day)", days: sixDayWeek()))
        // No day-count claim in the name: no line, whatever
        // the stored week holds.
        XCTAssertNil(ProgramGuardrail.mismatchMessage(
            name: "My Program", days: fourDayWeek()))
    }

    func testNameDayCountParsing() {
        XCTAssertEqual(ProgramGuardrail.nameDayCount(name: "Push Pull Lower (6-Day)"), 6)
        XCTAssertEqual(ProgramGuardrail.nameDayCount(name: "4 day split"), 4)
        XCTAssertEqual(ProgramGuardrail.nameDayCount(name: "5-Days Upper Lower"), 5)
        XCTAssertEqual(ProgramGuardrail.nameDayCount(name: "3Day Full Body"), 3)
        // Not claims: a longer number, "Day 6" ordering, a
        // word merely starting with "day".
        XCTAssertNil(ProgramGuardrail.nameDayCount(name: "16-Day Challenge"))
        XCTAssertNil(ProgramGuardrail.nameDayCount(name: "Day 6 Finisher"))
        XCTAssertNil(ProgramGuardrail.nameDayCount(name: "6 Daylight Walks"))
        XCTAssertNil(ProgramGuardrail.nameDayCount(name: "Push Pull Lower"))
    }

    func testRestDayHidesStoredNameAndMissingDaysAreHonest() {
        // Patch 264 hidden day: name/exercises stored under
        // isRest. The strip/confirm show the week that runs
        // (Rest), never the hidden name.
        var days = sixDayWeek()
        days[5] = ProgramDay(weekday: 6, workoutName: "Pull B", isRest: true)
        days[6] = ProgramDay(weekday: 7, workoutName: "Lower B", isRest: true)
        XCTAssertEqual(ProgramGuardrail.weekEntries(days: days).map(\.dayLabel),
                       ["Push", "Pull A", "Lower A", "Push", "Rest", "Rest", "Rest"])
        XCTAssertEqual(ProgramGuardrail.trainingDayCount(days: days), 4)

        // Missing weekday: Sunday falls back to Rest like
        // the schedule; a missing Friday is blank, not
        // invented as Rest. An unnamed training day reads
        // "Workout", matching the schedule's fallback name.
        let sparse = [
            ProgramDay(weekday: 2, workoutName: "  ", isRest: false),
            ProgramDay(weekday: 3, workoutName: "Pull A", isRest: false),
        ]
        XCTAssertEqual(ProgramGuardrail.weekEntries(days: sparse).map(\.dayLabel),
                       ["Workout", "Pull A", "—", "—", "—", "—", "Rest"])
        XCTAssertEqual(ProgramGuardrail.trainingDayCount(days: sparse), 2)
    }

    func testDuplicateWeekdayFirstEntryWinsEverywhere() {
        // A duplicated Saturday (rest first) shadows Lower B
        // in the schedule; strip, summary, and count must
        // agree with the schedule, not promise Lower B.
        var days = sixDayWeek()
        days.insert(ProgramDay(weekday: 7, workoutName: "", isRest: true), at: 0)
        XCTAssertEqual(ProgramGuardrail.weekEntries(days: days)[5].dayLabel, "Rest")
        XCTAssertEqual(ProgramGuardrail.trainingDayCount(days: days), 5)
    }

    func testMakeSoleActiveAndUndoRestoresExactPriorFlags() {
        let a = TrainingProgram(name: "A", isCustom: false, isActive: true, days: sixDayWeek())
        let b = TrainingProgram(name: "B", isCustom: false, isActive: false, days: fourDayWeek())
        let c = TrainingProgram(name: "C", isCustom: false, isActive: false, days: [])
        let all = [a, b, c]

        ProgramGuardrail.makeSoleActive(b, among: all)
        XCTAssertEqual(all.map(\.isActive), [false, true, false])

        // Undo snapshot taken before the switch restores
        // exactly what was there…
        ProgramGuardrail.restoreActiveFlags([ObjectIdentifier(a)], among: all)
        XCTAssertEqual(all.map(\.isActive), [true, false, false])

        // …including a pre-existing multiple-active state
        // (Undo is not a repair pass) and none-active.
        ProgramGuardrail.restoreActiveFlags(
            [ObjectIdentifier(a), ObjectIdentifier(c)], among: all)
        XCTAssertEqual(all.map(\.isActive), [true, false, true])
        ProgramGuardrail.restoreActiveFlags([], among: all)
        XCTAssertEqual(all.map(\.isActive), [false, false, false])

        // Activating out of a multiple-active state (the
        // user's own action) re-establishes exactly one.
        a.isActive = true
        c.isActive = true
        ProgramGuardrail.makeSoleActive(b, among: all)
        XCTAssertEqual(all.map(\.isActive), [false, true, false])
    }
}
