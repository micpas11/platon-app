import XCTest

@testable import Platon

// Patch 269: the shared exercise-reorder rule
// (`ExerciseReorder`). Links are `isSupersetWithNext` flags:
// [true, false, false] = a two-exercise superset group
// followed by a single. `order` lists old indices in their
// new order; `linked` is parallel to the new order.

final class Patch269ReorderTests: XCTestCase {

    func testGroups() {
        XCTAssertEqual(
            ExerciseReorder.groups(linkedWithNext: [true, true, false, false]),
            [[0, 1, 2], [3]])
        // A trailing link groups nothing.
        XCTAssertEqual(
            ExerciseReorder.groups(linkedWithNext: [false, true]),
            [[0], [1]])
        XCTAssertEqual(ExerciseReorder.groups(linkedWithNext: []), [])
    }

    func testSingleMoveBeforeAndAfter() {
        let links = [false, false, false]
        XCTAssertEqual(
            ExerciseReorder.moved(linkedWithNext: links, from: 0, to: 2, after: true)?.order,
            [1, 2, 0])
        XCTAssertEqual(
            ExerciseReorder.moved(linkedWithNext: links, from: 2, to: 0, after: false)?.order,
            [2, 0, 1])
        XCTAssertEqual(
            ExerciseReorder.moved(linkedWithNext: links, from: 0, to: 1, after: true)?.order,
            [1, 0, 2])
    }

    func testNoOpDropsReturnNil() {
        let links = [false, false, false]
        XCTAssertNil(ExerciseReorder.moved(linkedWithNext: links, from: 1, to: 1, after: true))
        // Already immediately before the target.
        XCTAssertNil(ExerciseReorder.moved(linkedWithNext: links, from: 0, to: 1, after: false))
        // Already immediately after the target.
        XCTAssertNil(ExerciseReorder.moved(linkedWithNext: links, from: 1, to: 0, after: true))
        XCTAssertNil(ExerciseReorder.moved(linkedWithNext: links, from: 0, to: 9, after: true))
    }

    func testGroupMovesAsUnit() {
        // Superset (0,1), single 2, single 3. Dragging either
        // member past 3 moves the whole group, links intact.
        let links = [true, false, false, false]
        let result = ExerciseReorder.moved(linkedWithNext: links, from: 1, to: 3, after: true)
        XCTAssertEqual(result?.order, [2, 3, 0, 1])
        XCTAssertEqual(result?.linked, [false, false, true, false])
    }

    func testDropOnGroupMemberLandsOutsideGroup() {
        // Single 0 dropped on the lower half of member 1 (of
        // group 1,2) lands after the whole group, never
        // inside it; upper half lands before the group.
        let links = [false, true, false, false]
        XCTAssertEqual(
            ExerciseReorder.moved(linkedWithNext: links, from: 0, to: 1, after: true)?.order,
            [1, 2, 0, 3])
        XCTAssertEqual(
            ExerciseReorder.moved(linkedWithNext: links, from: 3, to: 2, after: false)?.order,
            [0, 3, 1, 2])
    }

    func testMemberReordersInsideGroup() {
        // Group (0,1,2), single 3: member 0 dropped after
        // member 2 stays in the group, links re-derived.
        let links = [true, true, false, false]
        let result = ExerciseReorder.moved(linkedWithNext: links, from: 0, to: 2, after: true)
        XCTAssertEqual(result?.order, [1, 2, 0, 3])
        XCTAssertEqual(result?.linked, [true, true, false, false])
        let swapped = ExerciseReorder.moved(linkedWithNext: links, from: 2, to: 1, after: false)
        XCTAssertEqual(swapped?.order, [0, 2, 1, 3])
        XCTAssertEqual(swapped?.linked, [true, true, false, false])
    }

