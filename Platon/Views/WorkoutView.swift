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
    /// Day whose per-day ⋯ menu sheet (`.wk-opt` rows, W-07) is
    /// open. Nil = closed. Separate from `swapDay`: the sheet
    /// only chooses an action; Swap itself still pushes.
    @State private var menuDayPlan: WeekDayPlan?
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
                        // `.pgm-setup` container (W-16): surface fill,
                        // line border, radius 18, padding 16. Title /
                        // subtitle type left exactly as the audit
                        // found them matching. The button's extra
                        // 6pt top padding + the 8pt stack spacing
                        // gives the reference `.logbtn` 14pt top
                        // margin. No bottom margin added: the
                        // parent stack's 12pt gap already provides
                        // the `.pgm-setup` 12px bottom margin.
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No workout program yet")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            Text("Answer a few questions and Platón will build your weekly program. You can also build one from scratch.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                            Button("Set Up Your Program") { showProgramWizard = true }
                                .platonPrimary()
                                .padding(.top, 6)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(PlatonColor.line, lineWidth: 1)
                        )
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
                            WkKebabGlyph()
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
                        // `.lib-cta` (W-15): the local row-card
                        // geometry (radius 24, padding 9/16,
                        // min-height 60), 40x40 link-soft /
                        // glass-line icon tile, faint 17pt
                        // chevron. Shares `WkCard` with the day
                        // rows (same quoted geometry), never the
                        // shared `PlatonCard`.
                        WkCard(minHeight: 60) {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(PlatonColor.linkSoft)
                                        .frame(width: 40, height: 40)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12)
                                                .stroke(PlatonColor.glassLine, lineWidth: 1)
                                        )
                                    Image(systemName: "book.fill")
                                        .font(.system(size: PlatonType.title2))
                                        .foregroundStyle(PlatonColor.accent)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Exercise Database")
                                        .font(.system(size: PlatonType.body, weight: .bold))
                                        .tracking(-0.16)
                                        .foregroundStyle(PlatonColor.text)
                                    Text("\(ExerciseLibrary.loadAll().count) exercises · form guides, videos & history")
                                        .font(.system(size: PlatonType.sub, weight: .medium))
                                        .foregroundStyle(PlatonColor.muted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 17))
                                    .foregroundStyle(PlatonColor.faint)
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
            .sheet(item: $menuDayPlan) { plan in
                DayMenuSheet(
                    plan: plan,
                    onReorder: { showReorder = true },
                    onSwap: { swapDay = plan },
                    onDelete: {
                        deleteWorkoutPlan = plan
                        showDeleteWorkoutAlert = true
                    }
                )
            }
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

    /// Subline for one logged activity (`.wk-act-s`, W-10),
    /// built from the reference `wkActSub` parts: kind prefix,
    /// minutes, calories, distance, watts, speed, incline, heart
    /// rate. "Synced" is NOT appended: the reference flag is
    /// Apple Health sync, and a Peloton-sourced log is not that.
    /// Speed uses the log's distance unit (mi/km per hour).
    private func activitySubline(_ log: ActivityLog) -> String {
        var parts: [String] = []
        if log.kind == .fullWorkout {
            parts.append("Outside workout")
        } else if log.kind == .accessory {
            parts.append("Accessory")
        }
        if let mins = log.durationMinutes {
            parts.append("\(mins.cleanNumber) min")
        }
        if let cals = log.calories, cals > 0 {
            parts.append("\(cals.cleanNumber) Cal")
        }
        if let dist = log.distance {
            parts.append("\(dist.cleanNumber) \(log.distanceUnit)")
        }
        if let watts = log.avgWatts {
            parts.append("\(watts.cleanNumber) W avg")
        }
        if let speed = log.avgSpeed {
            parts.append("\(speed.cleanNumber) \(log.distanceUnit)/h")
        }
        if let incline = log.incline {
            parts.append("\(incline.cleanNumber)% incline")
        }
        if let hr = log.avgHR {
            parts.append("\(hr.cleanNumber) bpm avg")
        }
        return parts.joined(separator: " · ")
    }

    /// Activity-row glyph (`.wk-act-ic`, W-10): dumbbell for
    /// full / accessory workouts, bike for rides, runner for
    /// everything else — the reference `wkActIcon` rule.
    private func activityIconName(_ log: ActivityLog) -> String {
        if log.kind == .fullWorkout || log.kind == .accessory {
            return "dumbbell.fill"
        }
        let name = log.displayLabel.lowercased()
        if log.kind == .bike || name.contains("ride") || name.contains("bike") {
            return "bicycle"
        }
        return "figure.run"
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
        let isToday = Calendar.current.isDateInToday(plan.date)
        // Expanded-day name (`.wk-today-name`): the scheduled
        // name, "Rest day" for rest days, and the same "Workout"
        // fallback the Open-workout action uses for an unnamed
        // non-rest day.
        let expandedName = !plan.workoutName.isEmpty
            ? plan.workoutName
            : (plan.isRest ? "Rest day" : "Workout")
        // Expanded status line (`.wk-today-status`, W-09): today
        // carries the date, a completed non-today day reads
        // "Complete", any other day its weekday + date. The
        // check glyph renders beside it when the day is done
        // (the reference inlines its check SVG in this line).
        // Uppercase + volt/muted come from the reference rule;
        // the muted variant is the `.muted` modifier.
        let statusText: String = {
            let dateStr = plan.date.formatted(.dateTime.month(.abbreviated).day())
            if isToday { return "Today, \(dateStr)" }
            if isCompleted { return "Complete" }
            let dowStr = plan.date.formatted(.dateTime.weekday(.abbreviated))
            return "\(dowStr), \(dateStr)"
        }()
        let statusMuted = !isToday && !isCompleted
        // Expanded meta line (`.wk-today-meta`, W-09): the
        // completed session's own exercise count, else the
        // program day's real item count (v.102). No meta line
        // when there is nothing to count.
        let metaText: String? = {
            if isCompleted {
                return exerciseCount == 1 ? "1 exercise" : "\(exerciseCount) exercises"
            }
            guard !plan.exercises.isEmpty else { return nil }
            return plan.exercises.count == 1 ? "1 exercise" : "\(plan.exercises.count) exercises"
        }()

        return HStack(alignment: .top, spacing: 12) {
            // Weekday gutter (`.wk-dow`, W-01): 12/700 faint,
            // width 40, top padding 11, 0.06em tracking. Today
            // gets the text color plus the 22x3 link bar below
            // the label (margin-top 5) instead of an underline.
            VStack(spacing: 5) {
                Text(plan.date, format: .dateTime.weekday(.abbreviated))
                    .lineLimit(1)
                    .font(.system(size: PlatonType.footnote, weight: .bold))
                    .tracking(0.72)
                    .foregroundStyle(isToday ? PlatonColor.text : PlatonColor.faint)
                if isToday {
                    RoundedRectangle(cornerRadius: 99)
                        .fill(PlatonColor.accent)
                        .frame(width: 22, height: 3)
                }
            }
            .frame(width: 40)
            .padding(.top, 11)
            // Local `.wk-card` variant (W-02/W-04/W-12): radius
            // 24, padding 9/16 collapsed and 16 expanded, 1px
            // volt-45% border when today/done, no 2pt overlay
            // ring. Expanded content uses gap 0 with explicit
            // block margins (W-12). Never `PlatonCard`.
            WkCard(expanded: isExpanded, highlighted: isToday || isCompleted) {
                VStack(alignment: .leading, spacing: isExpanded ? 0 : 8) {
                    if isExpanded {
                        // Expanded header (`.wk-today-top`, W-09):
                        // the collapsed chrome (icon tile, badge)
                        // is replaced by the status / name / meta
                        // stack, exactly as the reference renders
                        // an open card. Chevron + kebab stay.
                        HStack(alignment: .top, spacing: 8) {
                            Button {
                                expandedDay = nil
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 5) {
                                        Text(statusText.uppercased())
                                            .font(.system(size: PlatonType.footnote, weight: .bold))
                                            .tracking(0.6)
                                            .foregroundStyle(statusMuted ? PlatonColor.muted : PlatonColor.volt)
                                        if isCompleted {
                                            Image(systemName: "checkmark.circle")
                                                .font(.system(size: PlatonType.sub))
                                                .foregroundStyle(statusMuted ? PlatonColor.muted : PlatonColor.volt)
                                        }
                                    }
                                    Text(expandedName)
                                        .font(.system(size: PlatonType.title2, weight: .bold))
                                        .tracking(-0.4)
                                        .foregroundStyle(PlatonColor.text)
                                        .lineLimit(2)
                                    if let metaText {
                                        Text(metaText)
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .foregroundStyle(PlatonColor.muted)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            Button {
                                expandedDay = nil
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 17))
                                    .foregroundStyle(PlatonColor.faint)
                                    .rotationEffect(.degrees(180))
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                            Button { menuDayPlan = plan } label: {
                                WkKebabGlyph()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Options for \(expandedName)")
                        }
                        // Expanded body (W-10): the `.wk-activity`
                        // container carries the top divider,
                        // 16px top margin and 15px top padding,
                        // and holds the activity rows AND the
                        // actions — so the divider renders even
                        // with no logged activities.
                        Rectangle()
                            .fill(PlatonColor.line)
                            .frame(height: 1)
                            .padding(.top, 16)
                        VStack(alignment: .leading, spacing: 0) {
                            if !dayActivities.isEmpty {
                                Text("Activity")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.bottom, 4)
                                ForEach(dayActivities, id: \.persistentModelID) { activity in
                                    HStack(spacing: 12) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12)
                                                .fill(PlatonColor.surfaceSecondary)
                                                .frame(width: 40, height: 40)
                                            Image(systemName: activityIconName(activity))
                                                .font(.system(size: 20))
                                                .foregroundStyle(PlatonColor.muted)
                                        }
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(activity.displayLabel)
                                                .font(.system(size: PlatonType.body, weight: .semibold))
                                                .foregroundStyle(PlatonColor.text)
                                                .lineLimit(1)
                                            let subline = activitySubline(activity)
                                            if !subline.isEmpty {
                                                Text(subline)
                                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                                    .foregroundStyle(PlatonColor.faint)
                                                    .lineLimit(1)
                                            }
                                            if let note = activity.note, !note.isEmpty {
                                                Text(note)
                                                    .font(.system(size: PlatonType.sub))
                                                    .italic()
                                                    .foregroundStyle(PlatonColor.muted)
                                                    .lineLimit(2)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(.vertical, 10)
                                }
                            }
                            // Native-only line, kept: an unnamed
                            // non-rest day still says so. (The
                            // reference rest-day note copy is a
                            // §10 gap and was NOT added.)
                            if !isCompleted && !plan.isRest && plan.workoutName.isEmpty {
                                Text("No workout scheduled")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                            // Action sets and order are unchanged
                            // (verified-clean): Review only when
                            // completed, Add workout + Add
                            // activity on rest days, Open workout
                            // + Add activity otherwise. Only the
                            // geometry is new (W-08). The
                            // `.wk-actions` 12px top margin
                            // applies when a block precedes the
                            // actions; with nothing above them
                            // the container's 15px top padding
                            // is the gap.
                            VStack(spacing: 8) {
                                if isCompleted {
                                    WkActionButton(label: "Review", systemImage: "checkmark") {
                                        liveSessionToReview = session
                                    }
                                } else if plan.isRest {
                                    WkActionButton(label: "Add workout", systemImage: "plus") {
                                        openDayEditor(for: plan)
                                    }
                                    WkActionButton(label: "Add activity", systemImage: "plus") {
                                        addActivityDay = plan.date
                                        showAddActivity = true
                                    }
                                } else {
                                    WkActionButton(label: "Open workout", systemImage: "play.fill", imageSize: 12) {
                                        liveWorkoutName = plan.workoutName.isEmpty ? "Workout" : plan.workoutName
                                        liveWorkoutDate = plan.date
                                        liveWorkoutTemplate = templateExercises(for: plan)
                                        showLiveWorkout = true
                                    }
                                    WkActionButton(label: "Add activity", systemImage: "plus") {
                                        addActivityDay = plan.date
                                        showAddActivity = true
                                    }
                                }
                            }
                            .padding(.top, (!dayActivities.isEmpty || (!isCompleted && !plan.isRest && plan.workoutName.isEmpty)) ? 12 : 0)
                        }
                        .padding(.top, 15)
                    } else {
                        // Collapsed header: icon tile (W-03),
                        // `.wk-status` line (14/600 volt) when
                        // today or done, `.wk-name` (16/600,
                        // muted when done), `+N more` chip, the
                        // local volt "Completed" badge (W-17),
                        // rotating chevron (W-11), kebab (W-06).
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(isCompleted ? PlatonColor.volt.opacity(0.16) : (plan.isRest ? PlatonColor.surfaceSecondary : PlatonColor.linkSoft))
                                    .frame(width: 40, height: 40)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(PlatonColor.glassLine, lineWidth: 1)
                                    )
                                Image(systemName: plan.isRest ? "figure.run" : "dumbbell.fill")
                                    .font(.system(size: PlatonType.title2))
                                    .foregroundStyle(isCompleted ? PlatonColor.volt : (plan.isRest ? PlatonColor.faint : PlatonColor.accent))
                            }
                            Button {
                                expandedDay = plan.date
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    if isToday || isCompleted {
                                        HStack(spacing: 5) {
                                            Text(isToday ? (isCompleted ? "Today · Complete" : "Today") : "Complete")
                                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                                .lineLimit(1)
                                                .foregroundStyle(PlatonColor.volt)
                                            if isCompleted {
                                                Image(systemName: "checkmark.circle")
                                                    .font(.system(size: PlatonType.sub))
                                                    .foregroundStyle(PlatonColor.volt)
                                            }
                                        }
                                    }
                                    if !plan.workoutName.isEmpty {
                                        Text(plan.workoutName)
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                            .tracking(-0.16)
                                            .foregroundStyle(isCompleted ? PlatonColor.muted : PlatonColor.text)
                                            .lineLimit(2)
                                    } else if plan.isRest {
                                        Text("Rest day")
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                            .tracking(-0.16)
                                            .foregroundStyle(isCompleted ? PlatonColor.muted : PlatonColor.text)
                                    }
                                    if !dayActivities.isEmpty {
                                        Text("+ \(dayActivities.count) more")
                                            .font(.system(size: PlatonType.caption, weight: .semibold))
                                            .foregroundStyle(PlatonColor.muted)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .overlay(
                                                Capsule()
                                                    .stroke(PlatonColor.line, lineWidth: 1)
                                            )
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            if isCompleted {
                                WkCompletedBadge()
                            }
                            Button {
                                expandedDay = plan.date
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 17))
                                    .foregroundStyle(PlatonColor.faint)
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                            Button { menuDayPlan = plan } label: {
                                WkKebabGlyph()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Options for \(expandedName)")
                        }
                    }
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
        // `.meso-strip` (W-13): link-soft fill, line border,
        // radius 16, padding 13/15, title 14/700, guidance
        // 14/500 muted. The fatigue check-in is a separate
        // block below the strip (W-14), not inside the card.
        // Tab-block phase uses TODAY (assistant-chosen, M-20),
        // as before.
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            MesoStrip {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Mesocycle: \(profile.mesocycleStartDate.map { mesocyclePhaseLabel(startDate: $0, today: Date(), hardWeeks: profile.mesocycleHardWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) } ?? "Not started")")
                            .font(.system(size: PlatonType.sub, weight: .bold))
                            .tracking(-0.14)
                            .foregroundStyle(PlatonColor.text)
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
                    if profile.mesocycleStartDate != nil {
                        Text("Hard weeks: \(profile.mesocycleHardWeeks) · Deload at \(Int(profile.mesocycleDeloadWeightPct * 100))% weight, \(Int(profile.mesocycleDeloadRepsPct * 100))% reps, \(Int(profile.mesocycleDeloadSetsPct * 100))% sets")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(3)
                    } else {
                        Text("No mesocycle started. Set a start date in Settings to see the current phase here.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(3)
                    }
                }
            }
            FatigueCheckInView(profile: profile, lastSessionEffort: lastSessionEffort)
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
                HStack(spacing: 9) {
                    // Applied for these inputs: Apply stays
                    // visible but disabled until the condition
                    // genuinely changes (UM-21).
                    Button("Apply") { applySuggestion(suggestion) }
                        .buttonStyle(WkMesoSuggestButtonStyle(isApply: true))
                        .disabled(true)
                        .opacity(0.55)
                    Button("Dismiss") {
                        if let key = dismissalKey { dismissedCondition = key }
                        appliedCondition = ""
                        appliedMessage = nil
                    }
                        .buttonStyle(WkMesoSuggestButtonStyle(isApply: false))
                }
            } else if let appliedMessage {
                Text(appliedMessage)
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.volt)
            } else if let suggestion, !suggestionDismissed {
                // `.meso-suggest` container (W-14): amber 14% bg,
                // amber 50% border, radius 14, padding 13/15,
                // 600/14 text, line-height 1.5; `.ms-apply` /
                // `.ms-dismiss` buttons 700/14, 9/18, min-height
                // 40, radius 99. The inline Stepper / segmented
                // sleep Picker above have no W-14 values and are
                // left as they are (see fix log). There is no
                // toggle in this view, so neither shared switch
                // style maps here.
                VStack(alignment: .leading, spacing: 0) {
                    Text(suggestion == .extendDeload
                        ? "High fatigue during your deload: extend the deload by another week?"
                        : "High fatigue: bring the deload week forward to start now?")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                        .lineSpacing(7)
                    if profile.goal == .loseFat {
                        Text("Fatigue this high during a cut can also mean calories are too low — consider reviewing your targets in Settings → Nutrition targets.")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .lineSpacing(7)
                            .padding(.top, 4)
                    }
                    HStack(spacing: 9) {
                        Button("Apply") { applySuggestion(suggestion) }
                            .buttonStyle(WkMesoSuggestButtonStyle(isApply: true))
                        Button("Dismiss") {
                            if let key = dismissalKey { dismissedCondition = key }
                        }
                            .buttonStyle(WkMesoSuggestButtonStyle(isApply: false))
                    }
                    .padding(.top, 11)
                }
                .padding(.vertical, 13)
                .padding(.horizontal, 15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PlatonColor.amber.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(PlatonColor.amber.opacity(0.5), lineWidth: 1)
                )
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
    /// Whether the selected kind belongs to the Cardio group
    /// (W-45): the type grid shows for these kinds.
    private var isCardioKind: Bool {
        kind == .bike || kind == .treadmill || kind == .soccer || kind == .otherCardio
    }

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
                        // Kind selector (W-45): the `.wk-types`
                        // / `.wk-kinds` grids, NOT a menu picker
                        // (UM-27 is superseded by the reference
                        // values). The Cardio group comes first;
                        // the type grid appears when a cardio kind
                        // is selected. Tapping Cardio keeps the
                        // current cardio kind. The field-clearing
                        // onChange is preserved. The 8pt top
                        // padding + the parent stack's 12 = the
                        // 20pt margin-top.
                        VStack(spacing: 12) {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                                WkKindCell(title: "Cardio", isSelected: isCardioKind, compact: true) {
                                    if !isCardioKind { kind = .bike }
                                }
                                WkKindCell(title: ActivityKind.fullWorkout.label, isSelected: kind == .fullWorkout, compact: true) {
                                    kind = .fullWorkout
                                }
                                WkKindCell(title: ActivityKind.accessory.label, isSelected: kind == .accessory, compact: true) {
                                    kind = .accessory
                                }
                            }
                            if isCardioKind {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                                    ForEach([ActivityKind.bike, .treadmill, .soccer, .otherCardio], id: \.self) { type in
                                        WkKindCell(title: type.label, isSelected: kind == type) {
                                            kind = type
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, 8)
                        .onChange(of: kind) { _, newKind in
                            clearHiddenFields(for: newKind)
                        }

                        if kind == .otherCardio {
                            // "What was it?" FIRST, then Duration,
                            // then Calories (W-45/W-46).
                            PlatonTextInput(placeholder: "What was it?", text: $customText)
                            activityRow(label: "Duration (minutes)", text: $durationText)
                            activityRow(label: "Calories", text: $caloriesText)
                        } else if kind == .bike {
                            activityRow(label: "Duration (minutes)", text: $durationText)
                            activityRow(label: "Calories", text: $caloriesText)
                            distanceRow()
                            activityRow(label: "Average watts", text: $wattsText)
                            activityRow(label: "Average HR", text: $hrText)
                        } else if kind == .treadmill {
                            activityRow(label: "Duration (minutes)", text: $durationText)
                            activityRow(label: "Calories", text: $caloriesText)
                            distanceRow()
                            activityRow(label: "Speed", text: $speedText)
                            activityRow(label: "Incline", text: $inclineText)
                            activityRow(label: "Average HR", text: $hrText)
                        } else if kind == .soccer {
                            activityRow(label: "Duration (minutes)", text: $durationText)
                            activityRow(label: "Calories", text: $caloriesText)
                            activityRow(label: "Average HR", text: $hrText)
                        } else {
                            activityRow(label: "Duration (minutes)", text: $durationText)
                            // `.textin` Note field (W-46): the
                            // shared `PlatonTextInput` is
                            // single-line, so the multiline Note
                            // keeps its vertical axis with the
                            // `.textin` geometry applied inline
                            // (flagged in the fix log).
                            TextField("", text: $note, prompt: Text("Note").foregroundStyle(PlatonColor.faint), axis: .vertical)
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .foregroundStyle(PlatonColor.text)
                                .padding(.vertical, 13)
                                .padding(.horizontal, 14)
                                .background(PlatonColor.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }

                        Button("Save activity") { save() }
                            .platonPrimary()
                            .disabled(saveDisabled)
                        if hasNegativeValue {
                            Text("Values can't be negative.")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.danger)
                        }
                        if hasInvalidNumber {
                            Text("Check the numbers — a field contains text that isn't a number.")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.danger)
                        }
                        if isBlankSave {
                            Text("Enter at least one value — duration, calories, or distance.")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .background(PlatonField())
                .platonPageTitle("Add activity")
    }

    /// `.prow` (W-46): surface fill, r18, 14/16 padding,
    /// 12pt top margin, 600/16 label + the `.pinput` field
    /// (shared `PlatonPInput`, 84pt). The 12pt margin is the
    /// parent stack's spacing — no extra top padding here.
    private func activityRow(label: String, text: Binding<String>) -> some View {
        HStack {
            Text(label)
                .font(.system(size: PlatonType.body, weight: .semibold))
            Spacer()
            PlatonPInput(text: text)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    /// `.prow` distance row with the unit menu (W-46): the unit
    /// label is the menu-styled shared `PlatonUnitPill`. The
    /// menu is shown for both Bike and Treadmill distance rows:
    /// the saved `distanceUnit` already applied to both, and
    /// only Bike exposed the choice before (flagged).
    private func distanceRow() -> some View {
        HStack {
            Text("Distance")
                .font(.system(size: PlatonType.body, weight: .semibold))
            Spacer()
            PlatonPInput(text: $distanceText)
            Menu {
                Button("mi") { distanceUnit = "mi" }
                Button("km") { distanceUnit = "km" }
            } label: {
                PlatonUnitPill(text: distanceUnit)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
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
    // W-32/W-35/W-36/W-38 overlay targets. Only one overlay is
    // open at a time; opening one clears the others (see
    // closeLiveOverlays, defined with the rest overlays below).
    @State private var liveMenuIndex: Int?
    @State private var setTypeExerciseIndex: Int?
    @State private var setTypeSetIndex: Int?
    @State private var effortExerciseIndex: Int?
    @State private var effortSetIndex: Int?
    @State private var showRestPicker = false
    @State private var detailEntry: ExerciseEntry?
    @FocusState private var focusedSetField: String?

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
            // W-28: no `.navigationTitle` — the in-content name
            // in `liveNameHeader` is the title (`.live-head`).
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
                // W-28: Finish is the link-bg pill in the
                // content header (`.live-finish`), not toolbar
                // text. Cancel stays: the discard flow.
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
            // W-31: the exercise name opens the form guide
            // (`.live-exname`), as a pushed detail page.
            .navigationDestination(isPresented: Binding(
                get: { detailEntry != nil },
                set: { if !$0 { detailEntry = nil } }
            )) {
                detailDestination
            }
            .navigationDestination(isPresented: $showWrapUp) {
                wrapUpDestination
            }
            .navigationDestination(isPresented: $showOptimizations) {
                optimizationsDestination
            }
            // W-32/W-35/W-36/W-38 overlays. The last overlay
            // paints topmost, so the pickers sit above the menu.
            // Each builder renders nothing when its target is
            // inactive; the banner/bar are Review-mode guarded
            // inside their builders.
            .overlay(alignment: .top) { restBannerOverlay }
            .overlay(alignment: .bottom) { restBarOverlay }
            .overlay { liveMenuOverlay }
            .overlay { setTypePopOverlay }
            .overlay { effortPopOverlay }
            .overlay { restPickerOverlay }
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
            liveNameHeader
            header
            if let profile, profile.mesocycleEnabled {
                mesocycleGuidance(profile: profile)
            }
            if exercises.isEmpty {
                PlatonEmptyState(message: "No exercises yet. Add an exercise to start.", systemImage: "dumbbell")
            }
            ForEach(exercises.indices, id: \.self) { index in
                if index > 0, exercises[index - 1].isSupersetWithNext {
                    // W-43: a card that continues a superset is
                    // separated by a divider + 16pt of space
                    // (`.live-sup` / `.live-sup2`): the parent
                    // stack's 12 + 4 here above the divider, and
                    // 16 below it.
                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(PlatonColor.line)
                            .frame(height: 1)
                            .padding(.top, 4)
                        exerciseCard(index: index)
                            .padding(.top, 16)
                    }
                } else {
                    exerciseCard(index: index)
                }
            }
            // W-38/W-39: the rest controls live in the footer
            // (Rest button + wheel popup + bar + banner). No rest
            // controls in Review mode — the footer and the
            // overlays guard `existingSession == nil`, and
            // startRestCountdown guards the same way.
            liveFoot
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
    private var detailDestination: some View {
        if let entry = detailEntry {
            ExerciseDetailView(entry: entry)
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

    // MARK: - Live header + footer (W-28/W-29/W-38/W-39)

    /// `.live-head` (W-28): eyebrow (`.wo-eyebrow`, 14/500
    /// muted) + session name (`.live-name`, 24/700, −0.02em) +
    /// Finish as the link-bg pill (`.live-finish`: check-circle
    /// 17pt, gap 7, 12/18 padding, 48pt min-height, r99) in the
    /// same row. The pill reuses the shared link gradient + ink
    /// (the `.pop-start` fill) — it is NOT a `PlatonButtonStyle`
    /// composition, so no 52pt/700 stacking applies.
    private var liveNameHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(liveEyebrow)
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            HStack(alignment: .top, spacing: 10) {
                Text(workoutName)
                    .font(.system(size: PlatonType.display, weight: .bold))
                    .tracking(-0.48)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                Button { finish() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 17))
                        Text("Finish")
                    }
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .padding(.vertical, 12)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 48)
                    .background(PlatonGradient.primaryButton)
                    .foregroundStyle(PlatonColor.buttonInk)
                    .clipShape(Capsule())
                    .opacity(didFinish ? 0.45 : 1)
                }
                .buttonStyle(.plain)
                .disabled(didFinish)
            }
        }
    }

    private var liveEyebrow: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today's Workout" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()),
           calendar.isDate(tomorrow, inSameDayAs: date) {
            return "Tomorrow's Workout"
        }
        let dayLabel = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if existingSession != nil { return "Completed · \(dayLabel)" }
        return dayLabel
    }

    /// `.live-foot` (W-39): gap 12, margin-top 16 (the parent
    /// stack's 12 + 4 here). Buttons flex 1, surface-2, line
    /// border, r18, 600/16, 14/10 padding, 52pt min-height,
    /// tabular. Rest carries the `.running` (link border +
    /// link-light text) / `.finished` (volt 55% border + volt
    /// text) states and opens the rest wheel popup (W-38). Add
    /// exercise keeps its action in this geometry, replacing
    /// the old secondary capsule. No Rest button in Review mode.
    private var liveFoot: some View {
        HStack(spacing: 12) {
            if existingSession == nil {
                Button {
                    closeLiveOverlays()
                    showRestPicker = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "timer")
                            .font(.system(size: 17))
                        Text(restFootLabel)
                    }
                }
                .buttonStyle(LiveFootButtonStyle(state: restFootState))
            }
            Button("Add exercise") { showAddExercise = true }
                .buttonStyle(LiveFootButtonStyle(state: .normal))
        }
        .padding(.top, 4)
    }

    private var restFootState: LiveFootState {
        if restRemaining != nil { return .running }
        if restDone { return .finished }
        return .normal
    }

    private var restFootLabel: String {
        if let remaining = restRemaining { return "Rest: \(fmtRest(remaining))" }
        if restDone { return "Rest done" }
        return "Rest"
    }

    private var header: some View {
        // `.live-prog` (W-29): gap 12, bar height 9 with the
        // link fill, count muted 16/600 tabular as "done/total"
        // (no word "sets"). The 4pt top padding + the parent
        // stack's 12 = the 16pt margin-top. The "Started …" line
        // is untouched (§10 gap: no reference value).
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(completedSets)/\(totalSets)")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                Spacer()
                Text("Started \(startTime, style: .time)")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
            // Real progress: completed sets / total sets. Guarded
            // against a zero total (an empty workout has no bar).
            if totalSets > 0 {
                PlatonBar(value: Double(completedSets), topOfRange: Double(totalSets), fillColor: PlatonColor.accent, height: 9)
                    .accessibilityLabel("\(completedSets) of \(totalSets) sets complete")
            }
        }
        .padding(.top, 4)
    }

    private func mesocycleGuidance(profile: Profile) -> some View {
        // Phase uses the SCHEDULE DAY's date (`date`, M-20 rule):
        // reviewing a backdated session shows that date's phase,
        // while the Workout tab block uses today. Intentional,
        // documented at both sites.
        let currentPhase = currentMesoPhase()
        let estimates = peakOneRMs()
        // `.meso-strip` titles, verbatim from the reference
        // strip renderer (W-40).
        let stripTitle: String = {
            switch currentPhase {
            case .deload: return "Mesocycle · Deload week"
            case .peak: return "Mesocycle · Week \(profile.mesocycleHardWeeks) of \(profile.mesocycleHardWeeks) · Peak"
            case .build(let week): return "Mesocycle · Week \(week) of \(profile.mesocycleHardWeeks) · Build"
            case .off: return "Mesocycle · Off"
            case nil: return "Mesocycle · Not started"
            }
        }()
        // Phase guidance, verbatim from the reference guidance
        // renderer (W-40). The no-start and off lines have no
        // quoted reference copy and are flagged in the fix log.
        let guidance: String = {
            switch currentPhase {
            case nil:
                return "No mesocycle started. Set a start date in Settings to see the current phase here."
            case .deload:
                let weight = Int(profile.mesocycleDeloadWeightPct * 100)
                let reps = Int(profile.mesocycleDeloadRepsPct * 100)
                let sets = Int(profile.mesocycleDeloadSetsPct * 100)
                var text = "Deload week: same movements, lighter work — reps at \(reps)%, sets at \(sets)%"
                if profile.mesocycleDeloadWeightPct < 1 {
                    text += ", weight at \(weight)%"
                }
                text += ". Each exercise in the workout shows its scaled target."
                return text
            case .peak:
                return "Peak week: push every set to failure — Max Effort on every set, and an AMRAP on each exercise's last set."
            case .build(let week) where week == 1:
                return "Week 1 of \(profile.mesocycleHardWeeks): leave 2–3 reps in reserve on every set."
            case .build(let week) where week == 2:
                return "Week 2 of \(profile.mesocycleHardWeeks): leave 1–2 reps in reserve on every set."
            case .build(let week):
                return "Week \(week) of \(profile.mesocycleHardWeeks): leave 0–1 reps in reserve — nearly to failure."
            case .off:
                return "The mesocycle is not in an active week."
            }
        }()
        return VStack(alignment: .leading, spacing: 0) {
            MesoStrip {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stripTitle)
                        .font(.system(size: PlatonType.sub, weight: .bold))
                        .tracking(-0.14)
                    Text(guidance)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(2)
                }
            }
            if currentPhase == .peak, !estimates.isEmpty {
                // `.amrap-note` (W-40): effort-max 14% bg, 45%
                // border, r12, 11/13 padding, 700/14 text. The
                // estimate value carries the `.est` link-soft /
                // glass-line treatment; its padding/radius are
                // unquoted in the reference values, so 4/8 + r8
                // is assumed (flagged in the fix log).
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(estimates.indices, id: \.self) { itemIndex in
                        let item = estimates[itemIndex]
                        HStack {
                            Text(item.name)
                                .font(.system(size: PlatonType.sub, weight: .bold))
                            Spacer()
                            Text("est. 1RM \(item.value.cleanNumber) lb")
                                .font(.system(size: PlatonType.sub, weight: .bold))
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.vertical, 4)
                                .padding(.horizontal, 8)
                                .background(PlatonColor.linkSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(PlatonColor.glassLine, lineWidth: 1))
                        }
                    }
                }
                .padding(.vertical, 11)
                .padding(.horizontal, 13)
                .background(PlatonColor.effortMax.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.effortMax.opacity(0.45), lineWidth: 1))
                .padding(.top, 12)
            }
        }
    }

    /// Peak-week 1RM estimates, per exercise (entered sets count
    /// here: guidance for the session in progress, not a record
    /// — the completeness filter used by PRs/volume does not
    /// apply, matching the previous implementation). Only
    /// exercises with a positive best are listed.
    private func peakOneRMs() -> [(name: String, value: Double)] {
        exercises.compactMap { exercise in
            guard let best = exercise.sets
                .filter({ $0.type == .working || $0.type == .drop })
                .max(by: { estimated1RM(weight: $0.weight, reps: $0.reps) < estimated1RM(weight: $1.weight, reps: $1.reps) }),
                best.weight > 0
            else { return nil }
            return (name: exercise.exerciseName, value: estimated1RM(weight: best.weight, reps: best.reps))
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

    // MARK: - Rest overlays (W-38)

    /// `REST_STEPS` from the reference: 30…300 step 15 —
    /// identical to the values the old inline wheel used.
    private var restSteps: [Int] { Array(stride(from: 30, through: 300, by: 15)) }

    /// `fmtRest` from the reference: `m:ss`, no zero-padded
    /// minutes, seconds always two digits.
    private func fmtRest(_ seconds: Int) -> String {
        "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }

    private func closeLiveOverlays() {
        liveMenuIndex = nil
        setTypeExerciseIndex = nil
        setTypeSetIndex = nil
        effortExerciseIndex = nil
        effortSetIndex = nil
        showRestPicker = false
    }

    /// Adjusts the running countdown by ±15s (the `.restbar`
    /// `+/−` controls). Adjusting past zero finishes the rest:
    /// the bar hides and the done banner shows, with the same
    /// haptic as a natural finish.
    private func adjustRest(by seconds: Int) {
        guard let deadline = restDeadline else { return }
        let newDeadline = deadline.addingTimeInterval(Double(seconds))
        if Int(ceil(newDeadline.timeIntervalSinceNow)) <= 0 {
            stopRestCountdown()
            restDone = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            restDeadline = newDeadline
            restRemaining = Int(ceil(newDeadline.timeIntervalSinceNow))
        }
    }

    /// `.pop` rest wheel (W-38): a centered `PlatonPopDialog`
    /// ("Rest Timer" / "Scroll to pick your rest") with the
    /// 200px `.rest-wheel` (surface-2, r16, 40px selection
    /// band, 40px items, top/bottom fade mask) and the
    /// `.pop-start` / `.pop-stop` actions. The wheel is a
    /// SwiftUI wheel Picker: the selected-row 18/700 treatment
    /// is not achievable on the native picker (all rows share
    /// one style), so rows render 16/600 faint + tabular and
    /// the selection band carries the state — device check.
    @ViewBuilder
    private var restPickerOverlay: some View {
        if showRestPicker, existingSession == nil {
            PlatonPopDialog(title: "Rest Timer", subtitle: "Scroll to pick your rest", onClose: { closeLiveOverlays() }) {
                VStack(spacing: 0) {
                    ZStack {
                        Picker("Rest duration", selection: $restSeconds) {
                            ForEach(restSteps, id: \.self) { seconds in
                                Text(fmtRest(seconds)).tag(seconds)
                            }
                        }
                        .pickerStyle(.wheel)
                        .labelsHidden()
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.faint)
                        .frame(height: 200)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .black, location: 0.26),
                                    .init(color: .black, location: 0.74),
                                    .init(color: .clear, location: 1),
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                        RoundedRectangle(cornerRadius: 11)
                            .fill(PlatonColor.linkSoft)
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(PlatonColor.glassLine, lineWidth: 1))
                            .frame(height: 40)
                            .padding(.horizontal, 10)
                            .allowsHitTesting(false)
                    }
                    .frame(maxWidth: .infinity)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.top, 16)
                    Button("Start rest") {
                        closeLiveOverlays()
                        startRestCountdown()
                    }
                    .platonPopStart()
                    .padding(.top, 14)
                    if restRemaining != nil {
                        Button("Stop timer") {
                            closeLiveOverlays()
                            stopRestCountdown()
                        }
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.danger)
                        .padding(11)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                        .padding(.top, 14)
                    }
                }
            }
        }
    }

    /// `.restbar` (W-38): surface-solid, top glass-line border,
    /// 24pt top corners, padding 12/20/(18 + safe area), grab
    /// 44×5, label 20/600, time 38/700 tabular min-width 126,
    /// `+/−` adjust + Skip in link 18/16. Shown only while a
    /// countdown is running; when it finishes, the bar hides
    /// and the done banner shows.
    @ViewBuilder
    private var restBarOverlay: some View {
        if existingSession == nil, restRemaining != nil {
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(PlatonColor.surface3)
                    .frame(width: 44, height: 5)
                    .padding(.bottom, 12)
                HStack(spacing: 4) {
                    Text("Rest")
                        .font(.system(size: 20, weight: .semibold))
                        .tracking(-0.2)
                    Spacer()
                    Button("−") { adjustRest(by: -15) }
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                        .frame(minWidth: 44, minHeight: 44)
                    Text(fmtRest(restRemaining ?? 0))
                        .font(.system(size: PlatonType.timer, weight: .bold))
                        .monospacedDigit()
                        .frame(minWidth: 126)
                    Button("+") { adjustRest(by: 15) }
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                        .frame(minWidth: 44, minHeight: 44)
                    Button("Skip") { stopRestCountdown() }
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .tracking(0.96)
                        .foregroundStyle(PlatonColor.accent)
                        .frame(minHeight: 44)
                }
            }
            .padding(.top, 12)
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
            .background(PlatonColor.surfaceSolid)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24))
            .overlay(alignment: .top) {
                Rectangle().fill(PlatonColor.glassLine).frame(height: 1)
            }
        }
    }

    /// `.rest-banner` (W-38): volt-45% border, r18, padding
    /// 15/16, 34px volt circle icon, title 700/16, 32px
    /// dismiss circle. The subline copy is unquoted in the
    /// reference values, so the banner carries the title only
    /// (flagged in the fix log) rather than invented copy.
    @ViewBuilder
    private var restBannerOverlay: some View {
        if existingSession == nil, restDone {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(PlatonColor.volt.opacity(0.18))
                    Image(systemName: "timer")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PlatonColor.volt)
                }
                .frame(width: 34, height: 34)
                Text("Rest done")
                    .font(.system(size: PlatonType.body, weight: .bold))
                Spacer()
                Button { stopRestCountdown() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: 32, height: 32)
                        .background(PlatonColor.surfaceSecondary)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .padding(.vertical, 15)
            .padding(.horizontal, 16)
            .frame(maxWidth: 398)
            .background(PlatonColor.surfaceSolid)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(PlatonColor.volt.opacity(0.45), lineWidth: 1))
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Exercise cards

    private func exerciseCard(index: Int) -> some View {
        let exercise = exercises[index]
        let libraryEntry = ExerciseLibrary.loadAll().first { $0.id == exercise.exerciseId }
        let previous = previousSets(for: exercise)
        let isDone = !exercise.sets.isEmpty && exercise.sets.allSatisfy(\.isComplete)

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

                // `.lset-head` (W-33): margin-top 22 (the parent
                // stack's 8 + 14 here), padding 0/10, muted
                // 11/700 0.06em. Columns match the set rows:
                // badge 32, Previous ≥60, LBS/REPS flex, EFFORT
                // 38, delete 18.
                HStack(spacing: 7) {
                    Text("SET").frame(width: 32, alignment: .leading)
                    Text("PREVIOUS").frame(minWidth: 60, alignment: .leading)
                    Text("LBS").frame(maxWidth: .infinity, alignment: .center)
                    Text("REPS").frame(maxWidth: .infinity, alignment: .center)
                    Text("EFFORT").frame(width: 38, alignment: .center)
                    Text("").frame(width: 18)
                }
                .font(.system(size: PlatonType.caption, weight: .bold))
                .tracking(0.66)
                .foregroundStyle(PlatonColor.muted)
                .padding(.horizontal, 10)
                .padding(.top, 14)

                ForEach(exercise.sets.indices, id: \.self) { setIndex in
                    setRow(exerciseIndex: index, setIndex: setIndex, previous: previous)
                }

                // `.live-addset` (W-41): full-width dashed-border
                // button. Notes history lives on the note field
                // (W-42), not in this row.
                Button("Add Set") {
                    exercises[index].sets.append(LoggedSet())
                }
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.accent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(PlatonColor.line, style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
                )
                .buttonStyle(.plain)
                .padding(.top, 4)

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

                // `.live-notes` (W-42): 12/700 tracked label with
                // the pencil glyph + HISTORY hint, over a
                // borderless italic field (padding 8/2/2, faint
                // placeholder). The label copy "NOTES" is
                // unquoted in the reference values — flagged in
                // the fix log. The "Most recent note" row above
                // is untouched (§10 gap).
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "pencil")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                        Text("NOTES")
                            .font(.system(size: PlatonType.footnote, weight: .bold))
                            .tracking(0.84)
                        Spacer()
                        Button("HISTORY") { notesHistoryExercise = exercise }
                            .font(.system(size: PlatonType.footnote, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(PlatonColor.accent)
                    }
                    TextField("", text: Binding(
                        get: { exercises[index].note ?? "" },
                        set: { exercises[index].note = $0.isEmpty ? nil : $0 }
                    ), prompt: Text("Note for this exercise").foregroundStyle(PlatonColor.faint).italic())
                    .font(.system(size: PlatonType.body))
                    .italic()
                    .foregroundStyle(PlatonColor.muted)
                    .textFieldStyle(.plain)
                    .padding(EdgeInsets(top: 8, leading: 2, bottom: 2, trailing: 2))
                }
                .padding(.top, 8)
            }
        }
        // W-30: a fully-completed exercise carries the 1px
        // volt-45% border. PlatonCard's geometry already matches
        // `.live-card` (radius 28, 14/16 padding, glass chrome);
        // only the border differs, so it is overlaid here at the
        // card's own 28pt radius.
        .overlay {
            if isDone {
                RoundedRectangle(cornerRadius: 28)
                    .stroke(PlatonColor.volt.opacity(0.45), lineWidth: 1)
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
        // Working-set numbers count WORKING sets only (W-33):
        // warmup/drop/deload sets show their letter, never a
        // number. The PR circle replaces the badge only on the
        // record set: completed, counting, and beating the
        // previous best.
        let workingNumber: Int? = set.type == .working
            ? exercises[exerciseIndex].sets.prefix(setIndex).filter { $0.type == .working }.count + 1
            : nil
        let sessionBest1RM = exercises[exerciseIndex].sets
            .filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
            .map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
        let current1RM = estimated1RM(weight: set.weight, reps: set.reps)
        let isPR = set.isComplete && (set.type == .working || set.type == .drop)
            && previousBest1RM > 0 && current1RM > 0
            && current1RM == sessionBest1RM && sessionBest1RM > previousBest1RM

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
            setRowGrid(exerciseIndex: exerciseIndex, setIndex: setIndex, previousSet: previousSet, workingNumber: workingNumber, isPR: isPR, suggestion: suggestion)
            // Tap a suggestion to fill it in: weight and reps are
            // separate taps, so either can be taken on its own.
            // (The per-field `.sug-arrow` badges on the row itself
            // are the W-37 addition; this caption row is kept.)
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

    /// Exercise-card header (W-31/W-32): 60×60 thumbnail
    /// (`.live-thumb`), the name as a 16/600 link-colored button
    /// opening the form guide (`.live-exname`), the `.lbadge`
    /// row, and a single 36px ⋮ icon button (`.live-iconbtn`)
    /// opening the bottom action menu. The old "Superset" chip
    /// and the Swap/Superset/Remove text buttons are gone: the
    /// menu owns those actions (W-32). A long name wraps (2
    /// lines) without pushing the menu button off-screen.
    private func exerciseCardHeader(index: Int) -> some View {
        let exercise = exercises[index]
        let entry = ExerciseLibrary.loadAll().first { $0.id == exercise.exerciseId }
        let previous = previousSets(for: exercise)
        return HStack(alignment: .top, spacing: 12) {
            ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 60)
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    if let entry { detailEntry = entry }
                } label: {
                    Text(exercise.exerciseName)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(entry == nil)
                liveBadges(for: exercise, entry: entry, previous: previous)
            }
            .padding(.top, 2)
            Button {
                closeLiveOverlays()
                liveMenuIndex = index
            } label: {
                ZStack {
                    Circle()
                        .fill(PlatonColor.surfaceSecondary)
                        .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                    WkKebabGlyph()
                }
                .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Exercise options")
        }
    }

    private func liveBadges(for exercise: LoggedExercise, entry: ExerciseEntry?, previous: [LoggedSet]) -> some View {
        let specs = liveBadgeSpecs(for: exercise, entry: entry, previous: previous)
        return Group {
            if !specs.isEmpty {
                BadgeFlow(spacing: 7) {
                    ForEach(specs) { spec in
                        LiveBadge(spec: spec)
                    }
                }
            }
        }
    }

    /// `.lbadge` specs in reference order: range (or the deload
    /// target in a deload week), peak, DONE, PR.
    private func liveBadgeSpecs(for exercise: LoggedExercise, entry: ExerciseEntry?, previous: [LoggedSet]) -> [LiveBadgeSpec] {
        var specs: [LiveBadgeSpec] = []
        let phase = currentMesoPhase()
        if let entry, let range = defaultRepRange(for: entry) {
            if phase == .deload, let profile {
                let target = deloadReps(repRange: range, repsPct: profile.mesocycleDeloadRepsPct)
                specs.append(LiveBadgeSpec(
                    text: "Deload target: \(target.lowerBound)–\(target.upperBound) reps · \(Int(profile.mesocycleDeloadWeightPct * 100))% weight",
                    style: .deload))
            } else {
                specs.append(LiveBadgeSpec(text: "\(range.lowerBound)–\(range.upperBound) REPS", style: .range))
            }
        }
        if phase == .peak {
            specs.append(LiveBadgeSpec(text: "PEAK WEEK — TO FAILURE", style: .peak))
        }
        let isDone = !exercise.sets.isEmpty && exercise.sets.allSatisfy(\.isComplete)
        if isDone {
            specs.append(LiveBadgeSpec(text: "DONE", style: .done, systemImage: "checkmark"))
            let previousBest = previous
                .filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
                .map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
            let sessionBest = exercise.sets
                .filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
                .map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
            if previousBest > 0, sessionBest > previousBest {
                specs.append(LiveBadgeSpec(text: "PR", style: .pr, systemImage: "trophy.fill"))
            }
        }
        return specs
    }

    /// The mesocycle phase for the SCHEDULE DAY's date (M-20
    /// rule), shared by the guidance strip and the card badges.
    private func currentMesoPhase() -> CyclePhase? {
        guard let profile, profile.mesocycleEnabled, let start = profile.mesocycleStartDate else { return nil }
        return phase(startDate: start, today: date, hardWeeks: profile.mesocycleHardWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
    }

    /// One set row (W-33/W-34/W-37): the `.lset` container
    /// (r18, 14/10 padding, 78pt min-height, volt 13% when
    /// done) with the six reference columns in order — 32×48
    /// well badge (or the 40px PR circle), Previous, LBS, REPS,
    /// the 38px effort circle, and the 18px delete. Column
    /// widths are fixed frames, so rows align without a Grid
    /// and the single-row form fits at every Dynamic Type size
    /// (the old `ViewThatFits` two-variant grid is retired:
    /// fixed frames cannot overflow the way the proportional
    /// Grid could). The separate checkmark column and the
    /// effort chip are gone: the effort circle IS the
    /// completion control, exactly as in the reference — a
    /// set is completed by rating its effort (see
    /// `applyEffort`), and the tick-only path is removed with
    /// the checkmark. This is a deliberate behaviour change
    /// toward the reference; it is flagged in the fix log.
    private func setRowGrid(exerciseIndex: Int, setIndex: Int, previousSet: LoggedSet?, workingNumber: Int?, isPR: Bool, suggestion: (weight: Double, reps: Int, range: ClosedRange<Int>, aboveRange: Bool)?) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        let isDone = set.isComplete
        let isMutedType = set.type == .warmup || set.type == .deload
        // `.sug-arrow` badges (W-37): per-field, judged the way
        // the reference judges them — counting sets only, from a
        // counting previous set, and only when the suggestion
        // actually moves that field (a zero-increment suggestion
        // leaves the weight unchanged, so no weight arrow — the
        // reference returns null for the weight there).
        let weightArrow: SugArrowDirection? = {
            guard let suggestion, let previousSet, suggestion.weight != previousSet.weight else { return nil }
            return suggestion.weight > previousSet.weight ? .up : .down
        }()
        let repsArrow: SugArrowDirection? = {
            guard let suggestion, let previousSet, suggestion.reps != previousSet.reps else { return nil }
            return suggestion.reps > previousSet.reps ? .up : .down
        }()
        return HStack(spacing: 7) {
            SetTypeBadgeButton(workingNumber: workingNumber, set: set, isPR: isPR) {
                setTypeExerciseIndex = exerciseIndex
                setTypeSetIndex = setIndex
            }
            previousSetCell(previousSet)
            setFieldCell(kind: .weight, exerciseIndex: exerciseIndex, setIndex: setIndex, arrow: weightArrow, suggestion: suggestion)
            setFieldCell(kind: .reps, exerciseIndex: exerciseIndex, setIndex: setIndex, arrow: repsArrow, suggestion: suggestion)
            effortCircleButton(exerciseIndex: exerciseIndex, setIndex: setIndex)
            deleteCell(exerciseIndex: exerciseIndex, setIndex: setIndex)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 10)
        .frame(minHeight: 78, alignment: .leading)
        // Done + warmup/deload rows keep the surface background
        // (the reference overrides the volt fill there); done
        // working/drop rows take the volt 13% fill. Warmup and
        // deload rows render at 0.62 opacity, done or not.
        .background(isDone ? (isMutedType ? PlatonColor.surface : PlatonColor.volt.opacity(0.13)) : PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .opacity(isMutedType ? 0.62 : 1)
    }

    /// `.lset-in` (W-34): well fill, 1px line border (link when
    /// focused), r11, 600/16 centred, 14/2 padding, 54pt
    /// min-height, tabular, "–" placeholder. The `+/−` focus
    /// ring is the focused border; the raw-typing preservation
    /// from the old fields is kept via `setFieldText`.
    private func setFieldCell(kind: SetFieldKind, exerciseIndex: Int, setIndex: Int, arrow: SugArrowDirection?, suggestion: (weight: Double, reps: Int, range: ClosedRange<Int>, aboveRange: Bool)?) -> some View {
        let setId = exercises[exerciseIndex].sets[setIndex].id
        let key = "\(setId.uuidString)-\(kind == .weight ? "w" : "r")"
        let isWeight = kind == .weight
        let binding = Binding<String>(
            get: {
                if isWeight {
                    return self.setFieldText(for: setId, modelValue: self.exercises[exerciseIndex].sets[setIndex].weight)
                }
                return self.setFieldText(for: setId, modelValue: self.exercises[exerciseIndex].sets[setIndex].reps)
            },
            set: { text in
                self.setFieldTexts[setId] = text
                if isWeight {
                    if let value = parseSetWeight(text) {
                        self.exercises[exerciseIndex].sets[setIndex].weight = value
                    }
                } else if let value = parseSetReps(text) {
                    self.exercises[exerciseIndex].sets[setIndex].reps = value
                }
            }
        )
        let field = TextField("–", text: binding)
            .keyboardType(isWeight ? .decimalPad : .numberPad)
            .font(.system(size: PlatonType.body, weight: .semibold))
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .textFieldStyle(.plain)
            .focused($focusedSetField, equals: key)
            .padding(.vertical, 14)
            .padding(.horizontal, 2)
            .frame(minHeight: 54)
            .frame(maxWidth: .infinity)
            .background(PlatonColor.well)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(focusedSetField == key ? PlatonColor.accent : PlatonColor.line, lineWidth: 1)
            )
        return ZStack(alignment: .topTrailing) {
            field
            if let arrow, let suggestion {
                Button {
                    if isWeight {
                        exercises[exerciseIndex].sets[setIndex].weight = suggestion.weight
                    } else {
                        exercises[exerciseIndex].sets[setIndex].reps = suggestion.reps
                    }
                } label: {
                    Image(systemName: arrow == .up ? "arrow.up" : "arrow.down")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(arrow == .up ? PlatonColor.volt : PlatonColor.effortMax)
                        .frame(width: 22, height: 22)
                        .background(
                            ZStack {
                                Circle().fill(PlatonColor.surfaceSolid)
                                Circle().fill((arrow == .up ? PlatonColor.volt : PlatonColor.effortMax).opacity(0.26))
                            }
                        )
                        .overlay(Circle().stroke((arrow == .up ? PlatonColor.volt : PlatonColor.effortMax).opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .offset(x: 5, y: -8)
                .accessibilityLabel(arrowLabel(kind: kind, arrow: arrow, suggestion: suggestion))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func arrowLabel(kind: SetFieldKind, arrow: SugArrowDirection, suggestion: (weight: Double, reps: Int, range: ClosedRange<Int>, aboveRange: Bool)) -> String {
        if kind == .weight {
            return arrow == .up
                ? "Increase weight to \(suggestion.weight.cleanNumber) pounds"
                : "Decrease weight to \(suggestion.weight.cleanNumber) pounds"
        }
        return arrow == .up
            ? "Increase reps to \(suggestion.reps)"
            : "Decrease reps to \(suggestion.reps)"
    }

    /// `.lset-prev` (W-34): muted 12/500 tabular + the 8px
    /// effort dot whenever a previous set exists, coloured by
    /// that set's effort (effort-max when unrated — the
    /// reference default).
    private func previousSetCell(_ previousSet: LoggedSet?) -> some View {
        HStack(spacing: 6) {
            Text(previousSet.map { "\($0.weight.cleanNumber) × \($0.reps)" } ?? "—")
                .font(.system(size: PlatonType.footnote, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
            if previousSet != nil {
                Circle()
                    .fill(effortColor(previousSet?.effort))
                    .frame(width: 8, height: 8)
            }
        }
        .frame(minWidth: 60, alignment: .leading)
    }

    /// `.leffort` (W-36): the 38px circle, 2px surface-3
    /// border, no fill; when the set is done it takes the
    /// effort colour fill/border with a white check (the
    /// effort class, defaulting to Max when done without a
    /// rating). Tapping opens the effort popup — it is the
    /// only completion control, matching the reference.
    private func effortCircleButton(exerciseIndex: Int, setIndex: Int) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        let isDone = set.isComplete
        return Button {
            closeLiveOverlays()
            effortExerciseIndex = exerciseIndex
            effortSetIndex = setIndex
        } label: {
            ZStack {
                Circle()
                    .fill(isDone ? effortColor(set.effort) : Color.clear)
                    .overlay(Circle().strokeBorder(isDone ? effortColor(set.effort) : PlatonColor.surface3, lineWidth: 2))
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 38, height: 38)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Effort\(set.effort.map { ": \($0.label)" } ?? "")")
    }

    /// `.ldel` (W-33): an 18×44 faint x-mark, rendered only
    /// when more than one set exists (the reference renders an
    /// empty span for the last set). The delete-confirmation
    /// alert flow is unchanged.
    private func deleteCell(exerciseIndex: Int, setIndex: Int) -> some View {
        Group {
            if exercises[exerciseIndex].sets.count > 1 {
                Button(role: .destructive) {
                    pendingDeleteExerciseIndex = exerciseIndex
                    pendingDeleteSetIndex = setIndex
                    showDeleteSetAlert = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                        .frame(width: 18, height: 44)
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 18, height: 44)
            }
        }
    }

    // MARK: - Live overlays (W-32/W-35/W-36)

    /// `.live-menu` (W-32): width min(398, 100%−32),
    /// surface-solid, glass-line border, r20, padding 8,
    /// backdrop scrim; title 14/700 muted; buttons 16/600,
    /// 12/14 padding, r11, 46pt min-height, danger variant.
    /// Built locally per the quoted values — the shared
    /// `.pop` dialog does not fit this bottom-anchored menu.
    @ViewBuilder
    private var liveMenuOverlay: some View {
        if let index = liveMenuIndex, index < exercises.count {
            liveMenuContent(index: index)
        }
    }

    private func liveMenuContent(index: Int) -> some View {
        let exercise = exercises[index]
        return ZStack {
                PlatonColor.backdrop
                    .ignoresSafeArea()
                    .onTapGesture { liveMenuIndex = nil }
                VStack {
                    Spacer()
                    VStack(alignment: .leading, spacing: 0) {
                        Text(exercise.exerciseName)
                            .font(.system(size: PlatonType.sub, weight: .bold))
                            .tracking(-0.14)
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.top, 10)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 6)
                        LiveMenuButton(title: "Form guide & video") {
                            liveMenuIndex = nil
                            if let entry = ExerciseLibrary.loadAll().first(where: { $0.id == exercise.exerciseId }) {
                                detailEntry = entry
                            }
                        }
                        LiveMenuButton(title: "Add a set") {
                            liveMenuIndex = nil
                            exercises[index].sets.append(LoggedSet())
                        }
                        LiveMenuButton(title: "Swap exercise") {
                            liveMenuIndex = nil
                            swapExerciseIndex = index
                        }
                        LiveMenuButton(title: exercise.isSupersetWithNext ? "Remove from superset" : "Create superset") {
                            liveMenuIndex = nil
                            exercises[index].isSupersetWithNext.toggle()
                        }
                        LiveMenuButton(title: "Remove exercise", isDanger: true) {
                            liveMenuIndex = nil
                            removeExerciseIndex = index
                            showRemoveExerciseAlert = true
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: 398)
                    .background(PlatonColor.surfaceSolid)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(PlatonColor.glassLine, lineWidth: 1))
                    .shadow(color: .black.opacity(0.35), radius: 24, x: 0, y: 12)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// `.stpop` bottom sheet (W-35): scrim, card max-width
    /// 430, 26pt top-only radius, padding 10/14/(16 + safe
    /// area), grab 40×5 surface-3, option rows r16 padding 12
    /// with the `.sel` st-work 14% fill, 46×46 r13 badges, and
    /// the link check. Built locally — this is the bottom
    /// `.stpop`, not the centred `.pop`, so the shared pop
    /// dialog does not fit. The header title size and the X
    /// glyph are unquoted in the reference values; 18/700 and
    /// the shared 32px pop-X circle are used (flagged).
    @ViewBuilder
    private var setTypePopOverlay: some View {
        if let exerciseIndex = setTypeExerciseIndex, let setIndex = setTypeSetIndex,
           exerciseIndex < exercises.count, setIndex < exercises[exerciseIndex].sets.count {
            setTypePopContent(exerciseIndex: exerciseIndex, setIndex: setIndex)
        }
    }

    private func setTypePopContent(exerciseIndex: Int, setIndex: Int) -> some View {
        let currentType = exercises[exerciseIndex].sets[setIndex].type
        return ZStack(alignment: .bottom) {
                PlatonColor.scrim
                    .ignoresSafeArea()
                    .onTapGesture { closeLiveOverlays() }
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(PlatonColor.surface3)
                        .frame(width: 40, height: 5)
                        .padding(.bottom, 14)
                    HStack {
                        Text("Set type")
                            .font(.system(size: PlatonType.title3, weight: .bold))
                        Spacer()
                        Button { closeLiveOverlays() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                                .frame(width: 32, height: 32)
                                .background(PlatonColor.surfaceSecondary)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close")
                    }
                    VStack(spacing: 4) {
                        ForEach([SetType.working, SetType.warmup, SetType.drop, SetType.deload], id: \.self) { type in
                            StPopOptionRow(type: type, isSelected: type == currentType) {
                                exercises[exerciseIndex].sets[setIndex].type = type
                                closeLiveOverlays()
                            }
                        }
                    }
                    .padding(.top, 8)
                }
                .padding(.top, 10)
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
                .frame(maxWidth: 430)
                .background(PlatonColor.surfaceSolid)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26))
                .overlay(
                    UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26)
                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// `.pop` effort sheet (W-36): the shared centred
    /// `PlatonPopDialog` fits (title "Rate Effort Level", sub
    /// "Required to complete the set"). Options carry the
    /// quoted names/descriptions; the `.pop-clear` button
    /// shows only when the set is done. Its label reads
    /// "Clear effort", not the reference "Mark set not done":
    /// the native Clear deliberately removes only the rating
    /// and never un-ticks a completed set (see `applyEffort`),
    /// so the reference label would misdescribe the action.
    @ViewBuilder
    private var effortPopOverlay: some View {
        if let exerciseIndex = effortExerciseIndex, let setIndex = effortSetIndex,
           exerciseIndex < exercises.count, setIndex < exercises[exerciseIndex].sets.count {
            effortPopContent(exerciseIndex: exerciseIndex, setIndex: setIndex)
        }
    }

    private func effortPopContent(exerciseIndex: Int, setIndex: Int) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        return PlatonPopDialog(title: "Rate Effort Level", subtitle: "Required to complete the set", onClose: { closeLiveOverlays() }) {
                VStack(spacing: 0) {
                    VStack(spacing: 10) {
                        ForEach([Effort.easy, Effort.ideal, Effort.max], id: \.self) { effort in
                            EffOptRow(effort: effort, isSelected: set.isComplete && set.effort == effort) {
                                applyEffort(effort, exerciseIndex: exerciseIndex, setIndex: setIndex)
                                closeLiveOverlays()
                            }
                        }
                    }
                    .padding(.top, 16)
                    if set.isComplete {
                        Button("Clear effort") {
                            applyEffort(nil, exerciseIndex: exerciseIndex, setIndex: setIndex)
                            closeLiveOverlays()
                        }
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.danger)
                        .padding(11)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                        .padding(.top, 14)
                    }
                    VStack(spacing: 0) {
                        Rectangle().fill(PlatonColor.line).frame(height: 1)
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 18))
                                .foregroundStyle(PlatonColor.accent)
                            Text("Your effort score is a key factor in determining progressive overload recommendations.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                        }
                        .padding(.top, 15)
                    }
                    .padding(.top, 16)
                }
            }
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
    var workingNumber: Int?
    var set: LoggedSet
    var isPR: Bool
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            ZStack {
                if isPR {
                    // `.pr` variant (W-33): 40×40 circle, 1.5px
                    // amber-65% border, amber trophy — not a
                    // number. The 16% tint fill follows the
                    // other badge tints; it is unquoted in the
                    // reference values (flagged). The circle
                    // overflows the 32pt column by 4pt a side,
                    // as the reference grid cell does.
                    Circle()
                        .fill(PlatonColor.effortMax.opacity(0.16))
                        .overlay(Circle().stroke(PlatonColor.effortMax.opacity(0.65), lineWidth: 1.5))
                        .frame(width: 40, height: 40)
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(PlatonColor.effortMax)
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(badgeFill)
                    Text(badgeText)
                        .font(.system(size: PlatonType.body, weight: badgeWeight))
                        .monospacedDigit()
                        .foregroundStyle(badgeColor)
                }
            }
            .frame(width: 32, height: 48)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Set type: \(set.type.rawValue). Change set type.")
    }

    private var badgeText: String {
        switch set.type {
        case .working: return "\(workingNumber ?? 0)"
        case .warmup: return "W"
        case .drop: return "D"
        case .deload: return "L"
        }
    }

    private var badgeWeight: Font.Weight {
        switch set.type {
        case .working: return .bold
        default: return .heavy
        }
    }

    private var badgeFill: Color {
        switch set.type {
        case .working: return PlatonColor.well
        case .warmup: return PlatonColor.stWarm.opacity(0.18)
        case .drop: return PlatonColor.stDrop.opacity(0.18)
        case .deload: return PlatonColor.stLight.opacity(0.18)
        }
    }

    private var badgeColor: Color {
        switch set.type {
        case .working: return PlatonColor.text
        case .warmup: return PlatonColor.stWarm
        case .drop: return PlatonColor.stDrop
        case .deload: return PlatonColor.stLight
        }
    }
}

/// Shared Add/Swap exercise row (UM-32): name + subline, like
/// the library rows. The List pattern is kept (Patch 28): no
/// shared card row carries this shape inside a List.
/// Shared Add/Swap exercise row (W-26): the `.exrow`
/// geometry, shared with the library view via `ExRowView`.
/// Add rows use the 80pt minimum; swap rows 76pt with the
/// `.swap-reason` line.
private struct ExercisePickerRowView: View {
    var entry: ExerciseEntry
    var minHeight: CGFloat = 80
    var swapReason: String? = nil

    var body: some View {
        ExRowView(entry: entry, minHeight: minHeight, swapReason: swapReason)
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
    // search field is the ONE shared pill field; rows use the
    // `.exrow` geometry (W-26), shared with the library view
    // via `ExercisePickerRowView`.
    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            PlatonSearchField(placeholder: "Search exercises", text: $query)
            // Same uncapped list as the library view, with
            // the same honest computed count.
            Text("\(results.count) of \(ExerciseLibrary.loadAll().count) exercises")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(results, id: \.id) { entry in
                        Button {
                            onAdd(entry)
                            dismiss()
                        } label: {
                            ExercisePickerRowView(entry: entry)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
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

    /// The current exercise's first primary muscle, for the
    /// `.swap-reason` line (W-26).
    private var swapPrimaryMuscle: String? {
        ExerciseLibrary.loadAll().first(where: { $0.id == current.exerciseId })?.primaryMuscles.first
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
    // search field is the ONE shared pill field; rows use the
    // `.exrow` geometry at the 76pt swap minimum with the
    // `.swap-reason` line (W-26).
    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            PlatonSearchField(placeholder: "Search similar exercises", text: $query)
            Text("\(filteredCandidates.count) of \(candidates.count) similar exercises")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            if filteredCandidates.isEmpty {
                PlatonEmptyState(message: "No similar exercises match \"\(query)\".", systemImage: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredCandidates, id: \.id) { entry in
                            Button {
                                onSwap(entry)
                                dismiss()
                            } label: {
                                ExercisePickerRowView(
                                    entry: entry,
                                    minHeight: 76,
                                    swapReason: swapPrimaryMuscle.map { "Same primary muscle: \($0)" }
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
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
                    VStack(spacing: 8) {
                        ForEach(notes.indices, id: \.self) { index in
                            noteRow(index: index)
                        }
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
        return VStack(alignment: .leading, spacing: 4) {
            Text(item.date, style: .date)
                .font(.system(size: PlatonType.footnote, weight: .semibold))
                .foregroundStyle(PlatonColor.faint)
                .lineLimit(1)
            if editingIndex == index {
                // `.note-edit-in` (W-44): surface-2, line
                // border, r12, 11/12 padding.
                TextField("Note", text: $draftText, axis: .vertical)
                    .font(.system(size: PlatonType.body))
                    .padding(.vertical, 11)
                    .padding(.horizontal, 12)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                HStack(spacing: 8) {
                    Button("Save") { saveEdit(at: index) }
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(PlatonGradient.primaryButton)
                        .foregroundStyle(PlatonColor.buttonInk)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
                    Button("Cancel") {
                        editingIndex = nil
                        draftText = ""
                    }
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(PlatonColor.surfaceSecondary)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                }
                .padding(.top, 8)
            } else {
                // `.nt` (W-44): 16 with 1.45 line-height
                // (lineSpacing 3 is the approximation).
                Text(item.note)
                    .font(.system(size: PlatonType.body))
                    .lineSpacing(3)
                // `.note-acts` (W-44): flex 1, surface-2, line
                // border, r12, 600/14, 44pt min-height. Save
                // takes the link-bg gradient; Delete takes the
                // danger text. No shared button composition, so
                // no 52pt/700 stacking.
                HStack(spacing: 8) {
                    Button("Edit") {
                        editingIndex = index
                        draftText = item.note
                    }
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(PlatonColor.surfaceSecondary)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                    Button("Delete", role: .destructive) {
                        pendingDeleteIndex = index
                        showDeleteAlert = true
                    }
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(PlatonColor.surfaceSecondary)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                }
                .padding(.top, 8)
            }
        }
        // `.note-card` (W-44): surface fill, transparent border
        // (no stroke), r18, 14/16 padding. Local geometry — the
        // shared `PlatonCard` (r28, 14/16, glass) is not used.
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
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
    @State private var selectedGroup = "All"

    private var results: [ExerciseEntry] {
        ExerciseLibrary.search(query)
    }

    /// `LIB_GROUPS` (W-20), verbatim chip labels, mapped onto
    /// the native uppercase group codes in `exercises.json`.
    /// Three native codes have no reference chip — FUNCTIONAL,
    /// LEGS, RECOVERY (13 entries) — and appear only under
    /// "All"; no chip is invented for them. Flagged in the fix
    /// log.
    private var libGroups: [(label: String, code: String?)] {
        [
            ("All", nil),
            ("Chest", "CHEST"),
            ("Back", "BACK"),
            ("Shoulders", "SHOULDERS"),
            ("Biceps", "BICEPS"),
            ("Triceps", "TRICEPS"),
            ("Forearms", "FOREARMS"),
            ("Quadriceps", "QUADRICEPS"),
            ("Hamstrings", "HAMSTRINGS"),
            ("Glutes & Hips", "GLUTES"),
            ("Calves", "CALVES"),
            ("Core", "ABS / CORE"),
            ("Neck & Traps", "NECK"),
            ("Cardio", "CARDIO"),
        ]
    }

    private var filteredResults: [ExerciseEntry] {
        guard let code = libGroups.first(where: { $0.label == selectedGroup })?.code else { return results }
        return results.filter { $0.group == code }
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
            Text("\(filteredResults.count) of \(ExerciseLibrary.loadAll().count) exercises")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            // `.lib-chip` row (W-20): 14/600, 9/15 padding,
            // r99, 40pt min-height, line border, surface fill,
            // muted text; selected = link-soft + glass-line +
            // link-light. The reference wraps chips; SwiftUI
            // has no wrapping stack, so the row scrolls
            // horizontally instead (flagged in the fix log).
            // No `.lib-add` button: it exists only in the
            // builder "add" mode, which has no native
            // counterpart — the standalone library never had
            // one, and none is added.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(libGroups.indices, id: \.self) { groupIndex in
                        let group = libGroups[groupIndex]
                        LibChip(title: group.label, isSelected: selectedGroup == group.label) {
                            selectedGroup = group.label
                        }
                    }
                }
            }
            if filteredResults.isEmpty {
                PlatonEmptyState(message: "No exercises match \"\(query)\".", systemImage: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredResults, id: \.id) { entry in
                            Button {
                                selectedEntry = entry
                            } label: {
                                ExRowView(entry: entry, isSelected: selectedEntry?.id == entry.id, showChevron: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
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
    /// Rendered size (W-31/W-20): 60 for live cards, library
    /// and picker rows, 64 for the detail header; 48 elsewhere.
    var size: CGFloat = 48
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                // `.exthumb` / `.live-thumb` fallback (W-20/W-31):
                // surface-2 fill, line border, link glyph. The
                // old amber circle is gone. Glyph size scales
                // with the tile (assumed proportion; the
                // reference quotes the 60px tile, not the glyph).
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(PlatonColor.surfaceSecondary)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                    Image(systemName: "dumbbell.fill")
                        .font(.system(size: max(18, size * 0.38)))
                        .foregroundStyle(PlatonColor.accent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12))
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
    @State private var notesHistoryExercise: LoggedExercise?
    @Environment(\.dismiss) private var dismiss

    /// History items with the workout name each session
    /// belongs to (the `.hist-card` `.hw` line, W-24).
    private var historyItems: [(date: Date, workoutName: String, logged: LoggedExercise)] {
        sessions.flatMap { session in
            session.exercises
                .filter { $0.exerciseId == entry.id }
                .map { (date: session.date, workoutName: session.workoutName, logged: $0) }
        }
    }

    /// Counting sets for records: completed working/drop sets
    /// only. Warmup and light/deload sets stay in history but
    /// never set records (W-24).
    private var countingSets: [(date: Date, set: LoggedSet)] {
        historyItems.flatMap { item in
            item.logged.sets
                .filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }
                .map { (date: item.date, set: $0) }
        }
    }

    /// Heaviest completed counting set (weight, then reps).
    private var bestWeightSet: (weight: Double, reps: Int, date: Date)? {
        countingSets
            .map { (weight: $0.set.weight, reps: $0.set.reps, date: $0.date) }
            .max(by: { ($0.weight, $0.reps) < ($1.weight, $1.reps) })
    }

    /// Highest-volume completed counting set.
    private var bestVolumeSet: (volume: Double, weight: Double, reps: Int, date: Date)? {
        countingSets
            .map { (volume: $0.set.weight * Double($0.set.reps), weight: $0.set.weight, reps: $0.set.reps, date: $0.date) }
            .max(by: { ($0.volume, $0.weight, $0.reps) < ($1.volume, $1.weight, $1.reps) })
    }

    // Pushed page (Patch 28): no own NavigationStack — the
    // library pushes this onto the tab's single NavigationStack.
    // Back chevron is the exit (UM-22: no Done on pushed pages).
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        HStack(spacing: PlatonLayout.gap) {
                            ExerciseThumbnailView(exerciseId: entry.id, size: 64)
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

                    // `.exseg` (W-23) — see `ExSegControl`:
                    // the shared segment control is the 36pt
                    // `.seg` variant and does not match, so it is
                    // NOT used here. The 8pt top padding + the
                    // parent stack's 12 = the 20pt margin-top.
                    ExSegControl(showHistory: $showHistory)
                        .padding(.top, 8)

                    if showHistory {
                        if historyItems.isEmpty {
                            PlatonEmptyState(message: "No recorded history for this exercise yet.", systemImage: "clock")
                        } else {
                            if let best = bestWeightSet {
                                prCard(kind: "WEIGHT", value: "\(best.weight.cleanNumber) lb", small: "× \(best.reps) reps", label: "Heaviest Lift", date: best.date)
                            }
                            if let best = bestVolumeSet {
                                prCard(kind: "VOLUME", value: "\(best.volume.cleanNumber) lb", small: "(\(best.weight.cleanNumber) lb × \(best.reps) reps)", label: "Total Lifted", date: best.date)
                            }
                            if countingSets.isEmpty {
                                // `.hist-empty` (W-24): the quoted
                                // copy for a history with no
                                // counting sets. The session cards
                                // below still render.
                                Text("No working sets logged yet — warmup and light / deload sets stay in your history below, but they don't set records.")
                                    .font(.system(size: PlatonType.body, weight: .medium))
                                    .foregroundStyle(PlatonColor.faint)
                                    .multilineTextAlignment(.center)
                                    .padding(.vertical, 30)
                                    .padding(.horizontal, 12)
                            }
                            ForEach(historyItems.indices, id: \.self) { index in
                                histCard(item: historyItems[index])
                            }
                        }
                    } else {
                        // Form Guide: video link only when verified.
                        if entry.isVerifiedVideo, let videoURL = entry.videoURL, let url = URL(string: videoURL) {
                            // `.vidfacade` (W-22): 16/9 r20
                            // gradient facade + play button +
                            // meta overlay + open pill, opening
                            // the video. No channel field exists
                            // natively, so the meta line reads
                            // "YouTube" (the reference fallback).
                            VideoFacadeView(entry: entry, url: url)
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
                            // No-video facade (W-22): the quoted
                            // copy, centred, no play button. The
                            // unverified-video card above is kept
                            // as-is: the reference has no state
                            // for it.
                            VideoFacadeView(entry: entry, url: nil)
                        }
                        // `.steps` (W-25): gap 14, 13px vertical
                        // padding, dividers; link-coloured
                        // 16/700 tabular zero-padded numerals;
                        // step text 16 with 1.55 line-height
                        // (lineSpacing 3 is the approximation —
                        // flagged in the fix log).
                        VStack(spacing: 0) {
                            ForEach(Array(entry.instructions.enumerated()), id: \.offset) { index, step in
                                HStack(alignment: .top, spacing: 14) {
                                    Text(String(format: "%02d", index + 1))
                                        .font(.system(size: PlatonType.body, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(PlatonColor.accent)
                                    Text(step)
                                        .font(.system(size: PlatonType.body))
                                        .lineSpacing(3)
                                }
                                .padding(.vertical, 13)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                if index < entry.instructions.count - 1 {
                                    Rectangle().fill(PlatonColor.line).frame(height: 1)
                                }
                            }
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
        .platonPageTitle(entry.name)
        .navigationDestination(isPresented: Binding(
            get: { notesHistoryExercise != nil },
            set: { if !$0 { notesHistoryExercise = nil } }
        )) {
            if let exercise = notesHistoryExercise {
                NotesHistoryView(exercise: exercise, sessions: sessions)
            }
        }
    }

    /// `.pr-card` (W-24): 1.5px amber-65% border, r24, padding
    /// 16, surface fill; `.pk` amber 12/800 0.09em, `.pv`
    /// 20/700 tabular, `.pl` 600/14 + `.pd` muted 14/500.
    /// The trophy size (26) is unquoted — flagged.
    private func prCard(kind: String, value: String, small: String, label: String, date: Date) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "trophy.fill")
                .font(.system(size: 26))
                .foregroundStyle(PlatonColor.effortMax)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind)
                    .font(.system(size: PlatonType.footnote, weight: .heavy))
                    .tracking(1.08)
                    .foregroundStyle(PlatonColor.effortMax)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: PlatonType.title2, weight: .bold))
                        .monospacedDigit()
                    Text(small)
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(label)
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                Text(date, style: .date)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
            }
        }
        .padding(16)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(PlatonColor.effortMax.opacity(0.65), lineWidth: 1.5))
    }

    private func histRows(for logged: LoggedExercise, date: Date) -> [HistRowData] {
        var workingNumber = 0
        return logged.sets.filter(\.isComplete).map { set in
            let badge: String
            let typeLabel: String?
            let isMuted: Bool
            switch set.type {
            case .working:
                workingNumber += 1
                badge = "\(workingNumber)"
                typeLabel = nil
                isMuted = false
            case .warmup:
                badge = "W"; typeLabel = "WARMUP"; isMuted = true
            case .drop:
                badge = "D"; typeLabel = "DROP"; isMuted = false
            case .deload:
                badge = "L"; typeLabel = "DELOAD"; isMuted = true
            }
            let isPR = (set.type == .working || set.type == .drop)
                && (bestWeightSet.map { $0.weight == set.weight && $0.reps == set.reps && Calendar.current.isDate($0.date, inSameDayAs: date) } ?? false)
            return HistRowData(set: set, badge: badge, typeLabel: typeLabel, isMuted: isMuted, isPR: isPR)
        }
    }

    /// `.hist-card` (W-24): line border, r24, padding 16,
    /// surface fill; `.hd` faint 14/500, `.hw` 600/16,
    /// `.hist-note` button, `.hist-table` with dividers,
    /// tabular 16pt rows, 26×26 badges, effort dots. The
    /// peak-session 1RM line is skipped: sessions carry no
    /// peak marker in native data (flagged). A session with
    /// no completed sets keeps the honest empty line.
    private func histCard(item: (date: Date, workoutName: String, logged: LoggedExercise)) -> some View {
        let rows = histRows(for: item.logged, date: item.date)
        let completed = item.logged.sets.filter(\.isComplete)
        return VStack(alignment: .leading, spacing: 0) {
            Text(item.date, style: .date)
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.faint)
            Text(item.workoutName)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .padding(.top, 2)
            if let note = item.logged.note {
                Rectangle().fill(PlatonColor.line).frame(height: 1).padding(.top, 11)
                Button {
                    notesHistoryExercise = LoggedExercise(exerciseId: entry.id, exerciseName: entry.name, sets: [])
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "pencil")
                            .font(.system(size: 16))
                        Text(note)
                            .italic()
                            .lineLimit(2)
                        Spacer()
                        Text("HISTORY")
                            .font(.system(size: PlatonType.footnote, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(PlatonColor.accent)
                    }
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 11)
                }
                .buttonStyle(.plain)
            }
            if completed.isEmpty {
                Text("No completed sets recorded.")
                    .font(.system(size: PlatonType.body))
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Text("SET").frame(maxWidth: .infinity, alignment: .leading)
                        Text("WEIGHT & REPS").frame(maxWidth: .infinity, alignment: .center)
                        Text("EFFORT").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.system(size: PlatonType.footnote, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.vertical, 6)
                    ForEach(rows.indices, id: \.self) { rowIndex in
                        let row = rows[rowIndex]
                        if rowIndex > 0 {
                            Rectangle().fill(PlatonColor.line).frame(height: 1)
                        }
                        HStack {
                            HStack(spacing: 9) {
                                Text(row.badge)
                                    .font(.system(size: PlatonType.footnote, weight: .heavy))
                                    .foregroundStyle(row.badgeColor)
                                    .frame(width: 26, height: 26)
                                    .background(row.badgeColor.opacity(0.18))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                if let typeLabel = row.typeLabel {
                                    Text(typeLabel)
                                        .font(.system(size: PlatonType.micro, weight: .bold))
                                        .tracking(0.5)
                                        .foregroundStyle(PlatonColor.faint)
                                }
                                if row.isPR {
                                    Image(systemName: "trophy.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(PlatonColor.effortMax)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(row.set.weight.cleanNumber) lb × \(row.set.reps)")
                                .font(.system(size: PlatonType.body))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .center)
                            HStack {
                                Spacer()
                                Circle()
                                    .fill(effortColor(row.set.effort))
                                    .frame(width: 11, height: 11)
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .padding(.vertical, 13)
                        .opacity(row.isMuted ? 0.62 : 1)
                    }
                }
                .padding(.top, 12)
            }
        }
        .padding(16)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(PlatonColor.line, lineWidth: 1))
    }
}

// MARK: - Workout-local parity styles (Patch 59, W-01..W-17)
//
// DISTINCT local styles for Workout surfaces with their own
// reference values (`.wk-card`, `.wk-action-btn`, `.wk-opt`,
// `.meso-strip`, `.meso-suggest`). They do NOT compose
// `PlatonButtonStyle` / `PlatonCard`, so the Phase 1 shared
// fixes can never double-apply onto them. Shared components
// are consumed only where the reference pattern is shared
// (search field, pop dialog) — see the fix log.

/// Local `.wk-card` variant (W-02/W-04/W-12): radius 24,
/// padding 9/16 collapsed and 16 expanded, the shared card's
/// glass chrome (material + gradient + shadow + top
/// highlight, mirrored from `PlatonCard` — the values are the
/// shared card's own, only the radius/padding/border differ),
/// 1px glass-line border, or 1px volt-45% when today/done.
/// Do NOT change `PlatonCard` for this: the shared card's
/// 14/16 padding + radius 28 govern every other tab.
private struct WkCard<Content: View>: View {
    var expanded: Bool = false
    var highlighted: Bool = false
    var minHeight: CGFloat? = nil
    let content: Content

    @Environment(\.colorScheme) private var colorScheme

    init(expanded: Bool = false, highlighted: Bool = false, minHeight: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.expanded = expanded
        self.highlighted = highlighted
        self.minHeight = minHeight
        self.content = content()
    }

    var body: some View {
        content
            .padding(.vertical, expanded ? 16 : PlatonLayout.rowPadV)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .background(.ultraThinMaterial)
            .background(PlatonCardBackground())
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow))
            .shadow(color: shadowColor, radius: 34, x: 0, y: 14)
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(insetHighlightColor)
                    .frame(height: 1)
                    .padding(.horizontal, PlatonLayout.radiusRow)
            }
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusRow)
                    .stroke(highlighted ? PlatonColor.volt.opacity(0.45) : PlatonColor.glassLine, lineWidth: 1)
            )
    }

    private var insetHighlightColor: Color {
        Color.white.opacity(colorScheme == .dark ? 0.14 : 0.75)
    }

    private var shadowColor: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.35)
            : Color(red: 0.122, green: 0.306, blue: 0.549).opacity(0.13)
    }
}

/// Vertical 3-dot kebab glyph (W-06): three filled dots in a
/// column, 20x20, muted, in a 36x36 hit area, no border or
/// background. Dot diameter 3.0pt and centre spacing 5.8pt
/// follow the reference 19px SVG (three r=1.8 circles at
/// y=5/12/19 in a 24 viewBox) scaled into the 20pt box.
/// SF `ellipsis` is horizontal-only, so the glyph is drawn.
private struct WkKebabGlyph: View {
    var body: some View {
        VStack(spacing: 2.8) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().frame(width: 3, height: 3)
            }
        }
        .frame(width: 20, height: 20)
        .foregroundStyle(PlatonColor.muted)
        .frame(width: 36, height: 36)
        .contentShape(Rectangle())
    }
}

/// Local "Completed" badge (W-17): the `.lbadge.done` form —
/// 11/800, 0.06em tracking, uppercase, 4/9 padding, volt 18%
/// fill, 1px volt-45% border. NOT the shared `PlatonChip`
/// (11/700, accent fill, no border, no tracking).
private struct WkCompletedBadge: View {
    var body: some View {
        Text("Completed".uppercased())
            .font(.system(size: PlatonType.caption, weight: .heavy))
            .tracking(0.66)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .foregroundStyle(PlatonColor.volt)
            .background(PlatonColor.volt.opacity(0.18))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(PlatonColor.volt.opacity(0.45), lineWidth: 1)
            )
    }
}

