import SwiftUI
import SwiftData
import UIKit

// MARK: - Week schedule
//
// The week is read from the ACTIVE TrainingProgram (persisted), so
// workouts are created once and saved — never rebuilt from scratch
// each week. A day's template exercises ride along in the plan so
// opening the workout preloads them. With no program, days fall
// back to recorded sessions (Sunday rest), exactly as before.

private struct WeekDayPlan: Identifiable {
    let id = UUID()
    var date: Date
    var workoutName: String
    var isRest: Bool
    var exercises: [ProgramExercise] = []
}

struct WorkoutView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var weekPlans: [WeekDayPlan] = []
    @State private var builtWeekStart: Date?
    @State private var expandedDay: Date?
    @State private var showAddActivity = false
    @State private var addActivityDay: Date = Date()
    @State private var showLiveWorkout = false
    @State private var liveWorkoutName = ""
    @State private var liveWorkoutDate: Date = Date()
    @State private var liveWorkoutTemplate: [LoggedExercise] = []
    @State private var liveSessionToReview: WorkoutSession?
    @State private var showLibrary = false
    @State private var showReorder = false
    @State private var swapDay: WeekDayPlan?
    @State private var showPrograms = false
    @State private var showProgramWizard = false
    @State private var showReviews = false
    @State private var showEvolves = false
    @State private var showAccessory = false
    @State private var editingProgram: TrainingProgram?
    @State private var editingWeekday: Int = 2
    /// Which program the current week plans were built from
    /// (SwiftData identity, nil = no program). `savePlanEdits`
    /// must never write assignments built from one program into
    /// a different program — see its guard.
    @State private var builtForProgramID: PersistentIdentifier?
    @State private var deleteWorkoutPlan: WeekDayPlan?
    @State private var showDeleteWorkoutAlert = false

    private var profile: Profile? { profiles.first }

    /// The active program, if one is saved. At most one program is
    /// active: activating one deactivates the rest (see ProgramsView).
    /// No fallback to `programs.first`: a saved-but-inactive
    /// program (e.g. "Save to Library") is NOT the active program,
    /// and nil means the setup card, not a silent program.
    private var activeProgram: TrainingProgram? {
        programs.first { $0.isActive }
    }

    private var weekStart: Date {
        Calendar.current.startOfWeek(for: Date(), weekStart: profile?.weekStart ?? .monday)
    }

    /// The dominant effort rating of the most recent recorded
    /// session (the highest effort present wins ties), for the
    /// fatigue check-in's context line. Nil when nothing is logged.
    private var lastSessionEffort: Effort? {
        guard let latest = sessions.first else { return nil }
        let efforts = latest.exercises.flatMap(\.sets).compactMap(\.effort)
        if efforts.contains(.max) { return .max }
        if efforts.contains(.ideal) { return .ideal }
        return efforts.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    if profile?.mesocycleEnabled == true, let profile {
                        mesocycleBlock(profile: profile)
                    }

                    if activeProgram == nil {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("No workout program yet")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Text("Answer a few questions and Platón will build your weekly program. You can also build one from scratch.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                                Button("Set Up Your Program") { showProgramWizard = true }
                                    .platonPrimary()
                            }
                        }
                    } else if let program = activeProgram {
                        HStack {
                            Text("Program: \(program.name)")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                            Spacer()
                            Button("Programs") { showPrograms = true }
                                .font(.system(size: PlatonType.sub))
                        }
                    }

                    // Reference title (Patch 41): large bold heading
                    // with the overflow menu at its right — the SAME
                    // menu the toolbar button opened, same four
                    // actions, only the glyph/position changed.
                    // The inline "Workout" navigation title above
                    // is kept, as on the other tab roots.
                    HStack(alignment: .top) {
                        Text("This Week's Schedule")
                            .font(.system(size: PlatonType.hero, weight: .bold))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Menu {
                            Button("Programs") { showPrograms = true }
                            Button("Progress reviews") { showReviews = true }
                            Button("How your plan evolves") { showEvolves = true }
                            Button("Accessory workouts") { showAccessory = true }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                                .padding(6)
                        }
                    }
                    if weekPlans.isEmpty {
                        PlatonEmptyState(message: "No workouts scheduled this week.", systemImage: "calendar")
                    } else {
                        ForEach(weekPlans) { plan in
                            dayRow(plan)
                        }
                    }

                    // Reference bottom card (Patch 41): the SAME
                    // exercise-library destination as the old plain
                    // button, with the count computed from the
                    // bundle — never hard-coded.
                    Button {
                        showLibrary = true
                    } label: {
                        PlatonCard {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(PlatonColor.accent.opacity(0.12))
                                        .frame(width: 44, height: 44)
                                    Image(systemName: "book.fill")
                                        .font(.system(size: PlatonType.title2))
                                        .foregroundStyle(PlatonColor.accent)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Exercise Database")
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                        .foregroundStyle(.primary)
                                    Text("\(ExerciseLibrary.loadAll().count) exercises · form guides, videos & history")
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: PlatonType.title3))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            .navigationTitle("Workout")
            .navigationBarTitleDisplayMode(.inline)
            // No toolbar menu: the overflow menu lives in the
            // "This Week's Schedule" title row (Patch 41).
            .onAppear {
                buildWeekIfNeeded()
                // Collapsed by default whenever the tab is opened.
                expandedDay = nil
            }
            // RETAINED as sheets (Patch 28, flagged): ProgramsView,
            // ProgressReviewsView, PlanEvolvesView, and
            // AccessoryWorkoutsView each own their own
            // NavigationStack in ProgramViews.swift (out of scope
            // here), so pushing them would nest stacks. They stay
            // the flow's one sheet each until that file gains the
            // `isPushed` dual mode the wizard/day editor already
            // have; see the Patch 28 report.
            .sheet(isPresented: $showPrograms, onDismiss: {
                // Program switches, activations, and deletions
                // happen inside ProgramsView: rebuild the week
                // from whichever program is active now.
                builtWeekStart = nil
                buildWeekIfNeeded()
                // Collapsed by default on return to the schedule.
                expandedDay = nil
            }) {
                ProgramsView()
            }
            // PUSHED (Patch 28): the wizard renders without its own
            // stack when `isPushed` (the Programs/Accessory
            // precedent), so it pushes onto this tab's single
            // NavigationStack instead of stacking a sheet. The
            // onChange below replaces the old sheet onDismiss
            // rebuild: popping the push clears the binding.
            .navigationDestination(isPresented: $showProgramWizard) {
                ProgramSetupWizardView(isPushed: true) { _ in }
            }
            .onChange(of: showProgramWizard) { _, isShowing in
                // The wizard may have created/started a program:
                // rebuild the week from the active program now.
                if !isShowing {
                    builtWeekStart = nil
                    buildWeekIfNeeded()
                    expandedDay = nil
                }
            }
            .sheet(isPresented: $showReviews, onDismiss: {
                // Reviews can apply changes to the saved program
                // templates: rebuild the week from them.
                builtWeekStart = nil
                buildWeekIfNeeded()
                expandedDay = nil
            }) {
                ProgressReviewsView()
            }
            .sheet(isPresented: $showEvolves, onDismiss: { expandedDay = nil }) {
                PlanEvolvesView()
            }
            .sheet(isPresented: $showAccessory, onDismiss: { expandedDay = nil }) {
                AccessoryWorkoutsView()
            }
            // PUSHED (Patch 28): the day editor renders without its
            // own stack when `isPushed`, so it pushes onto this
            // tab's single NavigationStack. Its Cancel/Save
            // dismiss pops the push; the binding setter clears
            // the edited program.
            .navigationDestination(isPresented: Binding(
                get: { editingProgram != nil },
                set: { if !$0 { editingProgram = nil } }
            )) {
                if let program = editingProgram {
                    ProgramDayEditorView(program: program, weekday: editingWeekday, isPushed: true) {
                        // The editor saved into the program: rebuild
                        // the week from it.
                        builtWeekStart = nil
                        buildWeekIfNeeded()
                    }
                }
            }
            // PUSHED (Patch 28): AddActivityView is defined in this
            // file with no own NavigationStack anymore, so it
            // pushes onto this tab's single NavigationStack.
            // Popping it (back arrow or Cancel) collapses the day
            // again, per the collapsed-by-default rule.
            .navigationDestination(isPresented: $showAddActivity) {
                AddActivityView(date: addActivityDay)
            }
            .onChange(of: showAddActivity) { _, isShowing in
                if !isShowing { expandedDay = nil }
            }
            .fullScreenCover(isPresented: $showLiveWorkout) {
                LiveWorkoutView(workoutName: liveWorkoutName, date: liveWorkoutDate, existingSession: nil, profile: profile, templateExercises: liveWorkoutTemplate)
            }
            .fullScreenCover(isPresented: Binding(
                get: { liveSessionToReview != nil },
                set: { if !$0 { liveSessionToReview = nil; expandedDay = nil } }
            )) {
                if let session = liveSessionToReview {
                    LiveWorkoutView(workoutName: session.workoutName, date: session.date, existingSession: session, profile: profile)
                }
            }
            // PUSHED (Patch 28): the library and the reorder page are
            // defined in this file with no own NavigationStack
            // anymore, so they push onto this tab's single
            // NavigationStack. The live-workout covers below stay
            // fullScreenCover by design (a full-screen flow, the
            // same treatment as accessory live workouts).
            .navigationDestination(isPresented: $showLibrary) {
                ExerciseLibraryView()
            }
            .onChange(of: showLibrary) { _, isShowing in
                if !isShowing { expandedDay = nil }
            }
            .navigationDestination(isPresented: $showReorder) {
                ReorderSheet(plans: $weekPlans)
            }
            .onChange(of: showReorder) { _, isShowing in
                // Persist reorder edits into the program when the
                // sheet closes, and collapse the day on return
                // (P-05).
                if !isShowing { savePlanEdits(); expandedDay = nil }
            }
            .onChange(of: swapDay?.id) { _, newId in
                // Collapsed by default on return from Swap (P-05).
                if newId == nil { expandedDay = nil }
            }
            .onChange(of: editingProgram == nil) { _, isNil in
                // Collapsed by default on return from the day
                // editor (P-05).
                if isNil { expandedDay = nil }
            }
            .onChange(of: showLiveWorkout) { _, isShowing in
                // Collapsed by default on return from a workout.
                if !isShowing { expandedDay = nil }
            }
            .alert("Delete this workout?", isPresented: $showDeleteWorkoutAlert) {
                Button("Delete", role: .destructive) {
                    if let plan = deleteWorkoutPlan { deleteWorkout(for: plan) }
                    deleteWorkoutPlan = nil
                }
                Button("Cancel", role: .cancel) { deleteWorkoutPlan = nil }
            } message: {
                if let plan = deleteWorkoutPlan,
                   sessions.first(where: { $0.date.isSameDay(as: plan.date) }) != nil {
                    Text("This day is already completed. The recorded session and the program template for this weekday are kept — deleting only removes the scheduled workout from this week's view.")
                } else {
                    Text("This removes the workout and its template exercises for this weekday from the saved program. Next week this weekday will be empty.")
                }
            }
        }
    }

    private func buildWeekIfNeeded() {
        // Rebuild when the week rolls over or the week-start
        // preference changes; otherwise the schedule goes stale
        // (the view stays alive across tab switches). Rebuilding
        // also resets the week's reorder/swap/delete edits, which
        // is correct for a new week — edits are persisted into the
        // program by savePlanEdits, so a rebuild restores them.
        guard weekPlans.isEmpty || builtWeekStart != weekStart else { return }
        builtWeekStart = weekStart
        builtForProgramID = activeProgram?.persistentModelID
        let calendar = Calendar.current
        weekPlans = (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: weekStart) else { return nil }
            let weekday = calendar.component(.weekday, from: date)
            let session = sessions.first { $0.date.isSameDay(as: date) }
            if let day = activeProgram?.day(forWeekday: weekday) {
                return WeekDayPlan(
                    date: date,
                    workoutName: day.isRest ? "" : day.workoutName,
                    isRest: day.isRest,
                    exercises: day.exercises
                )
            }
            return WeekDayPlan(date: date, workoutName: session?.workoutName ?? "", isRest: session == nil && weekday == 1)
        }
    }

    /// Persists the current week plans back into the active program,
    /// matched by weekday. Called after reorder/swap/delete so the
    /// next rebuild (new week, relaunch) restores the edits.
    /// Guard: the week plans were built from one program
    /// (`builtForProgramID`); if a different program is active
    /// now, the plans are stale and must never be written into
    /// it — rebuild from the current program instead. No model
    /// change is involved: identity comes from SwiftData's
    /// `persistentModelID` on the existing model.
    /// `preservingTemplateExercisesForWeekday`, when set, keeps
    /// that weekday's saved template exercises untouched (delete
    /// on a completed day must not wipe its template).
    private func savePlanEdits(preservingTemplateExercisesForWeekday preservedWeekday: Int? = nil) {
        guard let program = activeProgram else { return }
        guard activeProgram?.persistentModelID == builtForProgramID else {
            builtWeekStart = nil
            buildWeekIfNeeded()
            return
        }
        var days = program.days
        for plan in weekPlans {
            let weekday = Calendar.current.component(.weekday, from: plan.date)
            if let index = days.firstIndex(where: { $0.weekday == weekday }) {
                days[index].workoutName = plan.workoutName
                days[index].isRest = plan.isRest
                if weekday != preservedWeekday {
                    days[index].exercises = plan.exercises
                }
            } else {
                days.append(ProgramDay(weekday: weekday, workoutName: plan.workoutName, isRest: plan.isRest, exercises: plan.exercises))
            }
        }
        program.days = days
        try? modelContext.save()
    }

    /// Deletes one day's scheduled workout, behind the delete
    /// confirmation alert. Deleting the SCHEDULED workout never
    /// deletes a recorded session (history). With a recorded
    /// session, the day keeps the session's name and stays
    /// non-rest so it still reads as completed, and — unlike
    /// the old behaviour — the program template exercises for
    /// that weekday are kept (persisted via the preserving
    /// `savePlanEdits` variant). Without a session, the day
    /// becomes a proper Rest day (name cleared, isRest true) and
    /// its template exercises are cleared. Never an empty-name
    /// non-rest day.
    private func deleteWorkout(for plan: WeekDayPlan) {
        guard let index = weekPlans.firstIndex(where: { $0.id == plan.id }) else { return }
        let weekday = Calendar.current.component(.weekday, from: plan.date)
        if let recorded = sessions.first(where: { $0.date.isSameDay(as: plan.date) }) {
            weekPlans[index].workoutName = recorded.workoutName
            weekPlans[index].isRest = false
            savePlanEdits(preservingTemplateExercisesForWeekday: weekday)
        } else {
            weekPlans[index].workoutName = ""
            weekPlans[index].isRest = true
            weekPlans[index].exercises = []
            savePlanEdits()
        }
    }

    /// Opens the day editor for a plan's day, creating a blank
    /// program first when none exists yet.
    private func openDayEditor(for plan: WeekDayPlan) {
        let program: TrainingProgram
        if let active = activeProgram {
            program = active
        } else {
            program = TrainingProgram(name: "My Program", isCustom: true, isActive: true, days: blankProgram())
            modelContext.insert(program)
            try? modelContext.save()
        }
        editingProgram = program
        editingWeekday = Calendar.current.component(.weekday, from: plan.date)
    }
    /// Template exercises for opening a workout: the program day's
    /// exercises with their set counts, names resolved from the
    /// library, weights blank (the Previous column carries last
    /// time's values). In a deload week the template seeds FEWER
    /// sets: the deload sets % of the program sets, rounded to the
    /// nearest whole set exactly as deloadReps rounds reps, minimum
    /// 1 (67% of 3 → 2 sets, of 4 → 3, of 5 → 3, of 2 → 1, of 1 → 1).
    /// The phase is judged on the schedule day's date, so opening a
    /// backdated deload day seeds deload sets too.
    private func templateExercises(for plan: WeekDayPlan) -> [LoggedExercise] {
        let library = ExerciseLibrary.loadAll()
        let isDeloadWeek: Bool = {
            guard let profile, profile.mesocycleEnabled, let start = profile.mesocycleStartDate else { return false }
            return phase(startDate: start, today: plan.date, hardWeeks: profile.mesocycleHardWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) == .deload
        }()
        let setsPct = profile?.mesocycleDeloadSetsPct ?? 1
        return plan.exercises.map { programExercise in
            let name = library.first { $0.id == programExercise.exerciseId }?.name ?? programExercise.exerciseId
            let setCount = isDeloadWeek
                ? deloadSetCount(programSets: programExercise.sets, setsPct: setsPct)
                : max(1, programExercise.sets)
            return LoggedExercise(
                exerciseId: programExercise.exerciseId,
                exerciseName: name,
                sets: Array(repeating: LoggedSet(), count: setCount)
            )
        }
    }

    // MARK: - Day rows: expanded days show status + actions only, never the exercise list.

    private func dayRow(_ plan: WeekDayPlan) -> some View {
        let isExpanded = expandedDay?.isSameDay(as: plan.date) ?? false
        // Two sessions can share a day: the @Query is
        // date-descending, so `first` is the NEWEST session, and
        // the newest is the one shown and counted. (M-30 rule,
        // kept deliberately.)
        let session = sessions.first { $0.date.isSameDay(as: plan.date) }
        let isCompleted = session != nil
        let dayActivities = activities.filter { $0.date.isSameDay(as: plan.date) }
        let exerciseCount = session?.exercises.count ?? 0

        // Reference row chrome (Patch 41): the weekday label sits
        // OUTSIDE the card at the left (short form; today bold
        // with a blue underline), and the card holds an icon tile,
        // the session name, a chevron, and the "⋯" menu. Only the
        // chrome changed: the expand/collapse behavior, the menu
        // actions, and the expanded status/actions below are
        // exactly as before. No per-day icon existed, so the tile
        // uses the dumbbell glyph already used in this file and
        // on the tab bar. Today also gets the green "Today" label
        // above the session name and a green card border.
        let isToday = Calendar.current.isDateInToday(plan.date)

        return HStack(alignment: .top, spacing: 12) {
            Text(plan.date, format: .dateTime.weekday(.abbreviated))
                .lineLimit(1)
                .font(.system(size: PlatonType.body, weight: isToday ? .bold : .regular))
                .foregroundStyle(.primary)
                .underline(isToday, color: PlatonColor.accent)
                .frame(width: 36, alignment: .leading)
                .padding(.top, 16)
            PlatonCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(PlatonColor.accent.opacity(0.12))
                                .frame(width: 44, height: 44)
                            Image(systemName: "dumbbell.fill")
                                .font(.system(size: PlatonType.title2))
                                .foregroundStyle(PlatonColor.accent)
                        }
                        Button {
                            expandedDay = isExpanded ? nil : plan.date
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                if isToday {
                                    Text("Today")
                                        .font(.system(size: PlatonType.sub, weight: .semibold))
                                        .foregroundStyle(PlatonColor.volt)
                                }
                                if !plan.workoutName.isEmpty {
                                    Text(plan.workoutName)
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                } else if plan.isRest {
                                    Text("Rest day")
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        if isCompleted {
                            PlatonChip(text: "Completed", color: PlatonColor.accent)
                        }
                        Button {
                            expandedDay = isExpanded ? nil : plan.date
                        } label: {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: PlatonType.body))
                                .foregroundStyle(.secondary)
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                        Menu {
                            Button("Reorder") { showReorder = true }
                            Button("Swap") { swapDay = plan }
                            Button("Delete workout", role: .destructive) {
                                // Confirmation first: deleting a
                                // non-completed day wipes that
                                // weekday's program template (see
                                // deleteWorkout), so the warning
                                // must precede it.
                                deleteWorkoutPlan = plan
                                showDeleteWorkoutAlert = true
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: PlatonType.body))
                                .padding(6)
                        }
                    }

                if isExpanded {
                    if isCompleted {
                        Text("\(exerciseCount) exercises")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                        // Completed days show their activities too:
                        // the count and labels (via displayLabel, so
                        // an Other activity shows its typed text).
                        if !dayActivities.isEmpty {
                            Text("\(dayActivities.count) activit\(dayActivities.count == 1 ? "y" : "ies"): \(dayActivities.map(\.displayLabel).joined(separator: " · "))")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        Button("Review") {
                            liveSessionToReview = session
                        }
                        .platonPrimary()
                    } else if plan.isRest {
                        // Rest day: exactly Add workout + Add activity.
                        // Add workout opens the day editor so the
                        // workout is created and saved into the
                        // program, not built from scratch each time.
                        Button("Add workout") {
                            openDayEditor(for: plan)
                        }
                        .platonPrimary()
                        Button("Add activity") {
                            addActivityDay = plan.date
                            showAddActivity = true
                        }
                        .platonSecondary()
                    } else {
                        // The workout name already shows in the day
                        // header above: repeating it here (the old
                        // statusText) showed the name twice on an
                        // expanded day (Sweep 3 N-15). Only the
                        // "no workout" state and logged activities
                        // get a line of their own.
                        if plan.workoutName.isEmpty {
                            Text("No workout scheduled")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        if !dayActivities.isEmpty {
                            Text("\(dayActivities.count) activit\(dayActivities.count == 1 ? "y" : "ies"): \(dayActivities.map(\.displayLabel).joined(separator: " · "))")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        Button("Open workout") {
                            liveWorkoutName = plan.workoutName.isEmpty ? "Workout" : plan.workoutName
                            liveWorkoutDate = plan.date
                            liveWorkoutTemplate = templateExercises(for: plan)
                            showLiveWorkout = true
                        }
                        .platonPrimary()
                        Button("Add activity") {
                            addActivityDay = plan.date
                            showAddActivity = true
                        }
                        .platonSecondary()
                    }
                }
            }
        }
            // Today card: green border (Patch 41). PlatonCard's
            // own border cannot be parametrized from this file,
            // so the green ring overlays it, same corner radius.
            .overlay {
                if isToday {
                    RoundedRectangle(cornerRadius: 28)
                        .stroke(PlatonColor.volt, lineWidth: 2)
                }
            }
        }
        // PUSHED (Patch 28): SwapDaySheet is defined in this file
        // with no own NavigationStack anymore, so it pushes onto
        // the tab's single NavigationStack. UN-4(e): the
        // destination reads the CURRENT plan at navigation time —
        // `plan` is the ForEach snapshot from when the row was
        // built and may be stale after a reorder/swap edit.
        .navigationDestination(isPresented: Binding(
            get: { swapDay?.id == plan.id },
            set: { if !$0 { swapDay = nil } }
        )) {
            SwapDaySheet(plan: weekPlans.first(where: { $0.id == plan.id }) ?? plan) { newName in
                if let index = weekPlans.firstIndex(where: { $0.id == plan.id }) {
                    let wasRest = weekPlans[index].isRest
                    // Swap replaces the day's template exercises
                    // with the TARGET workout's template, resolved
                    // from the active program day with that name.
                    // No matching program day: a non-rest day keeps
                    // its new name with cleared exercises — an empty
                    // workout day the user fills via the day editor
                    // / Add exercise (assistant-chosen). A REST day
                    // with no matching template stays a rest day:
                    // swapping must never create a phantom
                    // empty-exercise workout out of a rest day.
                    // savePlanEdits persists name, rest state, and
                    // exercises together (see savePlanEdits).
                    if let targetDay = activeProgram?.days.first(where: { $0.workoutName == newName }) {
                        weekPlans[index].workoutName = newName
                        weekPlans[index].isRest = false
                        weekPlans[index].exercises = targetDay.exercises
                    } else if !wasRest {
                        weekPlans[index].workoutName = newName
                        weekPlans[index].isRest = false
                        weekPlans[index].exercises = []
                    }
                    savePlanEdits()
                }
                swapDay = nil
            }
        }
    }

    // MARK: - Mesocycle status block

    private func mesocycleBlock(profile: Profile) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Mesocycle")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    Spacer()
                    // Pushes the ONE shared Mesocycle detail page
                    // (MesocycleDetailView, SettingsView.swift) in
                    // this tab's single NavigationStack — no sheet,
                    // no second stack. Done commits the draft and
                    // pops via the environment dismiss fallback.
                    // The shared view owns its own ScrollView +
                    // margin + clearance + background (Patch 31),
                    // so it is pushed bare — no wrapper here.
                    NavigationLink("Settings", destination:
                        MesocycleDetailView(profile: profile)
                    )
                        .font(.system(size: PlatonType.sub))
                }
                if let start = profile.mesocycleStartDate {
                    // Tab block phase uses TODAY (assistant-chosen,
                    // M-20): this block describes the current week.
                    // The live-workout card instead uses the
                    // schedule day's date, so a backdated review
                    // shows that date's phase. The distinction is
                    // intentional and documented at both sites.
                    Text("\(mesocyclePhaseLabel(startDate: start, today: Date(), hardWeeks: profile.mesocycleHardWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0))")
                        .font(.system(size: PlatonType.body))
                    Text("Hard weeks: \(profile.mesocycleHardWeeks) · Deload at \(Int(profile.mesocycleDeloadWeightPct * 100))% weight, \(Int(profile.mesocycleDeloadRepsPct * 100))% reps, \(Int(profile.mesocycleDeloadSetsPct * 100))% sets")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                } else {
                    Text("No mesocycle started. Set a start date in Settings to see the current phase here.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                FatigueCheckInView(profile: profile, lastSessionEffort: lastSessionEffort)
            }
        }
    }
}