    func testStepSwapsInsideGroupThenMovesGroupAtEdge() {
        // Group (1,2) between singles 0 and 3.
        let links = [false, true, false, false]
        // Member 1 steps down: swaps with member 2.
        XCTAssertEqual(
            ExerciseReorder.stepped(linkedWithNext: links, index: 1, direction: 1)?.order,
            [0, 2, 1, 3])
        // Member 2 (group edge) steps down: whole group
        // passes single 3.
        let stepped = ExerciseReorder.stepped(linkedWithNext: links, index: 2, direction: 1)
        XCTAssertEqual(stepped?.order, [0, 3, 1, 2])
        XCTAssertEqual(stepped?.linked, [false, false, true, false])
        // Member 1 (group edge) steps up: whole group
        // passes single 0.
        XCTAssertEqual(
            ExerciseReorder.stepped(linkedWithNext: links, index: 1, direction: -1)?.order,
            [1, 2, 0, 3])
    }

    func testStepAtListEndsReturnsNil() {
        let links = [false, false]
        XCTAssertNil(ExerciseReorder.stepped(linkedWithNext: links, index: 0, direction: -1))
        XCTAssertNil(ExerciseReorder.stepped(linkedWithNext: links, index: 1, direction: 1))
        XCTAssertNil(ExerciseReorder.stepped(linkedWithNext: links, index: 0, direction: 0))
    }

    func testStepSinglePastGroup() {
        // Single 0 steps down past group (1,2) as a unit.
        let links = [false, true, false]
        XCTAssertEqual(
            ExerciseReorder.stepped(linkedWithNext: links, index: 0, direction: 1)?.order,
            [1, 2, 0])
    }

    // Patch 385: live superset grouping written back into
    // the program (`groupedProgram`), so next week opens
    // with the same superset instead of recreating it.

    func testGroupedProgramAdjacentPair() {
        // Program A B C, live groups B–C: order stands,
        // only B links forward.
        let result = ExerciseReorder.groupedProgram(
            programIds: ["a", "b", "c"], programLinked: [false, false, false],
            liveIds: ["a", "b", "c"], liveLinked: [false, true, false])
        XCTAssertEqual(result.order, [0, 1, 2])
        XCTAssertEqual(result.linked, [false, true, false])
        XCTAssertEqual(result.groups, [[1, 2]])
    }

    func testGroupedProgramNonAdjacentPairMovesTogether() {
        // Program A B C D, live groups B–D (live order
        // A, B, D, C after the merge splice): the program
        // emits B–D together at B's spot, C after them.
        let result = ExerciseReorder.groupedProgram(
            programIds: ["a", "b", "c", "d"],
            programLinked: [false, false, false, false],
            liveIds: ["a", "b", "d", "c"],
            liveLinked: [false, true, false, false])
        XCTAssertEqual(result.order, [0, 1, 3, 2])
        XCTAssertEqual(result.linked, [false, true, false, false])
        XCTAssertEqual(result.groups, [[1, 2]])
    }

    func testGroupedProgramKeepsUnrelatedGroup() {
        // Existing program group A–B stands while live
        // groups C–D.
        let result = ExerciseReorder.groupedProgram(
            programIds: ["a", "b", "c", "d"],
            programLinked: [true, false, false, false],
            liveIds: ["a", "b", "c", "d"],
            liveLinked: [false, false, true, false])
        XCTAssertEqual(result.order, [0, 1, 2, 3])
        XCTAssertEqual(result.linked, [true, false, true, false])
    }

    func testGroupedProgramStealingMemberUngroupsPartner() {
        // Existing A–B, live groups B–C: A becomes single,
        // never a chain A–B–C nobody asked for.
        let result = ExerciseReorder.groupedProgram(
            programIds: ["a", "b", "c"],
            programLinked: [true, false, false],
            liveIds: ["a", "b", "c"],
            liveLinked: [false, true, false])
        XCTAssertEqual(result.order, [0, 1, 2])
        XCTAssertEqual(result.linked, [false, true, false])
    }

    func testGroupedProgramUnmatchedLiveRowCannotPersist() {
        // Live groups B with X (added live, no program row):
        // nothing is written for that group.
        let result = ExerciseReorder.groupedProgram(
            programIds: ["a", "b", "c"],
            programLinked: [false, false, false],
            liveIds: ["a", "b", "x", "c"],
            liveLinked: [false, true, false, false])
        XCTAssertEqual(result.order, [0, 1, 2])
        XCTAssertEqual(result.linked, [false, false, false])
        XCTAssertEqual(result.groups, [])
    }