/// Distinct local `.wk-action-btn` style (W-08): min-height
/// 48, padding 12/16, link-soft fill, link text, 1px
/// glass-line border, radius 16, 16/700, -0.01em tracking.
/// Rendered height is 50pt (26pt icon circle + 24pt padding)
/// above the 48pt floor — the same arithmetic as the
/// reference rule. Pressed state uses link-soft-2 (the
/// reference `:active`). Never composed with
/// `PlatonButtonStyle`: no shared padding stacks onto it.
private struct WkActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .bold))
            .tracking(-0.16)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(configuration.isPressed ? PlatonColor.linkSoft2 : PlatonColor.linkSoft)
            .foregroundStyle(PlatonColor.accent)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(PlatonColor.glassLine, lineWidth: 1)
            )
    }
}

/// One expanded-day action button (W-08): 26pt link-bg
/// circle icon, left-aligned label, 15pt trailing chevron at
/// 0.75 opacity. Icon glyphs are the SF equivalents of the
/// reference SVGs (plus / play / check, device-only shapes).
private struct WkActionButton: View {
    var label: String
    var systemImage: String
    var imageSize: CGFloat = 13
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(PlatonGradient.primaryButton)
                        .frame(width: 26, height: 26)
                    Image(systemName: systemImage)
                        .font(.system(size: imageSize, weight: .bold))
                        .foregroundStyle(PlatonColor.buttonInk)
                }
                Text(label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .opacity(0.75)
            }
        }
        .buttonStyle(WkActionButtonStyle())
    }
}

