import SwiftUI
import SwiftData
import UIKit // Patch 269: drag-lift haptic

/// Workout preview (Patch 68) — the native counterpart of the
/// reference workout-detail sheet (`woSheet`: v.126
/// `openWorkout` / `renderWoBody`, L36691–36760). The ONLY
/// surface that shows the day-level Target Muscles percentage
/// rows (user decision, Nov 30, 2026): never on schedule
/// cards, never during the live workout.
///
/// Layout/composition follow the user's preview screenshots;
/// every MEASUREMENT comes from the v.126 code via the
/// Platón tokens (16px scale, Liquid Glass). Where the
/// screenshots and the code disagree, the code wins — the
/// conflicts are flagged in the Patch 68 fix log.
///
/// Pushed page on the tab's single NavigationStack (the
/// pushed-page architecture): the custom `.wo-head` header
/// replaces the system bar (toolbar hidden), and the
/// exercise-detail destination pushes from here. The plan is
/// re-derived by the parent on every evaluation, so
/// day-editor saves refresh this view (no stale snapshots).
struct WorkoutPreviewView: View {
    var plan: WeekDayPlan
    var session: WorkoutSession?
    var onStart: () -> Void
    var onEdit: () -> Void
    var onOpenLibrary: () -> Void
    /// Patch 99.6: plan-row menu actions (the kebab menu).
    /// Each takes the index into `plan.exercises`; the parent
    /// mutates `weekPlans` and persists, so the preview
    /// re-derives. Nil everywhere except the tab root.
    var onRemovePlanExercise: ((Int) -> Void)? = nil
    var onSwapPlanExercise: ((Int, ExerciseEntry) -> Void)? = nil
    var onEditPlanSets: ((Int, Int, Int, Int) -> Void)? = nil
    var onGroupPlanSuperset: ((Int, Int) -> Void)? = nil
    var onUngroupPlanExercise: ((Int) -> Void)? = nil
    /// Patch 99.10: session-row menu actions — for recorded
    /// exercises with no plan match (added live, or the
    /// plan changed since). Each takes the index into
    /// `session.exercises`; the parent mutates the recorded
    /// session and persists, so the preview re-derives.
    /// Nil everywhere except the tab root.
    var onRemoveSessionExercise: ((Int) -> Void)? = nil
    var onSwapSessionExercise: ((Int, ExerciseEntry) -> Void)? = nil
    var onEditSessionSets: ((Int, Int, Int) -> Void)? = nil
    var onGroupSessionSuperset: ((Int, Int) -> Void)? = nil
    var onUngroupSessionExercise: ((Int) -> Void)? = nil
    /// Patch 99.11: the `+` add-to-day action. Takes the
    /// picked library entry; the parent appends it to the
    /// day only (the recorded session, or a day-only plan
    /// row) — never the repeating template. Nil everywhere
    /// except the tab root.
    var onAddDayExercise: ((ExerciseEntry) -> Void)? = nil
    /// Patch 269/543: accessibility move up/down. Plan
    /// rows reorder the day's plan (template + day-only
    /// positions persist); recorded rows reorder the
    /// recorded session. Each takes (index, direction) in
    /// its own list's indices. Nil everywhere except the
    /// tab root, like the menu actions above.
    var onStepPlanExercise: ((Int, Int) -> Bool)? = nil
    var onStepSessionExercise: ((Int, Int) -> Bool)? = nil
    /// Patch 543/553: commit a hold-drag release as a
    /// full-list permutation + links, through the same
    /// checked save paths as the Patch 269 moves. False
    /// slides the card back home (save failed, already
    /// said plainly).
    var onCommitPlanReorder: (([Int], [Bool]) -> Bool)? = nil
    var onCommitSessionReorder: (([Int], [Bool]) -> Bool)? = nil

    @Environment(\.dismiss) private var dismiss
    /// Patch 206 (F175): the day's outside activities, read
    /// here so the preview's Complete predicate matches the
    /// schedule card's (Patch 205) without a new parent input.
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    /// Patch 283 (QA W51): equipment tags for the warmup
    /// planner (band work only when a band is on record).
    @Query private var profiles: [Profile]
    /// Patch 674: the readiness Apply day (Patch 275's
    /// key), so Preview can promise the seeded count
    /// Start will actually open with.
    @AppStorage("platon.fatigue.readinessAppliedDay") private var readinessAppliedDay = ""
    @State private var detailEntry: ExerciseEntry?
    @State private var showWarmup = false
    /// Patch 99.11: the `+` picker sheet — the exercise
    /// list directly, skipping the day editor (and its
    /// name field) entirely.
    @State private var showDayPicker = false
    /// Patch 99.6: kebab-menu destinations, holding the index
    /// into `plan.exercises` (never a row id — rows are
    /// re-derived every evaluation).
    @State private var swapPlanIndex: Int?
    @State private var editPlanIndex: Int?
    @State private var supersetSourcePlan: PreviewSupersetSource?
    @State private var removePlanIndex: Int?
    /// Patch 99.10: kebab-menu destinations for session
    /// rows, mirroring the plan destinations above.
    @State private var swapSessionIndex: Int?
    @State private var editSessionIndex: Int?
    @State private var supersetSourceSession: PreviewSupersetSource?
    @State private var removeSessionIndex: Int?
    /// Patch 553: simple hold-and-drag — hold a group
    /// card, drag it within its recorded/plan segment,
    /// let go and it commits. No mode, no Done, no page.
    /// True only while a card is lifted (scroll freeze).
    @State private var reorderDragging = false
    /// Patch 295: row tap whose exercise no longer resolves
    /// (deleted custom) — say so instead of a silent no-op.
    @State private var showMissingEntry = false
    /// Patch 659: reveal + ring the just-added exercise
    /// once the `+` picker sheet has dismissed (see
    /// `PlatonNewRowReveal` in Design.swift). The parent
    /// creates the new row, so this view cannot know its
    /// instance id at pick time: it snapshots the row ids
    /// on screen and the picked library id, then diffs in
    /// `onDismiss` — the row that was not there before,
    /// with that exercise, is the new one. Instance-exact
    /// even if the same exercise somehow already listed.
    @StateObject private var newRowReveal = PlatonNewRowReveal()
    @State private var revealScrollProxy: ScrollViewProxy?
    @State private var pendingRevealExerciseId: String?
    @State private var pendingRevealName: String?
    @State private var pendingRevealRowIDs: Set<UUID> = []

    /// Patch 206 (F147): typed destination bindings,
    /// hoisted out of `body` so the Release compiler
    /// type-checks each once instead of solving the inline
    /// `Binding(get:set:)` jointly with the destination.
    private var detailBinding: Binding<Bool> {
        Binding(get: { detailEntry != nil }, set: { if !$0 { detailEntry = nil } })
    }

    private var swapPlanBinding: Binding<Bool> {
        Binding(get: { swapPlanIndex != nil }, set: { if !$0 { swapPlanIndex = nil } })
    }

    private var swapSessionBinding: Binding<Bool> {
        Binding(get: { swapSessionIndex != nil }, set: { if !$0 { swapSessionIndex = nil } })
    }

    private var editPlanBinding: Binding<Bool> {
        Binding(get: { editPlanIndex != nil }, set: { if !$0 { editPlanIndex = nil } })
    }

    private var editSessionBinding: Binding<Bool> {
        Binding(get: { editSessionIndex != nil }, set: { if !$0 { editSessionIndex = nil } })
    }

    // MARK: - Derived data

    /// Patch 206 (F175): completed matches the schedule
    /// card's Patch 205 predicate exactly — a recorded
    /// session holding exercises, OR a Full workout logged
    /// as an outside activity that day. An empty session
    /// alone is not a completed workout, and no other
    /// activity kind completes the day.
    private var hasRecordedExercises: Bool { session.map { !$0.exercises.isEmpty } ?? false }

    private var hasOutsideFullWorkout: Bool {
        activities.contains { $0.date.isSameDay(as: plan.date) && $0.kind == .fullWorkout }
    }

    private var isCompleted: Bool { hasRecordedExercises || hasOutsideFullWorkout }

    /// Completed only by the outside log: there is no
    /// recorded session to review, so the footer must not
    /// start a fresh workout on top of the outside log.
    private var isOutsideOnlyCompleted: Bool { hasOutsideFullWorkout && !hasRecordedExercises }

    private var displayName: String {
        // Patch 479 (Michael's Dec 23 video): Wednesday's card
        // read "Push" with Push exercises inside, but the
        // preview titled it "Lower A (Lower, Back, Abs)" — an
        // empty session left on that date from an earlier
        // schedule carried its old name, and it won over the
        // plan. Only a session that actually recorded
        // exercises names the preview (a completed day keeps
        // its recorded name); an empty session is not a
        // workout and never overrides the scheduled plan —
        // the same rule the schedule card and Start already
        // follow.
        let recordedName = hasRecordedExercises ? (session?.workoutName ?? "") : ""
        let name = recordedName.isEmpty ? plan.workoutName : recordedName
        return name.isEmpty ? "Workout" : name
    }

    /// `woEyebrowFor` (v.126 L36700–36705): today's / tomorrow's /
    /// completed-with-date / plain date. Rest days bypass the
    /// helper and read the plain date string (unreachable here:
    /// the preview never opens for a rest day, but the branch
    /// is kept for parity).
    private var eyebrowText: String {
        let calendar = Calendar.current
        let dateStr = "\(plan.date.formatted(.dateTime.weekday(.abbreviated))), \(plan.date.formatted(.dateTime.month(.abbreviated).day()))"
        if plan.isRest { return dateStr }
        // Patch 206 (F175): a completed day reads Completed
        // even when it is today, matching the card's
        // Complete label (was: "Today's Workout" hid it).
        if isCompleted { return "Completed · \(dateStr)" }
        if calendar.isDateInToday(plan.date) { return "Today's Workout" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()),
           calendar.isDate(plan.date, inSameDayAs: tomorrow) {
            return "Tomorrow's Workout"
        }
        return dateStr
    }