    func testClaimedProgramIndicesPairDuplicatesInOrder() {
        XCTAssertEqual(
            ExerciseReorder.claimedProgramIndices(
                programIds: ["x", "x", "y"], liveIds: ["y", "x", "x", "z"]),
            [2, 0, 1, nil])
    }

    // Patch 505: superset creation saving audit.

    func testRelinkedAfterRemovalReLinksSurvivingGroupMates() {
        // A-B-C superset, D single; B dropped (blank on
        // finish / day-only skipped for future sessions):
        // A-C stay grouped, C never links into D.
        XCTAssertEqual(
            ExerciseReorder.relinkedAfterRemoval(
                linkedWithNext: [true, true, false, false],
                keptIndices: [0, 2, 3]),
            [true, false, false])
    }

    func testRelinkedAfterRemovalNeverLinksIntoNextSingle() {
        // A-B superset, C single; B dropped: A is a single
        // now, not grouped with C.
        XCTAssertEqual(
            ExerciseReorder.relinkedAfterRemoval(
                linkedWithNext: [true, false, false],
                keptIndices: [0, 2]),
            [false, false])
        XCTAssertEqual(
            ExerciseReorder.relinkedAfterRemoval(
                linkedWithNext: [true, false], keptIndices: [0]),
            [false])
        XCTAssertEqual(
            ExerciseReorder.relinkedAfterRemoval(
                linkedWithNext: [], keptIndices: []),
            [])
    }

    func testSessionLinksMatchingPlanGroupsCompletedDay() {
        // Plan groups B-C; the recorded session was
        // ungrouped. Mirroring links B-C on the recorded
        // rows so the completed preview shows the group.
        XCTAssertEqual(
            ExerciseReorder.sessionLinksMatchingPlan(
                planIds: ["a", "b", "c"],
                planLinked: [false, true, false],
                sessionIds: ["a", "b", "c"],
                sessionLinked: [false, false, false]),
            [false, true, false])
        // Ungrouping the plan clears the recorded link.
        XCTAssertEqual(
            ExerciseReorder.sessionLinksMatchingPlan(
                planIds: ["a", "b", "c"],
                planLinked: [false, false, false],
                sessionIds: ["a", "b", "c"],
                sessionLinked: [false, true, false]),
            [false, false, false])
    }

    func testSessionLinksMatchingPlanKeepsUnclaimedRows() {
        // X was added live (no plan row) and grouped with
        // C in the session; its link stands, and B never
        // links into X even though the plan groups B-C
        // (they are not neighbours in the recording).
        XCTAssertEqual(
            ExerciseReorder.sessionLinksMatchingPlan(
                planIds: ["a", "b", "c"],
                planLinked: [false, true, false],
                sessionIds: ["a", "b", "x", "c"],
                sessionLinked: [false, false, true, false]),
            [false, false, true, false])
    }

    func testProgramDayMatchesDayOnlyNameOverride() {
        // Thursday's program day is named for its muscles;
        // a day-only name renames the workout "Pull B".
        // Without the originating weekday the name guard
        // misses (the old silent no-save); with it the
        // day matches. A rest day never matches.
        XCTAssertFalse(ExerciseReorder.programDayMatches(
            dayWeekday: 5, dayName: "Back, Shoulder & Biceps",
            isRest: false, workoutName: "Pull B",
            originatingWeekday: nil))
        XCTAssertTrue(ExerciseReorder.programDayMatches(
            dayWeekday: 5, dayName: "Back, Shoulder & Biceps",
            isRest: false, workoutName: "Pull B",
            originatingWeekday: 5))
        XCTAssertFalse(ExerciseReorder.programDayMatches(
            dayWeekday: 5, dayName: "Back, Shoulder & Biceps",
            isRest: true, workoutName: "Pull B",
            originatingWeekday: 5))
        XCTAssertTrue(ExerciseReorder.programDayMatches(
            dayWeekday: 5, dayName: "",
            isRest: false, workoutName: "Workout",
            originatingWeekday: nil))
    }
}