/// One `.wk-opt` menu row (W-07): full width, surface bg,
/// transparent border (invisible by definition — no stroke
/// drawn), radius 18, padding 14/16, min-height 56, title
/// 16/700 + description 14/500 muted, muted icon, danger
/// title on the destructive row. Icon sizes follow the
/// reference 21px `.ric` (SF equivalents, device-only).
private struct WkOptRow: View {
    var title: String
    var description: String
    var icon: String
    var isDanger: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(-0.16)
                        .foregroundStyle(isDanger ? PlatonColor.danger : PlatonColor.text)
                    Text(description)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: icon)
                    .font(.system(size: 21))
                    .foregroundStyle(PlatonColor.muted)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }
}

/// Per-day ⋯ menu as a sheet of `.wk-opt` rows (W-07). The
/// shared centered `.pop` dialog does not fit: the reference
/// is a full sheet (`#wk-menu-sheet`) with sheet-top chrome,
/// so the sheet is built per the quoted values and flagged.
/// Descriptions are the reference sheet's own copy. No
/// subtitle line: the reference `#wk-menu-sub` copy is set by
/// JS and no value was quoted — none invented. The back
/// button uses a surface-2 circle (the shared sheet scaffold
/// is decision-gated and out of this worker's scope).
private struct DayMenuSheet: View {
    var plan: WeekDayPlan
    var onReorder: () -> Void
    var onSwap: () -> Void
    var onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                            .frame(width: 36, height: 36)
                            .background(PlatonColor.surfaceSecondary)
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .stroke(PlatonColor.glassLine, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")
                    Text("Workout Options")
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(-0.16)
                        .frame(maxWidth: .infinity, alignment: .center)
                    Spacer()
                        .frame(width: 36)
                }
                WkOptRow(
                    title: "Reorder Workouts",
                    description: "Move workouts to different days.",
                    icon: "arrow.up.arrow.down"
                ) {
                    onReorder()
                    dismiss()
                }
                WkOptRow(
                    title: "Swap Workout",
                    description: "Replace this workout with one from your programs or saved workouts.",
                    icon: "arrow.left.arrow.right"
                ) {
                    onSwap()
                    dismiss()
                }
                WkOptRow(
                    title: "Delete Workout",
                    description: "Remove this workout and make it a rest day.",
                    icon: "trash",
                    isDanger: true
                ) {
                    onDelete()
                    dismiss()
                }
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
    }
}

