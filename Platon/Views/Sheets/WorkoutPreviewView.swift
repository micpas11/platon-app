import SwiftUI
import SwiftData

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

    @Environment(\.dismiss) private var dismiss
    @State private var detailEntry: ExerciseEntry?
    @State private var showWarmup = false
    /// Patch 99.11: the `+` picker sheet — the exercise
    /// list directly, skipping the day editor (and its
    /// name field) entirely.
    @State private var showDayPicker = false
    /// Patch 106 (F9): the picker sheet's detent is pinned —
    /// an unbound multi-detent sheet presented from inside
    /// another sheet opened low and jumped to its resting
    /// height on the first drag. The selection starts at the
    /// intended resting height (.fraction(0.8)) and resets on
    /// dismiss so every open starts there; dragging to .large
    /// still works.
    @State private var dayPickerDetent: PresentationDetent = .fraction(0.8)
    /// Patch 99.6: kebab-menu destinations, holding the index
    /// into `plan.exercises` (never a row id — rows are
    /// re-derived every evaluation).
    @State private var swapPlanIndex: Int?
    @State private var editPlanIndex: Int?
    @State private var supersetSourcePlanIndex: Int?
    @State private var removePlanIndex: Int?
    /// Patch 99.10: kebab-menu destinations for session
    /// rows, mirroring the plan destinations above.
    @State private var menuSessionIndex: Int?
    @State private var swapSessionIndex: Int?
    @State private var editSessionIndex: Int?
    @State private var supersetSourceSessionIndex: Int?
    @State private var removeSessionIndex: Int?
    /// Patch 99.8: the kebab menu's open row. The 99.6
    /// SwiftUI `Menu` never presented on-device; 99.8 used
    /// the live view's bottom-anchored overlay, and 99.9
    /// replaced it with the reference-style popover
    /// (see `previewMenuOverlay`).
    @State private var menuPlanIndex: Int?

    // MARK: - Derived data

    /// Patch 99.11: completed means a recorded session with
    /// at least one exercise — an empty session is not a
    /// completed workout (same rule as the schedule row).
    private var isCompleted: Bool { session.map { !$0.exercises.isEmpty } ?? false }

    private var displayName: String {
        let name = session?.workoutName ?? plan.workoutName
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
        if calendar.isDateInToday(plan.date) { return "Today's Workout" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()),
           calendar.isDate(plan.date, inSameDayAs: tomorrow) {
            return "Tomorrow's Workout"
        }
        if isCompleted { return "Completed · \(dateStr)" }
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
    private var sourceExerciseIds: [String] {
        plan.exercises.map(\.exerciseId)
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
        let library = ExerciseLibrary.loadAll()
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
            let planOnlyRows = plan.exercises.enumerated().filter { !claimedPlanIndices.contains($0.offset) }.map { index, programExercise in
                PreviewRow(
                    exerciseId: programExercise.exerciseId,
                    name: library.first { $0.id == programExercise.exerciseId }?.name ?? programExercise.exerciseId,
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
        return plan.exercises.enumerated().map { index, programExercise in
            PreviewRow(
                exerciseId: programExercise.exerciseId,
                name: library.first { $0.id == programExercise.exerciseId }?.name ?? programExercise.exerciseId,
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

    /// Patch 100 (M27): the plan row that is the same entry
    /// as a session-only row — the row the session-menu
    /// Remove must delete together with the recorded row, so
    /// the plan cannot resurrect the old exercise once the
    /// session empties and the preview falls back to plan
    /// rows. The match is positional (same index), and only
    /// when the two lists are the same length: a live swap
    /// changes the id at a position without changing the
    /// count, while a live-added row makes the session longer
    /// (or sits past the plan's end), so it has no plan
    /// counterpart to delete. A same-id plan row would
    /// already have claimed this session row in `rows` and
    /// opened the plan menu instead, so if the id appears
    /// anywhere in the plan (a duplicate or a reorder) the
    /// match is not guessed — the plan is left alone. This
    /// helper only ever runs for session-menu Remove; plan-
    /// menu Remove keeps the M30 behavior (plan row only,
    /// recorded row stays history).
    private func matchingPlanIndex(forSessionIndex sessionIndex: Int) -> Int? {
        guard let session,
              session.exercises.indices.contains(sessionIndex),
              plan.exercises.indices.contains(sessionIndex),
              session.exercises.count == plan.exercises.count else { return nil }
        let logged = session.exercises[sessionIndex]
        guard !plan.exercises.contains(where: { $0.exerciseId == logged.exerciseId }) else { return nil }
        return sessionIndex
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

    /// The reference sets one label, always "Start Workout"
    /// (v.126 L36712; no done-day variant exists). The
    /// completed-day "View Workout" label follows the user's
    /// preview screenshot instead — flagged.
    private var ctaLabel: String {
        isCompleted ? "View Workout" : "Start Workout"
    }

    // MARK: - Warmup (verbatim v.126 `wo-warm` action)

    /// Lower-body check (v.126 L36766–36768): any item whose
    /// group is Quadriceps / Hamstrings / Glutes & Hips /
    /// Calves. The native bundle's group taxonomy uses the
    /// uppercase keys QUADRICEPS / HAMSTRINGS / GLUTES /
    /// CALVES — the mapping is flagged.
    private var isLowerBodyDay: Bool {
        let library = ExerciseLibrary.loadAll()
        let lowerGroups: Set<String> = ["QUADRICEPS", "HAMSTRINGS", "GLUTES", "CALVES"]
        return sourceExerciseIds.contains { id in
            guard let entry = library.first(where: { $0.id == id }) else { return false }
            return lowerGroups.contains(entry.group)
        }
    }

    private var warmupRows: [(String, String)] {
        isLowerBodyDay ? [
            ("Easy bike or incline walk", "5 min"),
            ("Bodyweight squats", "10 reps"),
            ("Leg swings, front-to-back", "10 each side"),
            ("Ramp-up sets of your first exercise", "2 light sets"),
        ] : [
            ("Easy bike or rower", "5 min"),
            ("Band pull-aparts", "15 reps"),
            ("Arm circles", "10 each way"),
            ("Ramp-up sets of your first exercise", "2 light sets"),
        ]
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    headerView
                        .padding(.top, PlatonLayout.margin)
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
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
            }
            footerView
        }
        .background(PlatonField())
        .overlayPreferenceValue(PreviewMenuAnchorKey.self) { anchors in
            previewMenuOverlay(anchors: anchors)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .navigationDestination(isPresented: Binding(
            get: { detailEntry != nil },
            set: { if !$0 { detailEntry = nil } }
        )) {
            if let entry = detailEntry {
                ExerciseDetailView(entry: entry)
            }
        }
        // Patch 99.11: the `+` picker — a partial sheet with
        // the exercise list directly. Picks go to the day
        // only (parent handler); already-listed exercises
        // show "Added". Patch 100 (M5): no `excludeCardio` —
        // the default (false) applies, so Cardio appears in
        // this fresh pick list.
        .sheet(isPresented: $showDayPicker, onDismiss: { dayPickerDetent = .fraction(0.8) }) {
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
            }
            // Patch 100: taller partial sheet. Patch 106 (F9):
            // detent pinned via selection (see dayPickerDetent).
            .presentationDetents([.fraction(0.8), .large], selection: $dayPickerDetent)
            .presentationDragIndicator(.visible)
            .presentationBackgroundInteraction(.enabled)
        }
        // Patch 99.6: kebab-menu destinations. The swap sheet
        // is a partial sheet (Patch 99.11), fed the plan
        // exercise's id + name.
        .sheet(isPresented: Binding(
            get: { swapPlanIndex != nil },
            set: { if !$0 { swapPlanIndex = nil } }
        )) {
            if let index = swapPlanIndex,
               plan.exercises.indices.contains(index),
               let entry = ExerciseLibrary.loadAll().first(where: { $0.id == plan.exercises[index].exerciseId }) {
                PlatonSheet {
                    SwapExerciseSheet(exerciseId: entry.id, exerciseName: entry.name) { replacement in
                        onSwapPlanExercise?(index, replacement)
                        swapPlanIndex = nil
                    }
                }
                // Patch 100: taller partial sheet.
                .presentationDetents([.fraction(0.8)])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled)
            }
        }
        // Patch 99.10: the session-row swap — the same
        // partial sheet, fed the recorded exercise's id +
        // name, so it suggests alternatives to what was
        // actually done.
        .sheet(isPresented: Binding(
            get: { swapSessionIndex != nil },
            set: { if !$0 { swapSessionIndex = nil } }
        )) {
            if let index = swapSessionIndex,
               let session, session.exercises.indices.contains(index),
               let entry = ExerciseLibrary.loadAll().first(where: { $0.id == session.exercises[index].exerciseId }) {
                PlatonSheet {
                    SwapExerciseSheet(exerciseId: entry.id, exerciseName: entry.name) { replacement in
                        onSwapSessionExercise?(index, replacement)
                        swapSessionIndex = nil
                    }
                }
                // Patch 100: taller partial sheet.
                .presentationDetents([.fraction(0.8)])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled)
            }
        }
        .sheet(isPresented: Binding(
            get: { editPlanIndex != nil },
            set: { if !$0 { editPlanIndex = nil } }
        )) {
            if let index = editPlanIndex,
               plan.exercises.indices.contains(index) {
                let exercise = plan.exercises[index]
                let name = ExerciseLibrary.loadAll().first { $0.id == exercise.exerciseId }?.name ?? exercise.exerciseId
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
                .presentationDetents([.fraction(0.8), .large])
            }
        }
        .sheet(isPresented: Binding(
            get: { supersetSourcePlanIndex != nil },
            set: { if !$0 { supersetSourcePlanIndex = nil } }
        )) {
            if let sourceIndex = supersetSourcePlanIndex,
               plan.exercises.indices.contains(sourceIndex) {
                PlanSupersetPickerSheet(sourceIndex: sourceIndex, exercises: plan.exercises) { partnerIndex in
                    onGroupPlanSuperset?(sourceIndex, partnerIndex)
                    supersetSourcePlanIndex = nil
                } onCancel: {
                    supersetSourcePlanIndex = nil
                }
            }
        }

        // Patch 99.10: session-row destinations. Edit
        // resizes the recorded sets; the superset picker
        // groups recorded rows without moving them.
        .sheet(isPresented: Binding(
            get: { editSessionIndex != nil },
            set: { if !$0 { editSessionIndex = nil } }
        )) {
            if let index = editSessionIndex,
               let session, session.exercises.indices.contains(index) {
                let logged = session.exercises[index]
                EditSessionSetsSheet(
                    exerciseId: logged.exerciseId,
                    exerciseName: logged.exerciseName,
                    sets: logged.sets.count,
                    reps: logged.sets.first?.reps ?? 10
                ) { sets, reps in
                    onEditSessionSets?(index, sets, reps)
                    editSessionIndex = nil
                } onCancel: {
                    editSessionIndex = nil
                }
                // Patch 100: taller sheet, matching the
                // exercise-browser sheets.
                .presentationDetents([.fraction(0.8), .large])
            }
        }
        .sheet(isPresented: Binding(
            get: { supersetSourceSessionIndex != nil },
            set: { if !$0 { supersetSourceSessionIndex = nil } }
        )) {
            if let sourceIndex = supersetSourceSessionIndex,
               let session, session.exercises.indices.contains(sourceIndex) {
                SessionSupersetPickerSheet(sourceIndex: sourceIndex, exercises: session.exercises) { partnerIndex in
                    onGroupSessionSuperset?(sourceIndex, partnerIndex)
                    supersetSourceSessionIndex = nil
                } onCancel: {
                    supersetSourceSessionIndex = nil
                }
            }
        }
        // Session Remove confirms first, mirroring the
        // plan remove dialog — the copy names the finished
        // workout, since the recorded row is what goes.
        // Patch 100 (M27): confirming also removes the
        // matching plan row (see `matchingPlanIndex`), so
        // the whole entry goes and the old exercise cannot
        // resurrect from the plan fallback. The match is
        // resolved BEFORE either callback runs, from the
        // unmutated plan/session state; the two callbacks
        // address independent arrays, so neither index is
        // shifted by the other removal. Plan-menu Remove is
        // untouched (M30: plan row only, recorded row stays).

        .sheet(isPresented: $showWarmup) { warmupSheet }
        // Patch 126 (P10): the two Remove confirms as custom
        // centered dialogs (title + message verbatim, mirroring
        // the live view), above the sheets. One grouped overlay:
        // the plan and session removes are mutually exclusive.
        .overlay {
            if let planIndex = removePlanIndex {
                PlatonPopDialog(title: "Remove this exercise?", onClose: { removePlanIndex = nil }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("The exercise and all its sets will be removed from this workout.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("Remove") {
                            onRemovePlanExercise?(planIndex)
                            removePlanIndex = nil
                        }
                        .platonPopStart()
                        .padding(.top, 14)
                        Button("Cancel") { removePlanIndex = nil }
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .padding(11)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                            .padding(.top, 14)
                    }
                }
            } else if let sessionIndex = removeSessionIndex {
                PlatonPopDialog(title: "Remove this exercise?", onClose: { removeSessionIndex = nil }) {
                    VStack(alignment: .leading, spacing: 0) {
                        // Patch 100 (M27): confirming also removes the
                        // matching plan row (see `matchingPlanIndex`), so
                        // the whole entry goes and the old exercise cannot
                        // resurrect from the plan fallback. The match is
                        // resolved BEFORE either callback runs, from the
                        // unmutated plan/session state.
                        if matchingPlanIndex(forSessionIndex: sessionIndex) != nil {
                            Text("The recorded exercise and all its sets will be removed from this finished workout, and the matching exercise will be removed from the day's plan so it cannot return.")
                                .font(.system(size: PlatonType.body))
                                .lineSpacing(16 * 0.55)
                                .padding(.top, 8)
                        } else {
                            Text("The recorded exercise and all its sets will be removed from this finished workout.")
                                .font(.system(size: PlatonType.body))
                                .lineSpacing(16 * 0.55)
                                .padding(.top, 8)
                        }
                        Button("Remove") {
                            let planIndex = matchingPlanIndex(forSessionIndex: sessionIndex)
                            onRemoveSessionExercise?(sessionIndex)
                            if let planIndex {
                                onRemovePlanExercise?(planIndex)
                            }
                            removeSessionIndex = nil
                        }
                        .platonPopStart()
                        .padding(.top, 14)
                        Button("Cancel") { removeSessionIndex = nil }
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .padding(11)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                            .padding(.top, 14)
                    }
                }
            }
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
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 36, height: 36)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to schedule")
            VStack(alignment: .leading, spacing: 2) {
                Text(eyebrowText)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                HStack(alignment: .center, spacing: 6) {
                    Text(displayName)
                        .font(.system(size: PlatonType.title, weight: .bold))
                        .tracking(-0.52)
                        .foregroundStyle(PlatonColor.text)
                    // Edit pencil: screenshot-only chrome (no
                    // v.126 counterpart — flagged). Same
                    // destination as the day editor.
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit workout")
                }
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onOpenLibrary) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(width: 40, height: 40)
                    .background(PlatonColor.linkSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(PlatonColor.glassLine, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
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
                .tracking(-0.27)
                .foregroundStyle(PlatonColor.text)
            Spacer()
            Button { showDayPicker = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add an exercise from the Exercise Library")
        }
        .padding(.top, 26)
        .padding(.bottom, 6)
    }

    /// `.wo-rest-note` (verbatim copy): muted, body, margin-top
    /// 16. The `+` it names opens the exercise picker, not the
    /// day editor — flagged.
    private var emptyNote: some View {
        Text("No exercises recorded for this workout yet. Tap + to build it from the Exercise Library.")
            .font(.system(size: PlatonType.body))
            .foregroundStyle(PlatonColor.muted)
            .padding(.top, 16)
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
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            ForEach(group.indices, id: \.self) { index in
                exerciseRow(group[index], isGroupFirst: index == 0, groupSets: group[0].sets)
            }
        }
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow))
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
        return HStack(spacing: 13) {
            Button {
                if let entry = ExerciseLibrary.loadAll().first(where: { $0.id == row.exerciseId }) {
                    detailEntry = entry
                }
            } label: {
                HStack(spacing: 13) {
                    ExerciseThumbnailView(exerciseId: row.exerciseId, size: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        if isSupersetFirst {
                            HStack(spacing: 3) {
                                Text("\(groupSets) SETS • SUPERSET")
                                    .font(.system(size: PlatonType.sub, weight: .semibold))
                                    .tracking(0.5)
                                    .foregroundStyle(PlatonColor.accent)
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(PlatonColor.accent)
                            }
                        }
                        Text(row.name)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .tracking(-0.16)
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        sublineText(for: row, hideSets: isSupersetFirst)
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        // Patch 99.9: report the row's bounds for the kebab
        // popover, keyed by the menu's target index — the
        // plan index when mapped, else the session index
        // (Patch 99.10). Nothing when the row has neither.
        .anchorPreference(key: PreviewMenuAnchorKey.self, value: .bounds) { anchor in
            (row.planIndex ?? row.sessionIndex).map { [$0: anchor] } ?? [:]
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
        .buttonStyle(.plain)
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
    private func previewMenuOverlay(anchors: [Int: Anchor<CGRect>]) -> some View {
        let anchorIndex = menuPlanIndex ?? menuSessionIndex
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
                        .padding(.trailing, 16)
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
        VStack(alignment: .leading, spacing: 0) {
            PreviewMenuButton(title: "Swap") {
                menuPlanIndex = nil
                swapPlanIndex = index
            }
            PreviewMenuButton(title: "Remove") {
                menuPlanIndex = nil
                removePlanIndex = index
            }
            PreviewMenuButton(title: "Edit Sets & Reps") {
                menuPlanIndex = nil
                editPlanIndex = index
            }
            if isPlanInSupersetGroup(index) {
                PreviewMenuButton(title: "Remove from superset") {
                    menuPlanIndex = nil
                    onUngroupPlanExercise?(index)
                }
            } else {
                PreviewMenuButton(title: "Superset with...") {
                    menuPlanIndex = nil
                    supersetSourcePlanIndex = index
                }
            }
        }
        .padding(8)
        .frame(width: 232)
        .background(PlatonColor.surfaceSolid)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlatonColor.glassLine, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 24, x: 0, y: 12)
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
        VStack(alignment: .leading, spacing: 0) {
            PreviewMenuButton(title: "Swap") {
                menuSessionIndex = nil
                swapSessionIndex = sessionIndex
            }
            PreviewMenuButton(title: "Remove") {
                menuSessionIndex = nil
                removeSessionIndex = sessionIndex
            }
            PreviewMenuButton(title: "Edit Sets & Reps") {
                menuSessionIndex = nil
                editSessionIndex = sessionIndex
            }
            if isSessionInSupersetGroup(sessionIndex) {
                PreviewMenuButton(title: "Remove from superset") {
                    menuSessionIndex = nil
                    onUngroupSessionExercise?(sessionIndex)
                }
            } else {
                PreviewMenuButton(title: "Superset with...") {
                    menuSessionIndex = nil
                    supersetSourceSessionIndex = sessionIndex
                }
            }
        }
        .padding(8)
        .frame(width: 232)
        .background(PlatonColor.surfaceSolid)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlatonColor.glassLine, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 24, x: 0, y: 12)
    }

    /// `.exs` subline, the editor's `Text`-concatenation form:
    /// the sets run semibold in the text color, the rep range
    /// medium muted. A single rep value prints without a
    /// range dash.
    private func sublineText(for row: PreviewRow, hideSets: Bool) -> Text {
        let repsPart: String? = {
            guard let lower = row.repLower, let upper = row.repUpper else { return nil }
            if lower == upper { return "\(lower) reps" }
            return "\(lower)–\(upper) reps"
        }()
        if hideSets {
            return Text(repsPart ?? "")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        }
        var text = Text("\(row.sets) sets")
            .font(.system(size: PlatonType.sub, weight: .semibold))
            .foregroundStyle(PlatonColor.text)
        if let repsPart {
            text = text + Text(" · \(repsPart)")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        }
        return text
    }

    /// The codebase kebab geometry (three 3pt dots, 2.8pt
    /// spacing, faint) — `WkKebabGlyph` is private to
    /// WorkoutView.swift, so the glyph is drawn inline.
    private var previewKebab: some View {
        VStack(spacing: 2.8) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().frame(width: 3, height: 3)
            }
        }
        .frame(width: 20, height: 20)
        .foregroundStyle(PlatonColor.faint)
    }

    // MARK: - Footer (`.wo-actions`)

    /// `.wo-actions`: static footer, border-top 1px line,
    /// sheet background, padding 14/0/4. Explicit footer: the
    /// last child of the root VStack (Patch 71), NOT a bottom
    /// safe-area inset — the nested inset never rendered on a
    /// real iPhone (the tab bar already reserves the bottom safe
    /// area; the same defect hid the Add Beverage create-drink
    /// button). "See Warmup"
    /// (`.wo-warm`: 1.5px link border, link-light text,
    /// 600/16, r99, min-height 52) + Start (shared
    /// `.platonPrimary()`, 52pt — the reference `.wo-start`
    /// is 54pt; the 2pt delta is a shared-component question,
    /// flagged, not a local override). No `.active`/volt
    /// state: v.126 only ever REMOVES the class, never adds
    /// it — the rule is dead code there.
    private var footerView: some View {
        VStack(spacing: 10) {
            Button("See Warmup") { showWarmup = true }
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.linkLight)
                .frame(maxWidth: .infinity, minHeight: 52)
                .overlay(
                    RoundedRectangle(cornerRadius: 99)
                        .stroke(PlatonColor.accent, lineWidth: 1.5)
                )
            Button(ctaLabel, action: onStart)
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
    /// margin-top 22) + `.dbrand` (verbatim: "About 8 minutes
    /// before your first working set", body 16/500 muted,
    /// margin-top 4) + `.facts` list (margin-top 14; rows
    /// 12pt vertical, border-top 1px line, first row none;
    /// fk muted 500, fv 600 tabular, no wrap).
    private var warmupSheet: some View {
        PlatonSheetScaffold(title: "Warmup", onDismiss: { showWarmup = false }, cancelLabel: nil) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Before \(displayName)")
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, 22)
                Text("About 8 minutes before your first working set")
                    .font(.system(size: PlatonType.body, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(Array(warmupRows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Rectangle().fill(PlatonColor.line).frame(height: 1)
                        }
                        HStack(spacing: 16) {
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
                        .padding(.vertical, 12)
                    }
                }
                .padding(.top, 14)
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
    static var defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// the index into the plan's exercises for plan rows and for
/// recorded-session rows mapped to a plan exercise (Patch
/// 99.9), and nil for recorded rows with no plan match —
/// those keep the decorative kebab.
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

/// Patch 99.6: "Edit Sets & Reps" sheet for one plan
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
        guard let entry = ExerciseLibrary.loadAll().first(where: { $0.id == exerciseId }) else { return "" }
        let muscle = entry.group.capitalized
        return entry.equipment.isEmpty ? muscle : "\(muscle) · \(entry.equipment)"
    }

    var body: some View {
        PlatonSheetScaffold(
            title: "Edit Sets & Reps",
            onDismiss: onCancel,
            cancelLabel: "Cancel",
            doneLabel: "Done",
            onDone: { onSave(sets, repLower, repUpper) }
        ) {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 13) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(PlatonColor.surface2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(PlatonColor.line, lineWidth: 1)
                                )
                            ExerciseThumbnailView(exerciseId: exerciseId, size: 60)
                        }
                        .frame(width: 60, height: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exerciseName)
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .tracking(-0.16)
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
                        .font(.system(size: PlatonType.sub))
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
                    .font(.system(size: PlatonType.sub))
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow))
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, 22)
        }
    }
}

