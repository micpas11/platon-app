import SwiftUI
import SwiftData

// MARK: - Program setup wizard
//
// First-run program setup, following the reference flow: availability
// -> days per week -> muscle priority -> upper/lower emphasis ->
// workout type -> split -> gym/equipment -> injuries -> summary.
// Finishing saves a TrainingProgram (active when "Start This
// Program", library-only when "Save to Library"). The summary shows
// the generated days and every assumption the generator made.

struct ProgramSetupWizardView: View {
    var onFinished: (TrainingProgram) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    private enum Step: Int, CaseIterable {
        case availability, daysPerWeek, prioritize, emphasis, workoutType, split, gym, equipment, injuries, summary
    }

    @State private var answers = ProgramAnswers()
    @State private var stepIndex = 0
    @State private var splitId = ""
    @State private var injuryAnswer: Bool?
    @State private var generation: ProgramGeneration?
    @State private var programName = ""

    private var steps: [Step] {
        var list: [Step] = [.availability, .daysPerWeek, .prioritize, .emphasis, .workoutType, .split, .gym]
        if answers.gymType == .custom { list.append(.equipment) }
        list.append(.injuries)
        list.append(.summary)
        return list
    }

    private var step: Step { steps[min(stepIndex, steps.count - 1)] }

    private var canContinue: Bool {
        switch step {
        case .availability:
            return answers.availableWeekdays.count >= 2
        case .daysPerWeek:
            return answers.daysPerWeek >= 2 && answers.daysPerWeek <= answers.availableWeekdays.count
        case .split:
            return !splitId.isEmpty
        case .equipment:
            // Custom with nothing checked would generate a
            // barbell program via the relaxed fallback: require
            // at least one item, mirroring the injuries step.
            return !answers.customEquipmentTags.isEmpty
        case .injuries:
            // "Yes" with no part selected is not an answer: it must
            // never silently become "No" at generation time.
            guard let injuryAnswer else { return false }
            return injuryAnswer == false || !answers.injuries.isEmpty
        default:
            return true
        }
    }

    private var splitChoices: [SplitOption] {
        splitOptions(daysPerWeek: answers.daysPerWeek, workoutType: answers.workoutType)
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text(stepTitle)
                            .font(.system(size: PlatonType.title2, weight: .semibold))
                        Text(stepSubtitle)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)

                        switch step {
                        case .availability: availabilityStep
                        case .daysPerWeek: daysStep
                        case .prioritize: prioritizeStep
                        case .emphasis: emphasisStep
                        case .workoutType: workoutTypeStep
                        case .split: splitStep
                        case .gym: gymStep
                        case .equipment: equipmentStep
                        case .injuries: injuriesStep
                        case .summary: summaryStep
                        }

                        HStack(spacing: PlatonLayout.gap) {
                            if stepIndex > 0 {
                                Button("Back") { stepIndex -= 1 }
                                    .buttonStyle(PlatonButtonStyle(isPrimary: false))
                            }
                            if step != .summary {
                                Button("Continue") { advance() }
                                    .buttonStyle(PlatonButtonStyle(isPrimary: true))
                                    .disabled(!canContinue)
                            }
                        }
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .navigationTitle("Create a program")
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

    private var stepTitle: String {
        switch step {
        case .availability: return "Which days are you available?"
        case .daysPerWeek: return "How many days per week?"
        case .prioritize: return "Which muscle group do you want to prioritize?"
        case .emphasis: return "What's most important to you?"
        case .workoutType: return "What kind of workouts do you prefer?"
        case .split: return "Choose your workout split"
        case .gym: return "What gym will you train at?"
        case .equipment: return "Which equipment do you have access to?"
        case .injuries: return "Do you have any injuries?"
        case .summary: return "Your program"
        }
    }

    private var stepSubtitle: String {
        switch step {
        case .availability: return "Pick at least 2 days. Your training days come from this list."
        case .daysPerWeek: return "Between 2 and 6 days, up to your available days."
        case .prioritize: return "That muscle group is ordered first in each workout."
        case .emphasis: return "This shifts how many exercises upper- and lower-body days get."
        case .workoutType: return "Full body means every workout trains the whole body; targeted splits focus each day."
        case .split: return "The recommended split is picked for your days and preferences."
        case .gym: return "Exercises are filtered to what you can actually do there."
        case .equipment: return "Check everything you can use."
        case .injuries: return "Injured areas are left out of the generated workouts. You can re-add exercises by hand later."
        case .summary: return "Review the plan, rename it if you like, then start it or save it for later."
        }
    }

    private func advance() {
        if step == .daysPerWeek || step == .workoutType {
            // The split list depends on these answers: reselect the
            // recommended split for the new list.
            splitId = ""
        }
        if step == .injuries {
            // Defence in depth with canContinue: never generate
            // from "Yes" with no part selected.
            guard injuryAnswer == false || !answers.injuries.isEmpty else { return }
            generate()
        }
        stepIndex = min(stepIndex + 1, steps.count - 1)
    }