/// `.meso-strip` container (W-13/W-40): link-soft fill, line
/// border, radius 16, padding 13/15. Content owns the
/// column gap (2) and the 14/700 title + 14/500 guidance
/// type, per the reference rule.
private struct MesoStrip<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(.vertical, 13)
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PlatonColor.linkSoft)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(PlatonColor.line, lineWidth: 1)
            )
    }
}

/// `.meso-suggest` Apply / Dismiss buttons (W-14): 700/14,
/// padding 9/18, min-height 40, radius 99. Apply is
/// link-bg/link-ink, Dismiss is surface-2/muted. Local —
/// never composed with `PlatonButtonStyle`.
private struct WkMesoSuggestButtonStyle: ButtonStyle {
    var isApply: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.sub, weight: .bold))
            .padding(.vertical, 9)
            .padding(.horizontal, 18)
            .frame(minHeight: 40)
            .background(
                Group {
                    if isApply {
                        PlatonGradient.primaryButton
                    } else {
                        PlatonColor.surfaceSecondary
                    }
                }
            )
            .foregroundStyle(isApply ? PlatonColor.buttonInk : PlatonColor.muted)
            .clipShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

// MARK: - Live-workout local styles (Patch 59, W-31–W-38)

/// Effort colour for a rating, defaulting to Max when unrated
/// (the reference default for effort dots and circles).
private func effortColor(_ effort: Effort?) -> Color {
    switch effort {
    case .easy: return PlatonColor.effortEasy
    case .ideal: return PlatonColor.effortIdeal
    case .max, nil: return PlatonColor.effortMax
    }
}

