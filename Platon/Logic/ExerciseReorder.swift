import Foundation

/// Patch 269: the ONE exercise-reorder rule, shared by the
/// live workout, the workout preview, and the program day
/// editor. Pure index math over the forward superset links
/// (`isSupersetWithNext` on `LoggedExercise` /
/// `ProgramExercise`) so every surface moves exercises
/// identically and the rule is unit-testable without a view.
///
/// Order itself needs no new field anywhere: it IS the array
/// order already stored (program day JSON, session JSON,
/// in-progress snapshot JSON). A reorder permutes the array
/// and the existing save paths persist it.
///
/// The rule, stated once:
/// - Consecutive linked exercises form one superset group.
/// - Dropping a group member on a member of its OWN group
///   reorders that member inside the group.
/// - Dropping anywhere else moves the dragged exercise's
///   WHOLE group as a unit, inserted before/after the target
///   exercise's whole group (by the drop's lower-half rule) —
///   a group is never split by a drag, and a drop never
///   lands inside another group.
/// - Accessibility step (move up/down): a member first swaps
///   with its neighbour inside the group; at the group's
///   edge the whole group steps past the neighbouring group.
/// - Links are re-derived after the move: two neighbours stay
///   linked only when they were in the same group before.
///   No new group is ever created and the last exercise
///   never links forward (the Patch 144 repair rule).
enum ExerciseReorder {

    /// Consecutive runs of forward-linked indices form one
    /// group; a lone exercise is a group of one. A trailing
    /// link on the last exercise groups nothing (there is no
    /// next exercise), matching every surface's grouping.
    static func groups(linkedWithNext: [Bool]) -> [[Int]] {
        var groups: [[Int]] = []
        var current: [Int] = []
        for index in linkedWithNext.indices {
            current.append(index)
            if !linkedWithNext[index] || index == linkedWithNext.count - 1 {
                groups.append(current)
                current = []
            }
        }
        return groups
    }

    /// The permutation + re-derived links for dragging the
    /// exercise at `from` onto the exercise at `to`
    /// (`after` = dropped on the target's lower half).
    /// `order` lists OLD indices in their NEW order; `linked`
    /// is parallel to the new order. Nil when the drop is
    /// invalid or changes nothing (dropped on itself, or
    /// already in that spot), so callers can skip the save.
    static func moved(
        linkedWithNext: [Bool], from: Int, to: Int, after: Bool
    ) -> (order: [Int], linked: [Bool])? {
        let count = linkedWithNext.count
        guard linkedWithNext.indices.contains(from),
              linkedWithNext.indices.contains(to),
              from != to else { return nil }
        let allGroups = groups(linkedWithNext: linkedWithNext)
        guard let draggedGroup = allGroups.first(where: { $0.contains(from) }),
              let targetGroup = allGroups.first(where: { $0.contains(to) })
        else { return nil }

        var order = Array(0..<count)
        if draggedGroup == targetGroup {
            // Member reorder inside the group: the member
            // lands before/after the target member, and the
            // rest of the workout is untouched.
            order.remove(at: from)
            var insertion = after ? to + 1 : to
            if from < insertion { insertion -= 1 }
            order.insert(from, at: insertion)
        } else {
            // Whole-group move: lift the dragged group out,
            // then insert it before/after the target group
            // as a block.
            let dragged = Set(draggedGroup)
            order = order.filter { !dragged.contains($0) }
            guard let targetStart = order.firstIndex(of: targetGroup[0]) else { return nil }
            let insertion = after ? targetStart + targetGroup.count : targetStart
            order.insert(contentsOf: draggedGroup, at: insertion)
        }
        guard order != Array(0..<count) else { return nil }
        return (order, relinked(order: order, groups: allGroups))
    }

    /// The permutation + links for one accessibility step:
    /// the exercise at `index` moves one place earlier
    /// (`direction` -1) or later (+1). Inside a group the
    /// member swaps with its group neighbour; at the group
    /// edge the whole group steps past the neighbouring
    /// group. Nil at the ends of the list.
    static func stepped(
        linkedWithNext: [Bool], index: Int, direction: Int
    ) -> (order: [Int], linked: [Bool])? {
        guard linkedWithNext.indices.contains(index), direction != 0 else { return nil }
        let step = direction > 0 ? 1 : -1
        let allGroups = groups(linkedWithNext: linkedWithNext)
        guard let group = allGroups.first(where: { $0.contains(index) }) else { return nil }
        let neighbour = index + step
        if group.contains(neighbour) {
            return moved(linkedWithNext: linkedWithNext, from: index, to: neighbour, after: step > 0)
        }
        // At the group edge: step the whole group past the
        // neighbouring group (drop on its far member).
        guard linkedWithNext.indices.contains(neighbour),
              let neighbourGroup = allGroups.first(where: { $0.contains(neighbour) })
        else { return nil }
        let target = step > 0 ? neighbourGroup[neighbourGroup.count - 1] : neighbourGroup[0]
        return moved(linkedWithNext: linkedWithNext, from: index, to: target, after: step > 0)
    }

    /// Links for a permuted order: neighbours stay linked
    /// only when they shared a group before the move.
    private static func relinked(order: [Int], groups: [[Int]]) -> [Bool] {
        var groupOf: [Int: Int] = [:]
        for (groupIndex, group) in groups.enumerated() {
            for index in group { groupOf[index] = groupIndex }
        }
        return order.indices.map { position in
            guard position + 1 < order.count else { return false }
            return groupOf[order[position]] == groupOf[order[position + 1]]
        }
    }
}