    private func generate() {
        guard injuryAnswer == false || !answers.injuries.isEmpty else { return }
        var copy = answers
        copy.splitId = splitId
        copy.injuries = injuryAnswer == true ? answers.injuries : []
        guard let split = splitChoices.first(where: { $0.id == splitId }) ?? splitChoices.first else { return }
        let result = generateProgram(answers: copy, entries: ExerciseLibrary.loadAll(), split: split)
        generation = result
        programName = result.name
    }

    // MARK: Steps

    private var availabilityStep: some View {
        VStack(spacing: 8) {
            ForEach(mondayFirstWeekdays, id: \.0) { weekday, label in
                Toggle(label, isOn: Binding(
                    get: { answers.availableWeekdays.contains(weekday) },
                    set: { isOn in
                        if isOn { answers.availableWeekdays.insert(weekday) }
                        else { answers.availableWeekdays.remove(weekday) }
                        answers.daysPerWeek = min(answers.daysPerWeek, max(2, answers.availableWeekdays.count))
                    }
                ))
            }
        }
    }

    private var mondayFirstWeekdays: [(Int, String)] {
        [(2, "Monday"), (3, "Tuesday"), (4, "Wednesday"), (5, "Thursday"), (6, "Friday"), (7, "Saturday"), (1, "Sunday")]
    }