private enum SugArrowDirection { case up, down }
private enum SetFieldKind { case weight, reps }

private struct LiveBadgeSpec: Identifiable {
    let id = UUID()
    var text: String
    var style: LiveBadgeStyle
    var systemImage: String? = nil
}

private enum LiveBadgeStyle { case range, deload, peak, done, pr }

/// `.lbadge` (W-31): 11/800 0.06em, 4/9 padding, r99, tinted
/// fill + ~50% border. Local — `PlatonChip` is not used (the
/// badge tints and the DONE/PR icon forms have no shared
/// counterpart).
private struct LiveBadge: View {
    var spec: LiveBadgeSpec

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage = spec.systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: spec.style == .pr ? 12 : 11, weight: .bold))
            }
            Text(spec.text)
                .lineLimit(1)
        }
        .font(.system(size: PlatonType.caption, weight: .heavy))
        .tracking(0.66)
        .padding(.vertical, 4)
        .padding(.horizontal, 9)
        .foregroundStyle(foreground)
        .background(fill)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(border, lineWidth: 1))
    }

    private var fill: Color {
        switch spec.style {
        case .range: return PlatonColor.surfaceSecondary
        case .deload: return PlatonColor.aqua.opacity(0.18)
        case .peak: return PlatonColor.effortMax.opacity(0.16)
        case .done: return PlatonColor.volt.opacity(0.18)
        case .pr: return PlatonColor.effortMax.opacity(0.16)
        }
    }

    private var border: Color {
        switch spec.style {
        case .range: return PlatonColor.line
        case .deload: return PlatonColor.aqua.opacity(0.5)
        case .peak: return PlatonColor.effortMax.opacity(0.5)
        case .done: return PlatonColor.volt.opacity(0.45)
        case .pr: return PlatonColor.effortMax.opacity(0.5)
        }
    }

    private var foreground: Color {
        switch spec.style {
        case .range: return PlatonColor.muted
        case .deload: return PlatonColor.aqua
        case .peak: return PlatonColor.effortMax
        case .done: return PlatonColor.volt
        case .pr: return PlatonColor.effortMax
        }
    }
}