    /// Exercise ids the Target Muscles shares + the warmup check
    /// resolve from: the PROGRAM items only (Patch 84, W-27).
    /// The reference `renderWoBody` (v.126 L36723–36726) uses
    /// `wkItemsStore(d)` program items, and the heading/rows
    /// render only when program items exist — so the preview
    /// must not describe a recorded session when the program
    /// is empty, even if a session exists. The session-first
    /// preference is removed; the counting math in
    /// `dayTargetMuscleShares` is untouched (user-delegated
    /// rule, deliberately different from `wkTargetsFor`,
    /// L36396–36408). Chip name casing (raw vs `.capitalized`)
    /// lives in `DayTargetMuscleChip` (`WorkoutView.swift:5155`)
    /// — another worker's file, not changed here.
    /// Patch 206 (F151): plan ids tombstoned on this day's
    /// session (removed/swapped away in Preview or Review)
    /// that no recorded row still claims. A recorded row
    /// always wins: a re-added exercise is not suppressed.
    private var tombstonedPlanIds: Set<String> {
        guard let session else { return [] }
        return Set(session.removedExerciseIds)
            .subtracting(session.exercises.map(\.exerciseId))
    }

    private var sourceExerciseIds: [String] {
        plan.exercises.map(\.exerciseId).filter { !tombstonedPlanIds.contains($0) }
    }

    /// Patch 206 (F151): tombstone one recorded exercise id
    /// on the session (the Patch 204 design), so the plan
    /// row cannot reappear in this preview or in the Review
    /// seed. Written on the session object before the
    /// parent callback mutates + saves it, so both writes
    /// land in the parent's one save. The template is never
    /// touched.
    private func tombstoneSessionExercise(at index: Int) {
        guard let session, session.exercises.indices.contains(index) else { return }
        let exerciseId = session.exercises[index].exerciseId
        if !session.removedExerciseIds.contains(exerciseId) {
            session.removedExerciseIds = session.removedExerciseIds + [exerciseId]
        }
    }

    private var targets: [(name: String, percent: Int, exerciseId: String)] {
        dayTargetMuscleShares(exerciseIds: sourceExerciseIds)
    }

    /// Patch 674: the set counts Start will seed for
    /// this plan, parallel to `plan.exercises` —
    /// supersets equalized to rounds first, then the
    /// deload sets % (judged on the plan's date) and
    /// today's applied readiness −1 cut the rounds,
    /// the same rule `templateExercises` seeds with
    /// (`ExerciseReorder.seededSetCounts`). Preview
    /// used to label the stored program count, so a
    /// deload day promised 4 sets and opened with 3.
    /// Recorded rows never read this — history stays
    /// as performed — and neither does the Edit-sets
    /// sheet, which edits the stored program count.
    private var seededPlanSetCounts: [Int] {
        let profile = profiles.first
        let deloadSetsPct: Double? = {
            guard let profile, profile.mesocycleEnabled,
                  let start = profile.mesocycleStartDate,
                  phase(startDate: start, today: plan.date, hardWeeks: profile.mesocycleHardWeeks, deloadWeeks: profile.mesocycleDeloadWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) == .deload
            else { return nil }
            return profile.mesocyclePercentages(on: plan.date).deloadSetsPct
        }()
        // Patch 677: readiness never leaks while the
        // mesocycle is off/paused or not yet started.
        let readinessCut = Calendar.current.isDateInToday(plan.date)
            && mesocycleReadinessCutApplies(
                enabled: profile?.mesocycleEnabled ?? false,
                startDate: profile?.mesocycleStartDate,
                today: Date(),
                hardWeeks: profile?.mesocycleHardWeeks ?? 0,
                deloadWeeks: profile?.mesocycleDeloadWeeks ?? 1,
                extraDeloadWeeks: max(0, profile?.mesocycleDeloadExtensionWeeks ?? 0),
                appliedDayKey: readinessAppliedDay)
        return ExerciseReorder.seededSetCounts(
            linkedWithNext: plan.exercises.map(\.isSupersetWithNext),
            setCounts: plan.exercises.map(\.sets),
            deloadSetsPct: deloadSetsPct,
            readinessCut: readinessCut)
    }

    /// One preview row: the day's exercises as the reference
    /// `renderWoBody` lists them. Program rows carry the
    /// prescribed sets + rep range; session rows carry the
    /// recorded set count + the performed rep spread (the
    /// session stores no prescribed range — flagged).
    private var rows: [PreviewRow] {
        if let session, !session.exercises.isEmpty {
            // Patch 99.9: a recorded row maps to the plan
            // exercise with the same id (first unclaimed match,
            // in order), so the kebab menu works on finished
            // workouts too — the menu edits the day's PLAN
            // (the template for next time); the recorded rows
            // stay as history. Patch 99.10: a recorded
            // exercise with no plan match (added live, plan
            // since changed) keeps planIndex nil but carries
            // its session index, so the menu opens and edits
            // the RECORDED row itself instead. Patch 147
            // (F91): plan exercises no recorded row claimed —
            // the day editor writes the repeating template, so
            // an exercise added there to a completed day lands
            // in `plan` only — are appended after the recorded
            // rows as plan rows (prescribed sets + rep range,
            // plan kebab), in plan order. Without them the
            // session-first list hid the day-editor addition
            // entirely, while the preview `+` path (which
            // appends to the session) stayed visible. Recorded
            // order is untouched; a plan exercise whose id a
            // recorded row already claimed is not duplicated.
            var claimedPlanIndices: Set<Int> = []
            let sessionRows = session.exercises.enumerated().map { sessionIndex, logged in
                let planIndex = plan.exercises.indices.first { index in
                    !claimedPlanIndices.contains(index) && plan.exercises[index].exerciseId == logged.exerciseId
                }
                if let planIndex { claimedPlanIndices.insert(planIndex) }
                let recorded = logged.sets.map(\.reps).filter { $0 > 0 }
                return PreviewRow(
                    id: logged.id,
                    exerciseId: logged.exerciseId,
                    name: logged.exerciseName,
                    sets: logged.sets.count,
                    repLower: recorded.min(),
                    repUpper: recorded.max(),
                    isSupersetWithNext: logged.isSupersetWithNext,
                    planIndex: planIndex,
                    sessionIndex: sessionIndex
                )
            }
            // Patch 206 (F151): tombstoned plan rows stay
            // removed (see `tombstonedPlanIds`).
            let planOnlyRows = plan.exercises.enumerated().filter { !claimedPlanIndices.contains($0.offset) && !tombstonedPlanIds.contains($0.element.exerciseId) }.map { index, programExercise in
                PreviewRow(
                    id: programExercise.id,
                    exerciseId: programExercise.exerciseId,
                    name: ExerciseLibrary.entry(forId: programExercise.exerciseId)?.name ?? programExercise.exerciseId,
                    sets: programExercise.sets,
                    repLower: programExercise.repRangeLower,
                    repUpper: programExercise.repRangeUpper,
                    isSupersetWithNext: programExercise.isSupersetWithNext,
                    planIndex: index,
                    sessionIndex: nil
                )
            }
            return sessionRows + planOnlyRows
        }
        // Patch 206 (F151): even when the session emptied,
        // tombstoned plan rows do not come back as the
        // fallback list.
        // Patch 674: the startable preview labels the
        // SEEDED count (rounds, then deload/readiness
        // cuts) — what Start opens with — not the
        // stored program count.
        let seededCounts = seededPlanSetCounts
        return plan.exercises.enumerated().filter { !tombstonedPlanIds.contains($0.element.exerciseId) }.map { index, programExercise in
            PreviewRow(
                id: programExercise.id,
                exerciseId: programExercise.exerciseId,
                name: ExerciseLibrary.entry(forId: programExercise.exerciseId)?.name ?? programExercise.exerciseId,
                sets: seededCounts.indices.contains(index) ? seededCounts[index] : programExercise.sets,
                repLower: programExercise.repRangeLower,
                repUpper: programExercise.repRangeUpper,
                isSupersetWithNext: programExercise.isSupersetWithNext,
                planIndex: index,
                sessionIndex: nil
            )
        }
    }

    /// Whether the plan exercise at `index` sits in a superset
    /// group (Patch 99.6): it links forward, or the previous
    /// exercise links into it — the live view's
    /// `isInSupersetGroup`, over program flags.
    private func isPlanInSupersetGroup(_ index: Int) -> Bool {
        guard plan.exercises.indices.contains(index) else { return false }
        if plan.exercises[index].isSupersetWithNext { return true }
        return index > 0 && plan.exercises[index - 1].isSupersetWithNext
    }

    /// Patch 99.10: the session twin of
    /// `isPlanInSupersetGroup` — over the recorded
    /// exercises' forward links.
    private func isSessionInSupersetGroup(_ index: Int) -> Bool {
        guard let session, session.exercises.indices.contains(index) else { return false }
        if session.exercises[index].isSupersetWithNext { return true }
        return index > 0 && session.exercises[index - 1].isSupersetWithNext
    }

