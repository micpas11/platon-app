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
    @State private var showMesocycleSettings = false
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
                                Text("Set up your program")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Text("Answer a few questions and Platón will build your weekly program. You can also build one from scratch.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                                Button("Set up your program") { showProgramWizard = true }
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

                    PlatonSectionHeader(title: "This Week's Schedule")
                    if weekPlans.isEmpty {
                        PlatonEmptyState(message: "No workouts scheduled this week.", systemImage: "calendar")
                    } else {
                        ForEach(weekPlans) { plan in
                            dayRow(plan)
                        }
                    }

                    Button("Exercise library") { showLibrary = true }
                        .platonSecondary()
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            .navigationTitle("Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Programs") { showPrograms = true }
                        Button("Progress reviews") { showReviews = true }
                        Button("How your plan evolves") { showEvolves = true }
                        Button("Accessory workouts") { showAccessory = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .onAppear {
                buildWeekIfNeeded()
                // Collapsed by default whenever the tab is opened.
                expandedDay = nil
            }
            .sheet(isPresented: $showPrograms, onDismiss: {
                // Program switches, activations, and deletions
                // happen inside ProgramsView: rebuild the week
                // from whichever program is active now.
                builtWeekStart = nil
                buildWeekIfNeeded()
            }) {
                ProgramsView()
            }
            .sheet(isPresented: $showProgramWizard, onDismiss: {
                // The wizard may have created/started a program:
                // rebuild the week from the active program now.
                builtWeekStart = nil
                buildWeekIfNeeded()
            }) {
                ProgramSetupWizardView { _ in }
            }
            .sheet(isPresented: $showReviews, onDismiss: {
                // Reviews can apply changes to the saved program
                // templates: rebuild the week from them.
                builtWeekStart = nil
                buildWeekIfNeeded()
            }) {
                ProgressReviewsView()
            }
            .sheet(isPresented: $showEvolves) {
                PlanEvolvesView()
            }
            .sheet(isPresented: $showAccessory) {
                AccessoryWorkoutsView()
            }
            .sheet(isPresented: Binding(
                get: { editingProgram != nil },
                set: { if !$0 { editingProgram = nil } }
            )) {
                if let program = editingProgram {
                    ProgramDayEditorView(program: program, weekday: editingWeekday) {
                        // The editor saved into the program: rebuild
                        // the week from it.
                        builtWeekStart = nil
                        buildWeekIfNeeded()
                    }
                }
            }
            .sheet(isPresented: $showAddActivity) {
                AddActivityView(date: addActivityDay)
            }
            .fullScreenCover(isPresented: $showLiveWorkout) {
                LiveWorkoutView(workoutName: liveWorkoutName, date: liveWorkoutDate, existingSession: nil, profile: profile, templateExercises: liveWorkoutTemplate)
            }
            .fullScreenCover(isPresented: Binding(
                get: { liveSessionToReview != nil },
                set: { if !$0 { liveSessionToReview = nil } }
            )) {
                if let session = liveSessionToReview {
                    LiveWorkoutView(workoutName: session.workoutName, date: session.date, existingSession: session, profile: profile)
                }
            }
            .sheet(isPresented: $showLibrary) {
                ExerciseLibraryView()
            }
            .sheet(isPresented: $showReorder) {
                ReorderSheet(plans: $weekPlans)
            }
            .onChange(of: showReorder) { _, isShowing in
                // Persist reorder edits into the program when the
                // sheet closes.
                if !isShowing { savePlanEdits() }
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

        return PlatonCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button {
                        expandedDay = isExpanded ? nil : plan.date
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plan.date, format: .dateTime.weekday(.wide).month().day())
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            if !plan.workoutName.isEmpty {
                                Text(plan.workoutName)
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            } else if plan.isRest {
                                Text("Rest day")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if isCompleted {
                        PlatonChip(text: "Completed", color: PlatonColor.accent)
                    }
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
                        Text(statusText(plan: plan, activityCount: dayActivities.count))
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                        if !dayActivities.isEmpty {
                            Text(dayActivities.map(\.displayLabel).joined(separator: " · "))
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
        .sheet(isPresented: Binding(
            get: { swapDay?.id == plan.id },
            set: { if !$0 { swapDay = nil } }
        )) {
            SwapDaySheet(plan: plan) { newName in
                if let index = weekPlans.firstIndex(where: { $0.id == plan.id }) {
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
                    } else if !plan.isRest {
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

    private func statusText(plan: WeekDayPlan, activityCount: Int) -> String {
        var parts: [String] = []
        if !plan.workoutName.isEmpty { parts.append(plan.workoutName) }
        if activityCount > 0 { parts.append("\(activityCount) activit\(activityCount == 1 ? "y" : "ies") logged") }
        return parts.isEmpty ? "No workout scheduled" : parts.joined(separator: " · ")
    }

    // MARK: - Mesocycle status block

    private func mesocycleBlock(profile: Profile) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Mesocycle")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    Spacer()
                    Button("Settings") { showMesocycleSettings = true }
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
        .sheet(isPresented: $showMesocycleSettings) {
            MesocycleSettingsSheet(profile: profile)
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
/// as completed here even though finish() may drop its exercise.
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

// MARK: - Mesocycle phase label (Logic's CyclePhase enum)

func mesocyclePhaseLabel(startDate: Date, today: Date, hardWeeks: Int, extraDeloadWeeks: Int = 0) -> String {
    switch phase(startDate: startDate, today: today, hardWeeks: hardWeeks, extraDeloadWeeks: extraDeloadWeeks) {
    case .build(let week): return "Build week \(week) of \(hardWeeks)"
    case .peak: return "Peak week"
    case .deload: return "Deload week"
    case .off: return "Off"
    }
}

// MARK: - Reorder / Swap sheets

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

    var body: some View {
        PlatonSheet {
            NavigationStack {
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
                .navigationTitle("Reorder days")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .onAppear {
                    assignments = plans.map { ($0.workoutName, $0.isRest, $0.exercises) }
                }
            }
        }
    }
}

private struct SwapDaySheet: View {
    var plan: WeekDayPlan
    var onSwap: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private let suggestions = ["Push", "Pull", "Legs", "Upper Body", "Lower Body", "Full Body"]

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Swap workout for \(plan.date, format: .dateTime.weekday(.wide))")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button(suggestion) { name = suggestion }
                            .buttonStyle(PlatonButtonStyle(isPrimary: name == suggestion))
                    }
                    TextField("Workout name", text: $name)
                        .textFieldStyle(.roundedBorder)
                    Button("Swap") {
                        onSwap(name)
                        dismiss()
                    }
                    .platonPrimary()
                    .disabled(name.isEmpty)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Swap workout")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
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
    @State private var appliedMessage: String?

    /// Dismissal rule (documented): a dismissal stays dismissed
    /// across tab returns and relaunches until a NEW suggestion
    /// condition arises — soreness, sleep, or the suggestion kind
    /// changes — at which point the suggestion shows again. A new
    /// condition is a new suggestion, so re-showing is correct.
    private var dismissalKey: String? {
        guard let suggestion else { return nil }
        return "\(suggestion.rawValue)-\(soreness)-\(sleep)"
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
            if let appliedMessage {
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
        // A new soreness/sleep input clears the applied message,
        // so the suggestion shows again and Apply can run a
        // second time in this view lifetime (extend, then
        // bring-forward, or a further extension).
        .onChange(of: soreness) { _, _ in appliedMessage = nil }
        .onChange(of: sleep) { _, _ in appliedMessage = nil }
    }

    private func applySuggestion(_ suggestion: FatigueSuggestion) {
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

private struct MesocycleSettingsSheet: View {
    var profile: Profile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                                Toggle("Mesocycle enabled", isOn: Binding(
                                    get: { profile.mesocycleEnabled },
                                    set: { profile.mesocycleEnabled = $0 }
                                ))
                                Stepper("Hard weeks: \(profile.mesocycleHardWeeks)", value: Binding(
                                    get: { profile.mesocycleHardWeeks },
                                    set: { profile.mesocycleHardWeeks = $0 }
                                ), in: 1...12)
                                DatePicker("Start date", selection: Binding(
                                    get: { profile.mesocycleStartDate ?? Date() },
                                    set: { profile.mesocycleStartDate = $0 }
                                ), displayedComponents: .date)
                                // Deload controls (defaults 100% weight, 60%
                                // reps, 67% sets): 5% steps.
                                Stepper("Deload weight: \(Int(profile.mesocycleDeloadWeightPct * 100))%", value: Binding(
                                    get: { profile.mesocycleDeloadWeightPct },
                                    set: { profile.mesocycleDeloadWeightPct = $0 }
                                ), in: 0.50...1.00, step: 0.05)
                                Stepper("Deload reps: \(Int(profile.mesocycleDeloadRepsPct * 100))%", value: Binding(
                                    get: { profile.mesocycleDeloadRepsPct },
                                    set: { profile.mesocycleDeloadRepsPct = $0 }
                                ), in: 0.40...1.00, step: 0.05)
                                Stepper("Deload sets: \(Int(profile.mesocycleDeloadSetsPct * 100))%", value: Binding(
                                    get: { profile.mesocycleDeloadSetsPct },
                                    set: { profile.mesocycleDeloadSetsPct = $0 }
                                ), in: 0.30...1.00, step: 0.05)
                            }
                        }
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Mesocycle")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            // Mirror Settings: the start-date picker
                            // displays today when no start is stored,
                            // but displays are not saves. An enabled
                            // mesocycle with no stored start would
                            // stay "Not started" despite showing a
                            // date — store the displayed date (today)
                            // on Done, so what was shown is stored.
                            if profile.mesocycleEnabled, profile.mesocycleStartDate == nil {
                                profile.mesocycleStartDate = Calendar.current.startOfDay(for: Date())
                            }
                            try? modelContext.save()
                            dismiss()
                        }
                    }
                }
            }
        }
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
    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Picker("Activity", selection: $kind) {
                            ForEach(ActivityKind.allCases, id: \.self) { kind in
                                Text(kind.label).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: kind) { _, newKind in
                            clearHiddenFields(for: newKind)
                        }

                        if kind == .otherCardio {
                            TextField("What was it?", text: $customText)
                                .textFieldStyle(.roundedBorder)
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                            TextField("Calories", text: $caloriesText)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                        } else if kind == .bike {
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Calories", text: $caloriesText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Distance", text: $distanceText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            Picker("Distance unit", selection: $distanceUnit) {
                                Text("mi").tag("mi")
                                Text("km").tag("km")
                            }
                            .pickerStyle(.segmented)
                            TextField("Average watts", text: $wattsText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Average HR", text: $hrText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        } else if kind == .treadmill {
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Calories", text: $caloriesText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Distance", text: $distanceText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Speed", text: $speedText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Incline", text: $inclineText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Average HR", text: $hrText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        } else if kind == .soccer {
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Calories", text: $caloriesText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Average HR", text: $hrText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        } else {
                            TextField("Duration (minutes)", text: $durationText)
                                .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            TextField("Note", text: $note, axis: .vertical)
                                .textFieldStyle(.roundedBorder)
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
                }
                .navigationTitle("Add activity")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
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
            .onDisappear {
                // Neutralise any running rest countdown when the
                // view goes away: the generation guard already
                // stops a stale task, and this also clears the
                // displayed remainder so a reopened workout never
                // shows a dead countdown.
                restGeneration += 1
                restRemaining = nil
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
            .sheet(isPresented: $showAddExercise) {
                AddExerciseSheet { entry in
                    // Deload scaling, mirroring templateExercises:
                    // an exercise added by hand in a deload week
                    // seeds the deload set count, not 3 sets.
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
            }
            .sheet(isPresented: Binding(
                get: { notesHistoryExercise != nil },
                set: { if !$0 { notesHistoryExercise = nil } }
            )) {
                if let exercise = notesHistoryExercise {
                    NotesHistoryView(exercise: exercise, sessions: sessions)
                }
            }
            .sheet(isPresented: Binding(
                get: { swapExerciseIndex != nil },
                set: { if !$0 { swapExerciseIndex = nil } }
            )) {
                if let index = swapExerciseIndex {
                    SwapExerciseSheet(current: exercises[index]) { replacement in
                        exercises[index].exerciseId = replacement.id
                        exercises[index].exerciseName = replacement.name
                        // Swapping keeps the SET COUNT but blanks the
                        // sets (assistant-chosen): old weights/reps,
                        // effort ratings, and ticks belong to the
                        // old exercise and must not carry over. The
                        // exercise note is cleared for the same
                        // reason; the superset link is positional
                        // and is kept.
                        let setCount = max(1, exercises[index].sets.count)
                        exercises[index].sets = Array(repeating: LoggedSet(), count: setCount)
                        exercises[index].note = nil
                        swapExerciseIndex = nil
                    }
                }
            }
            .sheet(isPresented: $showWrapUp) {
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
                    .onDisappear {
                        // Quick Optimizations only after a NEW 4th
                        // completion (a review re-save is not a new
                        // completion). Otherwise the wrap-up hands
                        // back to the schedule.
                        if data.count % 4 == 0 && data.count > 0 && existingSession == nil {
                            showOptimizations = true
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            .sheet(isPresented: $showOptimizations) {
                QuickOptimizationsView(
                    workoutName: workoutName,
                    summary: optimizationSummary(),
                    rows: optimizationRows(),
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
        }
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
                SwiftUI.ProgressView(value: Double(completedSets), total: Double(totalSets))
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
    private func startRestCountdown() {
        guard existingSession == nil else { return }
        restRemaining = restSeconds
        restDone = false
        // Generation guard: a previous countdown task still inside
        // its 1s sleep must not keep decrementing the new countdown
        // (double speed).
        restGeneration += 1
        let generation = restGeneration
        Task {
            while restGeneration == generation, let remaining = restRemaining, remaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if restGeneration == generation {
                    restRemaining = remaining - 1
                }
            }
            if restGeneration == generation {
                restRemaining = nil
                restDone = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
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
                    restGeneration += 1
                    restRemaining = nil
                    restDone = false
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
                HStack {
                    Text(exercise.exerciseName)
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    Spacer()
                    if exercise.isSupersetWithNext {
                        PlatonChip(text: "Superset", color: PlatonColor.accent)
                    }
                    Button("Swap") { swapExerciseIndex = index }
                        .font(.system(size: PlatonType.sub))
                    Button(exercise.isSupersetWithNext ? "Unlink" : "Superset") {
                        exercises[index].isSupersetWithNext.toggle()
                    }
                    .font(.system(size: PlatonType.sub))
                    Button("Remove") {
                        removeExerciseIndex = index
                        showRemoveExerciseAlert = true
                    }
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.danger)
                }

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

                // Column headers. (Overload arrows live on the set
                // rows themselves, not in the headers.)
                HStack {
                    Text("SET").frame(width: 44, alignment: .leading)
                    Text("LBS").frame(maxWidth: .infinity, alignment: .leading)
                    Text("REPS").frame(maxWidth: .infinity, alignment: .leading)
                    Text("PREVIOUS").frame(width: 74, alignment: .leading)
                    Text("").frame(width: 28)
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

                TextField("Note for this exercise", text: Binding(
                    get: { exercises[index].note ?? "" },
                    set: { exercises[index].note = $0.isEmpty ? nil : $0 }
                ))
                .textFieldStyle(.roundedBorder)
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
            HStack(spacing: 6) {
            // Tappable set-number badge opens the Set Type picker.
            SetTypeBadgeButton(setNumber: setIndex + 1, set: set) { newType in
                exercises[exerciseIndex].sets[setIndex].type = newType
            }
            TextField("lbs", value: Binding(
                get: { exercises[exerciseIndex].sets[setIndex].weight },
                // Negatives are clamped to 0 (assistant-chosen):
                // a set can never carry a negative weight.
                set: { exercises[exerciseIndex].sets[setIndex].weight = max(0, $0) }
            ), format: .number)
            .keyboardType(.decimalPad)
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: .infinity)
            TextField("reps", value: Binding(
                get: { exercises[exerciseIndex].sets[setIndex].reps },
                // Negatives are clamped to 0 (assistant-chosen),
                // matching the weight field.
                set: { exercises[exerciseIndex].sets[setIndex].reps = max(0, $0) }
            ), format: .number)
            .keyboardType(.numberPad)
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: .infinity)
            Text(previousSet.map { "\($0.weight.cleanNumber) × \($0.reps)" } ?? "—")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
                .frame(width: 74, alignment: .leading)
            if isOverload {
                Text("↑").foregroundStyle(PlatonColor.volt).font(.system(size: PlatonType.body, weight: .bold))
            }
            Button {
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
            EffortPickerButton(effort: set.effort) { newEffort in
                exercises[exerciseIndex].sets[setIndex].effort = newEffort
                // Rating effort COMPLETES the set (assistant-chosen
                // rule): one tap sets both effort and isComplete.
                // Clear only removes the rating; it never un-ticks
                // a completed set. Completing this way auto-starts
                // the rest timer exactly as the checkmark does —
                // never in Review mode. The checkmark remains the
                // alternate path for completing without rating,
                // and never prompts for effort.
                if newEffort != nil {
                    let wasComplete = exercises[exerciseIndex].sets[setIndex].isComplete
                    exercises[exerciseIndex].sets[setIndex].isComplete = true
                    if !wasComplete, restRemaining == nil, existingSession == nil {
                        startRestCountdown()
                    }
                }
            }
            if let effort = set.effort {
                PlatonChip(text: effort.label, color: effortChipColor(effort))
            }
            Button(role: .destructive) {
                pendingDeleteExerciseIndex = exerciseIndex
                pendingDeleteSetIndex = setIndex
                showDeleteSetAlert = true
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .disabled(exercises[exerciseIndex].sets.count <= 1) // Last set is protected.
            }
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
        // wrap-up sheet sits on top of this still-open view.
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
        // Exercises with only blank 0x0 sets are dropped before
        // anything else: they were never performed, so they save
        // nothing, appear in no comparison, and count toward no
        // totals. A set carrying any weight or reps — ticked or
        // not — keeps its exercise. (An exercise with no sets at
        // all is blank by the same rule.)
        exercises = exercises.filter { exercise in
            !exercise.sets.allSatisfy { $0.weight == 0 && $0.reps == 0 }
        }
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

/// Effort control: a coloured inline menu, because a
/// confirmationDialog cannot carry colours. Easy is teal, Ideal
/// yellow, Max salmon, from the shared effort tokens, in the
/// shared sheet/menu styling. Rating effort completes the set
/// (see the set-row handler); Clear removes the rating only.
/// Effort is rateable only here, on the set row — nowhere else
/// in the app rates effort.
private struct EffortPickerButton: View {
    var effort: Effort?
    var onPick: (Effort?) -> Void

    var body: some View {
        Menu {
            Button { onPick(.easy) } label: {
                Text("Easy").foregroundStyle(PlatonColor.effortEasy)
            }
            Button { onPick(.ideal) } label: {
                Text("Ideal").foregroundStyle(PlatonColor.effortIdeal)
            }
            Button { onPick(.max) } label: {
                Text("Max").foregroundStyle(PlatonColor.effortMax)
            }
            Button("Clear", role: .destructive) { onPick(nil) }
        } label: {
            Text("Effort")
                .font(.system(size: PlatonType.caption))
        }
        .accessibilityLabel("Effort\(effort.map { ": \($0.label)" } ?? "")")
    }
}

private struct AddExerciseSheet: View {
    var onAdd: (ExerciseEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var results: [ExerciseEntry] {
        ExerciseLibrary.search(query)
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: PlatonLayout.gap) {
                    TextField("Search exercises", text: $query)
                        .textFieldStyle(.roundedBorder)
                    // Same uncapped list as the library view, with
                    // the same honest computed count.
                    Text("\(results.count) of \(ExerciseLibrary.loadAll().count) exercises")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    List(results, id: \.id) { entry in
                        Button(entry.name) {
                            onAdd(entry)
                            dismiss()
                        }
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Add exercise")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}

private struct SwapExerciseSheet: View {
    var current: LoggedExercise
    var onSwap: (ExerciseEntry) -> Void
    @Environment(\.dismiss) private var dismiss

    private var candidates: [ExerciseEntry] {
        let all = ExerciseLibrary.loadAll()
        guard let currentEntry = all.first(where: { $0.id == current.exerciseId }),
              let primary = currentEntry.primaryMuscles.first else { return all }
        // Same primary muscle. RDLs are allowed generally; no bans.
        return all.filter { $0.primaryMuscles.contains(primary) && $0.id != current.exerciseId }
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                List(candidates, id: \.id) { entry in
                    Button(entry.name) {
                        onSwap(entry)
                        dismiss()
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .navigationTitle("Swap exercise")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}

private struct NotesHistoryView: View {
    var exercise: LoggedExercise
    var sessions: [WorkoutSession]
    @Environment(\.dismiss) private var dismiss

    private var notes: [(date: Date, note: String)] {
        sessions.flatMap { session in
            session.exercises
                .filter { $0.exerciseId == exercise.exerciseId }
                .compactMap { logged -> (Date, String)? in
                    guard let note = logged.note, !note.isEmpty else { return nil }
                    return (session.date, note)
                }
        }.sorted { $0.0 > $1.0 }
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Notes for \(exercise.exerciseName)")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    if notes.isEmpty {
                        PlatonEmptyState(message: "No notes recorded for this exercise yet.", systemImage: "note.text")
                    } else {
                        // Indices as identity: two sessions on the
                        // same day would collide on date identity.
                        ForEach(notes.indices, id: \.self) { index in
                            let (date, note) = notes[index]
                            VStack(alignment: .leading, spacing: 2) {
                                Text(date, style: .date)
                                    .font(.system(size: PlatonType.caption))
                                    .foregroundStyle(.secondary)
                                Text(note).font(.system(size: PlatonType.body))
                            }
                        }
                    }
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Notes history")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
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
                    PlatonChip(text: row.isPrimary ? "PRIMARY" : "SECONDARY", color: row.isPrimary ? PlatonColor.accent : .secondary)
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

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: PlatonLayout.gap) {
                    TextField("Search by name, equipment, or muscle", text: $query)
                        .textFieldStyle(.roundedBorder)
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
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Exercise Library")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .sheet(isPresented: Binding(
                    get: { selectedEntry != nil },
                    set: { if !$0 { selectedEntry = nil } }
                )) {
                    if let entry = selectedEntry {
                        ExerciseDetailView(entry: entry)
                    }
                }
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

    var body: some View {
        PlatonSheet {
            NavigationStack {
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
                                        ForEach(item.logged.sets) { set in
                                            Text("\(set.weight.cleanNumber) lb × \(set.reps) (\(set.type == .working ? "working" : String(describing: set.type)))")
                                                .font(.system(size: PlatonType.body))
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
                .navigationTitle(entry.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }
}