/// The reference `.live-badges` row wraps (`flex-wrap`, gap 7).
/// A small `Layout` keeps the wrap behaviour without a custom
/// measuring pass per badge.
private struct BadgeFlow: Layout {
    var spacing: CGFloat = 7
    var rowSpacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var width: CGFloat = 0
        var height: CGFloat = 0
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var isFirstInRow = true
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !isFirstInRow, rowWidth + spacing + size.width > maxWidth {
                width = max(width, rowWidth)
                height += rowHeight + rowSpacing
                rowWidth = 0
                rowHeight = 0
                isFirstInRow = true
            }
            if !isFirstInRow { rowWidth += spacing }
            rowWidth += size.width
            rowHeight = max(rowHeight, size.height)
            isFirstInRow = false
        }
        width = max(width, rowWidth)
        height += rowHeight
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        var isFirstInRow = true
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !isFirstInRow, x + spacing + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + rowSpacing
                rowHeight = 0
                isFirstInRow = true
            }
            if !isFirstInRow { x += spacing }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width
            rowHeight = max(rowHeight, size.height)
            isFirstInRow = false
        }
    }
}

private enum LiveFootState { case normal, running, finished }

/// `.live-foot` buttons (W-39): DISTINCT local style — never
/// composed with `PlatonButtonStyle`, so the shared 52pt/700
/// never stacks onto the foot geometry. Pressed state uses
/// the surface-3 fill.
private struct LiveFootButtonStyle: ButtonStyle {
    var state: LiveFootState

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .semibold))
            .monospacedDigit()
            .padding(.vertical, 14)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(configuration.isPressed ? PlatonColor.surface3 : PlatonColor.surfaceSecondary)
            .foregroundStyle(foreground)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
    }

    private var foreground: Color {
        switch state {
        case .normal: return PlatonColor.text
        case .running: return PlatonColor.linkLight
        case .finished: return PlatonColor.volt
        }
    }

    private var border: Color {
        switch state {
        case .normal: return PlatonColor.line
        case .running: return PlatonColor.accent
        case .finished: return PlatonColor.volt.opacity(0.55)
        }
    }
}