    /// Patch 269: which list a row reorders in, as a drag
    /// key. Recorded rows reorder the recorded session (the
    /// order on screen); every other row reorders the plan.
    /// A finished day's plan-only rows (added to the plan
    /// after recording) therefore move within the plan, and
    /// a drop across the recorded/plan boundary is rejected
    /// — neither list alone can represent that interleaving,
    /// so the row snaps back instead of landing somewhere
    /// the screen cannot show.
    private func reorderKey(for row: PreviewRow) -> String? {
        if hasRecordedExercises, let sessionIndex = row.sessionIndex {
            return "session:\(sessionIndex)"
        }
        if let planIndex = row.planIndex {
            return "plan:\(planIndex)"
        }
        return nil
    }

    // MARK: - Patch 543 exercise reorder (both ways in)

    /// Which list a reorder draft covers, with its visible
    /// rows' original indices. Recorded rows reorder the
    /// recorded session; plan rows reorder the plan —
    /// on a completed day only the plan-only rows are in
    /// the plan draft, so a draft never crosses the
    /// recorded/plan boundary (Patch 269's rule).
    private func reorderList(isSession: Bool) -> PreviewReorderList? {
        if isSession {
            guard let session, session.exercises.count > 1,
                  onCommitSessionReorder != nil else { return nil }
            return PreviewReorderList(
                isSession: true,
                visibleIndices: Array(session.exercises.indices))
        }
        guard onCommitPlanReorder != nil else { return nil }
        let visibleIndices: [Int]
        if hasRecordedExercises {
            visibleIndices = rows.filter { $0.sessionIndex == nil }
                .compactMap(\.planIndex)
        } else {
            visibleIndices = plan.exercises.indices.filter {
                !tombstonedPlanIds.contains(plan.exercises[$0].exerciseId)
            }
        }
        guard visibleIndices.count > 1 else { return nil }
        return PreviewReorderList(
            isSession: false,
            visibleIndices: visibleIndices)
    }

    private func reorderLinked(for list: PreviewReorderList) -> [Bool] {
        // Patch 543: a draft link only exists where the
        // two visible neighbours were consecutive AND
        // linked in the full list — copying flags would
        // invent a superset across a hidden row (plan
        // [A+, B-claimed, C] must not become A+C).
        list.visibleIndices.indices.map { position in
            guard position + 1 < list.visibleIndices.count,
                  list.visibleIndices[position] + 1
                    == list.visibleIndices[position + 1]
            else { return false }
            let index = list.visibleIndices[position]
            if list.isSession {
                guard let session,
                      session.exercises.indices.contains(index)
                else { return false }
                return session.exercises[index].isSupersetWithNext
            }
            return plan.exercises.indices.contains(index)
                ? plan.exercises[index].isSupersetWithNext : false
        }
    }

    /// Commit a draft: expand the visible-subset order to
    /// a full-list permutation and save through the
    /// parent's checked path. An unchanged draft commits
    /// nothing.
    private func commitReorder(
        list: PreviewReorderList, order: [Int], linked: [Bool]
    ) -> Bool {
        guard order.count == list.visibleIndices.count,
              linked.count == list.visibleIndices.count else { return false }
        let visibleOrder = order.map { list.visibleIndices[$0] }
        if visibleOrder == list.visibleIndices,
           linked == reorderLinked(for: list) {
            return true
        }
        if list.isSession {
            guard let session,
                  let full = ExerciseReorder.permutedVisible(
                    fullLinked: session.exercises.map(\.isSupersetWithNext),
                    visibleOrder: visibleOrder, visibleLinked: linked)
            else { return false }
            return onCommitSessionReorder?(full.order, full.linked) ?? false
        }
        guard let full = ExerciseReorder.permutedVisible(
            fullLinked: plan.exercises.map(\.isSupersetWithNext),
            visibleOrder: visibleOrder, visibleLinked: linked)
        else { return false }
        return onCommitPlanReorder?(full.order, full.linked) ?? false
    }

    /// Patch 553: one draggable unit — a group card
    /// inside one segment (recorded or plan). A group
    /// never crosses the segment boundary.
    private struct PreviewGroupUnit: Identifiable {
        var id: UUID
        var rows: [PreviewRow]
        var name: String { rows.first?.name ?? "Exercise" }
    }