// MARK: - Shared workout helpers (file scope, testable)

/// Deload set count: the deload sets % of the program sets,
/// rounded to the nearest whole set exactly as deloadReps rounds
/// reps, minimum 1. File scope (not private) so tests pin the
/// rounding table template seeding relies on: 67% of 3 → 2,
/// of 4 → 3, of 5 → 3, of 2 → 1, of 1 → 1.
func deloadSetCount(programSets: Int, setsPct: Double) -> Int {
    max(1, Int((Double(programSets) * setsPct).rounded()))
}

/// Whether Finish on these exercises needs the empty-workout
/// confirmation (assistant-chosen, Patch 22): zero completed
/// sets, and the user has not already confirmed finishing empty
/// in this view lifetime. Checked on the exercises as entered,
/// before blank-set dropping — an effort-ticked 0x0 set counts
/// as completed here, and finish() keeps its exercise (SM-6).
/// File scope (not private) so tests pin the rule.
func finishNeedsEmptyConfirmation(exercises: [LoggedExercise], confirmedEmptyFinish: Bool) -> Bool {
    !confirmedEmptyFinish && !exercises.flatMap(\.sets).contains(where: \.isComplete)
}

/// Largest-remainder rounding for share percentages: floor every
/// exact share, then hand the leftover points, one each, to the
/// largest fractional remainders in order (Swift's `sorted` is
/// stable, so tied remainders keep listed order — primaries
/// first, since callers list them first). The result always sums
/// to exactly 100 when the inputs sum to 100. File scope so
/// tests pin the rounding table.
func largestRemainderPercents(exactPercents: [Double]) -> [Int] {
    var percents = exactPercents.map { Int($0.rounded(.down)) }
    var leftover = 100 - percents.reduce(0, +)
    let order = exactPercents.indices.sorted { a, b in
        let remainderA = exactPercents[a] - exactPercents[a].rounded(.down)
        let remainderB = exactPercents[b] - exactPercents[b].rounded(.down)
        return remainderA > remainderB
    }
    var cursor = 0
    while leftover > 0, !order.isEmpty {
        percents[order[cursor % order.count]] += 1
        leftover -= 1
        cursor += 1
    }
    return percents
}

/// Parses a set field's typed text (UM-24): empty means blank
/// (0), a valid finite number means itself clamped at 0, and
/// anything else means nil — leave the stored value untouched
/// while the user is mid-typing. File scope so tests pin it.
func parseSetWeight(_ text: String) -> Double? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return 0 }
    guard let value = Double(trimmed), value.isFinite else { return nil }
    return max(0, value)
}

/// Parses a set field's rep text (UM-24): same rule as
/// `parseSetWeight`, integer only. File scope so tests pin it.
func parseSetReps(_ text: String) -> Int? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return 0 }
    guard let value = Int(trimmed) else { return nil }
    return max(0, value)
}

/// Whether an exercise is truly blank for finish() (SM-6): every
/// set is 0x0, unticked, and unrated, and the exercise carries no
/// note. Anything else — a note, a ticked set, or an
/// effort-rated set, even at 0x0 — is kept. An exercise with no
/// sets at all is blank by the same rule. File scope so tests
/// pin it.
func exerciseIsBlankOnFinish(_ exercise: LoggedExercise) -> Bool {
    if let note = exercise.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return false
    }
    return exercise.sets.allSatisfy { $0.weight == 0 && $0.reps == 0 && !$0.isComplete && $0.effort == nil }
}

/// Stable key for one fatigue condition (suggestion + soreness +
/// sleep), shared by the dismissal rule and the applied-condition
/// rule (UM-21). File scope so tests pin the keying.
func fatigueConditionKey(suggestion: FatigueSuggestion, soreness: Int, sleep: String) -> String {
    "\(suggestion.rawValue)-\(soreness)-\(sleep)"
}

// MARK: - Mesocycle phase label (Logic's CyclePhase enum)

func mesocyclePhaseLabel(startDate: Date, today: Date, hardWeeks: Int, extraDeloadWeeks: Int = 0) -> String {
    switch phase(startDate: startDate, today: today, hardWeeks: hardWeeks, extraDeloadWeeks: extraDeloadWeeks) {
    case .build(let week): return "Build week \(week) of \(hardWeeks)"
    case .peak: return "Peak week"
    case .deload: return "Deload week"
    case .off: return "Off"
    }
}

// MARK: - Reorder / Swap pages