/// Patch 99.10: "Edit Sets & Reps" sheet for one RECORDED
/// exercise — the day editor's exercise card (thumbnail +
/// name + muscle · equipment), with a Sets stepper and a
/// single Reps stepper. Recorded sets have no rep range:
/// saving resizes the recorded sets and sets every set's
/// reps to the one value; each set's weight, type, and
/// notes are kept, and new sets start uncompleted at 0 lb.
private struct EditSessionSetsSheet: View {
    var exerciseId: String
    var exerciseName: String
    var onSave: (Int, Int) -> Void
    var onCancel: () -> Void

    @State private var sets: Int
    @State private var reps: Int

    init(exerciseId: String, exerciseName: String, sets: Int, reps: Int, onSave: @escaping (Int, Int) -> Void, onCancel: @escaping () -> Void) {
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.onSave = onSave
        self.onCancel = onCancel
        _sets = State(initialValue: sets)
        _reps = State(initialValue: reps)
    }

    /// "Muscle · equipment", the day editor's meta line.
    private var meta: String {
        guard let entry = ExerciseLibrary.loadAll().first(where: { $0.id == exerciseId }) else { return "" }
        let muscle = entry.group.capitalized
        return entry.equipment.isEmpty ? muscle : "\(muscle) · \(entry.equipment)"
    }