    private func groupUnits(isSessionSegment: Bool) -> [PreviewGroupUnit] {
        let segmentRows = rows.filter { row in
            hasRecordedExercises
                ? (row.sessionIndex != nil) == isSessionSegment
                : !isSessionSegment
        }
        var groups: [[PreviewRow]] = []
        var current: [PreviewRow] = []
        for row in segmentRows {
            current.append(row)
            if !row.isSupersetWithNext {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups.compactMap { group in
            guard let first = group.first else { return nil }
            return PreviewGroupUnit(id: first.id, rows: group)
        }
    }

    /// Release commits the unit move through the one
    /// `ExerciseReorder` rule over the segment's visible
    /// rows, then the existing checked save path.
    private func commitPreviewHoldDrag(
        isSessionSegment: Bool, fromUnit: Int, toUnit: Int
    ) -> Bool {
        guard let list = reorderList(isSession: isSessionSegment) else { return false }
        let units = groupUnits(isSessionSegment: isSessionSegment)
        guard units.indices.contains(fromUnit),
              units.indices.contains(toUnit), fromUnit != toUnit
        else { return false }
        func position(of row: PreviewRow) -> Int? {
            let index = isSessionSegment ? row.sessionIndex : row.planIndex
            guard let index else { return nil }
            return list.visibleIndices.firstIndex(of: index)
        }
        guard let fromRow = units[fromUnit].rows.first,
              let from = position(of: fromRow),
              let toRow = toUnit > fromUnit
                ? units[toUnit].rows.last
                : units[toUnit].rows.first,
              let to = position(of: toRow),
              let result = ExerciseReorder.moved(
                linkedWithNext: reorderLinked(for: list),
                from: from, to: to, after: toUnit > fromUnit)
        else { return false }
        return commitReorder(list: list, order: result.order, linked: result.linked)
    }

    @ViewBuilder
    private func previewSegmentList(isSessionSegment: Bool) -> some View {
        let units = groupUnits(isSessionSegment: isSessionSegment)
        if !units.isEmpty {
            HoldDragReorderList(
                items: units,
                spacing: PlatonLayout.gapRow,
                isEnabled: reorderList(isSession: isSessionSegment) != nil,
                accessibilityName: { $0.name },
                onDraggingChanged: { dragging in
                    reorderDragging = dragging
                    if dragging {
                        ExerciseReorderTip().invalidate(reason: .actionPerformed)
                    }
                },
                onCommit: { from, to, _ in
                    commitPreviewHoldDrag(
                        isSessionSegment: isSessionSegment,
                        fromUnit: from, toUnit: to)
                }
            ) { unit, _, _ in
                groupCard(unit.rows)
            }
        }
    }

    /// Patch 269: accessibility move up/down for one row,
    /// in the row's own list.
    private func stepReorder(row: PreviewRow, direction: Int) {
        guard let key = reorderKey(for: row) else { return }
        let parts = key.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let index = Int(parts[1]) else { return }
        let moved: Bool
        if parts[0] == "session" {
            moved = onStepSessionExercise?(index, direction) ?? false
        } else {
            moved = onStepPlanExercise?(index, direction) ?? false
        }
        // Patch 571 (#20): announce the landing position
        // within the row's own segment (recorded or plan),
        // computed with the same stepped rule the parent
        // applied; a refused/end step says it stayed.
        let segmentRows = rows.filter { candidate in
            hasRecordedExercises
                ? (candidate.sessionIndex != nil) == (parts[0] == "session")
                : parts[0] != "session"
        }
        if let segmentIndex = segmentRows.firstIndex(where: { $0.id == row.id }) {
            var position = segmentIndex
            if moved,
               let result = ExerciseReorder.stepped(
                   linkedWithNext: segmentRows.map(\.isSupersetWithNext),
                   index: segmentIndex, direction: direction),
               let landed = result.order.firstIndex(of: segmentIndex) {
                position = landed
            }
            PlatonFeedback.announceReorder(
                name: row.name, position: position + 1,
                count: segmentRows.count, moved: moved)
        }
    }

    private var countText: String {
        rows.count == 1 ? "1 exercise" : "\(rows.count) exercises"
    }

    /// The reference sets one label, always "Start workout"
    /// (v.126 L36712; no done-day variant exists). The
    /// completed-day "View workout" label follows the user's
    /// preview screenshot instead — flagged.
    private var ctaLabel: String {
        isCompleted ? "View workout" : "Start workout"
    }

    // MARK: - Warmup (Patch 283, QA W51)

    /// Rows + duration from the shared `WarmupPlanner`
    /// (ProgramViews.swift): focus from the day's muscles,
    /// band work only on band evidence, duration summed
    /// from the items. Fed the rows on screen (recorded
    /// exercises first on a completed day), not the plan
    /// alone, so the warmup describes the workout shown.
    private var warmupPlan: WarmupPlan {
        WarmupPlanner.plan(exerciseIds: rows.map(\.exerciseId),
                           workoutName: displayName,
                           equipmentProfileTags: profiles.first?.equipmentProfileTags ?? "")
    }

    // MARK: - Body

    var body: some View {
        // Patch 659: the reader only lends its proxy to
        // the reveal (captured below); layout unchanged.
        ScrollViewReader { proxy in
        VStack(spacing: 0) {
            // Patch 402 (ghost scroll): the header is pinned
            // ABOVE the ScrollView, like every pushed page's
            // chrome bar. Inside the scroll it rode up under
            // the status bar / Dynamic Island while scrolling
            // (Dec 21 video: "Pull A (Back, Shoulder &
            // Biceps)" doubled over the clock) — the scroll
            // viewport extends into the top safe area when it
            // is the page's first view. Pinned, the rows clip
            // below the header and the back circle stays
            // reachable. Rest layout is unchanged: same top
            // and side margins, targets keep their own top
            // padding inside the scroll.
            headerView
                .padding(.top, PlatonLayout.margin)
                .padding(.horizontal, PlatonLayout.margin)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !targets.isEmpty {
                        DayTargetMusclesRow(targets: targets)
                    }
                    countRow
                    if rows.isEmpty {
                        emptyNote
                    } else {
                        // Patch 553: real group cards, hold
                        // and drag within their segment.
                        VStack(spacing: PlatonLayout.gapRow) {
                            previewSegmentList(isSessionSegment: true)
                            previewSegmentList(isSessionSegment: false)
                        }
                    }
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
            }
            footerView
        }
        .onAppear { revealScrollProxy = proxy }
        }
        .background(PlatonField())
        .scrollDisabled(reorderDragging)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .navigationDestination(isPresented: detailBinding) {
            if let entry = detailEntry {
                // Patch 402: back returns to this preview.
                // `dismiss()` cleared the preview destination
                // too and landed on the schedule (Dec 21 video).
                ExerciseDetailView(entry: entry, onBack: { detailEntry = nil })
            }
        }
        // Patch 99.11: the `+` picker — a partial sheet with
        // the exercise list directly. Picks go to the day
        // only (parent handler); already-listed exercises
        // show "Added". Patch 100 (M5): no `excludeCardio` —
        // the default (false) applies, so Cardio appears in
        // this fresh pick list.
        // Patch 659: reveal in `onDismiss`, after the
        // sheet's slide — never during it. No Add button
        // sits in this scroll content (the `+` is in the
        // header, the footer is pinned below), so the
        // scroll target is the new row itself; a nil
        // anchor moves the page the minimum amount and
        // lands the row fully above the pinned footer.
        .sheet(isPresented: $showDayPicker, onDismiss: {
            defer {
                pendingRevealExerciseId = nil
                pendingRevealName = nil
                pendingRevealRowIDs = []
            }
            guard let exerciseId = pendingRevealExerciseId,
                  let newRow = rows.first(where: {
                      $0.exerciseId == exerciseId
                          && !pendingRevealRowIDs.contains($0.id)
                  })
            else { return }
            newRowReveal.stage(
                rowID: newRow.id,
                name: pendingRevealName ?? newRow.name)
            newRowReveal.revealStaged(
                proxy: revealScrollProxy,
                target: .row(newRow.id),
                isDragging: reorderDragging)
        }) {
            PlatonSheet {
                // Patch 570 (#15): sheet-owned stack so
                // create-custom pushes inside it.
                PlatonInstantNavigationStack {
                    ExerciseBrowserView(
                        mode: .pick,
                        onSelect: { entry in
                            // Patch 659: snapshot BEFORE the
                            // parent appends, so `onDismiss`
                            // can diff out the new row.
                            pendingRevealRowIDs = Set(rows.map(\.id))
                            pendingRevealExerciseId = entry.id
                            pendingRevealName = entry.name
                            onAddDayExercise?(entry)
                            showDayPicker = false
                        },
                        addedIds: Set(plan.exercises.map(\.exerciseId))
                            .union(session?.exercises.map(\.exerciseId) ?? []),
                        // Patch 657: same sheet-root defects
                        // as the day-editor picker — no
                        // visible close, and the browser's
                        // default 106pt tab-pill bottom
                        // clearance inside a sheet. X in
                        // the header; margin at the bottom.
                        // (Detent stays 0.8 here — large-
                        // only was scoped to the three
                        // editing/picker sheets; see the
                        // companion scope note.)
                        bottomPadding: PlatonLayout.margin,
                        onClose: { showDayPicker = false }
                    )
                    .toolbar(.hidden, for: .navigationBar)
                    .navigationBarBackButtonHidden(true)
                }
                // Patch 527: sheet frame stays put when the
                // search keyboard rises/falls (see
                // SwapExerciseSheet).
                .ignoresSafeArea(.keyboard, edges: .bottom)
            }
            // Patch 100: taller partial sheet. Patch 174.1
            // (F140): pinned at .fraction(0.8) with a single
            // detent (the Patch 174 mechanism) — the Patch 106
            // (F9) selection binding only observed the detent
            // and did not stop growth to .large.
            .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
            .presentationDragIndicator(.visible)
            // Patch 449: no background interaction — it
            // kept the search keyboard from rising and
            // let the page ghost around the sheet.
        }
        .platonInstantTransition(value: showDayPicker) // Patch 324
        // Patch 99.6: kebab-menu destinations. The swap sheet
        // is a partial sheet (Patch 99.11), fed the plan
        // exercise's id + name.
        .sheet(isPresented: swapPlanBinding) {
            if let index = swapPlanIndex,
               plan.exercises.indices.contains(index),
               let entry = ExerciseLibrary.entry(forId: plan.exercises[index].exerciseId) {
                PlatonSheet {
                    SwapExerciseSheet(exerciseId: entry.id, exerciseName: entry.name, excludedExerciseIds: Set(plan.exercises.map(\.exerciseId))) { replacement in
                        onSwapPlanExercise?(index, replacement)
                        swapPlanIndex = nil
                    }
                }
                // Patch 100: taller partial sheet.
                .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                .presentationDragIndicator(.visible)
                // Patch 449: no background interaction —
                // it kept the search keyboard from rising
                // and let the page ghost around the sheet
                // (see live swap sheet).
            } else {
                unresolvedSheet("That exercise is no longer in this workout or your library, so there is nothing to swap.") { swapPlanIndex = nil }
                    .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                    .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
            }
        }
        .platonInstantTransition(value: swapPlanBinding.wrappedValue) // Patch 324
        // Patch 99.10: the session-row swap — the same
        // partial sheet, fed the recorded exercise's id +
        // name, so it suggests alternatives to what was
        // actually done.
        .sheet(isPresented: swapSessionBinding) {
            if let index = swapSessionIndex,
               let session, session.exercises.indices.contains(index),
               let entry = ExerciseLibrary.entry(forId: session.exercises[index].exerciseId) {
                PlatonSheet {
                    SwapExerciseSheet(exerciseId: entry.id, exerciseName: entry.name, excludedExerciseIds: Set(session.exercises.map(\.exerciseId))) { replacement in
                        // Patch 206 (F151): tombstone the OLD
                        // id so its plan row cannot reappear
                        // beside the replacement.
                        if replacement.id != entry.id, onSwapSessionExercise != nil {
                            tombstoneSessionExercise(at: index)
                        }
                        onSwapSessionExercise?(index, replacement)
                        swapSessionIndex = nil
                    }
                }
                // Patch 100: taller partial sheet.
                .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                .presentationDragIndicator(.visible)
                // Patch 449: no background interaction —
                // it kept the search keyboard from rising
                // and let the page ghost around the sheet
                // (see live swap sheet).
            } else {
                unresolvedSheet("That recorded exercise is no longer in this workout or your library, so there is nothing to swap.") { swapSessionIndex = nil }
                    .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                    .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
            }
        }
        .platonInstantTransition(value: swapSessionBinding.wrappedValue) // Patch 324
        .sheet(isPresented: editPlanBinding) {
            if let index = editPlanIndex,
               plan.exercises.indices.contains(index) {
                let exercise = plan.exercises[index]
                let name = ExerciseLibrary.entry(forId: exercise.exerciseId)?.name ?? exercise.exerciseId
                EditPlanSetsSheet(
                    exerciseId: exercise.exerciseId,
                    exerciseName: name,
                    sets: exercise.sets,
                    repLower: exercise.repRangeLower,
                    repUpper: exercise.repRangeUpper
                ) { sets, lower, upper in
                    onEditPlanSets?(index, sets, lower, upper)
                    editPlanIndex = nil
                } onCancel: {
                    editPlanIndex = nil
                }
                // Patch 100: taller sheet, matching the
                // exercise-browser sheets.
                .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
            } else {
                unresolvedSheet("That exercise is no longer in this workout's plan, so its sets can't be edited here.") { editPlanIndex = nil }
                    .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                    .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
            }
        }
        .platonInstantTransition(value: editPlanBinding.wrappedValue) // Patch 324
        // Patch 248: item-based sheet — content captured
        // from the item cannot empty mid-dismiss (ghost).
        .sheet(item: $supersetSourcePlan) { source in
            if plan.exercises.indices.contains(source.index) {
                PlanSupersetPickerSheet(sourceIndex: source.index, exercises: plan.exercises) { partnerIndex in
                    onGroupPlanSuperset?(source.index, partnerIndex)
                    supersetSourcePlan = nil
                } onCancel: {
                    supersetSourcePlan = nil
                }
                .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                .presentationDragIndicator(.visible)
            } else {
                unresolvedSheet("That exercise is no longer in this workout's plan, so it can't be grouped.") { supersetSourcePlan = nil }
                    .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                    .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
            }
        }
        .platonInstantTransition(value: supersetSourcePlan?.id) // Patch 332: item identity

        // Patch 99.10: session-row destinations. Edit
        // resizes the recorded sets; the superset picker
        // groups recorded rows without moving them.
        .sheet(isPresented: editSessionBinding) {
            if let index = editSessionIndex,
               let session, session.exercises.indices.contains(index) {
                let logged = session.exercises[index]
                EditSessionSetsSheet(
                    exerciseId: logged.exerciseId,
                    exerciseName: logged.exerciseName,
                    sets: logged.sets.count,
                    reps: logged.sets.first?.reps ?? 10,
                    recordedReps: logged.sets.map(\.reps)
                ) { sets, reps in
                    onEditSessionSets?(index, sets, reps)
                    editSessionIndex = nil
                } onCancel: {
                    editSessionIndex = nil
                }
                // Patch 100: taller sheet, matching the
                // exercise-browser sheets.
                .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
            } else {
                unresolvedSheet("That recorded exercise is no longer in this workout, so its sets can't be edited here.") { editSessionIndex = nil }
                    .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                    .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
            }
        }
        .platonInstantTransition(value: editSessionBinding.wrappedValue) // Patch 324
        .sheet(item: $supersetSourceSession) { source in
            if let session, session.exercises.indices.contains(source.index) {
                SessionSupersetPickerSheet(sourceIndex: source.index, exercises: session.exercises) { partnerIndex in
                    onGroupSessionSuperset?(source.index, partnerIndex)
                    supersetSourceSession = nil
                } onCancel: {
                    supersetSourceSession = nil
                }
                .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                .presentationDragIndicator(.visible)
            } else {
                unresolvedSheet("That recorded exercise is no longer in this workout, so it can't be grouped.") { supersetSourceSession = nil }
                    .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                    .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
            }
        }
        .platonInstantTransition(value: supersetSourceSession?.id) // Patch 332: item identity
        // Session Remove confirms first, mirroring the
        // plan remove dialog — the copy names the finished
        // workout, since the recorded row is what goes.
        // Patch 206 (F151): confirming tombstones the
        // removed id on the session; the matching plan row
        // is NOT deleted from the template (the old
        // positional `matchingPlanIndex` deletion is gone —
        // the tombstone suppresses the plan row in this
        // preview and in Review, and future weeks keep it).

        .sheet(isPresented: $showWarmup) { warmupSheet }
        .platonInstantTransition(value: showWarmup) // Patch 324
        // Patch 295: unresolved row tap (deleted custom).
        // Patch 572: missing-entry is a banner (live view
        // mirror); the Remove confirms stay native
        // destructive alerts, modal above the sheets.
        .overlay {
            if showMissingEntry {
                PlatonFeedbackBanner(
                    message: "Exercise not in library — its form guide can't open. The recorded workout is untouched."
                ) { showMissingEntry = false }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, PlatonLayout.gap)
            }
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: platonAlertBinding($removePlanIndex),
                    title: "Remove this exercise?",
                    message: "The exercise and all its sets will be removed from your plan for this workout going forward. A finished workout you already recorded stays in your history.",
                    confirmLabel: "Remove",
                    destructive: true,
                    onConfirm: {
                        if let planIndex = removePlanIndex {
                            onRemovePlanExercise?(planIndex)
                        }
                    },
                    clear: { removePlanIndex = nil })
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: platonAlertBinding($removeSessionIndex),
                    title: "Remove this exercise?",
                    message: "The recorded exercise and all its sets will be removed from this finished workout.",
                    confirmLabel: "Remove",
                    destructive: true,
                    onConfirm: {
                        if let sessionIndex = removeSessionIndex {
                            if onRemoveSessionExercise != nil {
                                tombstoneSessionExercise(at: sessionIndex)
                            }
                            onRemoveSessionExercise?(sessionIndex)
                        }
                    },
                    clear: { removeSessionIndex = nil })
        }
    }

    /// Patch 295: a sheet whose target no longer resolves
    /// (row removed / custom deleted while the menu was up)
    /// says so with a way out, never a blank sheet.
    private func unresolvedSheet(_ message: String, close: @escaping () -> Void) -> some View {
        PlatonSheetScaffold(title: "Not available", onDismiss: close, cancelLabel: "Close") {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                PlatonEmptyState(message: message, compact: true, showsIcon: false)
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, PlatonLayout.space15)
        }
    }

    // MARK: - Header (`.wo-head`)

    /// `.wo-head`: flex, align flex-start, gap 10. Back circle
    /// (`.sheet-back`: 36pt circle, card-bg fill per the
    /// governing L2619 surface-2 rule, glass-line border,
    /// 19pt chevron — the same rendering as
    /// `PlatonSheetScaffold`'s back circle; the screenshot's
    /// plain chevron loses to the code value — flagged) +
    /// titles (flex 1, padding-top 2) + bolt (40×40, r12,
    /// link-soft fill, glass-line border, link bolt 20pt,
    /// opens the exercise database). No divider under the
    /// header: v.126 draws none (the screenshot's hairline
    /// loses — flagged).
    private var headerView: some View {
        HStack(alignment: .top, spacing: PlatonLayout.space10) {
            Button(action: { dismiss() }) {
                // Patch 570 (#14): pushed page — chevron, not
                // an arrow (same circle, same size).
                Image(systemName: "chevron.left")
                    .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                    // Patch 562 (Apple-feel #7): 44pt hit
                    // target like every shared-bar back; the
                    // visual circle stays 31.5. This was the
                    // one true back button still answering
                    // only on its circle.
                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Back to schedule")
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                Text(eyebrowText)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                HStack(alignment: .center, spacing: PlatonLayout.space6) {
                    Text(displayName)
                        .platonFont(PlatonType.title, weight: .bold)
                        .tracking(PlatonType.trackingPageTitle)
                        .foregroundStyle(PlatonColor.text)
                    // Edit pencil: screenshot-only chrome (no
                    // v.126 counterpart — flagged). Same
                    // destination as the day editor.
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .platonFont(PlatonLayout.glyphChevron, weight: .medium, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.faint)
                            .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Edit workout")
                    .accessibilityHint("Rename this day or change its exercises")
                }
            }
            .padding(.top, PlatonLayout.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onOpenLibrary) {
                Image(systemName: "bolt.fill")
                    .platonFont(PlatonLayout.tileStandardGlyph, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                    .background(PlatonColor.linkSoft)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                            .stroke(PlatonColor.glassLine, lineWidth: 1)
                    )
                    // Patch 562: 44pt hit target, matching
                    // the back circle opposite; tile visual
                    // unchanged.
                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Open the Exercise Library")
            .accessibilityHint("Browse every exercise")
        }
    }

    // MARK: - Count row (`.wo-count-row`)

    /// `.wo-count-row`: flex, gap 10, margin 26/0/6. The
    /// heading is `.wo-sec` with its margin zeroed by the
    /// row. The `+` button (`.wo-add`: 34pt circle, 21pt
    /// plus) opens the exercise picker directly (Patch
    /// 99.11) — the day editor, and its name field, are no
    /// longer in this flow. The screenshot's history/clock
    /// affordance is OMITTED: no v.126 counterpart and no
    /// per-workout history destination exists — flagged.
    private var countRow: some View {
        HStack(spacing: PlatonLayout.space10) {
            Text(countText)
                .platonFont(PlatonType.title3, weight: .bold)
                .tracking(PlatonType.trackingCardTitle)
                .foregroundStyle(PlatonColor.text)
            Spacer()
            // Patch 658: resign before presenting —
            // no field behind the picker may reclaim
            // the keyboard on dismiss (see
            // `PlatonKeyboard`).
            Button {
                PlatonKeyboard.resign()
                showDayPicker = true
            } label: {
                Image(systemName: "plus")
                    .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.text)
                    .frame(width: 34, height: 34)
                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Add an exercise from the Exercise Library")
        }
        .padding(.top, PlatonLayout.gap)
        .padding(.bottom, PlatonLayout.gapRow)
    }

    /// `.wo-rest-note` (verbatim copy): muted, body, margin-top
    /// 16. The `+` it names opens the exercise picker, not the
    /// day editor — flagged.
    private var emptyNote: some View {
        // Patch 206 (F223): shared message-only empty state
        // (copy verbatim; was bespoke text).
        PlatonEmptyState(
            message: "No exercises recorded for this workout yet. Tap + to build it from the Exercise Library.",
            compact: true,
            showsIcon: false
        )
        .padding(.top, PlatonLayout.space13)
    }

    // MARK: - Exercise rows (`.exrow`)

    /// One `.exrow` card, or one grouped card for a superset
    /// run: surface fill, transparent border, radius 24
    /// (`.radius-row`), padding 9/16, min-height 80, 8pt
    /// stack gap — the editor `.exrow` geometry, mirrored
    /// exactly (padding BEFORE the 80pt frame, so the
    /// min-height includes the padding, as the reference's
    /// global `box-sizing: border-box` dictates). Rows
    /// inside a group share the one card with 8pt between
    /// them (no v.126 grouped-card value exists — flagged).
    private func groupCard(_ group: [PreviewRow]) -> some View {
        // Patch 206 (F165/F238): shared row-density card;
        // the rows carry their own padding, so the card's
        // is zeroed.
        PlatonCard(density: .row, verticalPadding: 0, horizontalPadding: 0) {
            VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                ForEach(group.indices, id: \.self) { index in
                    exerciseRow(group[index], isGroupFirst: index == 0, groupSets: group.map(\.sets).max() ?? 0) // Patch 248: rounds = max member sets
                }
            }
        }
    }

    /// Row content: the 60×60 thumb filled EDGE-TO-EDGE
    /// (Patch 84, W-28) — `ExerciseThumbnailView(size: 60)`,
    /// exactly the library `ExRowView` construction
    /// (`WorkoutView.swift:6713+`): the photo fills the tile
    /// with `scaledToFill` + r12 clip (v.126 L1354–1355:
    /// `.exthumb img` 100% cover; `.exthumb:has(img)`
    /// overflows hidden), and the no-photo fallback draws
    /// its own surface-2 tile + line border. The old 48pt
    /// thumbnail centered in a 60×60 tile is removed. Name
    /// (`.exn` 600/16, −0.01em) is a SINGLE line with
    /// ellipsis — the explicit nowrap+ellipsis rule is
    /// `.wk-exn` (L1244); `.exrow .exn` (L1359) carries no
    /// nowrap of its own, and the single-line truncation is
    /// the task-specified translation of it. Subline (`.exs`
    /// muted 14/500 tabular; the sets run semibold in the
    /// text color). Tapping the row body opens the exercise
    /// detail (v.126 `data-ex` behavior); the kebab opens the
    /// row menu (Patch 99.6) on rows mapped to a plan exercise
    /// — plan rows and recorded rows alike (Patch 99.9) —
    /// and stays decorative only on recorded rows with no
    /// plan match. The first row of a superset
    /// group carries the screenshot's blue "N SETS • SUPERSET"
    /// label above its name (no v.126 value — flagged) and
    /// its subline drops the sets run, which the label
    /// already carries.
    private func exerciseRow(_ row: PreviewRow, isGroupFirst: Bool, groupSets: Int) -> some View {
        let isSupersetFirst = isGroupFirst && row.isSupersetWithNext
        let content = HStack(spacing: PlatonLayout.gap) {
            Button {
                if let entry = ExerciseLibrary.entry(forId: row.exerciseId) {
                    detailEntry = entry
                } else {
                    // Patch 295: never a silent dead tap.
                    showMissingEntry = true
                }
            } label: {
                HStack(spacing: PlatonLayout.gap) {
                    ExerciseThumbnailView(exerciseId: row.exerciseId, size: 55)
                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                        if isSupersetFirst {
                            HStack(spacing: PlatonLayout.space3) {
                                Text("\(groupSets) \(groupSets == 1 ? "SET" : "SETS") • SUPERSET")
                                    .platonFont(PlatonType.sub, weight: .semibold)
                                    .tracking(PlatonType.trackingCaption)
                                    .foregroundStyle(PlatonColor.accent)
                                Image(systemName: "bolt.fill")
                                    .platonFont(PlatonType.caption, weight: .semibold)
                                    .foregroundStyle(PlatonColor.accent)
                            }
                        }
                        Text(row.name)
                            .platonFont(PlatonType.body, weight: .semibold)
                            .tracking(PlatonType.trackingRow)
                            .foregroundStyle(PlatonColor.text)
                            // Patch 295: long names wrap to
                            // two lines instead of truncating.
                            .lineLimit(2)
                            .truncationMode(.tail)
                        sublineText(for: row, hideSets: isSupersetFirst)
                            .monospacedDigit()
                        // Patch 280 (W3): on a finished day,
                        // plan-only rows say so — they were
                        // indistinguishable from recorded.
                        if hasRecordedExercises {
                            Text(row.sessionIndex == nil ? "Plan only — not recorded" : "Recorded")
                                .platonFont(PlatonType.caption, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle(dimsWhenDisabled: false)) // Patch 565: 564 drag-inert, no dim
            // Patch 564: row controls disable while a
            // card is lifted, so a hold that starts on
            // the kebab lifts the card instead of opening
            // its menu, and release cannot fire the row.
            .disabled(reorderDragging)
            // The kebab is its own control: the menu on
            // any row with a plan or session target (Patch
            // 99.10), the decorative glyph only when
            // neither exists.
            if row.planIndex != nil || row.sessionIndex != nil {
                rowMenu(row: row)
            } else {
                previewKebab
            }
        }
        .padding(.vertical, PlatonLayout.rowPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity, minHeight: PlatonLayout.rowCardHeight, alignment: .leading)
        .accessibilityActions {
            Button("Move exercise up") { stepReorder(row: row, direction: -1) }
            Button("Move exercise down") { stepReorder(row: row, direction: 1) }
        }
        // Patch 570 (#16): long-press the row for the same
        // menu its kebab opens — second entrance, same
        // items, no new actions. Hold-and-move still
        // reorders: the hold lifts on the system
        // long-press timing (Patch 576.1: Apple's own
        // 0.5s within 10pt, same as this menu) and
        // moving cancels the menu before it presents;
        // holding still lets the menu present and the
        // lift settles back uncommitted. Rows with no
        // menu target (decorative kebab) get no menu.
        return Group {
            if row.planIndex != nil || row.sessionIndex != nil {
                content.contextMenu {
                    rowMenuItems(row: row)
                }
            } else {
                content
            }
        }
        // Patch 659: reveal anchor (row instance id —
        // recorded-row or plan-row UUID, never the library
        // id) + the brief ring. On a superset group card
        // the ring hugs this member's segment of the card.
        .id(PlatonRevealAnchor.row(row.id))
        .platonRevealHighlight(newRowReveal.highlightedRowID == row.id)
    }

    /// Patch 563 (Apple-feel #8): the row menu as a native
    /// `Menu` on the kebab — system morph, drag-through,
    /// tap-outside dismissal. (The 99.6 SwiftUI `Menu`
    /// never presented on-device, which is why 99.9 built
    /// the anchored popover; Patch 556 removed the
    /// presentation swizzle behind that.) Same items in
    /// the same order — Swap, Remove, Edit sets & reps,
    /// superset — and the Patch 280 scope line ("Edits
    /// your plan for next time" / "Edits this recorded
    /// workout") survives as the menu's section header, so
    /// what the edit touches is still named before a tap.
    /// Patch 99.10: the plan target wins when the row has
    /// both; a recorded row with no plan match edits the
    /// FINISHED workout itself (Swap keeps the recorded
    /// sets, Remove deletes the recorded row, Edit sets &
    /// reps resizes the recorded sets, superset groups the
    /// recorded rows — recorded order never moves).
    /// Remove still confirms first, as in the live view.
    /// Patch 570 (#16): one builder for kebab + long-press.
    @ViewBuilder
    private func rowMenuItems(row: PreviewRow) -> some View {
            if let planIndex = row.planIndex {
                Section {
                    // Patch 658: resign before the swap
                    // sheet presents (kebab + long-press
                    // share these items).
                    Button("Swap") {
                        PlatonKeyboard.resign()
                        swapPlanIndex = planIndex
                    }
                    Button("Remove", role: .destructive) { removePlanIndex = planIndex }
                    .tint(PlatonColor.danger) // Patch 663: icon/ink red, not global volt
                    Button("Edit sets & reps") { editPlanIndex = planIndex }
                    if isPlanInSupersetGroup(planIndex) {
                        Button("Remove from superset") { onUngroupPlanExercise?(planIndex) }
                    } else {
                        Button("Create superset with...") {
                            supersetSourcePlan = PreviewSupersetSource(index: planIndex)
                        }
                    }
                } header: {
                    // Patch 280 (W2): scope disclosed in the menu.
                    Text(hasRecordedExercises ? "Edits your plan for next time" : "Edits this workout's plan")
                }
            } else if let sessionIndex = row.sessionIndex {
                Section {
                    Button("Swap") {
                        PlatonKeyboard.resign()
                        swapSessionIndex = sessionIndex
                    }
                    Button("Remove", role: .destructive) { removeSessionIndex = sessionIndex }
                    .tint(PlatonColor.danger) // Patch 663: icon/ink red, not global volt
                    Button("Edit sets & reps") { editSessionIndex = sessionIndex }
                    if isSessionInSupersetGroup(sessionIndex) {
                        Button("Remove from superset") { onUngroupSessionExercise?(sessionIndex) }
                    } else {
                        Button("Create superset with...") {
                            supersetSourceSession = PreviewSupersetSource(index: sessionIndex)
                        }
                    }
                } header: {
                    Text("Edits this recorded workout")
                }
            }
    }

    private func rowMenu(row: PreviewRow) -> some View {
        Menu {
            rowMenuItems(row: row)
        } label: {
            previewKebab
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle(dimsWhenDisabled: false)) // Patch 565: 564 drag-inert, no dim
        .disabled(reorderDragging)
        .accessibilityLabel("Exercise options")
    }

    /// `.exs` subline: the sets run semibold in the text
    /// color, the rep range medium muted. A single rep
    /// value prints without a range dash. Patch 560: a
    /// baseline HStack, not `Text` concatenation, so each
    /// run carries its own scaled font.
    @ViewBuilder
    private func sublineText(for row: PreviewRow, hideSets: Bool) -> some View {
        let repsPart: String? = {
            guard let lower = row.repLower, let upper = row.repUpper else { return nil }
            if lower == upper { return "\(lower) \(lower == 1 ? "rep" : "reps")" }
            return "\(lower)–\(upper) reps"
        }()
        if hideSets {
            Text(repsPart ?? "")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("\(row.sets) \(row.sets == 1 ? "set" : "sets")")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                if let repsPart {
                    Text(" · \(repsPart)")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
        }
    }

    /// Patch 206 (F224): the shared kebab glyph (was drawn
    /// inline because the Workout tab's glyph is private).
    private var previewKebab: some View {
        PlatonKebabGlyph(color: PlatonColor.faint)
    }

    // MARK: - Footer (`.wo-actions`)

    /// `.wo-actions`: static footer, border-top 1px line,
    /// sheet background, padding 14/0/4. Explicit footer: the
    /// last child of the root VStack (Patch 71), NOT a bottom
    /// safe-area inset — the nested inset never rendered on a
    /// real iPhone (the tab bar already reserves the bottom safe
    /// area; the same defect hid the Add Beverage create-drink
    /// button). "See warmup"
    /// (`.wo-warm`: 1.5px link border, link-light text,
    /// 600/16, r99, min-height 52) + Start (shared
    /// `.platonPrimary()`, 52pt — the reference `.wo-start`
    /// is 54pt; the 2pt delta is a shared-component question,
    /// flagged, not a local override). No `.active`/volt
    /// state: v.126 only ever REMOVES the class, never adds
    /// it — the rule is dead code there.
    private var footerView: some View {
        VStack(spacing: PlatonLayout.gap) {
            // Patch 206 (F166): shared secondary geometry
            // (was a hand-rolled outline pill).
            Button("See warmup") { showWarmup = true }
                .platonSecondary()
            // Patch 206 (F175): an outside-only completed
            // day's "View workout" returns to the schedule
            // (where the outside log is listed) instead of
            // starting a fresh session over it.
            Button(ctaLabel) {
                if isOutsideOnlyCompleted {
                    dismiss()
                } else {
                    onStart()
                }
            }
            .platonPrimary()
        }
        .padding(EdgeInsets(top: 14, leading: PlatonLayout.margin, bottom: 4, trailing: PlatonLayout.margin))
        // Patch 600: the footer pads ITSELF clear of
        // the floating tab bar (reserve read from the
        // environment). Patch 613: this view has exactly
        // one call site (WorkoutView's pushed preview
        // destination), always under the floating tab
        // bar and never a sheet, so the clearance gets
        // a floor that holds even when the environment
        // reserve reads 0. Patch 613.1: 118pt, not
        // 613's 84 — the pill's top sits 108.5pt above
        // the screen bottom (34 home-indicator inset +
        // 9.5 gap + 65 bar), so 84 left Start clipped
        // on the phone; 118 = 108.5 + 9.5 gap above
        // the pill. Before the background, so sheetBg
        // paints the reserved strip.
        .platonPushedFooterClearance(floor: 118)
        .background(PlatonColor.sheetBg)
        .overlay(alignment: .top) {
            Rectangle().fill(PlatonColor.line).frame(height: 1)
        }
    }

    // MARK: - Warmup sheet (verbatim v.126 `warm-sheet`)

    /// `.sheet-top` chrome via the shared `PlatonSheetScaffold`
    /// (36pt back circle + centred "Warmup" title + spacer).
    /// `.dname` ("Before {name}", title2 20/700, −0.02em,
    /// margin-top 22) + `.dbrand` (Patch 283: the planner's
    /// focus + summed duration line, body 16/500 muted,
    /// margin-top 4) + `.facts` list (margin-top 14; rows
    /// 12pt vertical, border-top 1px line, first row none;
    /// fk muted 500, fv 600 tabular, no wrap).
    private var warmupSheet: some View {
        PlatonSheetScaffold(title: "Warmup", onDismiss: { showWarmup = false }, cancelLabel: nil) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Before \(displayName)")
                    .platonFont(PlatonType.title2, weight: .bold)
                    .tracking(PlatonType.trackingValue)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, PlatonLayout.space15)
                Text(warmupPlan.subtitle)
                    .platonFont(PlatonType.body, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space4)
                Spacer(minLength: PlatonLayout.gap)
                VStack(spacing: 0) {
                    ForEach(Array(warmupPlan.rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Rectangle().fill(PlatonColor.line).frame(height: 1)
                        }
                        HStack(spacing: PlatonLayout.space11) {
                            Text(row.0)
                                .platonFont(PlatonType.body, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                            Spacer()
                            Text(row.1)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        .padding(.vertical, PlatonLayout.gap)
                    }
                }
                .padding(.top, PlatonLayout.space11)
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
            // Patch 681: rows spread over the sheet
            // height (spacer above the list too, below)
            // instead of stranding at the top over a
            // blank lower half.
            .padding(.bottom, PlatonLayout.margin)
        }
    }
}

/// One exercise row on the workout preview. `planIndex` is
/// the index into the plan's exercises for plan rows and for
/// recorded-session rows mapped to a plan exercise (Patch
/// 99.9), and nil for recorded rows with no plan match —
/// those keep the decorative kebab.
/// Patch 543: one reorderable list in Preview (recorded
/// session or plan), over its visible rows.
private struct PreviewReorderList {
    var isSession: Bool
    var visibleIndices: [Int]
}

private struct PreviewRow: Identifiable {
    /// Patch 553: stable identity (recorded row id or
    /// plan row id) — a fresh UUID per evaluation made
    /// every row a new view, which is exactly how drag
    /// ghosting happens.
    let id: UUID
    let exerciseId: String
    let name: String
    let sets: Int
    let repLower: Int?
    let repUpper: Int?
    let isSupersetWithNext: Bool
    let planIndex: Int?
    /// Patch 99.10: the index into `session.exercises`
    /// for a recorded row (nil on plan rows) — the target
    /// when the row has no plan match.
    let sessionIndex: Int?
}

/// Patch 99.6: "Edit sets & reps" sheet for one plan
/// exercise. Patch 99.9 REWORK: the sheet now presents the
/// exercise as the day editor's exercise card (thumbnail +
/// name + muscle · equipment + the Sets/From/To steppers
/// inside the same card), instead of a bare title over a
/// separate stepper card. Steppers mirror the editor's rows
/// exactly (Sets 1...8; rep From/To 1...30, clamped so From
/// never passes To and To never drops below From), with
/// immediate effect on Done — the editor's
/// every-change-saves model, through the parent callback.
private struct EditPlanSetsSheet: View {
    var exerciseId: String
    var exerciseName: String
    var onSave: (Int, Int, Int) -> Void
    var onCancel: () -> Void

    @State private var sets: Int
    @State private var repLower: Int
    @State private var repUpper: Int

    init(exerciseId: String, exerciseName: String, sets: Int, repLower: Int, repUpper: Int, onSave: @escaping (Int, Int, Int) -> Void, onCancel: @escaping () -> Void) {
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.onSave = onSave
        self.onCancel = onCancel
        _sets = State(initialValue: sets)
        _repLower = State(initialValue: repLower)
        _repUpper = State(initialValue: repUpper)
    }

    /// "Muscle · equipment", the day editor's meta line.
    private var meta: String {
        guard let entry = ExerciseLibrary.entry(forId: exerciseId) else { return "" }
        let muscle = exerciseMuscleLabel(entry)
        return entry.equipment.isEmpty ? muscle : "\(muscle) · \(entry.equipment)"
    }

    var body: some View {
        PlatonSheetScaffold(
            title: "Edit sets & reps",
            onDismiss: onCancel,
            cancelLabel: "Cancel",
            doneLabel: "Done",
            onDone: { onSave(sets, repLower, repUpper) }
        ) {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                PlatonCard(density: .row, minHeight: PlatonLayout.rowCardHeight) {
                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    HStack(spacing: PlatonLayout.gap) {
                        ZStack {
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                .fill(PlatonColor.surface2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                        .stroke(PlatonColor.line, lineWidth: 1)
                                )
                            ExerciseThumbnailView(exerciseId: exerciseId, size: 55)
                        }
                        .frame(width: 55, height: 55)
                        VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                            Text(exerciseName)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .tracking(PlatonType.trackingRow)
                                .foregroundStyle(PlatonColor.text)
                            if !meta.isEmpty {
                                Text(meta)
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                        Spacer()
                    }
                    // Patch 666: the Edit-day stepper pills,
                    // one row, instead of three stacked grey
                    // native steppers — same ranges and the
                    // same From/To cross-clamp the stepper
                    // bindings applied, now in `onChange`.
                    // Draft state only until Done, as before.
                    HStack(alignment: .top, spacing: PlatonLayout.space8) {
                        EditDayStepperPill(label: "Sets", value: sets, range: 1...8) { newValue in
                            sets = newValue
                        }
                        EditDayStepperPill(label: "Reps from", value: repLower, range: 1...30) { newValue in
                            repLower = min(newValue, repUpper)
                        }
                        EditDayStepperPill(label: "Reps to", value: repUpper, range: 1...30) { newValue in
                            repUpper = max(newValue, repLower)
                        }
                    }
                }
                }
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, PlatonLayout.space15)
        }
    }
}

/// Patch 99.10: "Edit sets & reps" sheet for one RECORDED
/// exercise — the day editor's exercise card (thumbnail +
/// name + muscle · equipment), with a Sets stepper and a
/// single Reps stepper. Recorded sets have no rep range:
/// saving resizes the recorded sets and sets every set's
/// reps to the one value; each set's weight, type, and
/// notes are kept, and new sets start uncompleted at 0 lb.
private struct EditSessionSetsSheet: View {
    var exerciseId: String
    var exerciseName: String
    /// Patch 295: the recorded reps, set by set — saving
    /// rewrites history, so a shrink or a reps value that
    /// differs from any recorded set confirms first,
    /// naming exactly what changes.
    var recordedReps: [Int] = []
    var onSave: (Int, Int) -> Void
    var onCancel: () -> Void

    @State private var sets: Int
    @State private var reps: Int
    @State private var showHistoryConfirm = false

    init(exerciseId: String, exerciseName: String, sets: Int, reps: Int, recordedReps: [Int] = [], onSave: @escaping (Int, Int) -> Void, onCancel: @escaping () -> Void) {
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.recordedReps = recordedReps
        self.onSave = onSave
        self.onCancel = onCancel
        _sets = State(initialValue: sets)
        _reps = State(initialValue: reps)
    }

    private var isDestructiveHistoryEdit: Bool {
        sets < recordedReps.count || recordedReps.contains { $0 != reps }
    }

    private var historyConfirmText: String {
        var parts: [String] = []
        if sets < recordedReps.count {
            parts.append("the last \(recordedReps.count - sets) recorded \(recordedReps.count - sets == 1 ? "set" : "sets") will be deleted")
        }
        if recordedReps.contains(where: { $0 != reps }) {
            parts.append("every set's reps will become \(reps) (recorded: \(recordedReps.map(String.init).joined(separator: ", ")))")
        }
        return "This edits the finished workout: " + parts.joined(separator: ", and ") + ". Weights are kept. This cannot be undone."
    }

    /// "Muscle · equipment", the day editor's meta line.
    private var meta: String {
        guard let entry = ExerciseLibrary.entry(forId: exerciseId) else { return "" }
        let muscle = exerciseMuscleLabel(entry)
        return entry.equipment.isEmpty ? muscle : "\(muscle) · \(entry.equipment)"
    }

    var body: some View {
        PlatonSheetScaffold(
            title: "Edit sets & reps",
            onDismiss: onCancel,
            cancelLabel: "Cancel",
            doneLabel: "Done",
            onDone: {
                // Patch 295: history edits that delete sets
                // or overwrite recorded reps confirm first.
                if isDestructiveHistoryEdit {
                    showHistoryConfirm = true
                } else {
                    onSave(sets, reps)
                }
            }
        ) {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                PlatonCard(density: .row, minHeight: PlatonLayout.rowCardHeight) {
                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    HStack(spacing: PlatonLayout.gap) {
                        ZStack {
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                .fill(PlatonColor.surface2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                        .stroke(PlatonColor.line, lineWidth: 1)
                                )
                            ExerciseThumbnailView(exerciseId: exerciseId, size: 55)
                        }
                        .frame(width: 55, height: 55)
                        VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                            Text(exerciseName)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .tracking(PlatonType.trackingRow)
                                .foregroundStyle(PlatonColor.text)
                            if !meta.isEmpty {
                                Text(meta)
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                        Spacer()
                    }
                    // Patch 666: same pills as Edit day /
                    // the plan sheet above, instead of grey
                    // native steppers. Two pills share the
                    // row (recorded sets have no rep range);
                    // draft state only until Done, and the
                    // history-edit confirm below is
                    // untouched.
                    HStack(alignment: .top, spacing: PlatonLayout.space8) {
                        EditDayStepperPill(label: "Sets", value: sets, range: 1...8) { newValue in
                            sets = newValue
                        }
                        EditDayStepperPill(label: "Reps", value: reps, range: 1...30) { newValue in
                            reps = newValue
                        }
                    }
                    Text("This edits the recorded workout itself, not your plan for next time.")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                }
                }
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, PlatonLayout.space15)
        }
        .overlay {
            // Patch 568: native destructive confirm.
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: $showHistoryConfirm,
                    title: "Change recorded history?",
                    message: historyConfirmText,
                    confirmLabel: "Change history",
                    destructive: true,
                    onConfirm: { onSave(sets, reps) },
                    clear: { showHistoryConfirm = false })
        }
    }
}

