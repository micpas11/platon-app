import SwiftUI
import SwiftData
import UIKit

// MARK: - Week schedule (in-memory state)
//
// NOTE: the data contract defines no schedule model, so the week plan
// is in-memory state in this view (it resets on relaunch). A future
// schedule model can persist it without changing the day UI.

private struct WeekDayPlan: Identifiable {
    let id = UUID()
    var date: Date
    var workoutName: String
    var isRest: Bool
}

struct WorkoutView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]

    @State private var weekPlans: [WeekDayPlan] = []
    @State private var builtWeekStart: Date?
    @State private var expandedDay: Date?
    @State private var showAddActivity = false
    @State private var addActivityDay: Date = Date()
    @State private var showLiveWorkout = false
    @State private var liveWorkoutName = ""
    @State private var liveWorkoutDate: Date = Date()
    @State private var liveSessionToReview: WorkoutSession?
    @State private var showLibrary = false
    @State private var showReorder = false
    @State private var swapDay: WeekDayPlan?
    @State private var showMesocycleSettings = false

    private var profile: Profile? { profiles.first }

    private var weekStart: Date {
        Calendar.current.startOfWeek(for: Date(), weekStart: profile?.weekStart ?? .monday)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    if profile?.mesocycleEnabled == true, let profile {
                        mesocycleBlock(profile: profile)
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
            .onAppear {
                buildWeekIfNeeded()
                // Collapsed by default whenever the tab is opened.
                expandedDay = nil
            }
            .sheet(isPresented: $showAddActivity) {
                AddActivityView(date: addActivityDay)
            }
            .fullScreenCover(isPresented: $showLiveWorkout) {
                LiveWorkoutView(workoutName: liveWorkoutName, date: liveWorkoutDate, existingSession: nil, profile: profile)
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
        }
    }

    private func buildWeekIfNeeded() {
        // Rebuild when the week rolls over or the week-start
        // preference changes; otherwise the schedule goes stale
        // (the view stays alive across tab switches). Rebuilding
        // also resets the week's reorder/swap/delete edits, which
        // is correct for a new week.
        guard weekPlans.isEmpty || builtWeekStart != weekStart else { return }
        builtWeekStart = weekStart
        let calendar = Calendar.current
        weekPlans = (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: weekStart) else { return nil }
            let session = sessions.first { $0.date.isSameDay(as: date) }
            return WeekDayPlan(date: date, workoutName: session?.workoutName ?? "", isRest: session == nil && calendar.component(.weekday, from: date) == 1)
        }
    }

    // MARK: - Day rows: expanded days show status + actions only, never the exercise list.

    private func dayRow(_ plan: WeekDayPlan) -> some View {
        let isExpanded = expandedDay?.isSameDay(as: plan.date) ?? false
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
                            if let index = weekPlans.firstIndex(where: { $0.id == plan.id }) {
                                // Clearing the scheduled name only: a
                                // recorded session is history and is
                                // never deleted from here. The day
                                // stays non-rest when a session exists,
                                // so it still reads as completed
                                // instead of "Rest day + Completed".
                                let hasSession = sessions.contains { $0.date.isSameDay(as: plan.date) }
                                weekPlans[index].workoutName = ""
                                weekPlans[index].isRest = !hasSession
                            }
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
                        Button("Review") {
                            liveSessionToReview = session
                        }
                        .platonPrimary()
                    } else if plan.isRest {
                        // Rest day: exactly Add workout + Add activity.
                        Button("Add workout") {
                            liveWorkoutName = "Workout"
                            liveWorkoutDate = plan.date
                            showLiveWorkout = true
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
                        Button("Open workout") {
                            liveWorkoutName = plan.workoutName.isEmpty ? "Workout" : plan.workoutName
                            liveWorkoutDate = plan.date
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
                    weekPlans[index].workoutName = newName
                    weekPlans[index].isRest = false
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
                    Text("\(mesocyclePhaseLabel(startDate: start, today: Date(), hardWeeks: profile.mesocycleHardWeeks))")
                        .font(.system(size: PlatonType.body))
                    Text("Hard weeks: \(profile.mesocycleHardWeeks) · Deload at \(Int(profile.mesocycleDeloadWeightPct * 100))% weight, \(Int(profile.mesocycleDeloadRepsPct * 100))% reps, \(Int(profile.mesocycleDeloadSetsPct * 100))% sets")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                } else {
                    Text("No mesocycle started. Set a start date in Settings to see the current phase here.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                FatigueCheckInView(profile: profile)
            }
        }
        .sheet(isPresented: $showMesocycleSettings) {
            MesocycleSettingsSheet(profile: profile)
        }
    }
}