    var body: some View {
        PlatonSheetScaffold(
            title: "Edit Sets & Reps",
            onDismiss: onCancel,
            cancelLabel: "Cancel",
            doneLabel: "Done",
            onDone: { onSave(sets, reps) }
        ) {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 13) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(PlatonColor.surface2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(PlatonColor.line, lineWidth: 1)
                                )
                            ExerciseThumbnailView(exerciseId: exerciseId, size: 60)
                        }
                        .frame(width: 60, height: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exerciseName)
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .tracking(-0.16)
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
                        .font(.system(size: PlatonType.sub))
                    Stepper("Reps: \(reps)", value: $reps, in: 1...30)
                        .font(.system(size: PlatonType.sub))
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow))
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, 22)
        }
    }
}

/// Patch 99.6: "Superset with..." partner picker for one plan
/// exercise — the live view's `SupersetPickerSheet` over
/// program exercises. Rows are the day's other exercises
/// (any exercise id except the source's), excluding members
/// of the source's own group (picking one would be a no-op);
/// exercises already grouped with others stay pickable, and
/// the merge handles them. Tapping a row groups the two
/// (the parent's merge reorders non-adjacent groups, as the
/// reference splice does) and closes the sheet.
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
            title: "Create Superset",
            onDismiss: onCancel,
            cancelLabel: "Cancel"
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Group \(sourceName) with another exercise in this workout. They will share one card and one rest timer.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                        .padding(.top, 8)
                        .padding(.bottom, 6)
                    if otherIndices.isEmpty {
                        // `SheetNote` is private to
                        // WorkoutView.swift; the empty copy
                        // renders as plain muted note text.
                        Text("There are no other exercises in this workout yet — add one first, then group them.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(3)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(otherIndices, id: \.self) { index in
                                Button {
                                    onPick(index)
                                } label: {
                                    supersetRow(index)
                                }
                                .buttonStyle(.plain)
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
        ExerciseLibrary.loadAll().first { $0.id == source.exerciseId }?.name ?? source.exerciseId
    }

    /// `.swap-row` geometry, mirroring the live picker's row:
    /// gap 13, padding 9/16, r24, min-height 76, surface
    /// fill; name 16/600, subline 14/500 muted tabular —
    /// "muscle · N sets" with the prescribed set count.
    private func supersetRow(_ index: Int) -> some View {
        let exercise = exercises[index]
        let entry = ExerciseLibrary.loadAll().first { $0.id == exercise.exerciseId }
        let muscle = entry?.primaryMuscles.first ?? entry?.group
        let subline = muscle.map { "\($0) · \(exercise.sets) sets" } ?? "\(exercise.sets) sets"
        return HStack(spacing: 13) {
            ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 60)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry?.name ?? exercise.exerciseId)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .tracking(-0.16)
                Text(subline)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 2)
            }
            Spacer()
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }
}