/// Patch 99.6: "Create superset with..." partner picker for one plan
/// exercise — the live view's `SupersetPickerSheet` over
/// program exercises. Rows are the day's other exercises
/// (any exercise id except the source's), excluding members
/// of the source's own group (picking one would be a no-op);
/// exercises already grouped with others stay pickable, and
/// the merge handles them. Tapping a row groups the two
/// (the parent's merge reorders non-adjacent groups, as the
/// reference splice does) and closes the sheet.
/// Patch 248: Identifiable source for item-based picker
/// presentation (ghost-transition fix).
private struct PreviewSupersetSource: Identifiable {
    let index: Int
    var id: Int { index }
}

private struct PlanSupersetPickerSheet: View {
    var sourceIndex: Int
    var exercises: [ProgramExercise]
    var onPick: (Int) -> Void
    var onCancel: () -> Void

    private var source: ProgramExercise { exercises[sourceIndex] }

    /// Consecutive run-groups from the forward links — the
    /// live view's `exerciseGroups`, over program flags.
    private var groups: [[Int]] {
        var groups: [[Int]] = []
        var current: [Int] = []
        for index in exercises.indices {
            current.append(index)
            if !exercises[index].isSupersetWithNext {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    private var otherIndices: [Int] {
        let sourceGroup = groups.first { $0.contains(sourceIndex) } ?? [sourceIndex]
        return exercises.indices.filter { index in
            index != sourceIndex
                && exercises[index].exerciseId != source.exerciseId
                && !sourceGroup.contains(index)
        }
    }

    var body: some View {
        PlatonSheetScaffold(
            title: "Create superset",
            onDismiss: onCancel,
            cancelLabel: "Cancel"
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Group \(sourceName) with another exercise in this workout. They will share one card and one rest timer.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                    if otherIndices.isEmpty {
                        PlatonEmptyState(message: "There are no other exercises in this workout yet — add one first, then group them.", compact: true, showsIcon: false)
                    } else {
                        VStack(spacing: PlatonLayout.gapRow) {
                            ForEach(otherIndices, id: \.self) { index in
                                Button {
                                    onPick(index)
                                } label: {
                                    supersetRow(index)
                                }
                                .buttonStyle(PlatonPressOpacityStyle())
                            }
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
        }
    }

    private var sourceName: String {
        ExerciseLibrary.entry(forId: source.exerciseId)?.name ?? source.exerciseId
    }

    /// `.swap-row` geometry, mirroring the live picker's row:
    /// gap 13, padding 9/16, r24, min-height 76, surface
    /// fill; name 16/600, subline 14/500 muted tabular —
    /// "muscle · N sets" with the prescribed set count.
    private func supersetRow(_ index: Int) -> some View {
        let exercise = exercises[index]
        let entry = ExerciseLibrary.entry(forId: exercise.exerciseId)
        let muscle = entry?.primaryMuscles.first ?? entry?.group
        let subline = muscle.map { "\(muscleDisplayName($0)) · \(exercise.sets) \(exercise.sets == 1 ? "set" : "sets")" } ?? "\(exercise.sets) \(exercise.sets == 1 ? "set" : "sets")"
        return PlatonCard(density: .row, minHeight: PlatonLayout.rowCardHeight) {
        HStack(spacing: PlatonLayout.gap) {
            ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 55)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry?.name ?? exercise.exerciseId)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .tracking(PlatonType.trackingRow)
                Text(subline)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space2)
            }
            Spacer()
        }
        }
    }
}

/// Patch 99.10: "Create superset with..." partner picker for one
/// RECORDED exercise — the plan picker's twin over recorded
/// exercises. Only the immediate neighbors are pickable:
/// recorded order never moves, and a forward link chains
/// positionally, so grouping a distant row would swallow
/// everything between. Neighbors already in the source's
/// group are excluded (picking one would be a no-op).
/// Tapping a row links the earlier of the two and closes
/// the sheet.
private struct SessionSupersetPickerSheet: View {
    var sourceIndex: Int
    var exercises: [LoggedExercise]
    var onPick: (Int) -> Void
    var onCancel: () -> Void

