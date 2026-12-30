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

    /// Patch 385: claim program rows for live rows by exercise
    /// id, in live order — each live row takes the first
    /// still-unclaimed program row with the same id, so
    /// duplicate exercises pair occurrence-for-occurrence.
    /// Nil for a live row with no program counterpart (added
    /// live, swapped in, or a day-only addition): it cannot
    /// be written into the repeating program.
    static func claimedProgramIndices(
        programIds: [String], liveIds: [String]
    ) -> [Int?] {
        var claimed: Set<Int> = []
        return liveIds.map { liveId in
            guard let index = programIds.indices.first(where: {
                !claimed.contains($0) && programIds[$0] == liveId
            }) else { return nil }
            claimed.insert(index)
            return index
        }
    }

    /// Patch 385: the program order + links that carry the
    /// live workout's superset grouping into next week.
    /// Every live group with at least two program members is
    /// emitted as one consecutive run (live member order) at
    /// its earliest member's program position; every other
    /// program row keeps its relative order, so a live
    /// reorder alone never rewrites the program order.
    /// Existing program links survive only between rows that
    /// were consecutive before, stay consecutive, and neither
    /// joined a live group — grouping B with D ungroups A
    /// from B, but an unrelated A–B group elsewhere stands.
    /// `groups` lists the persisted groups as positions in
    /// the new order (for set-count padding by the caller).
    static func groupedProgram(
        programIds: [String], programLinked: [Bool],
        liveIds: [String], liveLinked: [Bool]
    ) -> (order: [Int], linked: [Bool], groups: [[Int]]) {
        let claims = claimedProgramIndices(programIds: programIds, liveIds: liveIds)
        var persistedGroups: [[Int]] = []
        for liveGroup in groups(linkedWithNext: liveLinked) where liveGroup.count > 1 {
            let members = liveGroup.compactMap { claims[$0] }
            if members.count > 1 { persistedGroups.append(members) }
        }
        let groupedMembers = Set(persistedGroups.flatMap { $0 })
        var order: [Int] = []
        var emitted: Set<Int> = []
        for index in programIds.indices where !emitted.contains(index) {
            if let group = persistedGroups.first(where: { $0.contains(index) }) {
                order.append(contentsOf: group)
                emitted.formUnion(group)
            } else {
                order.append(index)
                emitted.insert(index)
            }
        }
        var linked = [Bool](repeating: false, count: order.count)
        for group in persistedGroups {
            guard let start = order.firstIndex(of: group[0]) else { continue }
            for position in start..<(start + group.count - 1) {
                linked[position] = true
            }
        }
        for position in order.indices where position + 1 < order.count && !linked[position] {
            let row = order[position]
            let next = order[position + 1]
            if next == row + 1,
               programLinked.indices.contains(row), programLinked[row],
               !groupedMembers.contains(row), !groupedMembers.contains(next) {
                linked[position] = true
            }
        }
        let groupPositions = persistedGroups.compactMap { group -> [Int]? in
            guard let start = order.firstIndex(of: group[0]) else { return nil }
            return Array(start..<(start + group.count))
        }
        return (order, linked, groupPositions)
    }

    /// Patch 505: links for the survivors of a removal.
    /// `keptIndices` lists the original indices that stay,
    /// in order. Two survivors stay linked only when they
    /// shared a group before AND no survivor from another
    /// group sits between them — so dropping a blank or
    /// day-only middle member re-links its group mates
    /// (A-B-C minus B stays A-C), while a survivor whose
    /// group mates all left never links forward into the
    /// next exercise (the phantom superset nobody made).
    static func relinkedAfterRemoval(
        linkedWithNext: [Bool], keptIndices: [Int]
    ) -> [Bool] {
        let allGroups = groups(linkedWithNext: linkedWithNext)
        var groupOf: [Int: Int] = [:]
        for (groupIndex, group) in allGroups.enumerated() {
            for index in group { groupOf[index] = groupIndex }
        }
        return keptIndices.indices.map { position in
            guard position + 1 < keptIndices.count,
                  let group = groupOf[keptIndices[position]],
                  allGroups[group].count > 1 else { return false }
            return groupOf[keptIndices[position + 1]] == group
        }
    }

    /// Patch 505: recorded-session links that mirror a
    /// plan grouping, without moving recorded order. A
    /// session row claims the first unclaimed plan row
    /// with the same exercise id (the preview's claiming
    /// rule); two neighbouring session rows link only
    /// when their claimed plan rows share a plan group.
    /// A session row with no plan claim keeps its stored
    /// link, and a claimed row never links into an
    /// unclaimed neighbour — grouping in the preview of
    /// a completed day now shows on that day instead of
    /// only landing in next week's plan, while recorded
    /// order and sets are untouched.
    static func sessionLinksMatchingPlan(
        planIds: [String], planLinked: [Bool],
        sessionIds: [String], sessionLinked: [Bool]
    ) -> [Bool] {
        let claims = claimedProgramIndices(
            programIds: planIds, liveIds: sessionIds)
        let planGroups = groups(linkedWithNext: planLinked)
        var groupOf: [Int: Int] = [:]
        for (groupIndex, group) in planGroups.enumerated() {
            for index in group { groupOf[index] = groupIndex }
        }
        return sessionIds.indices.map { index in
            guard index + 1 < sessionIds.count else { return false }
            guard let claim = claims[index] else {
                return sessionLinked.indices.contains(index)
                    ? sessionLinked[index] : false
            }
            guard let nextClaim = claims[index + 1],
                  let group = groupOf[claim],
                  planGroups[group].count > 1 else { return false }
            return groupOf[nextClaim] == group
        }
    }

    /// Patch 505: whether a program day is the day a live
    /// or recorded workout came from. The name guard
    /// (Patch 385) keeps a one-off workout from writing
    /// into the repeating day, but a day-only name
    /// override renames the plan for one date while its
    /// exercises still come from that weekday's template
    /// — the name then never matches and superset
    /// grouping silently never saved for future sessions.
    /// When the caller knows the originating weekday
    /// (the template was built from that day's plan),
    /// the weekday alone identifies the day; without it
    /// the name must still match.
    static func programDayMatches(
        dayWeekday: Int, dayName: String, isRest: Bool,
        workoutName: String, originatingWeekday: Int?
    ) -> Bool {
        guard !isRest else { return false }
        if let originatingWeekday {
            return dayWeekday == originatingWeekday
        }
        return dayName == workoutName
            || (dayName.isEmpty && workoutName == "Workout")
    }

    /// Patch 543: a reorder draft over a VISIBLE SUBSET
    /// of a list, expanded to a full-list permutation.
    /// Preview shows recorded rows and plan-only rows as
    /// one list but they reorder in their own lists (the
    /// Patch 269 boundary), and tombstoned plan rows are
    /// hidden — the draft only contains the rows on
    /// screen. `visibleOrder` lists the visible rows'
    /// ORIGINAL indices in their new order; `visibleLinked`
    /// is parallel to it. Hidden rows keep their slots.
    /// Links: a visible pair stays linked only when the
    /// draft links them AND they land consecutive in the
    /// full order (a hidden row between them breaks the
    /// link rather than grouping through it); two hidden
    /// neighbours keep their original link. Nil when the
    /// draft is not a permutation of distinct in-range
    /// indices, so callers can skip the save.
    static func permutedVisible(
        fullLinked: [Bool], visibleOrder: [Int], visibleLinked: [Bool]
    ) -> (order: [Int], linked: [Bool])? {
        guard visibleOrder.count == visibleLinked.count,
              Set(visibleOrder).count == visibleOrder.count,
              visibleOrder.allSatisfy({ fullLinked.indices.contains($0) })
        else { return nil }
        let visible = Set(visibleOrder)
        var order = Array(fullLinked.indices)
        let slots = fullLinked.indices.filter { visible.contains($0) }
        for (position, slot) in slots.enumerated() {
            order[slot] = visibleOrder[position]
        }
        var draftLink: [Int: Bool] = [:]
        for position in visibleOrder.indices {
            draftLink[visibleOrder[position]] = visibleLinked[position]
        }
        let linked = order.indices.map { position -> Bool in
            guard position + 1 < order.count else { return false }
            let row = order[position]
            let next = order[position + 1]
            if visible.contains(row) {
                // Draft link counts only into the next
                // visible row landing right beside it.
                guard draftLink[row] == true,
                      let draftPosition = visibleOrder.firstIndex(of: row),
                      draftPosition + 1 < visibleOrder.count
                else { return false }
                return visibleOrder[draftPosition + 1] == next
            }
            // Hidden row: keep its original link only into
            // a hidden neighbour it was linked to before.
            return !visible.contains(next)
                && fullLinked.indices.contains(row) && fullLinked[row]
                && next == row + 1
        }
        return (order, linked)
    }

    /// Patch 548: whether a reorder result is safe to
    /// apply to a list of `count` rows — `order` is a
    /// permutation of every index exactly once and
    /// `linked` is parallel to it. The Patch 543 call
    /// sites (live, plan, recorded session) guard on
    /// this before indexing rows by the draft order, so
    /// a stale draft can never drop, duplicate, or
    /// address a row that no longer exists.
    static func isValid(order: [Int], linked: [Bool], count: Int) -> Bool {
        order.count == count
            && linked.count == count
            && Set(order) == Set(0..<count)
    }

    /// Patch 650: set counts a fresh live template seeds.
    /// A superset is rounds: every member of a linked group
    /// seeds the group's round count (the max member count),
    /// the same rule live grouping pads to (Patch 248) and
    /// the preview's "N SETS • SUPERSET" label already
    /// shows. Seeding each member's own stored count made
    /// a stored 2-vs-3 group read 3/3 in Preview but open
    /// ragged live (1A, 1B, 2A, 2B, 3B — no 3A). Singles
    /// keep their own count; recorded sessions are never
    /// passed through here, so performed ragged history
    /// stays as performed.
    static func equalizedSupersetSetCounts(
        linkedWithNext: [Bool], setCounts: [Int]
    ) -> [Int] {
        var result = setCounts
        for group in groups(linkedWithNext: linkedWithNext) where group.count > 1 {
            let rounds = group.map { setCounts.indices.contains($0) ? setCounts[$0] : 0 }.max() ?? 0
            for index in group where result.indices.contains(index) {
                result[index] = max(result[index], rounds)
            }
        }
        return result
    }

    /// Patch 674: set counts a fresh workout seeds, with
    /// the mesocycle cuts applied to ROUNDS. Order is
    /// load-bearing: equalize a superset to its round
    /// count FIRST (Patch 650), then cut the rounds —
    /// deload sets % of the rounds, then the readiness
    /// −1. Cutting each member first and equalizing
    /// after read as a gain for the shorter member
    /// (stored A2/B4 at 67% deload: A cut to 1, B cut
    /// to 3, equalize back up to 3/3 — A "gained" a set
    /// in a deload week). Equalized first, the same
    /// group is 4 rounds cut to 3/3: a cut from the
    /// rounds a normal week seeds, never a gain.
    /// Singles are their own round count, so the same
    /// cuts land on them unchanged. Every fresh-seed
    /// surface (program day, Preview label, accessory
    /// routine, repeat, second workout) reads this one
    /// rule, so what Preview promises is what Start
    /// seeds. Minimum 1 set throughout; stored rows are
    /// never rewritten by seeding.
    static func seededSetCounts(
        linkedWithNext: [Bool], setCounts: [Int],
        deloadSetsPct: Double?, readinessCut: Bool
    ) -> [Int] {
        let rounds = equalizedSupersetSetCounts(
            linkedWithNext: linkedWithNext,
            setCounts: setCounts.map { max(1, $0) })
        return rounds.map { count in
            var seeded = count
            if let deloadSetsPct {
                seeded = max(1, Int((Double(seeded) * deloadSetsPct).rounded()))
            }
            if readinessCut {
                seeded = max(1, seeded - 1)
            }
            return seeded
        }
    }

    /// Patch 674: which exercises gain a set when "Add a
    /// set" is tapped on the exercise at `index` — every
    /// member of its superset group (one full round,
    /// matching the shared "+ Add Set" foot), or just
    /// itself when it is a single. The kebab used to
    /// append to the tapped member only, leaving the
    /// group ragged (3A with no 3B). Empty when `index`
    /// is out of range.
    static func addSetTargetIndices(
        linkedWithNext: [Bool], at index: Int
    ) -> [Int] {
        guard linkedWithNext.indices.contains(index) else { return [] }
        return groups(linkedWithNext: linkedWithNext)
            .first { $0.contains(index) } ?? [index]
    }

    /// Patch 674: which members lose a set when the
    /// round at `position` is deleted — the members
    /// that actually hold a set there (a ragged tail
    /// round belongs to its holder alone). Nil when no
    /// member holds that position, or when deleting
    /// would leave a holder with no sets at all (the
    /// last-set protection the swipe already had).
    static func roundDeleteTargetIndices(
        memberIndices: [Int], setCounts: [Int], position: Int
    ) -> [Int]? {
        let affected = memberIndices.filter {
            setCounts.indices.contains($0) && position >= 0
                && position < setCounts[$0]
        }
        guard !affected.isEmpty,
              affected.allSatisfy({ setCounts[$0] > 1 })
        else { return nil }
        return affected
    }

    /// Patch 653: program set counts after a live workout
    /// answered "Future sessions too". The live change is
    /// measured against the SEEDED baseline, not the stored
    /// program count, so a deload/readiness cut never asks
    /// and never rewrites: program 3 seeds 2 on deload,
    /// deleting one more to 1 offers program 3 -> 2 (net
    /// -1), not 3 -> 1. Add-then-delete back to the seeded
    /// count is net zero. Occurrence matching (nth live
    /// row of an exercise -> nth baseline/program row)
    /// keeps duplicates apart. An exercise with no baseline
    /// row (added or swapped in live) keeps its live count.
    /// Superset members equalize to the round count, so a
    /// deleted round lands on every member.
    static func futureSetCounts(
        baselineIds: [String], baselineCounts: [Int],
        liveIds: [String], liveCounts: [Int],
        programIds: [String], programCounts: [Int],
        linkedWithNext: [Bool]
    ) -> [Int] {
        func occurrenceCounts(_ ids: [String], _ counts: [Int]) -> [String: [Int]] {
            var map: [String: [Int]] = [:]
            for (index, id) in ids.enumerated() {
                map[id, default: []].append(counts.indices.contains(index) ? counts[index] : 1)
            }
            return map
        }
        let baseline = occurrenceCounts(baselineIds, baselineCounts)
        let program = occurrenceCounts(programIds, programCounts)
        var seen: [String: Int] = [:]
        let desired: [Int] = liveIds.enumerated().map { index, id in
            let occurrence = seen[id, default: 0]
            seen[id] = occurrence + 1
            let live = liveCounts.indices.contains(index) ? liveCounts[index] : 1
            guard let base = baseline[id], base.indices.contains(occurrence),
                  let stored = program[id], stored.indices.contains(occurrence)
            else { return max(1, live) }
            return max(1, stored[occurrence] + (live - base[occurrence]))
        }
        return equalizedSupersetSetCounts(
            linkedWithNext: linkedWithNext, setCounts: desired)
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
