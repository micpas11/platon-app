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
}