/// Patch 99.10: "Superset with..." partner picker for one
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
            title: "Create Superset",
            onDismiss: onCancel,
            cancelLabel: "Cancel"
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Group \(exercises[sourceIndex].exerciseName) with a neighboring exercise in this finished workout. They will share one card. Recorded order never moves.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                        .padding(.top, 8)
                        .padding(.bottom, 6)
                    if eligibleIndices.isEmpty {
                        // `SheetNote` is private to
                        // WorkoutView.swift; the empty copy
                        // renders as plain muted note text.
                        Text("There is no neighboring exercise to group with yet — add one first, then group them.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(3)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(eligibleIndices, id: \.self) { index in
                                Button {
                                    onPick(index)
                                } label: {
                                    supersetRow(index)
                                }
                                .buttonStyle(.plain)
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
        let entry = ExerciseLibrary.loadAll().first { $0.id == logged.exerciseId }
        let muscle = entry?.primaryMuscles.first ?? entry?.group
        let subline = muscle.map { "\($0) · \(logged.sets.count) sets" } ?? "\(logged.sets.count) sets"
        return HStack(spacing: 13) {
            ExerciseThumbnailView(exerciseId: logged.exerciseId, size: 60)
            VStack(alignment: .leading, spacing: 0) {
                Text(logged.exerciseName)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .tracking(-0.16)
                Text(subline)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 2)
            }
            Spacer()
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }
}

/// Patch 99.8: one row of the kebab menu overlay —
/// `LiveMenuButton` (`WorkoutView.swift`), mirrored: the
/// reference `.live-menu button` is 46pt TOTAL, so the frame
/// goes last and the padding counts toward the 46; pressed
/// fill `surfaceSecondary`, r11 clip. (`LiveMenuButton`
/// itself is private to WorkoutView.swift.)
private struct PreviewMenuButton: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.text)
                .padding(.vertical, 11)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        }
        .buttonStyle(PreviewMenuButtonStyle())
    }
}

private struct PreviewMenuButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? PlatonColor.surfaceSecondary : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 11))
    }
}