// Patch 529: drag reorder, this week only — the date
// override flags on DayPlanName and their CSV round-trip.
// (The drag surfaces and commit live in WorkoutView; the
// phone tap is their proof.)
final class Patch529ReorderOverrideTests: XCTestCase {

    func testLegacyNameDefaultsToNoOverride() {
        let record = DayPlanName(date: Date(), name: "Push")
        XCTAssertNil(record.isRestOverride)
        XCTAssertNil(record.replacesTemplate)
    }

    func testOverrideFlagsRoundTripThroughDayPlanCSV() throws {
        let day = Calendar.current.startOfDay(for: Date())
        let rest = DayPlanName(
            date: day, name: "", isRestOverride: true, replacesTemplate: true)
        let csv = CSVExportService.dayPlanCSV([], [rest])
        XCTAssertTrue(csv.contains("is_rest_override,replaces_template"))
        let rows = try CSVImportService.parseRows(csv)
        let outcome = CSVImportService.importDayPlanNames(rows, existing: [])
        XCTAssertEqual(outcome.counts.inserted, 1)
        XCTAssertEqual(outcome.counts.skipped, 0)
        let imported = outcome.toInsert.first
        XCTAssertEqual(imported?.name, "")
        XCTAssertEqual(imported?.isRestOverride, true)
        XCTAssertEqual(imported?.replacesTemplate, true)
    }

    func testLegacyCSVWithoutOverrideColumnsImportsAsLegacy() {
        let rows: [[String: String]] = [[
            "date": "2026-12-25", "kind": "name", "name": "Push",
        ]]
        let outcome = CSVImportService.importDayPlanNames(rows, existing: [])
        XCTAssertEqual(outcome.counts.inserted, 1)
        XCTAssertNil(outcome.toInsert.first?.isRestOverride)
        XCTAssertNil(outcome.toInsert.first?.replacesTemplate)
    }

    func testEmptyLegacyNameStillSkipped() {
        let rows: [[String: String]] = [[
            "date": "2026-12-25", "kind": "name", "name": "",
        ]]
        let outcome = CSVImportService.importDayPlanNames(rows, existing: [])
        XCTAssertEqual(outcome.counts.skipped, 1)
        XCTAssertTrue(outcome.toInsert.isEmpty)
    }
}

// Patch 543: exercise reorder drag page + long-press
// in-place mode, everywhere. The drag list edits a draft
// with `ExerciseReorder.moved` (insert-and-shift: dragging
// to a slot lands in that slot); Preview drafts cover a
// visible subset and expand via `permutedVisible`.
final class Patch543ExerciseReorderTests: XCTestCase {

    /// Hip Abduction from 8th to 5th (Michael's Legs day):
    /// moved(from: 7, to: 4, after: false) lands it in
    /// slot 5 and shifts the three between down one.
    func testDragUpLandsInSlotAndShifts() {
        let links = [Bool](repeating: false, count: 8)
        let result = ExerciseReorder.moved(
            linkedWithNext: links, from: 7, to: 4, after: false)
        XCTAssertEqual(result?.order, [0, 1, 2, 3, 7, 4, 5, 6])
        XCTAssertEqual(result?.linked, links)
    }

    /// Dragging down to a slot lands in that slot too.
    func testDragDownLandsInSlotAndShifts() {
        let links = [Bool](repeating: false, count: 8)
        let result = ExerciseReorder.moved(
            linkedWithNext: links, from: 4, to: 7, after: true)
        XCTAssertEqual(result?.order, [0, 1, 2, 3, 5, 6, 7, 4])
    }

    /// A superset group dragged by a member moves as one
    /// unit in the draft, links intact.
    func testSupersetGroupMovesAsUnitInDraft() {
        // A-B superset, then C, D.
        let links = [true, false, false, false]
        let result = ExerciseReorder.moved(
            linkedWithNext: links, from: 1, to: 3, after: true)
        XCTAssertEqual(result?.order, [2, 3, 0, 1])
        XCTAssertEqual(result?.linked, [false, false, true, false])
    }