    private var daysStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper("\(answers.daysPerWeek) days per week", value: $answers.daysPerWeek, in: 2...min(6, max(2, answers.availableWeekdays.count)))
            Text("You picked \(answers.availableWeekdays.count) available days.")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
        }
    }

    private func optionButton<Selection: Equatable>(label: String, value: Selection, selection: Binding<Selection>, badge: String? = nil) -> some View {
        Button {
            selection.wrappedValue = value
        } label: {
            HStack {
                Text(label)
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.system(size: PlatonType.caption, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(PlatonButtonStyle(isPrimary: selection.wrappedValue == value))
    }

    private var prioritizeStep: some View {
        VStack(spacing: 8) {
            ForEach(ProgramPrioritize.allCases, id: \.self) { option in
                optionButton(label: option.label, value: option, selection: $answers.prioritize)
            }
        }
    }

    private var emphasisStep: some View {
        VStack(spacing: 8) {
            ForEach(ProgramEmphasis.allCases, id: \.self) { option in
                optionButton(label: option.label, value: option, selection: $answers.emphasis)
            }
        }
    }

    private var workoutTypeStep: some View {
        VStack(spacing: 8) {
            ForEach(ProgramWorkoutType.allCases, id: \.self) { option in
                optionButton(label: option.label, value: option, selection: $answers.workoutType)
            }
        }
    }

    private var splitStep: some View {
        VStack(spacing: 8) {
            ForEach(splitChoices) { option in
                optionButton(
                    label: option.title, value: option.id, selection: $splitId,
                    badge: option.recommended ? "Recommended" : nil
                )
            }
            if splitId.isEmpty {
                Text("Pick a split to continue.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            // Auto-select only the RECOMMENDED option, on the step
            // container (not a row's onAppear). The choice stays
            // visible — selected styling + Recommended badge — and
            // the user still taps Continue to confirm it. A choice
            // the user already made is never overwritten, and a
            // stale id from a changed days/type answer is reselected.
            if splitChoices.first(where: { $0.id == splitId }) == nil,
               let recommended = splitChoices.first(where: { $0.recommended }) {
                splitId = recommended.id
            }
        }
    }

    private var gymStep: some View {
        VStack(spacing: 8) {
            ForEach(ProgramGymType.allCases, id: \.self) { option in
                optionButton(label: option.label, value: option, selection: $answers.gymType)
            }
        }
    }

    private var equipmentStep: some View {
        VStack(spacing: 8) {
            ForEach(customEquipmentChecklist, id: \.label) { item in
                Toggle(item.label, isOn: Binding(
                    get: { answers.customEquipmentTags.contains(item.tag) },
                    set: { isOn in
                        if isOn { answers.customEquipmentTags.insert(item.tag) }
                        else { answers.customEquipmentTags.remove(item.tag) }
                    }
                ))
            }
            if answers.customEquipmentTags.isEmpty {
                Text("Pick at least one item to continue.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var injuriesStep: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            HStack(spacing: PlatonLayout.gap) {
                Button("No") { injuryAnswer = false; answers.injuries = [] }
                    .buttonStyle(PlatonButtonStyle(isPrimary: injuryAnswer == false))
                Button("Yes") { injuryAnswer = true }
                    .buttonStyle(PlatonButtonStyle(isPrimary: injuryAnswer == true))
            }
            if injuryAnswer == true {
                Text("Which areas?")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                ForEach(InjuryPart.allCases, id: \.self) { part in
                    Toggle(part.label, isOn: Binding(
                        get: { answers.injuries.contains(part) },
                        set: { isOn in
                            if isOn { answers.injuries.insert(part) }
                            else { answers.injuries.remove(part) }
                        }
                    ))
                }
                Text("We'll tailor the program to work around these. This is not medical advice — check with a clinician for anything painful.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                if answers.injuries.isEmpty {
                    Text("Pick at least one area, or choose No.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var summaryStep: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            TextField("Program name", text: $programName)
                .textFieldStyle(.roundedBorder)
            if let generation {
                ForEach(generation.notes, id: \.self) { note in
                    Text(note)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                ForEach(generation.days.filter { !$0.isRest }, id: \.id) { day in
                    DisclosureGroup("\(weekdayName(day.weekday)): \(day.workoutName)") {
                        ForEach(day.exercises, id: \.id) { exercise in
                            let name = ExerciseLibrary.loadAll().first { $0.id == exercise.exerciseId }?.name ?? exercise.exerciseId
                            Text("\(name) — \(exercise.sets) sets × \(exercise.repRangeLower)–\(exercise.repRangeUpper)")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Rest days: \(generation.days.filter(\.isRest).map { weekdayName($0.weekday) }.joined(separator: ", "))")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
            Button("Start This Program") { saveProgram(start: true) }
                .platonPrimary()
                .disabled(programName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Save to Library") { saveProgram(start: false) }
                .platonSecondary()
                .disabled(programName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func weekdayName(_ weekday: Int) -> String {
        Calendar.current.weekdaySymbols[weekday - 1]
    }

    private func saveProgram(start: Bool) {
        guard let generation else { return }
        if start {
            for existing in programs { existing.isActive = false }
        }
        let program = TrainingProgram(
            name: programName.trimmingCharacters(in: .whitespaces),
            isCustom: false, isActive: start, days: generation.days
        )
        modelContext.insert(program)
        try? modelContext.save()
        onFinished(program)
        dismiss()
    }
}

// MARK: - Programs list

/// Active program + saved programs. Starting one deactivates the
/// rest; the Workout tab always reads the active program.
struct ProgramsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TrainingProgram.createdAt, order: .reverse) private var programs: [TrainingProgram]

    @State private var showWizard = false
    @State private var viewingProgram: TrainingProgram?
    @State private var programToDelete: TrainingProgram?
    @State private var showDeleteConfirm = false

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        if let active = programs.first(where: { $0.isActive }) {
                            Text("Active Program")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            programCard(active)
                        }

                        Text("My Programs")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        if programs.isEmpty {
                            PlatonEmptyState(message: "No programs yet. Build your first one below.", systemImage: "dumbbell")
                        }
                        ForEach(programs) { program in
                            programCard(program)
                        }

                        Button("Get a new program") { showWizard = true }
                            .platonPrimary()
                        Button("Build program from scratch") { buildFromScratch() }
                            .platonSecondary()
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .navigationTitle("Programs")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .sheet(isPresented: $showWizard) {
                    ProgramSetupWizardView { _ in }
                }
                .sheet(item: $viewingProgram) { program in
                    ProgramWeekEditorView(program: program)
                }
                .alert("Delete this program?", isPresented: $showDeleteConfirm) {
                    Button("Delete", role: .destructive) {
                        if let program = programToDelete {
                            let wasActive = program.isActive
                            modelContext.delete(program)
                            try? modelContext.save()
                            if wasActive, let next = programs.first(where: { $0.id != program.id }) {
                                next.isActive = true
                                try? modelContext.save()
                            }
                        }
                        programToDelete = nil
                    }
                    Button("Cancel", role: .cancel) { programToDelete = nil }
                } message: {
                    Text("If this was the active program, the newest remaining program becomes active.")
                }
            }
        }
    }

    private func programCard(_ program: TrainingProgram) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(program.name)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Spacer()
                    if program.isActive {
                        PlatonChip(text: "Active", color: PlatonColor.volt)
                    } else if program.isCustom {
                        PlatonChip(text: "Custom", color: PlatonColor.accent)
                    }
                }
                let trainingDays = program.days.filter { !$0.isRest }
                Text("\(trainingDays.count) days a week · Created \(program.createdAt, format: .dateTime.month().day().year())")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                HStack(spacing: PlatonLayout.gap) {
                    Button("View") { viewingProgram = program }
                        .buttonStyle(PlatonButtonStyle(isPrimary: false))
                    if !program.isActive {
                        Button("Start this program") { activate(program) }
                            .buttonStyle(PlatonButtonStyle(isPrimary: true))
                    }
                    Button("Delete", role: .destructive) {
                        programToDelete = program
                        showDeleteConfirm = true
                    }
                    .font(.system(size: PlatonType.sub))
                }
            }
        }
    }

    private func activate(_ program: TrainingProgram) {
        for existing in programs { existing.isActive = false }
        program.isActive = true
        try? modelContext.save()
    }

    private func buildFromScratch() {
        let program = TrainingProgram(name: "My Custom Program", isCustom: true, isActive: programs.isEmpty, days: blankProgram())
        modelContext.insert(program)
        try? modelContext.save()
        viewingProgram = program
    }
}

// MARK: - Week editor

/// One program's week: rename, view each day, edit any day.
struct ProgramWeekEditorView: View {
    var program: TrainingProgram

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]
    @State private var name: String = ""
    @State private var editingWeekday: Int?
    @State private var showRename = false

    private var mondayFirstDays: [ProgramDay] {
        program.days.sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
    }

    private func activateProgram() {
        for existing in programs { existing.isActive = false }
        program.isActive = true
        try? modelContext.save()
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        HStack {
                            Text(program.name)
                                .font(.system(size: PlatonType.title2, weight: .semibold))
                            Spacer()
                            Button("Rename") { name = program.name; showRename = true }
                                .font(.system(size: PlatonType.sub))
                        }
                        if showRename {
                            HStack {
                                TextField("Program name", text: $name)
                                    .textFieldStyle(.roundedBorder)
                                Button("Save") {
                                    program.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? program.name : name.trimmingCharacters(in: .whitespaces)
                                    try? modelContext.save()
                                    showRename = false
                                }
                                .buttonStyle(PlatonButtonStyle(isPrimary: true))
                            }
                        }
                        // A program built from scratch (or saved to
                        // the library) has no Start action anywhere
                        // else: offer one here, reusing the same
                        // deactivate-others rule as ProgramsView.
                        if program.isActive {
                            PlatonChip(text: "Active", color: PlatonColor.volt)
                        } else {
                            Button("Start this program") { activateProgram() }
                                .platonPrimary()
                        }
                        ForEach(mondayFirstDays) { day in
                            Button {
                                editingWeekday = day.weekday
                            } label: {
                                PlatonCard {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(Calendar.current.weekdaySymbols[day.weekday - 1])
                                                .font(.system(size: PlatonType.body, weight: .semibold))
                                            Text(day.isRest ? "Rest" : "\(day.workoutName) · \(day.exercises.count) exercises")
                                                .font(.system(size: PlatonType.sub))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .navigationTitle("View program")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .sheet(isPresented: Binding(
                    get: { editingWeekday != nil },
                    set: { if !$0 { editingWeekday = nil } }
                )) {
                    if let weekday = editingWeekday {
                        ProgramDayEditorView(program: program, weekday: weekday) {}
                    }
                }
            }
        }
    }
}

// MARK: - Day editor

/// Edits one program day: name, rest toggle, and the exercise list
/// (add from the library, set counts, rep ranges, remove). Saving
/// writes the day back into the program.
struct ProgramDayEditorView: View {
    var program: TrainingProgram
    var weekday: Int
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var workoutName: String = ""
    @State private var isRest: Bool = true
    @State private var exercises: [ProgramExercise] = []
    @State private var showPicker = false
    @State private var loaded = false

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text(Calendar.current.weekdaySymbols[weekday - 1])
                            .font(.system(size: PlatonType.title2, weight: .semibold))
                        Toggle("Rest day", isOn: $isRest)
                        if !isRest {
                            TextField("Workout name (e.g. Push)", text: $workoutName)
                                .textFieldStyle(.roundedBorder)
                            ForEach(exercises.indices, id: \.self) { index in
                                exerciseRow(index: index)
                            }
                            Button("Add exercise") { showPicker = true }
                                .platonSecondary()
                        }
                        Button("Save day") { save() }
                            .platonPrimary()
                            .disabled(!isRest && workoutName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .navigationTitle("Edit day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .onAppear {
                    guard !loaded else { return }
                    loaded = true
                    if let day = program.day(forWeekday: weekday) {
                        workoutName = day.workoutName
                        isRest = day.isRest
                        exercises = day.exercises
                    }
                }
                .sheet(isPresented: $showPicker) {
                    ProgramExercisePickerView { entry in
                        let range = defaultRepRange(for: entry) ?? 8...12
                        exercises.append(ProgramExercise(exerciseId: entry.id, sets: 3, repRangeLower: range.lowerBound, repRangeUpper: range.upperBound))
                    }
                }
            }
        }
    }

    private func exerciseRow(index: Int) -> some View {
        let exercise = exercises[index]
        let name = library.first { $0.id == exercise.exerciseId }?.name ?? exercise.exerciseId
        return PlatonCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(name)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Spacer()
                    Button(role: .destructive) {
                        exercises.remove(at: index)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                }
                if let note = exercise.note, !note.isEmpty {
                    Text(note)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                Stepper("Sets: \(exercise.sets)", value: Binding(
                    get: { exercises[index].sets },
                    set: { exercises[index].sets = $0 }
                ), in: 1...8)
                .font(.system(size: PlatonType.sub))
                HStack(spacing: PlatonLayout.gap) {
                    Stepper("From: \(exercise.repRangeLower)", value: Binding(
                        get: { exercises[index].repRangeLower },
                        set: {
                            exercises[index].repRangeLower = min($0, exercises[index].repRangeUpper)
                        }
                    ), in: 1...30)
                    Stepper("To: \(exercise.repRangeUpper)", value: Binding(
                        get: { exercises[index].repRangeUpper },
                        set: {
                            exercises[index].repRangeUpper = max($0, exercises[index].repRangeLower)
                        }
                    ), in: 1...30)
                }
                .font(.system(size: PlatonType.sub))
            }
        }
    }

    private func save() {
        var days = program.days
        let day = ProgramDay(
            weekday: weekday,
            workoutName: isRest ? "" : workoutName.trimmingCharacters(in: .whitespaces),
            isRest: isRest,
            exercises: isRest ? [] : exercises
        )
        if let index = days.firstIndex(where: { $0.weekday == weekday }) {
            days[index] = day
        } else {
            days.append(day)
        }
        program.days = days
        try? modelContext.save()
        onSaved()
        dismiss()
    }
}

// MARK: - Exercise picker (multi-select)

/// Searchable library picker. Tap exercises to select them, then
/// Add: each selection is handed to `onAdd` in order.
struct ProgramExercisePickerView: View {
    var onAdd: (ExerciseEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: [ExerciseEntry] = []

    private var entries: [ExerciseEntry] {
        // FUNCTIONAL entries carry no rep range
        // (defaultRepRange returns nil for them), so the picker
        // excludes them like CARDIO/RECOVERY rather than
        // assigning the 8...12 fallback to a timed/skill
        // movement. Timed holds in other groups can still reach
        // the fallback — flagged as a limitation.
        let all = ExerciseLibrary.loadAll().filter { $0.group != "CARDIO" && $0.group != "RECOVERY" && $0.group != "FUNCTIONAL" }
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return all }
        let needle = query.lowercased()
        return all.filter {
            $0.name.lowercased().contains(needle)
                || $0.group.lowercased().contains(needle)
                || $0.primaryMuscles.joined(separator: " ").lowercased().contains(needle)
                || $0.equipment.lowercased().contains(needle)
        }
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: 0) {
                    TextField("Search exercises", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .padding(PlatonLayout.margin)
                    List {
                        ForEach(entries, id: \.id) { entry in
                            Button {
                                if let index = selected.firstIndex(of: entry) {
                                    selected.remove(at: index)
                                } else {
                                    selected.append(entry)
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.name)
                                            .font(.system(size: PlatonType.body))
                                        Text(entry.group)
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selected.contains(entry) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(PlatonColor.accent)
                                    }
                                }
                            }
                            .listRowBackground(Color.clear)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    Button("Add \(selected.count) exercise\(selected.count == 1 ? "" : "s")") {
                        for entry in selected { onAdd(entry) }
                        dismiss()
                    }
                    .platonPrimary()
                    .disabled(selected.isEmpty)
                    .padding(PlatonLayout.margin)
                }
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

// MARK: - Progress reviews

/// Every 4 completions of a workout, a review is due. Ready Now
/// lists workouts whose latest block of 4 is complete (with the
/// review itself); Coming Up shows the dot progress toward the
/// next review. Opening a ready review shows the same plateau
/// review as the automatic post-workout one, with Confirm applying
/// changes to the saved program. A block already consumed (see
/// reviewBlockKey/isReviewConsumed/markReviewConsumed in
/// QuickOptimizationsView.swift) leaves Ready Now and appears
/// under Reviewed, where it can be reopened read-only but never
/// re-confirmed.
struct ProgressReviewsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \WorkoutSession.date) private var sessions: [WorkoutSession]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var reviewingWorkout: String?

    // No active program = no program: never fall back to the
    // first library-only program. With no active program the
    // review still renders, but Confirm applies nothing.
    private var activeProgram: TrainingProgram? {
        programs.first { $0.isActive }
    }

    private var grouped: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        // Review counts follow the same date rule as the live
        // review path: sessions dated after today never count
        // toward a block (a backdated finish must not be
        // treated as the newest completion).
        let todayStart = Calendar.current.startOfDay(for: Date())
        for session in sessions where Calendar.current.startOfDay(for: session.date) <= todayStart {
            counts[session.workoutName, default: 0] += 1
        }
        return counts.map { (name: $0.key, count: $0.value) }.sorted { $0.name < $1.name }
    }

    /// Ready blocks: a multiple of 4 completions whose block has
    /// not been consumed. Block identity is the completion count
    /// itself (keyed by reviewBlockKey): count 4 is block 0, 8 is
    /// block 1, 12 is block 2 — equivalently block index
    /// (count - 1) / 4 — so consuming one block never hides the next.
    private var ready: [(name: String, count: Int)] {
        grouped.filter { $0.count > 0 && $0.count % 4 == 0 && !isReviewConsumed(workoutName: $0.name, count: $0.count) }
    }

    /// Blocks already consumed: shown read-only, never Ready again.
    private var consumed: [(name: String, count: Int)] {
        grouped.filter { $0.count > 0 && $0.count % 4 == 0 && isReviewConsumed(workoutName: $0.name, count: $0.count) }
    }

    private var comingUp: [(name: String, count: Int)] {
        grouped.filter { !($0.count > 0 && $0.count % 4 == 0) }
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Your plan is reviewed every 4 completions of a workout. When progress stalls, Platón suggests one small change. Nothing changes without your confirmation.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)

                        Text("Ready Now")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        if ready.isEmpty {
                            Text("No reviews are ready. Finish a 4th, 8th, or 12th session of a workout to unlock its review.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(ready, id: \.name) { item in
                            Button {
                                reviewingWorkout = item.name
                            } label: {
                                PlatonCard {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name)
                                                .font(.system(size: PlatonType.body, weight: .semibold))
                                            Text("\(item.count) completions · Review ready")
                                                .font(.system(size: PlatonType.sub))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        if !consumed.isEmpty {
                            Text("Reviewed")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            ForEach(consumed, id: \.name) { item in
                                Button {
                                    reviewingWorkout = item.name
                                } label: {
                                    PlatonCard {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.name)
                                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                                Text("\(item.count) completions · Review applied")
                                                    .font(.system(size: PlatonType.sub))
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Text("Coming Up")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        ForEach(comingUp, id: \.name) { item in
                            PlatonCard {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.name)
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                    HStack(spacing: 6) {
                                        ForEach(0..<4, id: \.self) { dot in
                                            Circle()
                                                .fill(dot < (item.count % 4) ? PlatonColor.accent : PlatonColor.remainder)
                                                .frame(width: 10, height: 10)
                                        }
                                        Text("\(item.count % 4) of 4")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        if grouped.isEmpty {
                            PlatonEmptyState(message: "No workouts completed yet.", systemImage: "dumbbell")
                        }
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .navigationTitle("Progress reviews")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .sheet(isPresented: Binding(
                    get: { reviewingWorkout != nil },
                    set: { if !$0 { reviewingWorkout = nil } }
                )) {
                    if let name = reviewingWorkout {
                        reviewView(for: name)
                    }
                }
            }
        }
    }

    /// The review sheet for one workout, from the shared plateau
    /// computation (kept in a helper so the sheet builder stays a
    /// single view expression). A consumed block reopens read-only:
    /// its rows carry no decision buttons, so Confirm cannot run
    /// again and stack changes. Marking happens only when a change
    /// was actually applied (assistant-chosen, Patch 22): a
    /// no-match Confirm that changed nothing must not make the
    /// review vanish, and "Keep as is" never consumes. The
    /// weekday of the sessions under review (most common;
    /// earliest wins ties) is passed through, so template
    /// matching follows the program day for that weekday even
    /// after the day was renamed. Per-row consumption is
    /// impossible under the name+count marker scheme — the first
    /// applied Confirm consumes the whole block (flagged as a
    /// known limitation in QuickOptimizationsView.swift).
    private func reviewView(for name: String) -> some View {
        let todayStart = Calendar.current.startOfDay(for: Date())
        let prior = sessions.filter { $0.workoutName == name && Calendar.current.startOfDay(for: $0.date) <= todayStart }.sorted { $0.date < $1.date }
        let count = prior.count
        var weekdayCounts: [Int: Int] = [:]
        var reviewWeekday: Int?
        var bestWeekdayCount = 0
        for session in prior {
            let weekday = Calendar.current.component(.weekday, from: session.date)
            weekdayCounts[weekday, default: 0] += 1
            if weekdayCounts[weekday]! > bestWeekdayCount {
                bestWeekdayCount = weekdayCounts[weekday]!
                reviewWeekday = weekday
            }
        }
        let blockKey = reviewBlockKey(workoutName: name, count: count)
        let alreadyConsumed = isReviewConsumed(workoutName: name, count: count)
        let review = plateauReviewRows(workoutName: name, priorSessions: prior, currentExercises: [], program: activeProgram, weekday: reviewWeekday)
        let rows: [OptimizationRow] = alreadyConsumed
            ? review.rows.map {
                OptimizationRow(
                    exerciseId: $0.exerciseId, exerciseName: $0.exerciseName,
                    suggestion: $0.suggestion, change: $0.change, showsDecisionButtons: false
                )
            }
            : review.rows
        let summary: String? = alreadyConsumed
            ? "Review applied." + (review.summary.map { " \($0)" } ?? "")
            : review.summary
        return QuickOptimizationsView(workoutName: name, summary: summary, rows: rows, hasSavedProgram: activeProgram != nil) { row, confirmed in
            if confirmed {
                var applied = false
                if let change = row.change {
                    applied = applyOptimizationChange(change, row: row, workoutName: name, program: activeProgram, context: modelContext, weekday: reviewWeekday)
                }
                if applied {
                    markReviewConsumed(workoutName: name, count: count)
                }
            }
        }
        .id(blockKey)
    }
}

// MARK: - How your plan evolves

/// The explainer behind progress reviews: what each review outcome
/// means, and why the plan changes rarely, with the research the
/// reference flow cites. Paraphrased; the studies are about program
/// variation in general, not this app's exact review rule.
struct PlanEvolvesView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Your plan evolves only when the evidence says it should. Every 4 completions of a workout, Platón reviews it and puts it in one of three states.")
                            .font(.system(size: PlatonType.body))

                        PlatonCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Improving")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Text("Your best lifts in the last 4 sessions beat the 4 before them. When you're clearly progressing, the best move is to keep the workout exactly as it is.")
                                    .font(.system(size: PlatonType.body))
                            }
                        }
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Stalled")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Text("Your best lifts haven't beaten the previous block. Platón suggests one small change — an extra set, a heavier rep range, a variation swap, or a tempo pause. You confirm or keep it as is.")
                                    .font(.system(size: PlatonType.body))
                            }
                        }
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Not enough data")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Text("With fewer than 4 completions, there's not enough history to judge yet. Keep logging — the review unlocks at 4.")
                                    .font(.system(size: PlatonType.body))
                            }
                        }

                        DisclosureGroup("Why not change more often?") {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Changing exercises every week feels productive, but it makes progress impossible to measure: if everything changes, nothing can be compared with last time. Holding a workout steady for a block of sessions lets strength gains show up clearly, and one small change at a time shows whether the change helped.")
                                    .font(.system(size: PlatonType.body))
                                Text("The research behind this:")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                Text("• Varied programs can beat fixed ones over months (Baz-Valle et al., 2019; Kassiano et al., 2024).\n• A 2025 Sports Medicine review found changing exercises too often can blunt growth, while planned variation helps.\n• Strength is specific: you get better at what you practise (Fonseca et al., 2014; Costa et al., 2021).\n• Small, planned changes beat constant novelty for long-term progress (Kassiano et al., 2022).")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                                Text("These studies are about program variation in general, not this app's exact 4-session review rule.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .navigationTitle("How your plan evolves")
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

// MARK: - Accessory workouts

/// Optional mini-workouts stored on the active program: extra work
/// outside the weekly schedule (for example, an arm day or a core
/// routine). Opening one starts a live workout from its template.
struct AccessoryWorkoutsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]
    @Query private var profiles: [Profile]

    @State private var showEditor = false
    @State private var editingRoutine: AccessoryRoutine?
    @State private var openingRoutine: AccessoryRoutine?
    @State private var showWizard = false
    @State private var routineToDelete: AccessoryRoutine?
    @State private var showDeleteConfirm = false

    // No active program = no program: a library-only program does
    // not host accessory workouts, and the setup card below shows.
    private var activeProgram: TrainingProgram? {
        programs.first { $0.isActive }
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Optional extra workouts, outside your weekly schedule. Open one to train it, or build a new one.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                        if let program = activeProgram {
                            if program.accessoryRoutines.isEmpty {
                                PlatonEmptyState(message: "No accessory workouts yet.", systemImage: "dumbbell")
                            }
                            ForEach(program.accessoryRoutines) { routine in
                                PlatonCard {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(routine.name)
                                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                                Text("\(routine.exercises.count) exercises")
                                                    .font(.system(size: PlatonType.sub))
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                        }
                                        HStack(spacing: PlatonLayout.gap) {
                                            Button("Open") { openingRoutine = routine }
                                                .buttonStyle(PlatonButtonStyle(isPrimary: true))
                                            Button("Edit") {
                                                editingRoutine = routine
                                                showEditor = true
                                            }
                                            .buttonStyle(PlatonButtonStyle(isPrimary: false))
                                            Button("Delete", role: .destructive) {
                                                routineToDelete = routine
                                                showDeleteConfirm = true
                                            }
                                            .font(.system(size: PlatonType.sub))
                                        }
                                    }
                                }
                            }
                            Button("New accessory workout") {
                                editingRoutine = AccessoryRoutine(name: "")
                                showEditor = true
                            }
                            .platonPrimary()
                        } else {
                            Text("Set up a program first — accessory workouts live on your active program.")
                                .font(.system(size: PlatonType.body))
                            Button("Set up your program") { showWizard = true }
                                .platonSecondary()
                        }
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .navigationTitle("Accessory workouts")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .sheet(isPresented: $showEditor) {
                    if let program = activeProgram {
                        AccessoryRoutineEditorView(program: program, routine: editingRoutine ?? AccessoryRoutine(name: ""))
                    }
                }
                .sheet(isPresented: $showWizard) {
                    ProgramSetupWizardView { _ in }
                }
                .alert("Delete this accessory workout?", isPresented: $showDeleteConfirm) {
                    Button("Delete", role: .destructive) {
                        if let routine = routineToDelete, let program = activeProgram {
                            var routines = program.accessoryRoutines
                            routines.removeAll { $0.id == routine.id }
                            program.accessoryRoutines = routines
                            try? modelContext.save()
                        }
                        routineToDelete = nil
                    }
                    Button("Cancel", role: .cancel) { routineToDelete = nil }
                }
                .fullScreenCover(isPresented: Binding(
                    get: { openingRoutine != nil },
                    set: { if !$0 { openingRoutine = nil } }
                )) {
                    if let routine = openingRoutine {
                        liveWorkoutView(for: routine)
                    }
                }
            }
        }
    }

    /// The live workout for an accessory routine, built from its
    /// template (kept in a helper so the sheet builder stays a
    /// single view expression). The profile is passed through —
    /// a nil profile would hide the mesocycle card, deload
    /// guidance, and Peak guidance entirely — and deload weeks
    /// seed the deload set count, exactly as program-day
    /// workouts do in `templateExercises` (same helpers, judged
    /// on today, the day an accessory workout opens).
    private func liveWorkoutView(for routine: AccessoryRoutine) -> some View {
        let library = ExerciseLibrary.loadAll()
        let profile = profiles.first
        let isDeloadWeek: Bool = {
            guard let profile, profile.mesocycleEnabled, let start = profile.mesocycleStartDate else { return false }
            return phase(startDate: start, today: Date(), hardWeeks: profile.mesocycleHardWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) == .deload
        }()
        let setsPct = profile?.mesocycleDeloadSetsPct ?? 1
        return LiveWorkoutView(
            workoutName: routine.name,
            date: Date(),
            existingSession: nil,
            profile: profile,
            templateExercises: routine.exercises.map { item in
                LoggedExercise(
                    exerciseId: item.exerciseId,
                    exerciseName: library.first { $0.id == item.exerciseId }?.name ?? item.exerciseId,
                    sets: Array(repeating: LoggedSet(), count: isDeloadWeek ? deloadSetCount(programSets: item.sets, setsPct: setsPct) : max(1, item.sets))
                )
            }
        )
    }
}