// MARK: - Mesocycle phase label (Logic's CyclePhase enum)

func mesocyclePhaseLabel(startDate: Date, today: Date, hardWeeks: Int) -> String {
    switch phase(startDate: startDate, today: today, hardWeeks: hardWeeks) {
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
    @State private var assignments: [(name: String, isRest: Bool)] = []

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
                            }
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .primaryAction) { EditButton() }
                }
                .navigationTitle("Reorder days")
                .navigationBarTitleDisplayMode(.inline)
                .onAppear {
                    assignments = plans.map { ($0.workoutName, $0.isRest) }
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
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}

private struct FatigueCheckInView: View {
    var profile: Profile
    @State private var fatigue = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Fatigue check-in")
                .font(.system(size: PlatonType.sub, weight: .semibold))
            Stepper("Fatigue: \(fatigue) / 5", value: $fatigue, in: 1...5)
                .font(.system(size: PlatonType.sub))
            if fatigue >= 4 {
                Text("High fatigue: consider extending the deload or bringing it forward.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
        }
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
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Mesocycle")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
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
                            .disabled(kind == .otherCardio && customText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Add activity")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }

    private func save() {
        let log = ActivityLog(
            date: date, kind: kind,
            customText: customText.isEmpty ? nil : customText,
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

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]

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
    @State private var notesHistoryExercise: LoggedExercise?
    @State private var swapExerciseIndex: Int?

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
            .filter { $0.type == .working || $0.type == .drop }
            .reduce(0) { $0 + $1.weight * Double($1.reps) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    header
                    if let profile, profile.mesocycleEnabled {
                        mesocycleGuidance(profile: profile)
                    }
                    restRow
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
            .navigationTitle(workoutName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish") { finish() }
                        .disabled(didFinish)
                }
            }
            .onAppear {
                if exercises.isEmpty {
                    exercises = existingSession?.exercises ?? []
                    // The timer starts when the view opens. (It used
                    // to start at the reviewed session's own date, so
                    // re-finishing a review recorded a duration of
                    // days instead of minutes.)
                    startTime = Date()
                }
            }
            .sheet(isPresented: $showAddExercise) {
                AddExerciseSheet { entry in
                    exercises.append(LoggedExercise(
                        exerciseId: entry.id, exerciseName: entry.name,
                        sets: [LoggedSet(), LoggedSet(), LoggedSet()]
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
                    rows: optimizationRows()
                ) { _, _ in }
                .onDisappear {
                    // After Quick Optimizations, back to the schedule.
                    dismiss()
                }
            }
        }
    }

    private var header: some View {
        HStack {
            Text("\(completedSets) / \(totalSets) sets")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            Spacer()
            Text("Started \(startTime, style: .time)")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
        }
    }

    private func mesocycleGuidance(profile: Profile) -> some View {
        let currentPhase = profile.mesocycleStartDate.map {
            phase(startDate: $0, today: date, hardWeeks: profile.mesocycleHardWeeks)
        }
        let phaseText = currentPhase.map { _ in mesocyclePhaseLabel(startDate: profile.mesocycleStartDate ?? Date(), today: date, hardWeeks: profile.mesocycleHardWeeks) } ?? "Not started"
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
                    if let best = exercises.flatMap(\.sets)
                        .filter({ $0.type == .working || $0.type == .drop })
                        .max(by: { estimated1RM(weight: $0.weight, reps: $0.reps) < estimated1RM(weight: $1.weight, reps: $1.reps) }) {
                        Text("Estimated 1RM: \(estimated1RM(weight: best.weight, reps: best.reps).cleanNumber) lb")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                    }
                }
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
            }
            Button(restRemaining == nil ? "Start rest" : "Stop") {
                if restRemaining == nil {
                    restRemaining = restSeconds
                    // Generation guard: a previous countdown task
                    // still inside its 1s sleep must not keep
                    // decrementing the new countdown (double speed).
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
                        }
                    }
                } else {
                    restGeneration += 1
                    restRemaining = nil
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
                }

                if let entry = libraryEntry {
                    TargetMusclesView(entry: entry)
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
        let previousSet = setIndex < previous.count ? previous[setIndex] : nil
        let previousBest1RM = previous
            .filter { $0.type == .working || $0.type == .drop }
            .map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
        let current1RM = estimated1RM(weight: set.weight, reps: set.reps)
        let isOverload = set.weight > 0 && set.reps > 0 && current1RM > previousBest1RM && previousBest1RM > 0

        return HStack(spacing: 6) {
            // Tappable set-number badge opens the Set Type picker.
            SetTypeBadgeButton(setNumber: setIndex + 1, set: set) { newType in
                exercises[exerciseIndex].sets[setIndex].type = newType
            }
            TextField("lbs", value: Binding(
                get: { exercises[exerciseIndex].sets[setIndex].weight },
                set: { exercises[exerciseIndex].sets[setIndex].weight = $0 }
            ), format: .number)
            .keyboardType(.decimalPad)
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: .infinity)
            TextField("reps", value: Binding(
                get: { exercises[exerciseIndex].sets[setIndex].reps },
                set: { exercises[exerciseIndex].sets[setIndex].reps = $0 }
            ), format: .number)
            .keyboardType(.numberPad)
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: .infinity)
            Text(previousSet.map { "\($0.weight.cleanNumber) × \($0.reps)" } ?? "—")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
                .frame(width: 74, alignment: .leading)
            if isOverload {
                Text("↑").foregroundStyle(.green).font(.system(size: PlatonType.body, weight: .bold))
            }
            Button {
                exercises[exerciseIndex].sets[setIndex].isComplete.toggle()
            } label: {
                Image(systemName: set.isComplete ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(set.isComplete ? PlatonColor.accent : .secondary)
            }
            .buttonStyle(.plain)
            EffortPickerButton(effort: set.effort) { newEffort in
                exercises[exerciseIndex].sets[setIndex].effort = newEffort
            }
            if let effort = set.effort {
                PlatonChip(text: effort.label, color: effortChipColor(effort))
            }
            Button(role: .destructive) {
                exercises[exerciseIndex].sets.remove(at: setIndex)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .disabled(exercises[exerciseIndex].sets.count <= 1) // Last set is protected.
        }
        .font(.system(size: PlatonType.body))
    }

    /// Effort chip colors follow the prototype: Easy teal,
    /// Ideal yellow, Max salmon.
    private func effortChipColor(_ effort: Effort) -> Color {
        switch effort {
        case .easy: return .teal
        case .ideal: return .yellow
        case .max: return Color(red: 0.94, green: 0.55, blue: 0.48)
        }
    }

    private func previousSets(for exercise: LoggedExercise) -> [LoggedSet] {
        for session in sessions where session.id != existingSession?.id {
            if let match = session.exercises.first(where: { $0.exerciseId == exercise.exerciseId }) {
                return match.sets
            }
        }
        return []
    }

    private func optimizationRows() -> [OptimizationRow] {
        exercises.map { exercise in
            let previous = previousSets(for: exercise)
            let suggestion: String
            if let last = previous.last, let current = exercise.sets.last, current.reps > last.reps {
                suggestion = "Last time: \(last.weight.cleanNumber) lb × \(last.reps). Consider \(current.weight.cleanNumber) lb next time."
            } else {
                suggestion = "Keep the current weight and aim for one more rep in the top set."
            }
            return OptimizationRow(exerciseId: exercise.exerciseId, exerciseName: exercise.exerciseName, suggestion: suggestion)
        }
    }

    private func finish() {
        // Finishing twice must not insert the session twice: the
        // wrap-up sheet sits on top of this still-open view.
        guard !didFinish else { return }
        didFinish = true
        // A review keeps its recorded duration; a new session gets
        // the minutes since this view opened.
        let duration = existingSession?.durationMinutes ?? Int(Date().timeIntervalSince(startTime) / 60)
        let priorSameName = sessions.filter { $0.workoutName == workoutName && $0.id != existingSession?.id }

        // PRs: estimated 1RM beating every previous best for that
        // exercise, working + drop sets only (warmup and deload
        // sets never set records).
        var prs: [String] = []
        var comparisons: [(exerciseName: String, summary: String)] = []
        for exercise in exercises {
            let previous = previousSets(for: exercise)
            let previousWorking = previous.filter { $0.type == .working || $0.type == .drop }
            let currentWorking = exercise.sets.filter { $0.type == .working || $0.type == .drop }
            let previousBest = previousWorking.map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
            let currentBest = currentWorking.map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
            if previousBest > 0 && currentBest > previousBest {
                prs.append("\(exercise.exerciseName): estimated 1RM \(currentBest.cleanNumber) lb")
            }
            if let last = previousWorking.last, let current = currentWorking.last {
                comparisons.append((exercise.exerciseName, "Last time \(last.weight.cleanNumber) lb × \(last.reps). This time \(current.weight.cleanNumber) lb × \(current.reps)."))
            }
        }

        if let existingSession {
            existingSession.exercises = exercises
            existingSession.durationMinutes = duration
        } else {
            let session = WorkoutSession(
                date: date, workoutName: workoutName,
                durationMinutes: duration, exercises: exercises
            )
            modelContext.insert(session)
        }
        try? modelContext.save()

        let count = priorSameName.count + 1
        // The trend includes the session just finished. The @Query
        // snapshot above predates this save, so the current point
        // is appended explicitly with its fresh volume (for a
        // review, the stored session still holds the old sets).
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

/// Effort popup: Easy / Ideal / Max.
private struct EffortPickerButton: View {
    var effort: Effort?
    var onPick: (Effort?) -> Void
    @State private var showPicker = false

    var body: some View {
        Button("Effort") { showPicker = true }
            .font(.system(size: PlatonType.caption))
            .confirmationDialog("Effort", isPresented: $showPicker) {
                Button("Easy") { onPick(.easy) }
                Button("Ideal") { onPick(.ideal) }
                Button("Max") { onPick(.max) }
                Button("Clear", role: .destructive) { onPick(nil) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Easy: could have done 3+ more reps. Ideal: could have done 1–3 more reps. Max: no more reps with good form.")
            }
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
/// The same outline is used for front and back; highlighting lands
/// only on the correct figure for each muscle.
struct HumanSilhouette: Shape {
    var isBack: Bool

    func path(in rect: CGRect) -> Path {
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
}

/// A muscle region: where its highlight sits, on which figure.
private struct MuscleRegion {
    var figure: FigureSide
    var x: CGFloat // 0...1
    var y: CGFloat // 0...1
    var width: CGFloat
    var height: CGFloat

    enum FigureSide { case front, back }
}

private func region(for muscle: String) -> MuscleRegion? {
    let name = muscle.lowercased()
    if name.contains("chest") || name.contains("pector") {
        return MuscleRegion(figure: .front, x: 0.34, y: 0.20, width: 0.32, height: 0.12)
    }
    if name.contains("lat") || name.contains("back") || name.contains("trap") || name.contains("rhomb") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.20, width: 0.32, height: 0.22)
    }
    if name.contains("shoulder") || name.contains("delt") {
        return MuscleRegion(figure: .front, x: 0.28, y: 0.16, width: 0.44, height: 0.08)
    }
    if name.contains("bicep") {
        return MuscleRegion(figure: .front, x: 0.16, y: 0.24, width: 0.12, height: 0.14)
    }
    if name.contains("tricep") {
        return MuscleRegion(figure: .back, x: 0.72, y: 0.24, width: 0.12, height: 0.14)
    }
    if name.contains("ab") || name.contains("core") || name.contains("obliq") {
        return MuscleRegion(figure: .front, x: 0.36, y: 0.36, width: 0.28, height: 0.16)
    }
    if name.contains("quad") {
        return MuscleRegion(figure: .front, x: 0.34, y: 0.56, width: 0.32, height: 0.20)
    }
    if name.contains("hamstring") || name.contains("glute") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.48, width: 0.32, height: 0.14)
    }
    if name.contains("calf") || name.contains("calves") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.76, width: 0.32, height: 0.16)
    }
    if name.contains("forearm") {
        return MuscleRegion(figure: .front, x: 0.16, y: 0.40, width: 0.12, height: 0.10)
    }
    return nil
}

struct TargetMusclesView: View {
    var entry: ExerciseEntry

    /// Weighted share: primary muscles count double, so the
    /// "% of the work" split reflects primary vs secondary.
    private var shares: [(name: String, isPrimary: Bool, percent: Int)] {
        let primary = entry.primaryMuscles
        let secondary = entry.secondaryMuscles
        let totalWeight = Double(primary.count * 2 + secondary.count)
        guard totalWeight > 0 else { return [] }
        var rows: [(String, Bool, Int)] = []
        rows += primary.map { ($0, true, Int((2.0 / totalWeight * 100).rounded())) }
        rows += secondary.map { ($0, false, Int((1.0 / totalWeight * 100).rounded())) }
        return rows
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
                    PlatonChip(text: row.isPrimary ? "PRIMARY" : "SECONDARY", color: row.isPrimary ? PlatonColor.accent : .gray)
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
/// Falls back to a gold icon placeholder when there is no thumbnail.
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

    private var history: [(date: Date, logged: LoggedExercise)] {
        sessions.flatMap { session in
            session.exercises
                .filter { $0.exerciseId == entry.id }
                .map { (date: session.date, logged: $0) }
        }
    }

    var body: some View {
        PlatonSheet {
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
                            if let repRange = entry.repRange {
                                Text("Suggested rep range: \(repRange)")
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
        }
    }
}