    /// Visible subset: hidden row keeps its slot, visible
    /// rows fill the visible slots in draft order.
    func testPermutedVisibleKeepsHiddenSlots() {
        // Full A B C D; B hidden; draft shows D, A, C.
        let result = ExerciseReorder.permutedVisible(
            fullLinked: [false, false, false, false],
            visibleOrder: [3, 0, 2],
            visibleLinked: [false, false, false])
        XCTAssertEqual(result?.order, [3, 1, 0, 2])
        XCTAssertEqual(result?.linked, [false, false, false, false])
    }

    /// A draft link counts only when the pair lands
    /// consecutive in the full order; a hidden row between
    /// them breaks it instead of grouping through it.
    func testPermutedVisibleLinkBrokenByHiddenRow() {
        // Draft links D-A, but hidden B sits between them.
        let result = ExerciseReorder.permutedVisible(
            fullLinked: [false, false, false, false],
            visibleOrder: [3, 0, 2],
            visibleLinked: [true, false, false])
        XCTAssertEqual(result?.order, [3, 1, 0, 2])
        XCTAssertEqual(result?.linked, [false, false, false, false])
    }

    /// Consecutive visible pair keeps its draft link;
    /// hidden neighbours keep their original link.
    func testPermutedVisibleKeepsConsecutiveLinks() {
        // Full A B C D E; C hidden, D-E originally linked;
        // draft B, A (linked), then visible slots are
        // 0, 1, 3, 4 — draft order B A D E.
        let result = ExerciseReorder.permutedVisible(
            fullLinked: [false, false, false, true, false],
            visibleOrder: [1, 0, 3, 4],
            visibleLinked: [true, false, true, false])
        XCTAssertEqual(result?.order, [1, 0, 2, 3, 4])
        XCTAssertEqual(result?.linked, [true, false, false, true, false])
    }

    /// Invalid drafts are rejected, never saved.
    func testPermutedVisibleRejectsInvalidDrafts() {
        XCTAssertNil(ExerciseReorder.permutedVisible(
            fullLinked: [false, false], visibleOrder: [0, 0],
            visibleLinked: [false, false]))
        XCTAssertNil(ExerciseReorder.permutedVisible(
            fullLinked: [false, false], visibleOrder: [0, 5],
            visibleLinked: [false, false]))
        XCTAssertNil(ExerciseReorder.permutedVisible(
            fullLinked: [false, false], visibleOrder: [1, 0],
            visibleLinked: [false]))
    }

    /// Whole-list draft (live / Edit day): permutedVisible
    /// with every row visible is the identity expansion.
    func testPermutedVisibleWholeList() {
        let result = ExerciseReorder.permutedVisible(
            fullLinked: [true, false, false],
            visibleOrder: [2, 0, 1],
            visibleLinked: [false, true, false])
        XCTAssertEqual(result?.order, [2, 0, 1])
        XCTAssertEqual(result?.linked, [false, true, false])
    }

    /// Patch 548: the apply guard the Patch 543 call
    /// sites use — a true permutation with parallel
    /// links passes; duplicates, out-of-range indices,
    /// and mismatched counts never apply.
    func testIsValidPermutationGuard() {
        XCTAssertTrue(ExerciseReorder.isValid(
            order: [2, 0, 1], linked: [false, true, false], count: 3))
        XCTAssertTrue(ExerciseReorder.isValid(
            order: [], linked: [], count: 0))
        XCTAssertFalse(ExerciseReorder.isValid(
            order: [0, 0, 1], linked: [false, false, false], count: 3))
        XCTAssertFalse(ExerciseReorder.isValid(
            order: [0, 1, 3], linked: [false, false, false], count: 3))
        XCTAssertFalse(ExerciseReorder.isValid(
            order: [0, 1], linked: [false, false], count: 3))
        XCTAssertFalse(ExerciseReorder.isValid(
            order: [0, 1, 2], linked: [false, false], count: 3))
    }
}