/// Creates or edits one accessory routine on the active program.
struct AccessoryRoutineEditorView: View {
    var program: TrainingProgram
    var routine: AccessoryRoutine

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var name: String = ""
    @State private var exercises: [ProgramExercise] = []
    @State private var showPicker = false
    @State private var loaded = false

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        TextField("Routine name (e.g. Arms)", text: $name)
                            .textFieldStyle(.roundedBorder)
                        ForEach(exercises.indices, id: \.self) { index in
                            exerciseRow(index: index)
                        }
                        Button("Add exercise") { showPicker = true }
                            .platonSecondary()
                        Button("Save routine") { save() }
                            .platonPrimary()
                            // An emptied routine can be saved (like
                            // an empty day in the day editor): the
                            // user may clear every exercise without
                            // losing the routine or its name.
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .navigationTitle("Accessory workout")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .onAppear {
                    guard !loaded else { return }
                    loaded = true
                    name = routine.name
                    exercises = routine.exercises
                }
                .sheet(isPresented: $showPicker) {
                    ProgramExercisePickerView { entry in
                        let range = defaultRepRange(for: entry) ?? 8...12
                        exercises.append(ProgramExercise(exerciseId: entry.id, sets: 3, repRangeLower: range.lowerBound, repRangeUpper: range.upperBound))
                    }
                }
            }
        }
    }

    /// One routine exercise, with the same working sets and
    /// rep-range steppers as the day editor: sets 1–8, From/To
    /// clamped against each other. The picker appends the honest
    /// defaults (3 sets, the exercise's default rep range); the
    /// steppers here are what make a different choice stick.
    private func exerciseRow(index: Int) -> some View {
        let exercise = exercises[index]
        let entryName = ExerciseLibrary.loadAll().first { $0.id == exercise.exerciseId }?.name ?? exercise.exerciseId
        return PlatonCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(entryName)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Spacer()
                    Button(role: .destructive) {
                        exercises.remove(at: index)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                }
                if let note = exercise.note, !note.isEmpty {
                    Text(note)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                Stepper("Sets: \(exercise.sets)", value: Binding(
                    get: { exercises[index].sets },
                    set: { exercises[index].sets = $0 }
                ), in: 1...8)
                .font(.system(size: PlatonType.sub))
                HStack(spacing: PlatonLayout.gap) {
                    Stepper("From: \(exercise.repRangeLower)", value: Binding(
                        get: { exercises[index].repRangeLower },
                        set: {
                            exercises[index].repRangeLower = min($0, exercises[index].repRangeUpper)
                        }
                    ), in: 1...30)
                    Stepper("To: \(exercise.repRangeUpper)", value: Binding(
                        get: { exercises[index].repRangeUpper },
                        set: {
                            exercises[index].repRangeUpper = max($0, exercises[index].repRangeLower)
                        }
                    ), in: 1...30)
                }
                .font(.system(size: PlatonType.sub))
            }
        }
    }

    private func save() {
        var routines = program.accessoryRoutines
        let saved = AccessoryRoutine(
            name: name.trimmingCharacters(in: .whitespaces),
            exercises: exercises
        )
        if let index = routines.firstIndex(where: { $0.id == routine.id }) {
            var updated = saved
            updated.id = routine.id
            routines[index] = updated
        } else {
            routines.append(saved)
        }
        program.accessoryRoutines = routines
        try? modelContext.save()
        dismiss()
    }
}