/// `.live-menu` action rows (W-32): 16/600, 12/14 padding,
/// r11, 46pt min-height, danger variant, surface-2 while
/// pressed.
private struct LiveMenuButton: View {
    var title: String
    var isDanger: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(isDanger ? PlatonColor.danger : PlatonColor.text)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
        }
        .buttonStyle(LiveMenuButtonStyle())
    }
}

private struct LiveMenuButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? PlatonColor.surfaceSecondary : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 11))
    }
}

/// `.st-opt` rows (W-35): r16, padding 12, `.sel` st-work 14%
/// fill, 46×46 r13 badges, link check at 13pt top offset.
private struct StPopOptionRow: View {
    var type: SetType
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(badgeFill)
                    if type == .working {
                        Circle().fill(Color.white).frame(width: 11, height: 11)
                    } else {
                        Text(badgeLetter)
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .foregroundStyle(badgeColor)
                    }
                }
                .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(-0.16)
                    Text(desc)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(2)
                }
                Spacer()
                Image(systemName: "checkmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(PlatonColor.accent)
                    .opacity(isSelected ? 1 : 0)
                    .padding(.top, 13)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? PlatonColor.stWork.opacity(0.14) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(StPopRowButtonStyle())
    }

    private var name: String {
        switch type {
        case .working: return "Working Set"
        case .warmup: return "Warmup"
        case .drop: return "Drop Set"
        case .deload: return "Light / Deload Set"
        }
    }

    private var desc: String {
        switch type {
        case .working: return "Your standard tracked set. Counts toward overall volume and progress."
        case .warmup: return "Lighter prep set. Doesn't count toward working volume."
        case .drop: return "Reduced weight right after a working set with no rest in between."
        case .deload: return "Lighter sets for recovery that don't count toward your exercise progress."
        }
    }

    private var badgeLetter: String {
        switch type {
        case .working: return ""
        case .warmup: return "W"
        case .drop: return "D"
        case .deload: return "L"
        }
    }

    private var badgeFill: Color {
        switch type {
        case .working: return PlatonColor.stWorkSolid
        case .warmup: return PlatonColor.stWarm.opacity(0.16)
        case .drop: return PlatonColor.stDrop.opacity(0.16)
        case .deload: return PlatonColor.stLight.opacity(0.16)
        }
    }

    private var badgeColor: Color {
        switch type {
        case .working: return PlatonColor.text
        case .warmup: return PlatonColor.stWarm
        case .drop: return PlatonColor.stDrop
        case .deload: return PlatonColor.stLight
        }
    }
}