    /// Consecutive run-groups from the forward links — the
    /// live view's `exerciseGroups`, over recorded flags.
    private var groups: [[Int]] {
        var groups: [[Int]] = []
        var current: [Int] = []
        for index in exercises.indices {
            current.append(index)
            if !exercises[index].isSupersetWithNext {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    private var eligibleIndices: [Int] {
        let sourceGroup = groups.first { $0.contains(sourceIndex) } ?? [sourceIndex]
        return [sourceIndex - 1, sourceIndex + 1].filter { index in
            exercises.indices.contains(index) && !sourceGroup.contains(index)
        }
    }

    var body: some View {
        PlatonSheetScaffold(
            title: "Create superset",
            onDismiss: onCancel,
            cancelLabel: "Cancel"
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Group \(exercises[sourceIndex].exerciseName) with a neighboring exercise in this finished workout. They will share one card. Recorded order never moves.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                    if eligibleIndices.isEmpty {
                        PlatonEmptyState(message: "There is no neighboring exercise to group with yet — add one first, then group them.", compact: true, showsIcon: false)
                    } else {
                        VStack(spacing: PlatonLayout.gapRow) {
                            ForEach(eligibleIndices, id: \.self) { index in
                                Button {
                                    onPick(index)
                                } label: {
                                    supersetRow(index)
                                }
                                .buttonStyle(PlatonPressOpacityStyle())
                            }
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
        }
    }

    /// `.swap-row` geometry, mirroring the plan picker's
    /// row: gap 13, padding 9/16, r24, min-height 76,
    /// surface fill; name 16/600, subline 14/500 muted
    /// tabular — "muscle · N sets" with the recorded set
    /// count.
    private func supersetRow(_ index: Int) -> some View {
        let logged = exercises[index]
        let entry = ExerciseLibrary.entry(forId: logged.exerciseId)
        let muscle = entry?.primaryMuscles.first ?? entry?.group
        let subline = muscle.map { "\(muscleDisplayName($0)) · \(logged.sets.count) \(logged.sets.count == 1 ? "set" : "sets")" } ?? "\(logged.sets.count) \(logged.sets.count == 1 ? "set" : "sets")"
        return PlatonCard(density: .row, minHeight: PlatonLayout.rowCardHeight) {
        HStack(spacing: PlatonLayout.gap) {
            ExerciseThumbnailView(exerciseId: logged.exerciseId, size: 55)
            VStack(alignment: .leading, spacing: 0) {
                Text(logged.exerciseName)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .tracking(PlatonType.trackingRow)
                Text(subline)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space2)
            }
            Spacer()
        }
        }
    }
}