/// Reorder moves the workout ASSIGNMENTS between days; the dates
/// stay fixed in calendar order. (Moving the whole day plan,
/// date included, scrambled the week and broke the day-to-date
/// mapping.) Sessions and completion stay with their dates.
private struct ReorderSheet: View {
    @Binding var plans: [WeekDayPlan]
    @Environment(\.dismiss) private var dismiss
    /// Assignments move WITH the workout: name, rest state, and the
    /// template exercises ride together, so reordering a workout to
    /// another day moves its exercises too.
    @State private var assignments: [(name: String, isRest: Bool, exercises: [ProgramExercise])] = []

    // Pushed page (Patch 28): no own NavigationStack — the
    // caller pushes this onto the tab's single NavigationStack.
    // The Done/Edit toolbar is kept: Done is a draft-commit
    // action, not sheet chrome, so it stays on this pushed page
    // (UM-22). EditButton stays with it.
    var body: some View {
        List {
            ForEach(assignments.indices, id: \.self) { index in
                Text("\(plans[index].date, format: .dateTime.weekday(.wide).month().day()) — \(assignments[index].name.isEmpty ? (assignments[index].isRest ? "Rest" : "No workout") : assignments[index].name)")
                    .listRowBackground(Color.clear)
            }
            .onMove { source, destination in
                assignments.move(fromOffsets: source, toOffset: destination)
            }
        }
        .scrollContentBackground(.hidden)
        .background(PlatonField())
        .safeAreaPadding(.bottom, PlatonLayout.bottomClearance)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    for index in plans.indices {
                        plans[index].workoutName = assignments[index].name
                        plans[index].isRest = assignments[index].isRest
                        plans[index].exercises = assignments[index].exercises
                    }
                    dismiss()
                }
            }
            ToolbarItem(placement: .primaryAction) { EditButton() }
        }
        .platonPageTitle("Reorder days")
        .onAppear {
            assignments = plans.map { ($0.workoutName, $0.isRest, $0.exercises) }
        }
    }
}

private struct SwapDaySheet: View {
    var plan: WeekDayPlan
    var onSwap: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private let suggestions = ["Push", "Pull", "Legs", "Upper Body", "Lower Body", "Full Body"]

    // Pushed page (Patch 28): no own NavigationStack — the
    // caller pushes this onto the tab's single NavigationStack.
    // Back chevron is the exit (UM-22: no Cancel on pushed
    // pages); Swap commits and pops. The shared pushed-page
    // chrome (ScrollView + field background + margin + 96pt
    // clearance) keeps the Swap button reachable with the
    // keyboard up (UM-33).
    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Swap workout for \(plan.date, format: .dateTime.weekday(.wide))")
                .font(.system(size: PlatonType.title3, weight: .semibold))
            ForEach(suggestions, id: \.self) { suggestion in
                Button(suggestion) { name = suggestion }
                    .buttonStyle(PlatonButtonStyle(isPrimary: name == suggestion))
            }
            TextField("Workout name", text: $name)
                .platonField()
            Button("Swap") {
                onSwap(name)
                dismiss()
            }
            .platonPrimary()
            .disabled(name.isEmpty)
        }
        .platonPushedPage()
        .scrollDismissesKeyboard(.interactively)
        .platonPageTitle("Swap workout")
    }
}

/// Fatigue check-in: soreness (1-5), last night's sleep, and the
/// last session's effort. High soreness (4+) plus poor sleep fires
/// the Logic fatigue rule: extend a deload already under way, or
/// bring the deload forward. Apply changes the schedule (persisted);
/// Dismiss hides the suggestion until its condition changes
/// (soreness, sleep, and dismissal are persisted). Nothing here
/// changes calorie targets — the advisory line only suggests
/// reviewing them when fatigue is high during a cut.
private struct FatigueCheckInView: View {
    var profile: Profile
    var lastSessionEffort: Effort?

    @Environment(\.modelContext) private var modelContext
    // Persisted with @AppStorage (no Profile field changes): the
    // inputs survive tab returns and relaunches, and are restored
    // on appear by @AppStorage itself.
    @AppStorage("platon.fatigue.soreness") private var soreness = 3
    @AppStorage("platon.fatigue.sleep") private var sleep = "Good"
    // The exact condition a dismissal was made under
    // (suggestion + soreness + sleep). Empty = nothing dismissed.
    @AppStorage("platon.fatigue.dismissedCondition") private var dismissedCondition = ""
    // The condition Apply last ran for (UM-21): persisted like
    // the dismissal key, so a re-Apply for the same condition
    // stays suppressed across tab returns and relaunches.
    @AppStorage("platon.fatigue.appliedCondition") private var appliedCondition = ""
    @State private var appliedMessage: String?

    /// Dismissal rule (documented): a dismissal stays dismissed
    /// across tab returns and relaunches until a NEW suggestion
    /// condition arises — soreness, sleep, or the suggestion kind
    /// changes — at which point the suggestion shows again. A new
    /// condition is a new suggestion, so re-showing is correct.
    private var dismissalKey: String? {
        guard let suggestion else { return nil }
        return fatigueConditionKey(suggestion: suggestion, soreness: soreness, sleep: sleep)
    }

    /// Whether the current suggestion condition was already
    /// applied (UM-21): Apply must not run twice for the same
    /// soreness/sleep/suggestion condition.
    private var isAppliedForCurrentCondition: Bool {
        guard let key = dismissalKey else { return false }
        return !appliedCondition.isEmpty && appliedCondition == key
    }

    private func appliedMessageText(for suggestion: FatigueSuggestion) -> String {
        switch suggestion {
        case .extendDeload: return "Deload extended by a week."
        case .bringDeloadForward: return "Deload starts today."
        }
    }

    /// After an input change, the applied notice survives only
    /// when the new inputs still match the applied condition (a
    /// wiggle back to the same inputs restores it); a genuinely
    /// new condition clears it so Apply can run once for it.
    private func refreshAppliedMessage() {
        if isAppliedForCurrentCondition, let suggestion {
            appliedMessage = appliedMessageText(for: suggestion)
        } else {
            appliedMessage = nil
        }
    }

    private var suggestionDismissed: Bool {
        guard let key = dismissalKey else { return false }
        return dismissedCondition == key
    }

    private var suggestion: FatigueSuggestion? {
        guard let start = profile.mesocycleStartDate else { return nil }
        let inDeload = phase(
            startDate: start, today: Date(), hardWeeks: profile.mesocycleHardWeeks,
            extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0
        ) == .deload
        return fatigueSuggestion(soreness: soreness, sleepPoor: sleep == "Poor", inDeloadWeek: inDeload)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Fatigue check-in")
                .font(.system(size: PlatonType.sub, weight: .semibold))
            Stepper("Soreness: \(soreness) / 5", value: $soreness, in: 1...5)
                .font(.system(size: PlatonType.sub))
            Picker("Sleep last night", selection: $sleep) {
                Text("Good").tag("Good")
                Text("Fair").tag("Fair")
                Text("Poor").tag("Poor")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if let effort = lastSessionEffort {
                Text("Last session effort: \(effort.label).")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
            if isAppliedForCurrentCondition, let suggestion {
                Text(appliedMessage ?? appliedMessageText(for: suggestion))
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.volt)
                HStack(spacing: PlatonLayout.gap) {
                    // Applied for these inputs: Apply stays
                    // visible but disabled until the condition
                    // genuinely changes (UM-21).
                    Button("Apply") { applySuggestion(suggestion) }
                        .buttonStyle(PlatonButtonStyle(isPrimary: true))
                        .disabled(true)
                    Button("Dismiss") {
                        if let key = dismissalKey { dismissedCondition = key }
                        appliedCondition = ""
                        appliedMessage = nil
                    }
                        .buttonStyle(PlatonButtonStyle(isPrimary: false))
                }
            } else if let appliedMessage {
                Text(appliedMessage)
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.volt)
            } else if let suggestion, !suggestionDismissed {
                Text(suggestion == .extendDeload
                    ? "High fatigue during your deload: extend the deload by another week?"
                    : "High fatigue: bring the deload week forward to start now?")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                if profile.goal == .loseFat {
                    Text("Fatigue this high during a cut can also mean calories are too low — consider reviewing your targets in Settings → Nutrition targets.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: PlatonLayout.gap) {
                    Button("Apply") { applySuggestion(suggestion) }
                        .buttonStyle(PlatonButtonStyle(isPrimary: true))
                    Button("Dismiss") {
                        if let key = dismissalKey { dismissedCondition = key }
                    }
                        .buttonStyle(PlatonButtonStyle(isPrimary: false))
                }
            }
        }
        // A new soreness/sleep input refreshes the applied
        // notice against the applied-condition memory (UM-21):
        // only a genuinely new condition re-enables Apply.
        .onChange(of: soreness) { _, _ in refreshAppliedMessage() }
        .onChange(of: sleep) { _, _ in refreshAppliedMessage() }
    }

    private func applySuggestion(_ suggestion: FatigueSuggestion) {
        // Remember the condition BEFORE mutating the schedule:
        // bringing the deload forward changes the phase (and
        // therefore the suggestion), so the pre-mutation key is
        // the one that identifies this application (UM-21).
        if let key = dismissalKey { appliedCondition = key }
        // Applying clears any stored dismissal for this condition.
        dismissedCondition = ""
        switch suggestion {
        case .extendDeload:
            profile.mesocycleDeloadExtensionWeeks = (profile.mesocycleDeloadExtensionWeeks ?? 0) + 1
            appliedMessage = "Deload extended by a week."
        case .bringDeloadForward:
            // Bringing the deload forward RESETS any prior
            // extension to 0, so the new deload is exactly one
            // week: a carried-over extension would otherwise make
            // it run longer than a week.
            profile.mesocycleDeloadExtensionWeeks = 0
            // Make today the first deload day: the deload week is
            // `hardWeeks` weeks after the start, so move the start
            // back exactly that far from today.
            let start = Calendar.current.startOfDay(for: Date())
            profile.mesocycleStartDate = Calendar.current.date(
                byAdding: .day, value: -profile.mesocycleHardWeeks * 7, to: start)
            appliedMessage = "Deload starts today."
        }
        try? modelContext.save()
    }
}

// MARK: - Add activity

struct AddActivityView: View {
    var date: Date

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var kind: ActivityKind = .bike
    @State private var customText = ""
    @State private var durationText = ""
    @State private var caloriesText = ""
    @State private var distanceText = ""
    @State private var distanceUnit = "mi"
    @State private var wattsText = ""
    @State private var speedText = ""
    @State private var inclineText = ""
    @State private var hrText = ""
    @State private var note = ""

    /// For Other cardio: "What was it?" comes FIRST, then Duration,
    /// then Calories. The typed text is the label everywhere.
    /// Negative numbers are never valid for a duration, calories,
    /// distance, watts, speed, incline, or heart rate.
    ///
    /// Validation applies ONLY to the fields currently visible
    /// for the selected kind. Switching kind CLEARS hidden fields
    /// (see the onChange below), so a negative or garbage value
    /// left in a hidden field can never block Save or be saved.
    /// (Assistant-chosen: clear, not ignore — a cleared field
    /// cannot resurface stale data if the user switches back.)
    private var visibleNumericTexts: [String] {
        switch kind {
        case .bike: return [durationText, caloriesText, distanceText, wattsText, hrText]
        case .treadmill: return [durationText, caloriesText, distanceText, speedText, inclineText, hrText]
        case .soccer: return [durationText, caloriesText, hrText]
        case .otherCardio: return [durationText, caloriesText]
        case .fullWorkout, .accessory: return [durationText]
        }
    }

    private var hasNegativeValue: Bool {
        visibleNumericTexts.compactMap(Double.init).contains { $0 < 0 }
    }

    /// Non-numeric garbage in a visible field: rejected with a
    /// message, never silently dropped to nil.
    private var hasInvalidNumber: Bool {
        visibleNumericTexts.contains {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty && Double($0) == nil
        }
    }

    /// An all-blank activity (no value in any visible field, no
    /// Other label, no note) must not insert an all-nil ActivityLog.
    private var hasAnyValue: Bool {
        if kind == .otherCardio, !customText.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        if !note.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        return visibleNumericTexts.contains { Double($0) != nil }
    }

    private var isBlankSave: Bool { !hasAnyValue }

    private var saveDisabled: Bool {
        (kind == .otherCardio && customText.trimmingCharacters(in: .whitespaces).isEmpty)
            || hasNegativeValue || hasInvalidNumber || isBlankSave
    }

    /// Clears every field the newly selected kind does not show.
    private func clearHiddenFields(for newKind: ActivityKind) {
        switch newKind {
        case .bike:
            customText = ""; note = ""; speedText = ""; inclineText = ""
        case .treadmill:
            customText = ""; note = ""; wattsText = ""
        case .soccer:
            customText = ""; note = ""; distanceText = ""; wattsText = ""; speedText = ""; inclineText = ""
        case .otherCardio:
            note = ""; distanceText = ""; wattsText = ""; speedText = ""; inclineText = ""; hrText = ""
        case .fullWorkout, .accessory:
            customText = ""; caloriesText = ""; distanceText = ""; wattsText = ""; speedText = ""; inclineText = ""; hrText = ""
        }
    }
    // Pushed page (Patch 28): no own NavigationStack — the
    // caller pushes this onto the tab's single NavigationStack.
    // Field order and validation are unchanged: Other cardio
    // asks "What was it?" first, then Duration, then Calories;
    // Bike carries distance + average watts; Treadmill carries
    // distance + speed + incline. Back chevron is the exit
    // (UM-22: no Cancel on pushed pages).
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        // Kind is a menu picker (UM-27): six
                        // full labels do not fit a segmented
                        // control on a narrow phone.
                        Picker("Activity", selection: $kind) {
                            ForEach(ActivityKind.allCases, id: \.self) { kind in
                                Text(kind.label).tag(kind)
                            }
                        }
                        .pickerStyle(.menu)
                        .onChange(of: kind) { _, newKind in
                            clearHiddenFields(for: newKind)
                        }