/// Patch 553: hold-and-drag slot maths with unequal row
/// heights (wrapped food names, expanded cards, superset
/// units). Heights [50, 100, 50], spacing 10: tops
/// 0/60/170, centres 25/110/195.
final class Patch553HoldDragMathTests: XCTestCase {

    private let heights: [CGFloat] = [50, 100, 50]
    private let spacing: CGFloat = 10

    func testTargetIndexEdgeCrossesNeighbourCentres() {
        // Patch 594: the leading edge crossing a
        // neighbour's centre flips the slot. Dragging
        // row 0 down: bottom edge 50 + travel passes
        // row 1's centre (110) past 60 of travel, and
        // row 2's centre (195) past 145. Exactly on a
        // centre has not crossed it.
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 0, translation: 60, heights: heights, spacing: spacing), 0)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 0, translation: 61, heights: heights, spacing: spacing), 1)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 0, translation: 145, heights: heights, spacing: spacing), 1)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 0, translation: 146, heights: heights, spacing: spacing), 2)
        // Dragging row 2 up mirrors it: top edge
        // 170 + travel passes row 1's centre (110)
        // past -60, row 0's centre (25) past -145.
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 2, translation: -60, heights: heights, spacing: spacing), 2)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 2, translation: -61, heights: heights, spacing: spacing), 1)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 2, translation: -145, heights: heights, spacing: spacing), 1)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 2, translation: -146, heights: heights, spacing: spacing), 0)
        // The tall middle row reaches either end well
        // inside its clamped bounds (-60...60): under
        // the old centre rule its centre could never
        // cross an end centre within those bounds, so
        // first/last fought the finger (Patch 594).
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 1, translation: -35, heights: heights, spacing: spacing), 1)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 1, translation: -36, heights: heights, spacing: spacing), 0)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 1, translation: 35, heights: heights, spacing: spacing), 1)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 1, translation: 36, heights: heights, spacing: spacing), 2)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 1, translation: 0, heights: heights, spacing: spacing), 1)
    }

    func testEndSlotsWinBeforeListBounds() {
        // Patch 594, Michael's Breakfast: 7 food rows
        // of 64, spacing 8.5, dragging the middle row
        // (index 3, top 217.5). Either end slot flips
        // at 185.5 of travel — half an end row before
        // the clamped bound at 217.5, where the old
        // centre rule still read slot 1 / slot 5 and
        // demanded travel past the end of the list.
        let foods: [CGFloat] = [64, 64, 64, 64, 64, 64, 64]
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: -185, heights: foods, spacing: 8.5), 1)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: -186, heights: foods, spacing: 8.5), 0)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: 185, heights: foods, spacing: 8.5), 5)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: 186, heights: foods, spacing: 8.5), 6)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: -217.5, heights: foods, spacing: 8.5), 0)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: 217.5, heights: foods, spacing: 8.5), 6)
        // One slot either way flips at 40.5 of travel
        // (spacing + half the neighbour), not a full
        // 72.5 pitch of covering the neighbour whole.
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: -40, heights: foods, spacing: 8.5), 3)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: -41, heights: foods, spacing: 8.5), 2)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: 40, heights: foods, spacing: 8.5), 3)
        XCTAssertEqual(HoldDragReorderMath.targetIndex(
            origin: 3, translation: 41, heights: foods, spacing: 8.5), 4)
    }

    func testClampedTranslationStopsAtListBounds() {
        XCTAssertEqual(HoldDragReorderMath.clampedTranslation(
            origin: 0, translation: -20, heights: heights, spacing: spacing),
            0, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.clampedTranslation(
            origin: 0, translation: 999, heights: heights, spacing: spacing),
            170, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.clampedTranslation(
            origin: 2, translation: 50, heights: heights, spacing: spacing),
            0, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.clampedTranslation(
            origin: 2, translation: -999, heights: heights, spacing: spacing),
            -170, accuracy: 0.001)
    }

    func testRubberBandedTranslationStrainsPastEnds() {
        // Patch 571 (#20): inside the bounds 1:1; past an
        // end the overshoot is damped (56pt asymptote),
        // never a hard stop and never past the asymptote.
        // Heights [50,100,50] spacing 10: row 0 bounds
        // 0...170, row 2 bounds -170...0.
        XCTAssertEqual(HoldDragReorderMath.rubberBandedTranslation(
            origin: 0, translation: 80, heights: heights, spacing: spacing),
            80, accuracy: 0.001)
        // 90pt past the top: 56 * 90/180 = 28 of strain.
        XCTAssertEqual(HoldDragReorderMath.rubberBandedTranslation(
            origin: 0, translation: -90, heights: heights, spacing: spacing),
            -28, accuracy: 0.001)
        // 90pt past the bottom of row 2 mirrors it.
        XCTAssertEqual(HoldDragReorderMath.rubberBandedTranslation(
            origin: 2, translation: 90, heights: heights, spacing: spacing),
            28, accuracy: 0.001)
        // A huge pull still strains less than 56pt.
        let strained = HoldDragReorderMath.rubberBandedTranslation(
            origin: 0, translation: -10000, heights: heights, spacing: spacing)
        XCTAssertTrue(strained < 0 && strained > -56)
    }

    func testReleaseTargetIndexFlickCarriesFurther() {
        // Patch 571 (#20), thresholds re-read under
        // Patch 594's edge rule: equal rows [50,50,50]
        // spacing 10, centres 25/85/145. Released at
        // translation 20 (bottom edge 70, still slot 0)
        // with a flick predicting 140: half the 120
        // overshoot counts, effective 80, bottom edge
        // 130 past row 1's centre — slot 1.
        let equal: [CGFloat] = [50, 50, 50]
        XCTAssertEqual(HoldDragReorderMath.releaseTargetIndex(
            origin: 0, translation: 20, predictedTranslation: 140,
            heights: equal, spacing: spacing), 1)
        // A slow release predicts itself: same slot as
        // the hover.
        XCTAssertEqual(HoldDragReorderMath.releaseTargetIndex(
            origin: 0, translation: 20, predictedTranslation: 20,
            heights: equal, spacing: spacing), 0)
        // A backward flick from slot 2 lands at slot 1:
        // effective -80, top edge 40, past row 1's
        // centre (85) but not row 0's (25).
        XCTAssertEqual(HoldDragReorderMath.releaseTargetIndex(
            origin: 2, translation: -20, predictedTranslation: -140,
            heights: equal, spacing: spacing), 1)
        // The cap: a wild flick gains at most the capped
        // travel, clamped at the list bound — and since
        // Patch 594 that bound is past the last slot's
        // edge threshold, so a flick can land last
        // (the old centre rule clamped it to slot 1)
        // but never past it.
        XCTAssertEqual(HoldDragReorderMath.releaseTargetIndex(
            origin: 0, translation: 0, predictedTranslation: 10000,
            heights: equal, spacing: spacing), 2)
        XCTAssertEqual(HoldDragReorderMath.releaseTargetIndex(
            origin: 2, translation: 0, predictedTranslation: -10000,
            heights: equal, spacing: spacing), 0)
    }

    func testRebasedTranslationStartsAtLift() {
        // Patch 553.2: finger drifted 8pt during the
        // hold, so the first drag event reports raw 8.
        // Rebased, the row has not moved: no jump at
        // lift. Moving to raw 58 is 50pt of drag from
        // the grab point; raw -12 is 20pt above it.
        XCTAssertEqual(HoldDragReorderMath.rebasedTranslation(
            raw: 8, baseline: 8), 0, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.rebasedTranslation(
            raw: 58, baseline: 8), 50, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.rebasedTranslation(
            raw: -12, baseline: 8), -20, accuracy: 0.001)
        // No drift during the hold: baseline 0, raw
        // passes through unchanged.
        XCTAssertEqual(HoldDragReorderMath.rebasedTranslation(
            raw: 42, baseline: 0), 42, accuracy: 0.001)
    }

    func testNeighbourShiftMakesRoom() {
        // Row 0 hovering slot 2: rows 1 and 2 slide up by
        // dragged height + gap; row 0 itself never shifts.
        XCTAssertEqual(HoldDragReorderMath.shift(
            index: 1, origin: 0, target: 2, draggedHeight: 50, spacing: spacing),
            -60, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.shift(
            index: 2, origin: 0, target: 2, draggedHeight: 50, spacing: spacing),
            -60, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.shift(
            index: 0, origin: 0, target: 2, draggedHeight: 50, spacing: spacing),
            0, accuracy: 0.001)
        // Row 2 hovering slot 0: rows 0 and 1 slide down.
        XCTAssertEqual(HoldDragReorderMath.shift(
            index: 0, origin: 2, target: 0, draggedHeight: 50, spacing: spacing),
            60, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.shift(
            index: 1, origin: 2, target: 0, draggedHeight: 50, spacing: spacing),
            60, accuracy: 0.001)
    }

    func testSettleOffsetInsertMode() {
        // 0 -> 2 final order heights [100, 50, 50]: slot 2
        // top is 170.
        XCTAssertEqual(HoldDragReorderMath.settleOffset(
            origin: 0, target: 2, heights: heights, spacing: spacing),
            170, accuracy: 0.001)
        // 2 -> 0 settles at the very top: 0 - 170.
        XCTAssertEqual(HoldDragReorderMath.settleOffset(
            origin: 2, target: 0, heights: heights, spacing: spacing),
            -170, accuracy: 0.001)
        // 0 -> 1 lands under the tall row: top 110.
        XCTAssertEqual(HoldDragReorderMath.settleOffset(
            origin: 0, target: 1, heights: heights, spacing: spacing),
            110, accuracy: 0.001)
    }

    func testSettleOffsetTradeMode() {
        // Schedule trade: settle onto the target slot's
        // resting top, neighbours unmoved. Heights
        // [50, 100, 80] tops 0/60/170 — insert mode would
        // give 200 here, trade gives 170.
        let tradeHeights: [CGFloat] = [50, 100, 80]
        XCTAssertEqual(HoldDragReorderMath.settleOffset(
            origin: 0, target: 2, heights: tradeHeights,
            spacing: spacing, shiftsNeighbours: false),
            170, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.settleOffset(
            origin: 2, target: 0, heights: tradeHeights,
            spacing: spacing, shiftsNeighbours: false),
            -170, accuracy: 0.001)
    }

    func testEdgeScrollVelocity() {
        // Patch 564: viewport 100...700, 72pt zones,
        // 720pt/s at full penetration, squared curve.
        // Middle and zone boundaries: no scroll.
        XCTAssertEqual(HoldDragReorderMath.edgeScrollVelocity(
            fingerY: 400, viewportTop: 100, viewportBottom: 700),
            0, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.edgeScrollVelocity(
            fingerY: 172, viewportTop: 100, viewportBottom: 700),
            0, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.edgeScrollVelocity(
            fingerY: 628, viewportTop: 100, viewportBottom: 700),
            0, accuracy: 0.001)
        // Halfway into a zone: quarter speed.
        XCTAssertEqual(HoldDragReorderMath.edgeScrollVelocity(
            fingerY: 136, viewportTop: 100, viewportBottom: 700),
            -180, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.edgeScrollVelocity(
            fingerY: 664, viewportTop: 100, viewportBottom: 700),
            180, accuracy: 0.001)
        // At or past the edge: full speed, clamped.
        XCTAssertEqual(HoldDragReorderMath.edgeScrollVelocity(
            fingerY: 100, viewportTop: 100, viewportBottom: 700),
            -720, accuracy: 0.001)
        XCTAssertEqual(HoldDragReorderMath.edgeScrollVelocity(
            fingerY: 760, viewportTop: 100, viewportBottom: 700),
            720, accuracy: 0.001)
        // Degenerate viewport: never scrolls.
        XCTAssertEqual(HoldDragReorderMath.edgeScrollVelocity(
            fingerY: 100, viewportTop: 700, viewportBottom: 100),
            0, accuracy: 0.001)
    }
}
