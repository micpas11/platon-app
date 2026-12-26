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
    /// Patch 543: commit a whole reorder draft (drag page
    /// or long-press in-place mode) as a full-list
    /// permutation + links, through the same checked save
    /// paths as the Patch 269 moves. False keeps the drag
    /// page open (save failed, already said plainly).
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
    @State private var menuSessionIndex: Int?
    @State private var swapSessionIndex: Int?
    @State private var editSessionIndex: Int?
    @State private var supersetSourceSession: PreviewSupersetSource?
    @State private var removeSessionIndex: Int?
    /// Patch 99.8: the kebab menu's open row. The 99.6
    /// SwiftUI `Menu` never presented on-device; 99.8 used
    /// the live view's bottom-anchored overlay, and 99.9
    /// replaced it with the reference-style popover
    /// (see `previewMenuOverlay`).
    @State private var menuPlanIndex: Int?
    /// Patch 543: in-place reorder draft (mockup B) and
    /// the drag page (mockup A). The draft covers ONE
    /// list — recorded rows or plan rows, the Patch 269
    /// boundary — over its visible rows only; committing
    /// expands it to a full-list permutation
    /// (`ExerciseReorder.permutedVisible`).
    @State private var reorderDraft: PreviewReorderDraft?
    @State private var reorderPageList: PreviewReorderList?
    @State private var showReorderPage = false
    /// Patch 295: row tap whose exercise no longer resolves
    /// (deleted custom) — say so instead of a silent no-op.
    @State private var showMissingEntry = false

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
        return plan.exercises.enumerated().filter { !tombstonedPlanIds.contains($0.element.exerciseId) }.map { index, programExercise in
            PreviewRow(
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
                visibleIndices: Array(session.exercises.indices),
                subtitle: "Drag an exercise by its handle. This recorded workout's order.")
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
            visibleIndices: visibleIndices,
            subtitle: hasRecordedExercises
                ? "Drag an exercise by its handle. Your plan for next time."
                : "Drag an exercise by its handle. This workout's plan.")
    }

    /// The draft rows for a list, badges travelling with
    /// their exercise.
    private func reorderRows(for list: PreviewReorderList) -> [ExerciseReorderDraftRow] {
        list.visibleIndices.map { index in
            if list.isSession, let session,
               session.exercises.indices.contains(index) {
                let logged = session.exercises[index]
                return ExerciseReorderDraftRow(
                    id: logged.id,
                    exerciseId: logged.exerciseId,
                    title: logged.exerciseName,
                    subtitle: logged.sets.count == 1
                        ? "1 set \u{00B7} Recorded"
                        : "\(logged.sets.count) sets \u{00B7} Recorded",
                    badges: isSessionInSupersetGroup(index)
                        ? [ExerciseReorderBadge(text: "SUPERSET", kind: .superset)]
                        : [])
            }
            let programExercise = plan.exercises[index]
            return ExerciseReorderDraftRow(
                id: programExercise.id,
                exerciseId: programExercise.exerciseId,
                title: ExerciseLibrary.entry(forId: programExercise.exerciseId)?.name
                    ?? programExercise.exerciseId,
                subtitle: "\(programExercise.sets) \(programExercise.sets == 1 ? "set" : "sets") \u{00B7} \(programExercise.repRangeLower)\u{2013}\(programExercise.repRangeUpper) reps",
                badges: isPlanInSupersetGroup(index)
                    ? [ExerciseReorderBadge(text: "SUPERSET", kind: .superset)]
                    : [])
        }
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

    /// Patch 543 (mockup B): long-press a row to enter
    /// in-place reorder for its list.
    private func enterReorderMode(for row: PreviewRow) {
        guard reorderDraft == nil,
              let key = reorderKey(for: row) else { return }
        let isSession = key.hasPrefix("session:")
        guard let list = reorderList(isSession: isSession) else { return }
        ExerciseReorderTip().invalidate(reason: .actionPerformed)
        menuPlanIndex = nil
        menuSessionIndex = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(PlatonMotion.spring) {
            reorderDraft = PreviewReorderDraft(
                list: list,
                order: Array(list.visibleIndices.indices),
                linked: reorderLinked(for: list))
        }
    }

    /// Patch 543 (mockup A): open the drag page for a list.
    private func openReorderPage(isSession: Bool) {
        guard let list = reorderList(isSession: isSession) else { return }
        ExerciseReorderTip().invalidate(reason: .actionPerformed)
        menuPlanIndex = nil
        menuSessionIndex = nil
        reorderPageList = list
        showReorderPage = true
    }

    /// Patch 269: accessibility move up/down for one row,
    /// in the row's own list.
    private func stepReorder(row: PreviewRow, direction: Int) {
        guard let key = reorderKey(for: row) else { return }
        let parts = key.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let index = Int(parts[1]) else { return }
        if parts[0] == "session" {
            _ = onStepSessionExercise?(index, direction)
        } else {
            _ = onStepPlanExercise?(index, direction)
        }
    }

    /// Consecutive superset-linked rows share one grouped card
    /// (the screenshot composition; the same run-grouping the
    /// live view uses). Program rows link through the
    /// `ProgramExercise` flag (Patch 99.6); session rows
    /// through the `LoggedExercise` flag.
    private var rowGroups: [[PreviewRow]] {
        var groups: [[PreviewRow]] = []
        var current: [PreviewRow] = []
        for row in rows {
            current.append(row)
            if !row.isSupersetWithNext {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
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
                    if let draft = reorderDraft {
                        // Patch 543 (mockup B): in-place
                        // reorder — target muscles and the
                        // footer step aside until Done.
                        Text(draft.list.subtitle)
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.top, PlatonLayout.gap)
                            .padding(.bottom, PlatonLayout.gapRow)
                        ExerciseReorderDragList(
                            order: Binding(
                                get: { reorderDraft?.order ?? [] },
                                set: { reorderDraft?.order = $0 }
                            ),
                            linked: Binding(
                                get: { reorderDraft?.linked ?? [] },
                                set: { reorderDraft?.linked = $0 }
                            ),
                            rows: reorderRows(for: draft.list)
                        )
                    } else {
                        if !targets.isEmpty {
                            DayTargetMusclesRow(targets: targets)
                        }
                        countRow
                        if rows.isEmpty {
                            emptyNote
                        } else {
                            VStack(spacing: PlatonLayout.gapRow) {
                                ForEach(Array(rowGroups.enumerated()), id: \.offset) { _, group in
                                    groupCard(group)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
            }
            if reorderDraft == nil {
                footerView
            }
        }
        .background(PlatonField())
        .overlayPreferenceValue(PreviewMenuAnchorKey.self) { anchors in
            previewMenuOverlay(anchors: anchors)
        }
        // Patch 543 (mockup B): floating Done commits the
        // in-place draft.
        .overlay(alignment: .bottom) {
            if reorderDraft != nil {
                VStack {
                    Spacer()
                    ExerciseReorderDonePill(minWidth: 120, minHeight: 48) {
                        if let draft = reorderDraft {
                            _ = commitReorder(
                                list: draft.list, order: draft.order,
                                linked: draft.linked)
                        }
                        withAnimation(PlatonMotion.spring) {
                            reorderDraft = nil
                        }
                    }
                }
                .padding(.bottom, PlatonLayout.margin + 12)
            }
        }
        // Patch 543 (mockup A): Reorder exercises drag
        // page from a row's ⋮ menu. Done commits, Back
        // discards.
        .navigationDestination(isPresented: $showReorderPage) {
            if let list = reorderPageList {
                ExerciseReorderPage(
                    subtitle: list.subtitle,
                    rows: reorderRows(for: list),
                    initialLinked: reorderLinked(for: list)
                ) { order, linked in
                    commitReorder(list: list, order: order, linked: linked)
                }
            }
        }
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
        .sheet(isPresented: $showDayPicker) {
            PlatonSheet {
                ExerciseBrowserView(
                    mode: .pick,
                    onSelect: { entry in
                        onAddDayExercise?(entry)
                        showDayPicker = false
                    },
                    addedIds: Set(plan.exercises.map(\.exerciseId))
                        .union(session?.exercises.map(\.exerciseId) ?? [])
                )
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
            .presentationDetents([.fraction(0.8)])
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
                .presentationDetents([.fraction(0.8)])
                .presentationDragIndicator(.visible)
                // Patch 449: no background interaction —
                // it kept the search keyboard from rising
                // and let the page ghost around the sheet
                // (see live swap sheet).
            } else {
                unresolvedSheet("That exercise is no longer in this workout or your library, so there is nothing to swap.") { swapPlanIndex = nil }
                    .presentationDetents([.fraction(0.8)])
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
                .presentationDetents([.fraction(0.8)])
                .presentationDragIndicator(.visible)
                // Patch 449: no background interaction —
                // it kept the search keyboard from rising
                // and let the page ghost around the sheet
                // (see live swap sheet).
            } else {
                unresolvedSheet("That recorded exercise is no longer in this workout or your library, so there is nothing to swap.") { swapSessionIndex = nil }
                    .presentationDetents([.fraction(0.8)])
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
                .presentationDetents([.fraction(0.8)])
            } else {
                unresolvedSheet("That exercise is no longer in this workout's plan, so its sets can't be edited here.") { editPlanIndex = nil }
                    .presentationDetents([.fraction(0.8)])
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
                .presentationDetents([.fraction(0.8)])
                .presentationDragIndicator(.visible)
            } else {
                unresolvedSheet("That exercise is no longer in this workout's plan, so it can't be grouped.") { supersetSourcePlan = nil }
                    .presentationDetents([.fraction(0.8)])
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
                .presentationDetents([.fraction(0.8)])
            } else {
                unresolvedSheet("That recorded exercise is no longer in this workout, so its sets can't be edited here.") { editSessionIndex = nil }
                    .presentationDetents([.fraction(0.8)])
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
                .presentationDetents([.fraction(0.8)])
                .presentationDragIndicator(.visible)
            } else {
                unresolvedSheet("That recorded exercise is no longer in this workout, so it can't be grouped.") { supersetSourceSession = nil }
                    .presentationDetents([.fraction(0.8)])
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
        .overlay {
            if showMissingEntry {
                PlatonPopDialog(title: "Exercise not in library", onClose: { showMissingEntry = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("This exercise is no longer in your library, so its form guide can't open. The recorded workout is untouched.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("OK") { showMissingEntry = false }
                            .platonPopStart()
                            .padding(.top, 11)
                    }
                }
            }
        }
        // Patch 126 (P10): the two Remove confirms as custom
        // centered dialogs (title + message verbatim, mirroring
        // the live view), above the sheets. One grouped overlay:
        // the plan and session removes are mutually exclusive.
        .overlay {
            if let planIndex = removePlanIndex {
                PlatonPopDialog(title: "Remove this exercise?", onClose: { removePlanIndex = nil }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("The exercise and all its sets will be removed from your plan for this workout going forward. A finished workout you already recorded stays in your history.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("Remove") {
                            onRemovePlanExercise?(planIndex)
                            removePlanIndex = nil
                        }
                        .platonPopStart()
                        .padding(.top, 11)
                        Button("Cancel") { removePlanIndex = nil }
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .padding(PlatonLayout.dialogButtonPad)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                            .padding(.top, 11)
                    }
                }
            } else if let sessionIndex = removeSessionIndex {
                PlatonPopDialog(title: "Remove this exercise?", onClose: { removeSessionIndex = nil }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("The recorded exercise and all its sets will be removed from this finished workout.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("Remove") {
                            if onRemoveSessionExercise != nil {
                                tombstoneSessionExercise(at: sessionIndex)
                            }
                            onRemoveSessionExercise?(sessionIndex)
                            removeSessionIndex = nil
                        }
                        .platonPopStart()
                        .padding(.top, 11)
                        Button("Cancel") { removeSessionIndex = nil }
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .padding(PlatonLayout.dialogButtonPad)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                            .padding(.top, 11)
                    }
                }
            }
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
            .padding(.top, 15)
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
        HStack(alignment: .top, spacing: 10) {
            Button(action: { dismiss() }) {
                Image(systemName: "arrow.left")
                    .font(.system(size: PlatonLayout.glyphIconButton, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Back to schedule")
            VStack(alignment: .leading, spacing: 2) {
                Text(eyebrowText)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                HStack(alignment: .center, spacing: 6) {
                    Text(displayName)
                        .font(.system(size: PlatonType.title, weight: .bold))
                        .tracking(PlatonType.trackingPageTitle)
                        .foregroundStyle(PlatonColor.text)
                    // Edit pencil: screenshot-only chrome (no
                    // v.126 counterpart — flagged). Same
                    // destination as the day editor.
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: PlatonLayout.glyphChevron, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                            .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Edit workout")
                }
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onOpenLibrary) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: PlatonLayout.tileStandardGlyph))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                    .background(PlatonColor.linkSoft)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                            .stroke(PlatonColor.glassLine, lineWidth: 1)
                    )
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Open the Exercise Library")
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
        HStack(spacing: 10) {
            Text(countText)
                .font(.system(size: PlatonType.title3, weight: .bold))
                .tracking(PlatonType.trackingCardTitle)
                .foregroundStyle(PlatonColor.text)
            Spacer()
            Button { showDayPicker = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: PlatonLayout.glyphIconButton, weight: .semibold))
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
        .padding(.top, 13)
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
        return HStack(spacing: PlatonLayout.gap) {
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
                    VStack(alignment: .leading, spacing: 2) {
                        if isSupersetFirst {
                            HStack(spacing: 3) {
                                Text("\(groupSets) \(groupSets == 1 ? "SET" : "SETS") • SUPERSET")
                                    .font(.system(size: PlatonType.sub, weight: .semibold))
                                    .tracking(PlatonType.trackingCaption)
                                    .foregroundStyle(PlatonColor.accent)
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: PlatonType.caption, weight: .semibold))
                                    .foregroundStyle(PlatonColor.accent)
                            }
                        }
                        Text(row.name)
                            .font(.system(size: PlatonType.body, weight: .semibold))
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
                                .font(.system(size: PlatonType.caption, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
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
        // Patch 99.9: report the row's bounds for the kebab
        // popover, keyed by the menu's target index — the
        // plan index when mapped, else the session index
        // (Patch 99.10). Nothing when the row has neither.
        .anchorPreference(key: PreviewMenuAnchorKey.self, value: .bounds) { anchor in
            // Patch 295: plan and session indices are
            // different lists — keying both by bare Int let
            // a session row and a plan row with the same
            // index collide, anchoring the menu to the
            // wrong row.
            if let planIndex = row.planIndex { return ["plan:\(planIndex)": anchor] }
            if let sessionIndex = row.sessionIndex { return ["session:\(sessionIndex)": anchor] }
            return [:]
        }
        // Patch 543 (mockup B): long-press the row to
        // enter in-place reorder for its list — the same
        // shortcut as the live workout and the Schedule.
        // The old hold-the-name system drag (Patch 269) is
        // gone; the ⋮ menu's Reorder exercises page
        // (mockup A) teaches it exists. Row tap and kebab
        // are untouched.
        .onLongPressGesture(minimumDuration: 0.45) {
            enterReorderMode(for: row)
        }
        .accessibilityActions {
            Button("Move exercise up") { stepReorder(row: row, direction: -1) }
            Button("Move exercise down") { stepReorder(row: row, direction: 1) }
        }
    }

    /// Patch 99.9: the row menu from the reference
    /// workout-detail sheet — Swap, Remove, Edit Sets & Reps,
    /// Superset with... — in the reference's order. The
    /// superset item reads "Remove from superset" while the
    /// exercise already sits in a group (the live view's
    /// wording); grouping and ungrouping are exclusive, as
    /// in the live menu. Remove confirms first, mirroring
    /// the live view's remove dialog. The kebab is a plain
    /// Button opening the reference-style popover
    /// (`previewMenuOverlay`): the 99.6 SwiftUI `Menu` never
    /// presented on-device, and the 99.8 bottom card looked
    /// nothing like the reference. Patch 99.10: the plan
    /// target wins when the row has both; a recorded row
    /// with no plan match opens the session menu instead.
    private func rowMenu(row: PreviewRow) -> some View {
        Button {
            if let planIndex = row.planIndex {
                menuSessionIndex = nil
                menuPlanIndex = planIndex
            } else if let sessionIndex = row.sessionIndex {
                menuPlanIndex = nil
                menuSessionIndex = sessionIndex
            }
        } label: {
            previewKebab
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    /// Patch 99.9: the kebab menu as the reference's
    /// floating popover — a compact card beside the tapped
    /// row, no backdrop dim, no name header, all four items
    /// in the text color, exactly as the reference
    /// screenshot shows (the 99.8 bottom card looked
    /// nothing like it). The card anchors to the row's
    /// reported bounds: right edge at the row's right edge,
    /// top at the row's top for rows in the upper half of
    /// the page, bottom at the row's bottom for low rows
    /// (so it never runs off the bottom edge). With no
    /// reported anchor it falls back to the top-trailing
    /// corner. A tap anywhere outside the card dismisses
    /// it; each action clears the menu first, then triggers
    /// the existing destination state — the live view's
    /// exact sequencing, including Remove's dialog. Patch
    /// 99.10: the same overlay carries the session menu
    /// for a recorded row with no plan match, anchored by
    /// its session index.
    @ViewBuilder
    private func previewMenuOverlay(anchors: [String: Anchor<CGRect>]) -> some View {
        let anchorIndex = menuPlanIndex.map { "plan:\($0)" } ?? menuSessionIndex.map { "session:\($0)" }
        let planValid = menuPlanIndex.map { plan.exercises.indices.contains($0) } ?? false
        let sessionValid = menuSessionIndex.map { session?.exercises.indices.contains($0) ?? false } ?? false
        if let anchorIndex, planValid || sessionValid {
            GeometryReader { proxy in
                let rect = anchors[anchorIndex].map { proxy[$0] }
                let lowRow = (rect?.minY ?? 0) > proxy.size.height * 0.5
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            menuPlanIndex = nil
                            menuSessionIndex = nil
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 0) {
                        if lowRow {
                            Spacer()
                        } else {
                            Spacer().frame(height: max(rect?.minY ?? 120, 12))
                        }
                        HStack(spacing: 0) {
                            Spacer()
                            if let planIndex = menuPlanIndex, plan.exercises.indices.contains(planIndex) {
                                previewMenuCard(index: planIndex)
                            } else if let sessionIndex = menuSessionIndex, session?.exercises.indices.contains(sessionIndex) == true {
                                previewSessionMenuCard(sessionIndex: sessionIndex)
                            }
                        }
                        .padding(.trailing, PlatonLayout.margin)
                        if lowRow {
                            Spacer().frame(height: max(proxy.size.height - (rect?.maxY ?? proxy.size.height), 8))
                        } else {
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func previewMenuCard(index: Int) -> some View {
        PlatonMenuCard {
            // Patch 280 (W2): scope disclosed in the menu.
            Text(hasRecordedExercises ? "Edits your plan for next time" : "Edits this workout's plan")
                .font(.system(size: PlatonType.caption, weight: .semibold))
                .foregroundStyle(PlatonColor.muted)
                .padding(.horizontal, PlatonLayout.cardPadH)
                .padding(.vertical, PlatonLayout.gapRow)
            PlatonMenuRow(title: "Swap") {
                menuPlanIndex = nil
                swapPlanIndex = index
            }
            PlatonMenuRow(title: "Remove") {
                menuPlanIndex = nil
                removePlanIndex = index
            }
            PlatonMenuRow(title: "Edit sets & reps") {
                menuPlanIndex = nil
                editPlanIndex = index
            }
            // Patch 543 (mockup A): drag page for this
            // row's list — the recorded session when this
            // plan row was recorded, else the plan.
            if reorderList(isSession: hasRecordedExercises
                && rows.contains { $0.planIndex == index && $0.sessionIndex != nil }) != nil {
                PlatonMenuRow(title: "Reorder exercises") {
                    openReorderPage(isSession: hasRecordedExercises
                        && rows.contains { $0.planIndex == index && $0.sessionIndex != nil })
                }
            }
            if isPlanInSupersetGroup(index) {
                PlatonMenuRow(title: "Remove from superset") {
                    menuPlanIndex = nil
                    onUngroupPlanExercise?(index)
                }
            } else {
                PlatonMenuRow(title: "Create superset with...") {
                    menuPlanIndex = nil
                    supersetSourcePlan = PreviewSupersetSource(index: index)
                }
            }
        }

    }

    /// Patch 99.10: the same popover for a recorded
    /// exercise with no plan match — the actions edit the
    /// FINISHED workout itself (the recorded row), not the
    /// plan. Swap keeps the recorded sets, Remove deletes
    /// the recorded row, Edit Sets & Reps resizes the
    /// recorded sets and sets every set's reps, and the
    /// superset item groups/unlinks the recorded rows
    /// (recorded order never moves).
    private func previewSessionMenuCard(sessionIndex: Int) -> some View {
        PlatonMenuCard {
            Text("Edits this recorded workout")
                .font(.system(size: PlatonType.caption, weight: .semibold))
                .foregroundStyle(PlatonColor.muted)
                .padding(.horizontal, PlatonLayout.cardPadH)
                .padding(.vertical, PlatonLayout.gapRow)
            PlatonMenuRow(title: "Swap") {
                menuSessionIndex = nil
                swapSessionIndex = sessionIndex
            }
            PlatonMenuRow(title: "Remove") {
                menuSessionIndex = nil
                removeSessionIndex = sessionIndex
            }
            PlatonMenuRow(title: "Edit sets & reps") {
                menuSessionIndex = nil
                editSessionIndex = sessionIndex
            }
            if reorderList(isSession: true) != nil {
                PlatonMenuRow(title: "Reorder exercises") {
                    openReorderPage(isSession: true)
                }
            }
            if isSessionInSupersetGroup(sessionIndex) {
                PlatonMenuRow(title: "Remove from superset") {
                    menuSessionIndex = nil
                    onUngroupSessionExercise?(sessionIndex)
                }
            } else {
                PlatonMenuRow(title: "Create superset with...") {
                    menuSessionIndex = nil
                    supersetSourceSession = PreviewSupersetSource(index: sessionIndex)
                }
            }
        }

    }

    /// `.exs` subline, the editor's `Text`-concatenation form:
    /// the sets run semibold in the text color, the rep range
    /// medium muted. A single rep value prints without a
    /// range dash.
    private func sublineText(for row: PreviewRow, hideSets: Bool) -> Text {
        let repsPart: String? = {
            guard let lower = row.repLower, let upper = row.repUpper else { return nil }
            if lower == upper { return "\(lower) \(lower == 1 ? "rep" : "reps")" }
            return "\(lower)–\(upper) reps"
        }()
        if hideSets {
            return Text(repsPart ?? "")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        }
        var text = Text("\(row.sets) \(row.sets == 1 ? "set" : "sets")")
            .font(.system(size: PlatonType.sub, weight: .semibold))
            .foregroundStyle(PlatonColor.text)
        if let repsPart {
            text = text + Text(" · \(repsPart)")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        }
        return text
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
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .tracking(PlatonType.trackingValue)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, 15)
                Text(warmupPlan.subtitle)
                    .font(.system(size: PlatonType.body, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(Array(warmupPlan.rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Rectangle().fill(PlatonColor.line).frame(height: 1)
                        }
                        HStack(spacing: 11) {
                            Text(row.0)
                                .font(.system(size: PlatonType.body, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                            Spacer()
                            Text(row.1)
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .foregroundStyle(PlatonColor.text)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        .padding(.vertical, PlatonLayout.gap)
                    }
                }
                .padding(.top, 11)
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
        }
    }
}

/// One exercise row on the workout preview. `planIndex` is
/// Row anchors for the kebab popover (Patch 99.9): each
/// row reports its bounds keyed by its plan index, so the
/// popover card can float beside the tapped row the way the
/// reference menu does. Rows with no plan index report
/// nothing.
private struct PreviewMenuAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// the index into the plan's exercises for plan rows and for
/// recorded-session rows mapped to a plan exercise (Patch
/// 99.9), and nil for recorded rows with no plan match —
/// those keep the decorative kebab.
/// Patch 543: one reorderable list in Preview (recorded
/// session or plan), over its visible rows.
private struct PreviewReorderList {
    var isSession: Bool
    var visibleIndices: [Int]
    var subtitle: String
}

/// Patch 543: in-place reorder draft state.
private struct PreviewReorderDraft {
    var list: PreviewReorderList
    var order: [Int]
    var linked: [Bool]
}

private struct PreviewRow: Identifiable {
    let id = UUID()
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
        let muscle = entry.group.capitalized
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exerciseName)
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .tracking(PlatonType.trackingRow)
                                .foregroundStyle(PlatonColor.text)
                            if !meta.isEmpty {
                                Text(meta)
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                        Spacer()
                    }
                    Stepper("Sets: \(sets)", value: $sets, in: 1...8)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    VStack(spacing: 4) {
                        Stepper("From: \(repLower)", value: Binding(
                            get: { repLower },
                            set: { repLower = min($0, repUpper) }
                        ), in: 1...30)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Stepper("To: \(repUpper)", value: Binding(
                            get: { repUpper },
                            set: { repUpper = max($0, repLower) }
                        ), in: 1...30)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: PlatonType.body, weight: .semibold))
                }
                }
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, 15)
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
        let muscle = entry.group.capitalized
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exerciseName)
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .tracking(PlatonType.trackingRow)
                                .foregroundStyle(PlatonColor.text)
                            if !meta.isEmpty {
                                Text(meta)
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                        Spacer()
                    }
                    Stepper("Sets: \(sets)", value: $sets, in: 1...8)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Stepper("Reps: \(reps)", value: $reps, in: 1...30)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Text("This edits the recorded workout itself, not your plan for next time.")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                }
                }
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, 15)
        }
        .overlay {
            if showHistoryConfirm {
                PlatonPopDialog(title: "Change recorded history?", onClose: { showHistoryConfirm = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(historyConfirmText)
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("Change history") {
                            showHistoryConfirm = false
                            onSave(sets, reps)
                        }
                        .platonDanger()
                        .padding(.top, 11)
                        Button("Cancel") { showHistoryConfirm = false }
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .padding(PlatonLayout.dialogButtonPad)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                            .padding(.top, 11)
                    }
                }
            }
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
                        .font(.system(size: PlatonType.sub, weight: .medium))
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
        let subline = muscle.map { "\($0.prefix(1).uppercased() + $0.dropFirst()) · \(exercise.sets) \(exercise.sets == 1 ? "set" : "sets")" } ?? "\(exercise.sets) \(exercise.sets == 1 ? "set" : "sets")"
        return PlatonCard(density: .row, minHeight: PlatonLayout.rowCardHeight) {
        HStack(spacing: PlatonLayout.gap) {
            ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 55)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry?.name ?? exercise.exerciseId)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .tracking(PlatonType.trackingRow)
                Text(subline)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 2)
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
                        .font(.system(size: PlatonType.sub, weight: .medium))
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
        let subline = muscle.map { "\($0.prefix(1).uppercased() + $0.dropFirst()) · \(logged.sets.count) \(logged.sets.count == 1 ? "set" : "sets")" } ?? "\(logged.sets.count) \(logged.sets.count == 1 ? "set" : "sets")"
        return PlatonCard(density: .row, minHeight: PlatonLayout.rowCardHeight) {
        HStack(spacing: PlatonLayout.gap) {
            ExerciseThumbnailView(exerciseId: logged.exerciseId, size: 55)
            VStack(alignment: .leading, spacing: 0) {
                Text(logged.exerciseName)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .tracking(PlatonType.trackingRow)
                Text(subline)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 2)
            }
            Spacer()
        }
        }
    }
}