                        if kind == .otherCardio {
                            TextField("What was it?", text: $customText)
                                .platonField()
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad)
                                .platonField()
                            TextField("Calories", text: $caloriesText)
                                .keyboardType(.decimalPad)
                                .platonField()
                        } else if kind == .bike {
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Calories", text: $caloriesText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Distance", text: $distanceText)
                                .keyboardType(.decimalPad).platonField()
                            Picker("Distance unit", selection: $distanceUnit) {
                                Text("mi").tag("mi")
                                Text("km").tag("km")
                            }
                            .pickerStyle(.segmented)
                            TextField("Average watts", text: $wattsText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Average HR", text: $hrText)
                                .keyboardType(.decimalPad).platonField()
                        } else if kind == .treadmill {
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Calories", text: $caloriesText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Distance", text: $distanceText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Speed", text: $speedText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Incline", text: $inclineText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Average HR", text: $hrText)
                                .keyboardType(.decimalPad).platonField()
                        } else if kind == .soccer {
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Calories", text: $caloriesText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Average HR", text: $hrText)
                                .keyboardType(.decimalPad).platonField()
                        } else {
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad).platonField()
                            TextField("Note", text: $note, axis: .vertical)
                                .platonField()
                        }

                        Button("Save activity") { save() }
                            .platonPrimary()
                            .disabled(saveDisabled)
                        if hasNegativeValue {
                            Text("Values can't be negative.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                        if hasInvalidNumber {
                            Text("Check the numbers — a field contains text that isn't a number.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                        if isBlankSave {
                            Text("Enter at least one value — duration, calories, or distance.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .background(PlatonField())
                .platonPageTitle("Add activity")
    }

    private func save() {
        // Re-guarded: the disabled button is not the only caller
        // in principle, and Save must never insert an invalid log.
        guard !saveDisabled else { return }
        let trimmedCustomText = customText.trimmingCharacters(in: .whitespacesAndNewlines)
        let log = ActivityLog(
            date: date, kind: kind,
            customText: trimmedCustomText.isEmpty ? nil : trimmedCustomText,
            durationMinutes: Double(durationText),
            calories: Double(caloriesText),
            distance: Double(distanceText),
            distanceUnit: distanceUnit,
            avgWatts: Double(wattsText),
            avgSpeed: Double(speedText),
            incline: Double(inclineText),
            avgHR: Double(hrText),
            note: note.isEmpty ? nil : note
        )
        modelContext.insert(log)
        try? modelContext.save()
        dismiss()
    }
}

// MARK: - Live workout

struct LiveWorkoutView: View {
    var workoutName: String
    /// The day this session belongs to (the tapped schedule day).
    /// New sessions are saved with this date, not "now".
    var date: Date = Date()
    var existingSession: WorkoutSession?
    var profile: Profile?
    /// Template exercises from the program day (set counts only;
    /// weights start blank). Used only for a brand-new session.
    var templateExercises: [LoggedExercise] = []

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var exercises: [LoggedExercise] = []
    @State private var startTime = Date()
    @State private var didFinish = false
    @State private var showAddExercise = false
    @State private var showWrapUp = false
    @State private var showOptimizations = false
    @State private var wrapUpData: WrapUpData?
    @State private var restSeconds = 90
    @State private var restRemaining: Int?
    @State private var restGeneration = 0
    @State private var restDone = false
    /// Deadline the rest countdown counts down to (UH-6): the
    /// displayed remainder is re-derived from it on re-appear,
    /// so the countdown survives pushes and backgrounding.
    @State private var restDeadline: Date?
    /// Set at finish() time: whether leaving the wrap-up should
    /// push Quick Optimizations (every 4th NEW completion) or
    /// dismiss the workout. Precomputed before any dismiss, so
    /// the wrap-up exit is an explicit state transition, not a
    /// lifecycle race (UH-7).
    @State private var wrapUpShouldShowOptimizations = false
    @State private var wrapUpExitHandled = false
    /// Raw typed text per set (keyed by set id), so blank set
    /// fields show the "lbs"/"reps" placeholders instead of a
    /// formatted 0 (UM-24) without losing in-progress typing
    /// such as "2.".
    @State private var setFieldTexts: [UUID: String] = [:]
    /// Quick-optimization rows computed once in finish(), so a
    /// parent re-render cannot mint fresh row UUIDs and
    /// resurrect decided rows (UM-30, caller-side hoist).
    @State private var cachedOptimizationSummary: String?
    @State private var cachedOptimizationRows: [OptimizationRow] = []
    @State private var hasCachedOptimizations = false
    @State private var notesHistoryExercise: LoggedExercise?
    @State private var swapExerciseIndex: Int?
    @State private var showDiscardAlert = false
    @State private var showDeleteSetAlert = false
    @State private var pendingDeleteExerciseIndex: Int?
    @State private var pendingDeleteSetIndex: Int?
    @State private var showRemoveExerciseAlert = false
    @State private var removeExerciseIndex: Int?
    /// The session Finish just saved (the inserted session for a
    /// new workout, the reviewed session for a review), so the
    /// review/trend computation can exclude it by identity and
    /// never double-count it from a refreshed @Query.
    @State private var justFinishedSession: WorkoutSession?
    @State private var showEmptyFinishAlert = false
    @State private var confirmedEmptyFinish = false

    /// The active program, for applying confirmed Quick
    /// Optimization changes to the saved workout template. No
    /// `programs.first` fallback: nil means no program, and a
    /// confirmed change then only records the decision.
    private var activeProgram: TrainingProgram? {
        programs.first { $0.isActive }
    }

    private struct WrapUpData {
        var duration: Int?
        var volume: Double
        var prs: [String]
        var comparisons: [(exerciseName: String, summary: String)]
        var count: Int
        var trend: [(date: Date, volume: Double)]
    }

    private var completedSets: Int {
        exercises.flatMap(\.sets).filter(\.isComplete).count
    }

    private var totalSets: Int {
        exercises.flatMap(\.sets).count
    }

    private var workingVolume: Double {
        exercises.flatMap(\.sets)
            .filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
            .reduce(0) { $0 + $1.weight * Double($1.reps) }
    }

    /// Any entered data: a set with a weight, reps, a tick, or an
    /// effort rating, or an exercise note. Used by the Cancel
    /// discard confirmation: an untouched workout dismisses
    /// straight away.
    private var hasEnteredData: Bool {
        exercises.contains { exercise in
            !(exercise.note?.isEmpty ?? true)
                || exercise.sets.contains { $0.weight != 0 || $0.reps != 0 || $0.isComplete || $0.effort != nil }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                liveWorkoutContent
            }
            .background(PlatonField())
            .navigationTitle(workoutName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasEnteredData {
                            showDiscardAlert = true
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish") { finish() }
                        .disabled(didFinish)
                }
            }
            .onAppear {
                // Rest countdowns survive pushes (UH-6): the
                // countdown task keeps running while a sub-page
                // is on top, and returning re-syncs the displayed
                // remainder from the persisted deadline (which
                // also corrects for time spent backgrounded).
                restoreRestCountdownIfNeeded()
            }
            .alert("Discard this workout?", isPresented: $showDiscardAlert) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("Your entered sets and edits will be lost.")
            }
            .alert("Delete this set?", isPresented: $showDeleteSetAlert) {
                Button("Delete", role: .destructive) {
                    if let exerciseIndex = pendingDeleteExerciseIndex,
                       let setIndex = pendingDeleteSetIndex,
                       exerciseIndex < exercises.count,
                       setIndex < exercises[exerciseIndex].sets.count {
                        exercises[exerciseIndex].sets.remove(at: setIndex)
                    }
                    pendingDeleteExerciseIndex = nil
                    pendingDeleteSetIndex = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingDeleteExerciseIndex = nil
                    pendingDeleteSetIndex = nil
                }
            } message: {
                Text("This set will be removed from the workout.")
            }
            .alert("Remove this exercise?", isPresented: $showRemoveExerciseAlert) {
                Button("Remove", role: .destructive) {
                    if let index = removeExerciseIndex, index < exercises.count {
                        exercises.remove(at: index)
                        // Repair the superset link: if the previous
                        // exercise was supersetted with the removed
                        // one, it must not silently re-point at the
                        // next exercise. Clearing it is the honest
                        // fix; removing the last exercise needs no
                        // fix-up (its flag is meaningless there).
                        if index > 0 {
                            exercises[index - 1].isSupersetWithNext = false
                        }
                    }
                    removeExerciseIndex = nil
                }
                Button("Cancel", role: .cancel) {
                    removeExerciseIndex = nil
                }
            } message: {
                Text("The exercise and all its sets will be removed from this workout.")
            }
            .alert("Finish with no completed sets?", isPresented: $showEmptyFinishAlert) {
                Button("Finish anyway") {
                    confirmedEmptyFinish = true
                    finish()
                }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("No set is ticked complete. Finishing still saves the workout and counts it as a completion.")
            }
            .onAppear {
                if exercises.isEmpty {
                    // A review reloads its recorded sets; a new
                    // session starts from the program template when
                    // the day has one, otherwise empty.
                    exercises = existingSession?.exercises ?? templateExercises
                    // The timer starts when the view opens. (It used
                    // to start at the reviewed session's own date, so
                    // re-finishing a review recorded a duration of
                    // days instead of minutes.)
                    startTime = Date()
                }
            }
            // PUSHED (Patch 28): the live workout's own
            // NavigationStack is the flow's single stack, so its
            // sub-screens push onto it instead of stacking sheets
            // over the full-screen flow. Wrap-up and Quick
            // Optimizations were already stack-less pushed pages;
            // the sheet wrappers that supplied their stacks are
            // gone. Destinations are @ViewBuilder helpers (SH-5).
            // The wrap-up exit is driven by the onChange on
            // showWrapUp below (UH-7), not by an onDisappear
            // chain; leaving Quick Optimizations dismisses the
            // workout.
            .navigationDestination(isPresented: $showAddExercise) {
                addExerciseDestination
            }
            .navigationDestination(isPresented: Binding(
                get: { notesHistoryExercise != nil },
                set: { if !$0 { notesHistoryExercise = nil } }
            )) {
                notesHistoryDestination
            }
            .navigationDestination(isPresented: Binding(
                get: { swapExerciseIndex != nil },
                set: { if !$0 { swapExerciseIndex = nil } }
            )) {
                swapExerciseDestination
            }
            .navigationDestination(isPresented: $showWrapUp) {
                wrapUpDestination
            }
            .navigationDestination(isPresented: $showOptimizations) {
                optimizationsDestination
            }
        }
        .onDisappear {
            // Cover dismissal ONLY: this modifier sits on the
            // NavigationStack itself, which stays in the
            // hierarchy while sub-pages push on top of it (UH-6).
            // Pushing Add Exercise / Notes History / Swap
            // Exercise must not kill the rest countdown;
            // dismissing the whole full-screen cover must.
            restGeneration += 1
            restRemaining = nil
            restDeadline = nil
        }
        .onChange(of: showWrapUp) { _, isShowing in
            // Explicit wrap-up exit (UH-7): when the wrap-up
            // push pops — via its Done button or the back
            // chevron — the precomputed finish-time decision
            // runs: push Quick Optimizations on a 4th new
            // completion, else dismiss the workout. No
            // onDisappear chain.
            guard !isShowing, !wrapUpExitHandled, wrapUpData != nil else { return }
            wrapUpExitHandled = true
            if wrapUpShouldShowOptimizations {
                showOptimizations = true
            } else {
                dismiss()
            }
        }
    }


    // MARK: - Live-workout sections (SH-5)

    /// The live-workout ScrollView content, extracted from the
    /// body exactly as the Patch 27 DEXA sections were extracted
    /// from DashboardView: wording and gating identical.
    @ViewBuilder
    private var liveWorkoutContent: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            header
            if let profile, profile.mesocycleEnabled {
                mesocycleGuidance(profile: profile)
            }
            // No rest timer in Review mode: the rest row is
            // not rendered when editing a recorded session,
            // and startRestCountdown guards the same way.
            if existingSession == nil {
                restRow
            }
            if exercises.isEmpty {
                PlatonEmptyState(message: "No exercises yet. Add an exercise to start.", systemImage: "dumbbell")
            }
            ForEach(exercises.indices, id: \.self) { index in
                exerciseCard(index: index)
            }
            Button("Add exercise") { showAddExercise = true }
                .platonSecondary()
        }
        .padding(PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.bottomClearance)
    }

    @ViewBuilder
    private var addExerciseDestination: some View {
        AddExerciseSheet { entry in handleAddExercise(entry) }
    }

    @ViewBuilder
    private var notesHistoryDestination: some View {
        if let exercise = notesHistoryExercise {
            NotesHistoryView(exercise: exercise, sessions: sessions)
        }
    }

    @ViewBuilder
    private var swapExerciseDestination: some View {
        if let index = swapExerciseIndex {
            SwapExerciseSheet(current: exercises[index]) { replacement in
                handleSwapExercise(replacement, at: index)
            }
        }
    }

    @ViewBuilder
    private var wrapUpDestination: some View {
        if let data = wrapUpData {
            WrapUpView(
                workoutName: workoutName,
                durationMinutes: data.duration,
                workingVolume: data.volume,
                personalRecords: data.prs,
                perExerciseComparison: data.comparisons,
                completionCount: data.count,
                trendPoints: data.trend
            )
        }
    }

    @ViewBuilder
    private var optimizationsDestination: some View {
        QuickOptimizationsView(
            workoutName: workoutName,
            summary: hasCachedOptimizations ? cachedOptimizationSummary : optimizationSummary(),
            rows: hasCachedOptimizations ? cachedOptimizationRows : optimizationRows(),
            hasSavedProgram: activeProgram != nil
        ) { row, confirmed in
            // Mark the review block consumed only when a
            // change was actually applied (assistant-chosen,
            // Patch 22): "Keep as is" never consumes, and a
            // no-match Confirm must not make the same block
            // re-confirmable from Progress Reviews. The
            // completion count lives in wrapUpData, set by
            // finish() before this sheet appears.
            if confirmed, applyOptimization(row) {
                if let count = wrapUpData?.count {
                    markReviewConsumed(workoutName: workoutName, count: count)
                }
            }
        }
        .onDisappear {
            // After Quick Optimizations, back to the schedule.
            dismiss()
        }
    }

    /// Adds an exercise from the picker, with deload scaling
    /// mirroring templateExercises: an exercise added by hand in
    /// a deload week seeds the deload set count, not 3 sets.
    private func handleAddExercise(_ entry: ExerciseEntry) {
        let isDeloadWeek: Bool = {
            guard let profile, profile.mesocycleEnabled, let start = profile.mesocycleStartDate else { return false }
            return phase(startDate: start, today: date, hardWeeks: profile.mesocycleHardWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) == .deload
        }()
        let setCount = isDeloadWeek
            ? deloadSetCount(programSets: 3, setsPct: profile?.mesocycleDeloadSetsPct ?? 1)
            : 3
        exercises.append(LoggedExercise(
            exerciseId: entry.id, exerciseName: entry.name,
            sets: Array(repeating: LoggedSet(), count: setCount)
        ))
    }

    /// Swaps an exercise, keeping the set count but blanking the
    /// sets (assistant-chosen): old weights/reps, effort ratings,
    /// and ticks belong to the old exercise and must not carry
    /// over. The exercise note is cleared for the same reason;
    /// the superset link is positional and is kept.
    private func handleSwapExercise(_ replacement: ExerciseEntry, at index: Int) {
        guard index < exercises.count else { swapExerciseIndex = nil; return }
        exercises[index].exerciseId = replacement.id
        exercises[index].exerciseName = replacement.name
        let setCount = max(1, exercises[index].sets.count)
        exercises[index].sets = Array(repeating: LoggedSet(), count: setCount)
        exercises[index].note = nil
        swapExerciseIndex = nil
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(completedSets) / \(totalSets) sets")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Started \(startTime, style: .time)")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
            // Real progress: completed sets / total sets. Guarded
            // against a zero total (an empty workout has no bar).
            if totalSets > 0 {
                PlatonBar(value: Double(completedSets), topOfRange: Double(totalSets), fillColor: PlatonColor.accent)
                    .accessibilityLabel("\(completedSets) of \(totalSets) sets complete")
            }
        }
    }

    private func mesocycleGuidance(profile: Profile) -> some View {
        // Phase uses the SCHEDULE DAY's date (`date`, M-20 rule):
        // reviewing a backdated session shows that date's phase,
        // while the Workout tab block uses today. Intentional,
        // documented at both sites.
        let currentPhase = profile.mesocycleStartDate.map {
            phase(startDate: $0, today: date, hardWeeks: profile.mesocycleHardWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
        }
        let phaseText = currentPhase.map { _ in mesocyclePhaseLabel(startDate: profile.mesocycleStartDate ?? Date(), today: date, hardWeeks: profile.mesocycleHardWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) } ?? "Not started"
        let isDeload = currentPhase == .deload
        let isPeak = currentPhase == .peak
        return PlatonCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("Mesocycle: \(phaseText)")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                if isDeload {
                    Text("Deload guidance: \(Int(profile.mesocycleDeloadWeightPct * 100))% of usual weight, \(Int(profile.mesocycleDeloadRepsPct * 100))% of the usual rep range, \(Int(profile.mesocycleDeloadSetsPct * 100))% of sets. Mark deload sets with the L badge.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                if isPeak {
                    Text("Peak week: take your top set to failure (AMRAP). Estimated 1RM below uses the Epley formula.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    // Peak 1RM is PER EXERCISE: each exercise's top
                    // working/drop set, named — never one global max
                    // across exercises. Entered sets count here
                    // (ticked or not): this is guidance for the
                    // session in progress, not a record, so the
                    // completeness filter used by PRs/volume does
                    // not apply. Deload guidance above stays
                    // consistent with the per-exercise target line
                    // (weight % + scaled rep range).
                    ForEach(exercises.indices, id: \.self) { exerciseIndex in
                        if let best = exercises[exerciseIndex].sets
                            .filter({ $0.type == .working || $0.type == .drop })
                            .max(by: { estimated1RM(weight: $0.weight, reps: $0.reps) < estimated1RM(weight: $1.weight, reps: $1.reps) }),
                           best.weight > 0 {
                            Text("\(exercises[exerciseIndex].exerciseName): estimated 1RM \(estimated1RM(weight: best.weight, reps: best.reps).cleanNumber) lb")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                        }
                    }
                }
            }
        }
    }

    /// Starts (or restarts) the rest countdown. At zero the timer
    /// clears, a "Rest done" banner shows, and the phone gives one
    /// haptic tap — the countdown never ends silently. Never fires
    /// in Review mode (`existingSession != nil`): the rest row is
    /// hidden there too, and set completion guards the same way,
    /// so no rest path can fire while editing a recorded session.
    /// No chime: there is no documented public system-sound
    /// constant for a chime in AudioToolbox without bundling an
    /// audio asset, so the haptic + banner stand (see report).
    /// The countdown counts down to a persisted deadline (UH-6),
    /// so it survives pushes and backgrounding; the task only
    /// re-derives the remainder from that deadline.
    private func startRestCountdown() {
        guard existingSession == nil else { return }
        restDeadline = Date().addingTimeInterval(Double(restSeconds))
        restRemaining = restSeconds
        restDone = false
        resumeRestCountdown()
    }

    /// (Re)starts the countdown task against the persisted
    /// deadline. The task recomputes the remainder from the
    /// deadline each second; the generation guard still stops a
    /// stale task from double-decrementing a newer countdown.
    private func resumeRestCountdown() {
        guard let deadline = restDeadline, existingSession == nil else { return }
        restGeneration += 1
        let generation = restGeneration
        Task {
            while restGeneration == generation {
                let remaining = Int(ceil(deadline.timeIntervalSinceNow))
                guard remaining > 0 else { break }
                restRemaining = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if restGeneration == generation {
                restRemaining = nil
                restDeadline = nil
                restDone = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    /// On re-appear (including return from a pushed sub-page):
    /// re-sync the displayed remainder from the deadline, finish
    /// the rest if the deadline passed while away, or restart
    /// the task against the deadline. Never fires in Review mode.
    private func restoreRestCountdownIfNeeded() {
        guard existingSession == nil, let deadline = restDeadline else { return }
        let remaining = Int(ceil(deadline.timeIntervalSinceNow))
        if remaining <= 0 {
            restGeneration += 1
            restRemaining = nil
            restDeadline = nil
            restDone = true
        } else {
            restRemaining = remaining
            resumeRestCountdown()
        }
    }

    private func stopRestCountdown() {
        restGeneration += 1
        restRemaining = nil
        restDeadline = nil
        restDone = false
    }

    private var restRow: some View {
        HStack {
            Text("Rest")
                .font(.system(size: PlatonType.body, weight: .semibold))
            Picker("Rest", selection: $restSeconds) {
                ForEach(Array(stride(from: 30, through: 300, by: 15)), id: \.self) { seconds in
                    Text("\(seconds)s").tag(seconds)
                }
            }
            .pickerStyle(.wheel)
            .frame(width: 110, height: 80)
            if let remaining = restRemaining {
                Text("\(remaining)s")
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .monospacedDigit()
            } else if restDone {
                Text("Rest done")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.volt)
            }
            Button(restRemaining == nil ? "Start rest" : "Stop") {
                if restRemaining == nil {
                    startRestCountdown()
                } else {
                    stopRestCountdown()
                }
            }
            .buttonStyle(PlatonButtonStyle(isPrimary: false))
            Spacer()
        }
    }

    // MARK: - Exercise cards

    private func exerciseCard(index: Int) -> some View {
        let exercise = exercises[index]
        let libraryEntry = ExerciseLibrary.loadAll().first { $0.id == exercise.exerciseId }
        let previous = previousSets(for: exercise)

        return PlatonCard {
            VStack(alignment: .leading, spacing: 8) {
                exerciseCardHeader(index: index)

                if let entry = libraryEntry {
                    TargetMusclesView(entry: entry)
                }

                // Deload week: the per-exercise rep target, scaled
                // from the researched default range by the deload
                // rep percentage, plus the deload weight percentage.
                if let profile, profile.mesocycleEnabled,
                   let start = profile.mesocycleStartDate,
                   phase(startDate: start, today: date, hardWeeks: profile.mesocycleHardWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) == .deload,
                   let entry = libraryEntry,
                   let range = defaultRepRange(for: entry) {
                    let target = deloadReps(repRange: range, repsPct: profile.mesocycleDeloadRepsPct)
                    Text("Deload target: \(target.lowerBound)–\(target.upperBound) reps · \(Int(profile.mesocycleDeloadWeightPct * 100))% weight")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }

                // Column headers, in the same Grid columns as
                // the set rows. (Overload arrows live on the set
                // rows themselves, not in the headers.)
                Grid(horizontalSpacing: 6) {
                    GridRow {
                        Text("SET").frame(width: 44, alignment: .leading)
                        Text("LBS").frame(maxWidth: .infinity, alignment: .leading)
                        Text("REPS").frame(maxWidth: .infinity, alignment: .leading)
                        Text("PREVIOUS").frame(minWidth: 56, maxWidth: 74, alignment: .leading)
                        Text("").frame(width: 28)
                    }
                }
                .font(.system(size: PlatonType.caption, weight: .semibold))
                .foregroundStyle(.secondary)

                ForEach(exercise.sets.indices, id: \.self) { setIndex in
                    setRow(exerciseIndex: index, setIndex: setIndex, previous: previous)
                }

                HStack(spacing: PlatonLayout.gap) {
                    Button("Add Set") {
                        exercises[index].sets.append(LoggedSet())
                    }
                    .buttonStyle(PlatonButtonStyle(isPrimary: false))
                    Button("Notes history") { notesHistoryExercise = exercise }
                        .font(.system(size: PlatonType.sub))
                    Spacer()
                }

                // Tapping the most recent prior note opens the full
                // notes history (assistant-chosen layout, Patch 28:
                // the tap behaviour is the settled rule; no web
                // layout evidence exists for this row). Shown only
                // when a prior session recorded a note; the
                // "Notes history" button above covers the no-note
                // case. A note-only prior session still counts:
                // unlike Previous sets, notes need no completed
                // sets to exist.
                if let recent = mostRecentNote(for: exercise) {
                    Button {
                        notesHistoryExercise = exercise
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Most recent note · \(recent.date, style: .date)")
                                .font(.system(size: PlatonType.caption, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(recent.note)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Most recent note. Open notes history.")
                }

                TextField("Note for this exercise", text: Binding(
                    get: { exercises[index].note ?? "" },
                    set: { exercises[index].note = $0.isEmpty ? nil : $0 }
                ))
                .platonField()
                .font(.system(size: PlatonType.sub))
            }
        }
    }

    private func setRow(exerciseIndex: Int, setIndex: Int, previous: [LoggedSet]) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        // Previous is aligned by set TYPE and position among
        // same-type sets, not by raw set index: a warmup first set
        // last time must not display as Previous for a working
        // first set this time, and an unticked first set last
        // time (already filtered out of `previous`) must not
        // shift every later Previous value up by one. The same
        // aligned set feeds the overload suggestion below.
        let sameTypePrevious = previous.filter { $0.type == set.type }
        let sameTypePosition = exercises[exerciseIndex].sets.prefix(setIndex).filter { $0.type == set.type }.count
        let previousSet = sameTypePosition < sameTypePrevious.count ? sameTypePrevious[sameTypePosition] : nil
        // Previous best: completed working/drop sets only. An
        // unticked or warmup/deload set never sets the bar.
        let previousBest1RM = previous
            .filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
            .map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
        let current1RM = estimated1RM(weight: set.weight, reps: set.reps)
        // Warmup/deload sets never show the overload ↑ indicator.
        let isOverload = (set.type == .working || set.type == .drop)
            && set.weight > 0 && set.reps > 0 && current1RM > previousBest1RM && previousBest1RM > 0

        // Overload suggestion: this set's previous-session reps
        // against the researched default rep range. Nil inside the
        // range, for timed holds, for exercises with no range, once
        // the set is marked complete, or when either this set or
        // the previous set is a warmup/deload set.
        let suggestion: (weight: Double, reps: Int, range: ClosedRange<Int>, aboveRange: Bool)? = {
            guard let previousSet, previousSet.reps > 0, previousSet.isComplete,
                  (previousSet.type == .working || previousSet.type == .drop),
                  (set.type == .working || set.type == .drop),
                  !set.isComplete,
                  let entry = ExerciseLibrary.loadAll().first(where: { $0.id == exercises[exerciseIndex].exerciseId }),
                  let range = defaultRepRange(for: entry),
                  let result = overloadSuggestion(
                    previousReps: previousSet.reps, repRange: range,
                    kind: equipmentKind(forEquipment: entry.equipment), weight: previousSet.weight)
            else { return nil }
            return (weight: result.weight, reps: result.reps, range: range, aboveRange: previousSet.reps > range.upperBound)
        }()

        return VStack(alignment: .leading, spacing: 4) {
            setRowGrid(exerciseIndex: exerciseIndex, setIndex: setIndex, previousSet: previousSet, isOverload: isOverload)
            // Tap a suggestion to fill it in: weight and reps are
            // separate taps, so either can be taken on its own.
            if let suggestion, let previousSet {
                HStack(spacing: 8) {
                    Text("Suggested from last time (\(previousSet.weight.cleanNumber) lb × \(previousSet.reps), range \(suggestion.range.lowerBound)–\(suggestion.range.upperBound)):")
                        .font(.system(size: PlatonType.caption))
                        .foregroundStyle(.secondary)
                    Button("\(suggestion.aboveRange ? "↑" : "↓") \(suggestion.weight.cleanNumber) lb") {
                        exercises[exerciseIndex].sets[setIndex].weight = suggestion.weight
                    }
                    .font(.system(size: PlatonType.caption, weight: .semibold))
                    .foregroundStyle(suggestion.aboveRange ? PlatonColor.volt : PlatonColor.effortMax)
                    Button("\(suggestion.aboveRange ? "↓" : "↑") \(suggestion.reps) reps") {
                        exercises[exerciseIndex].sets[setIndex].reps = suggestion.reps
                    }
                    .font(.system(size: PlatonType.caption, weight: .semibold))
                    .foregroundStyle(suggestion.aboveRange ? PlatonColor.effortMax : PlatonColor.volt)
                }
            }
        }
        .font(.system(size: PlatonType.body))
    }


    // MARK: - Set-row grid (UH-8 / UM-24)

    /// Exercise-card header (UH-8): the name takes layout
    /// priority and wraps, while the action buttons keep their
    /// full size, so a long name can never push Swap/Superset/
    /// Remove off-screen or clip them at large Dynamic Type.
    @ViewBuilder
    private func exerciseCardHeader(index: Int) -> some View {
        let exercise = exercises[index]
        HStack(spacing: 8) {
            Text(exercise.exerciseName)
                .font(.system(size: PlatonType.title3, weight: .semibold))
                .lineLimit(2)
                .layoutPriority(1)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if exercise.isSupersetWithNext {
                PlatonChip(text: "Superset", color: PlatonColor.accent)
            }
            Button("Swap") { swapExerciseIndex = index }
                .font(.system(size: PlatonType.sub))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Button(exercise.isSupersetWithNext ? "Unlink" : "Superset") {
                exercises[index].isSupersetWithNext.toggle()
            }
            .font(.system(size: PlatonType.sub))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            Button("Remove") {
                removeExerciseIndex = index
                showRemoveExerciseAlert = true
            }
            .font(.system(size: PlatonType.sub))
            .foregroundStyle(PlatonColor.danger)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// One set row as a Grid (UH-8): badge, LBS, REPS, Previous,
    /// overload mark, checkmark, effort, chip, and delete share
    /// proportional columns instead of one fixed-width HStack, so
    /// nothing clips or overlaps at large Dynamic Type. The wide
    /// single-row Grid is used only when it fits the available
    /// width; otherwise the same cells fall back to two rows
    /// (fields + Previous + check on row one; effort, chip, and
    /// delete on row two). LBS/REPS are string-backed fields
    /// showing the "lbs"/"reps" placeholders while blank (UM-24).
    @ViewBuilder
    private func setRowGrid(exerciseIndex: Int, setIndex: Int, previousSet: LoggedSet?, isOverload: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            Grid(horizontalSpacing: 6, verticalSpacing: 4) {
                GridRow {
                    SetTypeBadgeButton(setNumber: setIndex + 1, set: exercises[exerciseIndex].sets[setIndex]) { newType in
                        exercises[exerciseIndex].sets[setIndex].type = newType
                    }
                    weightSetField(exerciseIndex: exerciseIndex, setIndex: setIndex)
                    repsSetField(exerciseIndex: exerciseIndex, setIndex: setIndex)
                    previousSetText(previousSet)
                    overloadMark(isOverload: isOverload)
                    completeSetButton(exerciseIndex: exerciseIndex, setIndex: setIndex)
                    EffortPickerButton(effort: exercises[exerciseIndex].sets[setIndex].effort) { newEffort in
                        applyEffort(newEffort, exerciseIndex: exerciseIndex, setIndex: setIndex)
                    }
                    effortChipView(for: exercises[exerciseIndex].sets[setIndex].effort)
                    deleteSetButton(exerciseIndex: exerciseIndex, setIndex: setIndex)
                }
            }
            Grid(horizontalSpacing: 6, verticalSpacing: 4) {
                GridRow {
                    SetTypeBadgeButton(setNumber: setIndex + 1, set: exercises[exerciseIndex].sets[setIndex]) { newType in
                        exercises[exerciseIndex].sets[setIndex].type = newType
                    }
                    weightSetField(exerciseIndex: exerciseIndex, setIndex: setIndex)
                    repsSetField(exerciseIndex: exerciseIndex, setIndex: setIndex)
                    previousSetText(previousSet)
                    completeSetButton(exerciseIndex: exerciseIndex, setIndex: setIndex)
                }
                GridRow {
                    HStack(spacing: 8) {
                        overloadMark(isOverload: isOverload)
                        EffortPickerButton(effort: exercises[exerciseIndex].sets[setIndex].effort) { newEffort in
                            applyEffort(newEffort, exerciseIndex: exerciseIndex, setIndex: setIndex)
                        }
                        if let effort = exercises[exerciseIndex].sets[setIndex].effort {
                            PlatonChip(text: effort.label, color: effortChipColor(effort))
                        }
                        Spacer()
                        deleteSetButton(exerciseIndex: exerciseIndex, setIndex: setIndex)
                    }
                    .gridCellColumns(5)
                }
            }
        }
    }

    private func weightSetField(exerciseIndex: Int, setIndex: Int) -> some View {
        let setId = exercises[exerciseIndex].sets[setIndex].id
        return TextField("lbs", text: Binding(
            get: { self.setFieldText(for: setId, modelValue: self.exercises[exerciseIndex].sets[setIndex].weight) },
            set: { text in
                self.setFieldTexts[setId] = text
                if let value = parseSetWeight(text) {
                    self.exercises[exerciseIndex].sets[setIndex].weight = value
                }
            }
        ))
        .keyboardType(.decimalPad)
        .platonField()
        .frame(minWidth: 52, maxWidth: .infinity)
    }

    private func repsSetField(exerciseIndex: Int, setIndex: Int) -> some View {
        let setId = exercises[exerciseIndex].sets[setIndex].id
        return TextField("reps", text: Binding(
            get: { self.setFieldText(for: setId, modelValue: self.exercises[exerciseIndex].sets[setIndex].reps) },
            set: { text in
                self.setFieldTexts[setId] = text
                if let value = parseSetReps(text) {
                    self.exercises[exerciseIndex].sets[setIndex].reps = value
                }
            }
        ))
        .keyboardType(.numberPad)
        .platonField()
        .frame(minWidth: 52, maxWidth: .infinity)
    }

    /// Display text for a set field: the raw typed text while it
    /// still parses to the stored value (preserving in-progress
    /// typing such as "2."), otherwise the stored value, or ""
    /// for a blank (0) field so the placeholder shows (UM-24).
    private func setFieldText(for setId: UUID, modelValue: Double) -> String {
        if let raw = setFieldTexts[setId],
           let parsed = Double(raw.trimmingCharacters(in: .whitespaces)), parsed == modelValue {
            return raw
        }
        return modelValue == 0 ? "" : modelValue.cleanNumber
    }

    private func setFieldText(for setId: UUID, modelValue: Int) -> String {
        if let raw = setFieldTexts[setId],
           let parsed = Int(raw.trimmingCharacters(in: .whitespaces)), parsed == modelValue {
            return raw
        }
        return modelValue == 0 ? "" : String(modelValue)
    }

    private func previousSetText(_ previousSet: LoggedSet?) -> some View {
        Text(previousSet.map { "\($0.weight.cleanNumber) × \($0.reps)" } ?? "—")
            .font(.system(size: PlatonType.sub))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(minWidth: 56, maxWidth: 74, alignment: .leading)
    }

    private func overloadMark(isOverload: Bool) -> some View {
        Group {
            if isOverload {
                Text("↑").foregroundStyle(PlatonColor.volt).font(.system(size: PlatonType.body, weight: .bold))
            } else {
                Text("")
            }
        }
        .frame(minWidth: 14)
    }

    private func completeSetButton(exerciseIndex: Int, setIndex: Int) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        return Button {
            let willComplete = !exercises[exerciseIndex].sets[setIndex].isComplete
            exercises[exerciseIndex].sets[setIndex].isComplete.toggle()
            // Completing a set auto-starts the rest timer when
            // none is running — never in Review mode. The timer
            // ends with a haptic and a "Rest done" banner.
            if willComplete, restRemaining == nil, existingSession == nil {
                startRestCountdown()
            }
        } label: {
            Image(systemName: set.isComplete ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(set.isComplete ? PlatonColor.accent : .secondary)
        }
        .buttonStyle(.plain)
        .frame(minWidth: 28, minHeight: 28)
    }

    /// Effort rating from the set row: rating effort COMPLETES
    /// the set (assistant-chosen rule); Clear only removes the
    /// rating and never un-ticks a completed set. Completing
    /// this way auto-starts the rest timer exactly as the
    /// checkmark does — never in Review mode.
    private func applyEffort(_ newEffort: Effort?, exerciseIndex: Int, setIndex: Int) {
        exercises[exerciseIndex].sets[setIndex].effort = newEffort
        if newEffort != nil {
            let wasComplete = exercises[exerciseIndex].sets[setIndex].isComplete
            exercises[exerciseIndex].sets[setIndex].isComplete = true
            if !wasComplete, restRemaining == nil, existingSession == nil {
                startRestCountdown()
            }
        }
    }

    private func effortChipView(for effort: Effort?) -> some View {
        Group {
            if let effort {
                PlatonChip(text: effort.label, color: effortChipColor(effort))
            } else {
                Text("")
            }
        }
    }

    private func deleteSetButton(exerciseIndex: Int, setIndex: Int) -> some View {
        Button(role: .destructive) {
            pendingDeleteExerciseIndex = exerciseIndex
            pendingDeleteSetIndex = setIndex
            showDeleteSetAlert = true
        } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(.plain)
        .frame(minWidth: 28, minHeight: 28)
        .disabled(exercises[exerciseIndex].sets.count <= 1) // Last set is protected.
    }

    /// Effort chip colors use the shared effort tokens: Easy
    /// teal, Ideal yellow, Max salmon.
    private func effortChipColor(_ effort: Effort) -> Color {
        switch effort {
        case .easy: return PlatonColor.effortEasy
        case .ideal: return PlatonColor.effortIdeal
        case .max: return PlatonColor.effortMax
        }
    }

    /// The previous session's sets for one exercise, scoped to the
    /// SAME workout name and to sessions dated on or before the
    /// current session's day (day granularity: the app dates
    /// sessions by day), excluding the session under review.
    /// Only COMPLETED sets: an unticked set is never "last time",
    /// so it appears neither in the Previous column nor in any
    /// best/PR computation built on this list. Sessions are
    /// date-descending, so the first match is the most recent
    /// qualifying session; an exercise done only in a different
    /// workout never becomes "last time".
    private func previousSets(for exercise: LoggedExercise) -> [LoggedSet] {
        let currentDay = Calendar.current.startOfDay(for: date)
        for session in sessions where session.id != existingSession?.id {
            guard session.workoutName == workoutName else { continue }
            guard Calendar.current.startOfDay(for: session.date) <= currentDay else { continue }
            if let match = session.exercises.first(where: { $0.exerciseId == exercise.exerciseId }) {
                let completed = match.sets.filter(\.isComplete)
                // A session with no completed sets for this
                // exercise must not hide an older session's real
                // sets: keep looking instead of returning empty.
                if !completed.isEmpty { return completed }
            }
        }
        return []
    }

    /// The most recent recorded note for one exercise, scoped
    /// the same way as `previousSets` (same workout name, on or
    /// before the current session's day, excluding the session
    /// under review) except that completed sets are not
    /// required: a note is a note even if no set was ticked.
    /// Sessions are date-descending, so the first match wins.
    private func mostRecentNote(for exercise: LoggedExercise) -> (date: Date, note: String)? {
        let currentDay = Calendar.current.startOfDay(for: date)
        for session in sessions where session.id != existingSession?.id {
            guard session.workoutName == workoutName else { continue }
            guard Calendar.current.startOfDay(for: session.date) <= currentDay else { continue }
            if let logged = session.exercises.first(where: { $0.exerciseId == exercise.exerciseId }),
               let note = logged.note, !note.isEmpty {
                return (session.date, note)
            }
        }
        return nil
    }

    /// Plateau rows for the review, from the shared computation:
    /// the Logic plateau check over this workout's completions,
    /// including the session just finished. The prior list is
    /// deduped by session identity and excludes the just-finished
    /// session, so a refreshed @Query cannot double-count it.
    private func optimizationRows() -> [OptimizationRow] {
        return plateauReviewRows(workoutName: workoutName, priorSessions: dedupedPriorSessions(), currentExercises: exercises, program: activeProgram, weekday: Calendar.current.component(.weekday, from: date)).rows
    }

    /// Header line for the review: how many exercises are clearly
    /// improving, from the same shared computation as the rows.
    private func optimizationSummary() -> String? {
        return plateauReviewRows(workoutName: workoutName, priorSessions: dedupedPriorSessions(), currentExercises: exercises, program: activeProgram, weekday: Calendar.current.component(.weekday, from: date)).summary
    }

    /// Prior sessions of this workout, oldest first, deduped by
    /// session identity (object identity within this context) and
    /// excluding both the session under review and the session
    /// Finish just saved. Honesty note: object identity only
    /// dedupes instances from one context snapshot; the id
    /// exclusions are what stop the just-finished session from
    /// being counted twice, since `currentExercises` already
    /// carries it as the newest completion. Sessions dated after
    /// this session's day are excluded (same rule as
    /// `previousSets`): a backdated finish never counts
    /// future-dated sessions toward the review trigger or trend.
    private func dedupedPriorSessions() -> [WorkoutSession] {
        var seen = Set<ObjectIdentifier>()
        let currentDay = Calendar.current.startOfDay(for: date)
        return sessions.filter { session in
            guard session.workoutName == workoutName,
                  session.id != existingSession?.id,
                  session.id != justFinishedSession?.id,
                  Calendar.current.startOfDay(for: session.date) <= currentDay else { return false }
            let key = ObjectIdentifier(session)
            guard !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }.sorted { $0.date < $1.date }
    }

    /// Applies a confirmed suggestion to the saved program template
    /// for this workout (shared logic; no program means the
    /// decision is only recorded). Template matching follows the
    /// schedule day's weekday when known. Returns whether a
    /// change was actually applied, for review-consumed marking.
    @discardableResult
    private func applyOptimization(_ row: OptimizationRow) -> Bool {
        guard let change = row.change else { return false }
        return applyOptimizationChange(change, row: row, workoutName: workoutName, program: activeProgram, context: modelContext, weekday: Calendar.current.component(.weekday, from: date))
    }

    private func finish() {
        // Finishing twice must not insert the session twice: the
        // wrap-up push sits on top of this still-open view.
        guard !didFinish else { return }
        // An empty finish (zero completed sets) needs explicit
        // confirmation — see finishNeedsEmptyConfirmation.
        // didFinish stays false while the alert is up, so the
        // confirmed retry re-enters here.
        if finishNeedsEmptyConfirmation(exercises: exercises, confirmedEmptyFinish: confirmedEmptyFinish) {
            showEmptyFinishAlert = true
            return
        }
        didFinish = true
        // Truly blank exercises are dropped before anything
        // else: they were never performed, so they save nothing,
        // appear in no comparison, and count toward no totals. A
        // set carrying any weight or reps — ticked or not — keeps
        // its exercise, and so does an exercise with a note or an
        // effort-rated set, even at 0x0 (SM-6). (An exercise with
        // no sets at all is blank by the same rule.)
        exercises = exercises.filter { !exerciseIsBlankOnFinish($0) }
        // A review keeps its recorded duration; a new session gets
        // the minutes since this view opened.
        let duration = existingSession?.durationMinutes ?? Int(Date().timeIntervalSince(startTime) / 60)
        let priorSameName = dedupedPriorSessions()

        // PRs and comparisons pair BEST working sets (best 1RM),
        // never last sets: a back-off last set must not read as a
        // regression. Working + drop + completed only (warmup,
        // deload, and unticked sets never set records).
        var prs: [String] = []
        var comparisons: [(exerciseName: String, summary: String)] = []
        for exercise in exercises {
            let previous = previousSets(for: exercise)
            let previousWorking = previous.filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
            let currentWorking = exercise.sets.filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
            let previousBest = previousWorking.map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
            let currentBest = currentWorking.map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
            if currentBest > 0, previousBest > 0, currentBest > previousBest {
                prs.append("\(exercise.exerciseName): estimated 1RM \(currentBest.cleanNumber) lb")
            } else if currentBest > 0, previousBest == 0 {
                // First-ever session for this exercise (no prior
                // completed weighted set in this workout): the
                // best set IS a record, labelled "first logged
                // best" so it is never mistaken for beating a
                // previous best.
                prs.append("\(exercise.exerciseName): first logged best — estimated 1RM \(currentBest.cleanNumber) lb")
            }
            if previousBest > 0, currentBest > 0,
               let previousBestSet = previousWorking.max(by: { estimated1RM(weight: $0.weight, reps: $0.reps) < estimated1RM(weight: $1.weight, reps: $1.reps) }),
               let currentBestSet = currentWorking.max(by: { estimated1RM(weight: $0.weight, reps: $0.reps) < estimated1RM(weight: $1.weight, reps: $1.reps) }) {
                comparisons.append((exercise.exerciseName, "Best last time \(previousBestSet.weight.cleanNumber) lb × \(previousBestSet.reps). Best this time \(currentBestSet.weight.cleanNumber) lb × \(currentBestSet.reps)."))
            }
        }

        if let existingSession {
            existingSession.exercises = exercises
            existingSession.durationMinutes = duration
            justFinishedSession = existingSession
        } else {
            let session = WorkoutSession(
                date: date, workoutName: workoutName,
                durationMinutes: duration, exercises: exercises
            )
            modelContext.insert(session)
            justFinishedSession = session
        }
        try? modelContext.save()

        let count = priorSameName.count + 1
        // The trend includes the session just finished. The
        // @Query snapshot used for `priorSameName` was captured
        // before this save and is deduped by identity, so the
        // current point is appended exactly once (for a review,
        // the stored session still holds the old sets, hence the
        // fresh volume here). Prior volumes come from
        // WorkoutSession.workingVolume, which filters to completed
        // working/drop sets.
        let trend = (priorSameName.map { (date: $0.date, volume: $0.workingVolume) }
            + [(date: date, volume: workingVolume)])
            .sorted { $0.date < $1.date }
        wrapUpData = WrapUpData(
            duration: duration, volume: workingVolume, prs: prs,
            comparisons: comparisons, count: count, trend: trend
        )
        // Precompute the wrap-up exit decision and the review
        // rows now, while the finished state is known (UH-7,
        // UM-30): leaving the wrap-up must not recompute either,
        // and the rows' identities must stay stable across
        // re-renders of the review push.
        wrapUpShouldShowOptimizations = count % 4 == 0 && count > 0 && existingSession == nil
        wrapUpExitHandled = false
        let review = plateauReviewRows(workoutName: workoutName, priorSessions: priorSameName, currentExercises: exercises, program: activeProgram, weekday: Calendar.current.component(.weekday, from: date))
        cachedOptimizationSummary = review.summary
        cachedOptimizationRows = review.rows
        hasCachedOptimizations = true
        showWrapUp = true
    }
}

// MARK: - Set type badge + picker

private struct SetTypeBadgeButton: View {
    var setNumber: Int
    var set: LoggedSet
    var onPick: (SetType) -> Void
    @State private var showPicker = false

    private var badge: String {
        // Badge letters follow the set-type sheet: Warmup (W),
        // Drop (D), Light/Deload (L). Working sets show the bare
        // set number with no letter.
        switch set.type {
        case .working: return ""
        case .warmup: return "W"
        case .drop: return "D"
        case .deload: return "L"
        }
    }

    var body: some View {
        Button(badge.isEmpty ? "\(setNumber)" : badge) { showPicker = true }
            .font(.system(size: PlatonType.sub, weight: .semibold))
            .frame(width: 44, alignment: .leading)
            .confirmationDialog("Set type", isPresented: $showPicker) {
                Button("Working") { onPick(.working) }
                Button("Warmup") { onPick(.warmup) }
                Button("Drop") { onPick(.drop) }
                Button("Light / Deload") { onPick(.deload) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Warmup and deload sets are excluded from working volume.")
            }
    }
}

/// Effort control: a menu whose labels stay plain — SwiftUI
/// menus do not reliably honour per-label foreground styles
/// (UM-29), so colour is carried ONLY on the effort chip on
/// the set row. Rating effort completes the set (see the
/// set-row handler); Clear removes the rating only. Effort is
/// rateable only here, on the set row — nowhere else in the
/// app rates effort.
private struct EffortPickerButton: View {
    var effort: Effort?
    var onPick: (Effort?) -> Void

    var body: some View {
        Menu {
            Button("Easy") { onPick(.easy) }
            Button("Ideal") { onPick(.ideal) }
            Button("Max") { onPick(.max) }
            Button("Clear", role: .destructive) { onPick(nil) }
        } label: {
            Text("Effort")
                .font(.system(size: PlatonType.caption))
        }
        .accessibilityLabel("Effort\(effort.map { ": \($0.label)" } ?? "")")
    }
}

/// Shared Add/Swap exercise row (UM-32): name + subline, like
/// the library rows. The List pattern is kept (Patch 28): no
/// shared card row carries this shape inside a List.
private struct ExercisePickerRowView: View {
    var entry: ExerciseEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.name)
                .font(.system(size: PlatonType.body, weight: .medium))
            Text("\(entry.group) · \(entry.equipment)")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AddExerciseSheet: View {
    var onAdd: (ExerciseEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var results: [ExerciseEntry] {
        ExerciseLibrary.search(query)
    }

    // Pushed page (Patch 28): no own NavigationStack — the live
    // workout pushes this onto its single NavigationStack. The
    // search field is the ONE shared pill field; the row list
    // stays a List (the same row pattern as the library view —
    // see the Patch 28 report: no shared card row carries a
    // thumbnail, so the List pattern is retained here).
    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            PlatonSearchField(placeholder: "Search exercises", text: $query)
            // Same uncapped list as the library view, with
            // the same honest computed count.
            Text("\(results.count) of \(ExerciseLibrary.loadAll().count) exercises")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            List(results, id: \.id) { entry in
                Button {
                    onAdd(entry)
                    dismiss()
                } label: {
                    ExercisePickerRowView(entry: entry)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .padding(PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.bottomClearance)
        .background(PlatonField())
        .platonPageTitle("Add exercise")
    }
}

private struct SwapExerciseSheet: View {
    var current: LoggedExercise
    var onSwap: (ExerciseEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var candidates: [ExerciseEntry] {
        let all = ExerciseLibrary.loadAll()
        guard let currentEntry = all.first(where: { $0.id == current.exerciseId }),
              let primary = currentEntry.primaryMuscles.first else { return all }
        // Same primary muscle. RDLs are allowed generally; no bans.
        return all.filter { $0.primaryMuscles.contains(primary) && $0.id != current.exerciseId }
    }

    /// Search + count (assistant-chosen, Patch 28): the old swap
    /// page had neither (Sweep 3 N-19, open), while the sibling
    /// Add Exercise page has both. Filtering is name/equipment/
    /// muscle containment over the same-muscle candidates only —
    /// no web evidence exists for a swap search, so this mirrors
    /// the in-file Add Exercise pattern and is flagged as such.
    private var filteredCandidates: [ExerciseEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return candidates }
        let needle = trimmed.lowercased()
        return candidates.filter { entry in
            entry.name.lowercased().contains(needle)
                || entry.equipment.lowercased().contains(needle)
                || entry.primaryMuscles.joined(separator: " ").lowercased().contains(needle)
                || entry.secondaryMuscles.joined(separator: " ").lowercased().contains(needle)
        }
    }

    // Pushed page (Patch 28): no own NavigationStack — the live
    // workout pushes this onto its single NavigationStack. The
    // search field is the ONE shared pill field; rows stay a
    // List, as on the Add Exercise page.
    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            PlatonSearchField(placeholder: "Search similar exercises", text: $query)
            Text("\(filteredCandidates.count) of \(candidates.count) similar exercises")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            if filteredCandidates.isEmpty {
                PlatonEmptyState(message: "No similar exercises match \"\(query)\".", systemImage: "magnifyingglass")
            } else {
                List(filteredCandidates, id: \.id) { entry in
                    Button {
                        onSwap(entry)
                        dismiss()
                    } label: {
                        ExercisePickerRowView(entry: entry)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .padding(PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.bottomClearance)
        .background(PlatonField())
        .platonPageTitle("Swap exercise")
    }
}

/// Full notes history for one exercise, as a pushed page
/// (Patch 28): no own NavigationStack — the live workout pushes
/// this onto its single NavigationStack. Notes are editable and
/// deletable here (Sweep 3 N-13 was open: the history was
/// read-only). Editing writes the note back onto the recorded
/// session's exercise and saves it, exactly as a Review re-save
/// writes its exercises; deleting clears the note but keeps the
/// session and its sets. The newest note is first; indices are
/// identity because two sessions can share a day.
private struct NotesHistoryView: View {
    var exercise: LoggedExercise
    var sessions: [WorkoutSession]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var editingIndex: Int?
    @State private var draftText = ""
    @State private var pendingDeleteIndex: Int?
    @State private var showDeleteAlert = false

    /// Each note with the session and exercise position it came
    /// from, so an edit/delete can write back to that exact
    /// recorded exercise (same-day duplicate sessions stay
    /// distinct by session object + exercise index).
    private var notes: [(session: WorkoutSession, exerciseIndex: Int, date: Date, note: String)] {
        var collected: [(WorkoutSession, Int, Date, String)] = []
        for session in sessions {
            for (index, logged) in session.exercises.enumerated() {
                if logged.exerciseId == exercise.exerciseId,
                   let note = logged.note, !note.isEmpty {
                    collected.append((session, index, session.date, note))
                }
            }
        }
        return collected.sorted { $0.2 > $1.2 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Notes for \(exercise.exerciseName)")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                if notes.isEmpty {
                    PlatonEmptyState(message: "No notes recorded for this exercise yet.", systemImage: "note.text")
                } else {
                    ForEach(notes.indices, id: \.self) { index in
                        noteRow(index: index)
                    }
                }
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
        .platonPageTitle("Notes history")
        .alert("Delete this note?", isPresented: $showDeleteAlert) {
            Button("Delete", role: .destructive) {
                if let index = pendingDeleteIndex { deleteNote(at: index) }
                pendingDeleteIndex = nil
            }
            Button("Cancel", role: .cancel) { pendingDeleteIndex = nil }
        } message: {
            Text("The note will be removed. The recorded session and its sets are kept.")
        }
    }

    private func noteRow(index: Int) -> some View {
        let item = notes[index]
        return PlatonCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.date, style: .date)
                    .font(.system(size: PlatonType.caption))
                    .foregroundStyle(.secondary)
                if editingIndex == index {
                    TextField("Note", text: $draftText)
                        .platonField()
                        .font(.system(size: PlatonType.body))
                    HStack(spacing: PlatonLayout.gap) {
                        Button("Save") { saveEdit(at: index) }
                            .platonPrimary()
                            .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Cancel") {
                            editingIndex = nil
                            draftText = ""
                        }
                        .platonSecondary()
                    }
                } else {
                    Text(item.note).font(.system(size: PlatonType.body))
                    HStack(spacing: PlatonLayout.gap) {
                        Button("Edit") {
                            editingIndex = index
                            draftText = item.note
                        }
                        .font(.system(size: PlatonType.sub))
                        Button("Delete", role: .destructive) {
                            pendingDeleteIndex = index
                            showDeleteAlert = true
                        }
                        .font(.system(size: PlatonType.sub))
                    }
                }
            }
        }
    }

    private func saveEdit(at index: Int) {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, index < notes.count else { return }
        let item = notes[index]
        var exercises = item.session.exercises
        guard item.exerciseIndex < exercises.count else { return }
        exercises[item.exerciseIndex].note = trimmed
        item.session.exercises = exercises
        try? modelContext.save()
        editingIndex = nil
        draftText = ""
    }

    private func deleteNote(at index: Int) {
        guard index < notes.count else { return }
        let item = notes[index]
        var exercises = item.session.exercises
        guard item.exerciseIndex < exercises.count else { return }
        exercises[item.exerciseIndex].note = nil
        item.session.exercises = exercises
        try? modelContext.save()
        editingIndex = nil
        draftText = ""
    }
}

// MARK: - Target muscles: paired FRONT / BACK figures

/// Simple recognizable human silhouette (head, torso, arms, legs).
/// Front and back are GENUINELY DIFFERENT outlines honouring
/// `isBack`: the front is rounded (chest/pecs, thighs), the back
/// is angular (wide shoulders tapering to the waist, hip/glute
/// mass, arms hanging slightly away from the body), so the back
/// figure reads unmistakably as a back. Visual verification
/// remains device-only: no screenshot can be checked from here.
/// Highlighting still lands only on the correct figure.
struct HumanSilhouette: Shape {
    var isBack: Bool

    func path(in rect: CGRect) -> Path {
        if isBack { return backPath(in: rect) }
        var path = Path()
        let w = rect.width
        let h = rect.height
        // Head.
        path.addEllipse(in: CGRect(x: w * 0.38, y: h * 0.02, width: w * 0.24, height: h * 0.12))
        // Torso: rounded rectangle.
        path.addRoundedRect(
            in: CGRect(x: w * 0.32, y: h * 0.16, width: w * 0.36, height: h * 0.38),
            cornerSize: CGSize(width: 10, height: 10)
        )
        // Arms.
        path.addRoundedRect(in: CGRect(x: w * 0.16, y: h * 0.17, width: w * 0.12, height: h * 0.34), cornerSize: CGSize(width: 6, height: 6))
        path.addRoundedRect(in: CGRect(x: w * 0.72, y: h * 0.17, width: w * 0.12, height: h * 0.34), cornerSize: CGSize(width: 6, height: 6))
        // Legs.
        path.addRoundedRect(in: CGRect(x: w * 0.33, y: h * 0.55, width: w * 0.14, height: h * 0.42), cornerSize: CGSize(width: 6, height: 6))
        path.addRoundedRect(in: CGRect(x: w * 0.53, y: h * 0.55, width: w * 0.14, height: h * 0.42), cornerSize: CGSize(width: 6, height: 6))
        return path
    }

    private func backPath(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        // Head: slightly narrower, no face side.
        path.addEllipse(in: CGRect(x: w * 0.39, y: h * 0.02, width: w * 0.22, height: h * 0.12))
        // Torso: angular trapezoid — wide at the shoulders,
        // tapering to the waist, widening again at the hips.
        // No rounded corners, unlike the front outline.
        path.move(to: CGPoint(x: w * 0.40, y: h * 0.14))
        path.addLine(to: CGPoint(x: w * 0.60, y: h * 0.14))
        path.addLine(to: CGPoint(x: w * 0.75, y: h * 0.20))
        path.addLine(to: CGPoint(x: w * 0.70, y: h * 0.38))
        path.addLine(to: CGPoint(x: w * 0.66, y: h * 0.50))
        path.addLine(to: CGPoint(x: w * 0.68, y: h * 0.56))
        path.addLine(to: CGPoint(x: w * 0.32, y: h * 0.56))
        path.addLine(to: CGPoint(x: w * 0.34, y: h * 0.50))
        path.addLine(to: CGPoint(x: w * 0.30, y: h * 0.38))
        path.addLine(to: CGPoint(x: w * 0.25, y: h * 0.20))
        path.closeSubpath()
        // Hip/glute mass: a shallow ellipse across the hips,
        // giving the back figure its unmistakable lower shape.
        path.addEllipse(in: CGRect(x: w * 0.31, y: h * 0.48, width: w * 0.38, height: h * 0.10))
        // Arms: hung slightly away from the torso.
        path.addRoundedRect(in: CGRect(x: w * 0.12, y: h * 0.21, width: w * 0.12, height: h * 0.32), cornerSize: CGSize(width: 6, height: 6))
        path.addRoundedRect(in: CGRect(x: w * 0.76, y: h * 0.21, width: w * 0.12, height: h * 0.32), cornerSize: CGSize(width: 6, height: 6))
        // Legs: separated by a visible centre gap, starting below
        // the glute mass.
        path.addRoundedRect(in: CGRect(x: w * 0.33, y: h * 0.58, width: w * 0.14, height: h * 0.39), cornerSize: CGSize(width: 6, height: 6))
        path.addRoundedRect(in: CGRect(x: w * 0.53, y: h * 0.58, width: w * 0.14, height: h * 0.39), cornerSize: CGSize(width: 6, height: 6))
        return path
    }
}

/// A muscle region: where its highlight sits, on which figure.
/// Internal (not private) so tests can assert the figure side for
/// every mapped muscle string.
struct MuscleRegion {
    var figure: FigureSide
    var x: CGFloat // 0...1
    var y: CGFloat // 0...1
    var width: CGFloat
    var height: CGFloat

    enum FigureSide { case front, back }
}

/// Region lookup, checked against all 157 distinct muscle
/// strings in exercises.json. Order matters: specific checks
/// (posterior delt, serratus, neck flexor vs extensor, hip
/// flexor/tensor fasciae, hamstrings/glutes/biceps femoris/hip
/// abductors, calves/ankle, lateral delt/triceps, forearm) run
/// before the generic shoulder/back/chest/"lat"/"ab"/"bicep"
/// checks that would otherwise swallow them — several real
/// strings contain those substrings inside other words
/// ("latae", "stabilisers", "abductors", "femoris"). Strings that are not muscles at all
/// (recovery/mobility markers, circulation, coordination,
/// flexibility, and generic "arms"/"legs" labels) intentionally
/// return nil: they get a share row but no figure highlight,
/// rather than a faked highlight. Internal (not private) so
/// tests can assert the mapping for every muscle string.
func region(for muscle: String) -> MuscleRegion? {
    let name = muscle.lowercased()
    // Non-muscle markers first: "circulation" would otherwise
    // match the "lat" substring and highlight the lats.
    if name.contains("circulation") || name.contains("coordination") || name.contains("flexibility") || name.contains("recovery/mobility") {
        return nil
    }
    if name.contains("serratus") {
        return MuscleRegion(figure: .front, x: 0.28, y: 0.28, width: 0.14, height: 0.10)
    }
    if name.contains("posterior delt") || name.contains("posterior deltoid") || name.contains("rear delt") || name.contains("rear deltoid") {
        return MuscleRegion(figure: .back, x: 0.28, y: 0.16, width: 0.44, height: 0.08)
    }
    if name.contains("neck extensor") || name.contains("cervical") || name.contains("splenius") || name.contains("semispinalis") {
        return MuscleRegion(figure: .back, x: 0.38, y: 0.08, width: 0.24, height: 0.08)
    }
    if name.contains("neck flexor") || name.contains("sternocleidomastoid") || name.contains("scalenes") {
        return MuscleRegion(figure: .front, x: 0.38, y: 0.08, width: 0.24, height: 0.08)
    }
    if name.contains("levator") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.16, width: 0.32, height: 0.08)
    }
    if name.contains("neck") {
        return MuscleRegion(figure: .front, x: 0.38, y: 0.08, width: 0.24, height: 0.08)
    }
    // Specific checks BEFORE the generic "lat"/"ab"/"bicep"
    // checks below: "tensor fasciae latae" contains "lat",
    // "biceps femoris" contains "bicep", "hip abductors" and
    // "ankle stabilisers" contain "ab" — the generic checks
    // would put all four on the wrong figure.
    if name.contains("hip flexor") || name.contains("tensor fasciae") {
        return MuscleRegion(figure: .front, x: 0.36, y: 0.48, width: 0.28, height: 0.08)
    }
    if name.contains("hamstring") || name.contains("glute")
        || name.contains("semimembranosus") || name.contains("semitendinosus")
        || name.contains("biceps femoris") || name.contains("hip abductor") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.48, width: 0.32, height: 0.14)
    }
    if name.contains("calf") || name.contains("calves") || name.contains("gastrocnemius")
        || name.contains("soleus") || name.contains("peroneal") || name.contains("ankle") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.76, width: 0.32, height: 0.16)
    }
    if name.contains("chest") || name.contains("pector") || name.contains("pecs") || name.contains("pec major") || name.contains("clavicular") || name.contains("sternal") {
        return MuscleRegion(figure: .front, x: 0.34, y: 0.20, width: 0.32, height: 0.12)
    }
    // "Lateral" must not fall into the generic "lat" back check
    // below: lateral deltoids are front (shoulder) and lateral
    // triceps heads are back (arm) — neither is the torso.
    if name.contains("lateral") && (name.contains("delt") || name.contains("deltoid") || name.contains("shoulder")) {
        return MuscleRegion(figure: .front, x: 0.28, y: 0.16, width: 0.44, height: 0.08)
    }
    if name.contains("lateral") && name.contains("tricep") {
        return MuscleRegion(figure: .back, x: 0.72, y: 0.24, width: 0.12, height: 0.14)
    }
    if name.contains("lat") || name.contains("back") || name.contains("trap") || name.contains("rhomb")
        || name.contains("erector") || name.contains("teres") || name.contains("infraspinatus")
        || name.contains("supraspinatus") || name.contains("rotator") || name.contains("quadratus") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.20, width: 0.32, height: 0.22)
    }
    if name.contains("shoulder") || name.contains("delt") {
        return MuscleRegion(figure: .front, x: 0.28, y: 0.16, width: 0.44, height: 0.08)
    }
    if name.contains("bicep") || name.contains("brachialis") {
        return MuscleRegion(figure: .front, x: 0.16, y: 0.24, width: 0.12, height: 0.14)
    }
    if name.contains("tricep") || name.contains("anconeus") {
        return MuscleRegion(figure: .back, x: 0.72, y: 0.24, width: 0.12, height: 0.14)
    }
    // Forearm before the generic "ab" check: "brachioradialis
    // (stabiliser)" contains "ab" in "stabiliser" and belongs on
    // the forearm, not the abs.
    if name.contains("forearm") || name.contains("brachioradialis") || name.contains("grip")
        || name.contains("finger") || name.contains("wrist") || name.contains("hand intrinsic")
        || name.contains("longus") {
        return MuscleRegion(figure: .front, x: 0.16, y: 0.40, width: 0.12, height: 0.10)
    }
    if name.contains("ab") || name.contains("core") || name.contains("obliq") {
        return MuscleRegion(figure: .front, x: 0.36, y: 0.36, width: 0.28, height: 0.16)
    }
    if name.contains("hip adductor") || name.contains("adductor") || name.contains("pectineus") || name.contains("gracilis") {
        return MuscleRegion(figure: .front, x: 0.40, y: 0.62, width: 0.20, height: 0.12)
    }
    if name.contains("quad") {
        return MuscleRegion(figure: .front, x: 0.34, y: 0.56, width: 0.32, height: 0.20)
    }
    return nil
}