private struct StPopRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? PlatonColor.surfaceSecondary : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// `.eff-opt` rows (W-36): 60pt min-height, r14, 13/15
/// padding, 1.5px transparent border, 28×28 dot, 17% tint
/// fill + 40–45% tint border; `.sel` adds the inset 1.5px
/// text-coloured ring (rendered as a stroke border) and the
/// visible check.
private struct EffOptRow: View {
    var effort: Effort
    var isSelected: Bool
    var action: () -> Void

    private var tint: Color { effortColor(effort) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Circle().fill(tint).frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(effort.label.uppercased())
                        .font(.system(size: PlatonType.body, weight: .heavy))
                        .tracking(0.64)
                    Text(desc)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                Image(systemName: "checkmark")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(PlatonColor.text)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.vertical, 13)
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(tint.opacity(0.17))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(borderOpacity), lineWidth: 1.5))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(PlatonColor.text, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var borderOpacity: Double {
        effort == .easy ? 0.40 : 0.45
    }

    private var desc: String {
        switch effort {
        case .easy: return "Could have done 3+ more reps"
        case .ideal: return "Could have done 1–3 more reps"
        case .max: return "No more reps with good form"
        }
    }
}

// MARK: - Library / detail / Add Activity local views (Patch 59, W-20–W-26, W-45)

/// `.lib-chip` (W-20): 14/600, 9/15 padding, r99, 40pt
/// min-height, line border, surface fill, muted text;
/// selected = link-soft + glass-line + link-light. Local —
/// `PlatonChip` is the 11/700 uppercase badge form and does
/// not match.
private struct LibChip: View {
    var title: String
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: PlatonType.sub, weight: .semibold))
                .padding(.vertical, 9)
                .padding(.horizontal, 15)
                .frame(minHeight: 40)
                .background(isSelected ? PlatonColor.linkSoft : PlatonColor.surface)
                .foregroundStyle(isSelected ? PlatonColor.linkLight : PlatonColor.muted)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(isSelected ? PlatonColor.glassLine : PlatonColor.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// `.exrow` (W-20/W-26): surface fill, transparent border,
/// r24, 9/16 padding, 80pt min-height (76pt for swap rows);
/// 60×60 thumbnail; `.exn` 600/16; `.exs` muted 14/500
/// tabular = first primary muscle · equipment; `.lib-sel`
/// link-soft fill when selected; faint 16pt chevron on
/// library rows; `.swap-reason` link 12/700 line on swap
/// rows. Local — no shared card row carries this shape.
private struct ExRowView: View {
    var entry: ExerciseEntry
    var minHeight: CGFloat = 80
    var swapReason: String? = nil
    var isSelected: Bool = false
    var showChevron: Bool = false

    var body: some View {
        HStack(spacing: 13) {
            ExerciseThumbnailView(exerciseId: entry.id, size: 60)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.name)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .tracking(-0.16)
                Text("\(entry.primaryMuscles.first ?? entry.group) · \(entry.equipment)")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 2)
                if let swapReason {
                    Text(swapReason)
                        .font(.system(size: PlatonType.footnote, weight: .bold))
                        .foregroundStyle(PlatonColor.accent)
                        .padding(.top, 3)
                }
            }
            Spacer()
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PlatonColor.faint)
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .background(isSelected ? PlatonColor.linkSoft : PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }
}

/// `.exseg` (W-23): 48pt buttons, surface-solid active +
/// shadow, 14/600 labels. DISTINCT local control —
/// `PlatonSegmentControl` is the 36pt `.seg` variant and does
/// NOT match, so it is not used here. The container geometry
/// (surface-2 pill, r14, 4pt inset, button r11, shadow) is
/// unquoted in the reference values and is assumed — flagged
/// in the fix log.
private struct ExSegControl: View {
    @Binding var showHistory: Bool

    var body: some View {
        HStack(spacing: 4) {
            exSegButton(title: "Form Guide", isSelected: !showHistory) { showHistory = false }
            exSegButton(title: "History", isSelected: showHistory) { showHistory = true }
        }
        .padding(4)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func exSegButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: PlatonType.sub, weight: .semibold))
            .foregroundStyle(isSelected ? PlatonColor.text : PlatonColor.muted)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isSelected ? PlatonColor.surfaceSolid : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .shadow(color: isSelected ? .black.opacity(0.18) : .clear, radius: 6, x: 0, y: 2)
            .buttonStyle(.plain)
    }
}

/// `.vidfacade` (W-22): 16/9, r20, 1px line border, radial
/// gradient (surface-2 → surface-solid → bg, centred 20%/0%);
/// `.vmeta` top 13 / sides 15 (`.vt` 700/16 −0.01em,
/// `.vc` muted 14/500); `.vplay` 66×46 r13 #ff0033 +
/// shadow; `.vopen` pill (black 72% / white 14/600, 9/13,
/// r99). No-video variant: the quoted centred copy, no play
/// button. The gradient radii, play glyph size (24), and pill
/// offset (12) are unquoted — assumed, flagged. The
/// unverified-video state has no reference counterpart and
/// keeps its existing card (see the detail view).
private struct VideoFacadeView: View {
    var entry: ExerciseEntry
    var url: URL?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let url { openURL(url) }
        } label: {
            ZStack {
                RadialGradient(
                    colors: [PlatonColor.surfaceSecondary, PlatonColor.surfaceSolid, PlatonColor.bg],
                    center: UnitPoint(x: 0.2, y: 0),
                    startRadius: 10,
                    endRadius: 280
                )
                if url != nil {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.name) — Form Tutorial")
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .tracking(-0.16)
                        Text("YouTube")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 13)
                    .padding(.horizontal, 15)
                    ZStack {
                        RoundedRectangle(cornerRadius: 13)
                            .fill(Color(red: 1, green: 0, blue: 0.2))
                            .frame(width: 66, height: 46)
                            .shadow(color: .black.opacity(0.45), radius: 26, x: 0, y: 10)
                        Image(systemName: "play.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.white)
                    }
                    Text("Open in YouTube")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.vertical, 9)
                        .padding(.horizontal, 13)
                        .background(Color.black.opacity(0.72))
                        .clipShape(Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(12)
                } else {
                    VStack(spacing: 4) {
                        Text("\(entry.name) — Form Guide")
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .tracking(-0.16)
                        Text("No video tutorial for this one yet — the written guide below covers the setup and form.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(PlatonColor.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(url == nil)
    }
}

/// `.wk-type` / `.wk-kinds` cells (W-45): surface fill,
/// transparent border, r18, 600/16, 15/12 padding, 52pt
/// min-height; selected = glass-line + link-soft +
/// link-light. The compact (kinds-group) variant is 14/600
/// with 12/6 padding. Local — no shared grid-cell component
/// matches.
private struct WkKindCell: View {
    var title: String
    var isSelected: Bool
    var compact: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? PlatonType.sub : PlatonType.body, weight: .semibold))
                .foregroundStyle(isSelected ? PlatonColor.linkLight : PlatonColor.text)
                .padding(.vertical, compact ? 12 : 15)
                .padding(.horizontal, compact ? 6 : 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(isSelected ? PlatonColor.linkSoft : PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(isSelected ? PlatonColor.glassLine : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct HistRowData {
    var set: LoggedSet
    var badge: String
    var typeLabel: String?
    var isMuted: Bool
    var isPR: Bool

    /// `.setn-badge` tint per set type (W-24). The working
    /// badge tint is unquoted beyond "18% tints" — flagged.
    var badgeColor: Color {
        switch set.type {
        case .working: return PlatonColor.stWork
        case .warmup: return PlatonColor.stWarm
        case .drop: return PlatonColor.stDrop
        case .deload: return PlatonColor.stLight
        }
    }
}