struct TargetMusclesView: View {
    var entry: ExerciseEntry

    /// Weighted share: primary muscles count double, so the
    /// "% of the work" split reflects primary vs secondary.
    /// Largest-remainder rounding: every exact share is floored,
    /// then the leftover points go one each to the largest
    /// fractional remainders (primaries first on ties, then
    /// listed order), so the displayed shares always sum to
    /// exactly 100. (Independent rounding could sum to 99 or 101.)
    private var shares: [(name: String, isPrimary: Bool, percent: Int)] {
        let primary = entry.primaryMuscles
        let secondary = entry.secondaryMuscles
        let totalWeight = Double(primary.count * 2 + secondary.count)
        guard totalWeight > 0 else { return [] }
        var exact: [(name: String, isPrimary: Bool, exact: Double)] = []
        exact += primary.map { ($0, true, 200.0 / totalWeight) }
        exact += secondary.map { ($0, false, 100.0 / totalWeight) }
        // Primaries are listed first, so on tied remainders the
        // stable sort in largestRemainderPercents favours them.
        let percents = largestRemainderPercents(exactPercents: exact.map { $0.exact })
        return zip(exact, percents).map { (name: $0.0.name, isPrimary: $0.0.isPrimary, percent: $0.1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Target Muscles")
                .font(.system(size: PlatonType.sub, weight: .semibold))
            HStack(spacing: 16) {
                figureView(side: .front, label: "FRONT")
                figureView(side: .back, label: "BACK")
            }
            ForEach(shares, id: \.name) { row in
                HStack {
                    // The PRIMARY/SECONDARY labels line up: both
                    // chips get the same minimum width (the longer
                    // label sets it), so the muscle names start in
                    // one column. A minimum (not fixed) width keeps
                    // the chips growing under larger text sizes.
                    PlatonChip(text: row.isPrimary ? "PRIMARY" : "SECONDARY", color: row.isPrimary ? PlatonColor.accent : .secondary)
                        .frame(minWidth: 84, alignment: .leading)
                    Text(row.name)
                        .font(.system(size: PlatonType.sub))
                    Spacer()
                    Text("\(row.percent)% of the work")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func figureView(side: MuscleRegion.FigureSide, label: String) -> some View {
        VStack(spacing: 4) {
            ZStack {
                HumanSilhouette(isBack: side == .back)
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 90, height: 150)
                ForEach(Array(highlights(for: side).enumerated()), id: \.offset) { _, highlight in
                    Ellipse()
                        .fill((highlight.isPrimary ? PlatonColor.accent : PlatonColor.accent.opacity(0.45)))
                        .frame(width: 90 * highlight.region.width, height: 150 * highlight.region.height)
                        .offset(
                            x: 90 * (highlight.region.x + highlight.region.width / 2 - 0.5),
                            y: 150 * (highlight.region.y + highlight.region.height / 2 - 0.5)
                        )
                }
            }
            Text(label)
                .font(.system(size: PlatonType.caption, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func highlights(for side: MuscleRegion.FigureSide) -> [(name: String, region: MuscleRegion, isPrimary: Bool)] {
        var result: [(String, MuscleRegion, Bool)] = []
        for muscle in entry.primaryMuscles {
            if let region = region(for: muscle), region.figure == side {
                result.append((muscle, region, true))
            }
        }
        for muscle in entry.secondaryMuscles {
            if let region = region(for: muscle), region.figure == side {
                result.append((muscle, region, false))
            }
        }
        return result
    }
}

// MARK: - Exercise library + detail

struct ExerciseLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selectedEntry: ExerciseEntry?

    private var results: [ExerciseEntry] {
        ExerciseLibrary.search(query)
    }

    // Pushed page (Patch 28): no own NavigationStack — the
    // Workout tab pushes this onto its single NavigationStack,
    // and the detail pushes on top of it (no nested sheet). The
    // search field is the ONE shared pill field; rows stay a
    // List because they carry thumbnails, which the shared
    // card row cannot render (see the Patch 28 report). Back
    // chevron is the exit (UM-22: no Done on pushed pages).
    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            PlatonSearchField(placeholder: "Search by name, equipment, or muscle", text: $query)
            // Honest count, computed from the loaded list —
            // never hard-coded. Search is uncapped (see
            // ExerciseLibrary.search), so this is the true
            // total when the query is empty.
            Text("\(results.count) of \(ExerciseLibrary.loadAll().count) exercises")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            if results.isEmpty {
                PlatonEmptyState(message: "No exercises match \"\(query)\".", systemImage: "magnifyingglass")
            } else {
                List(results, id: \.id) { entry in
                    Button {
                        selectedEntry = entry
                    } label: {
                        HStack(spacing: PlatonLayout.gap) {
                            ExerciseThumbnailView(exerciseId: entry.id)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: PlatonType.body, weight: .medium))
                                Text("\(entry.group) · \(entry.equipment)")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                .scrollContentBackground(.hidden)
                .listStyle(.plain)
            }
        }
        .padding(PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.bottomClearance)
        .background(PlatonField())
        .platonPageTitle("Exercise Library")
        .navigationDestination(isPresented: Binding(
            get: { selectedEntry != nil },
            set: { if !$0 { selectedEntry = nil } }
        )) {
            if let entry = selectedEntry {
                ExerciseDetailView(entry: entry)
            }
        }
    }
}

/// Thumbnail from the bundled webp, loaded via a Bundle file URL.
/// Falls back to an amber icon placeholder when there is no thumbnail.
struct ExerciseThumbnailView: View {
    var exerciseId: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Circle()
                        .fill(PlatonColor.amber.opacity(0.20))
                    Image(systemName: "dumbbell.fill")
                        .foregroundStyle(PlatonColor.amber)
                }
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onAppear { load() }
    }

    private func load() {
        guard let fileName = ThumbnailMap.imageName(forExerciseId: exerciseId) else { return }
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        if let url = Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? nil : ext, subdirectory: "Thumbnails")
            ?? Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? nil : ext),
           let data = try? Data(contentsOf: url),
           let loaded = UIImage(data: data) {
            image = loaded
        }
    }
}

struct ExerciseDetailView: View {
    var entry: ExerciseEntry

    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @State private var showHistory = false
    @Environment(\.dismiss) private var dismiss

    private var history: [(date: Date, logged: LoggedExercise)] {
        sessions.flatMap { session in
            session.exercises
                .filter { $0.exerciseId == entry.id }
                .map { (date: session.date, logged: $0) }
        }
    }

    // Pushed page (Patch 28): no own NavigationStack — the
    // library pushes this onto the tab's single NavigationStack.
    // Back chevron is the exit (UM-22: no Done on pushed pages).
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        HStack(spacing: PlatonLayout.gap) {
                            ExerciseThumbnailView(exerciseId: entry.id)
                            .frame(width: 64, height: 64)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name)
                                .font(.system(size: PlatonType.title2, weight: .semibold))
                            Text("\(entry.group) · \(entry.equipment)")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                            if let range = defaultRepRange(for: entry) {
                                // Suggested range is wired to Logic's
                                // researched defaultRepRange — NOT
                                // the JSON repRange field, which is
                                // null for all 191 entries. No range
                                // (timed holds, cardio, recovery)
                                // shows no row at all.
                                Text("Suggested rep range: \(range.lowerBound)–\(range.upperBound) reps")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    TargetMusclesView(entry: entry)

                    Picker("Detail", selection: $showHistory) {
                        Text("Form Guide").tag(false)
                        Text("History").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if showHistory {
                        if history.isEmpty {
                            PlatonEmptyState(message: "No recorded history for this exercise yet.", systemImage: "clock")
                        } else {
                            ForEach(history.indices, id: \.self) { index in
                                let item = history[index]
                                PlatonCard {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.date, style: .date)
                                            .font(.system(size: PlatonType.caption))
                                            .foregroundStyle(.secondary)
                                        // Completed sets only (Patch 28, Sweep 3
                                        // N-13): an unticked set is never
                                        // "last time" anywhere else in the
                                        // app, so it must not read as history
                                        // here either. A session with no
                                        // completed set for this exercise
                                        // says so instead of rendering an
                                        // empty card body.
                                        if item.logged.sets.filter(\.isComplete).isEmpty {
                                            Text("No completed sets recorded.")
                                                .font(.system(size: PlatonType.body))
                                                .foregroundStyle(.secondary)
                                        } else {
                                            ForEach(item.logged.sets.filter(\.isComplete)) { set in
                                                Text("\(set.weight.cleanNumber) lb × \(set.reps) (\(set.type == .working ? "working" : String(describing: set.type)))")
                                                    .font(.system(size: PlatonType.body))
                                            }
                                        }
                                        if let note = item.logged.note {
                                            Text(note).font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        // Form Guide: video link only when verified.
                        if entry.isVerifiedVideo, let videoURL = entry.videoURL, let url = URL(string: videoURL) {
                            Link("Watch form video", destination: url)
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            if entry.instructions.isEmpty {
                                Text("No written instructions listed for this exercise.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        } else if let videoURL = entry.videoURL, !videoURL.isEmpty {
                            // A URL exists but is unverified: say so
                            // honestly instead of "No video tutorial
                            // yet". No link is shown for an
                            // unverified video, and no URL is ever
                            // constructed or invented.
                            PlatonCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Video available — unverified")
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                    Text("A video link exists for this exercise but it has not been verified yet.")
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            PlatonCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("No video tutorial yet")
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                    Text("This exercise does not have a verified video tutorial yet.")
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        ForEach(entry.instructions, id: \.self) { step in
                            Text(step).font(.system(size: PlatonType.body))
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
        .platonPageTitle(entry.name)
    }
}
