import SwiftUI
import SwiftData

// MARK: - Program setup wizard
//
// First-run program setup, following the reference flow: training
// days -> muscle priority -> upper/lower emphasis -> workout type
// -> split -> gym/equipment -> injuries -> summary. (Patch 24:
// availability + days-per-week are ONE step — the picked days ARE
// the training days — and the gym preset + equipment checklist are
// ONE step, so the flow never double-asks.) Finishing saves a
// TrainingProgram (active when "Start This Program", library-only
// when "Save to Library"). The summary shows the generated days
// and every assumption the generator made.
//
// Navigation (Patch 24, single-stack rule): the wizard's steps
// live in ONE NavigationStack/flow with an inline title and an
// in-flow Back button; there are no nested sheets inside the
// wizard. When pushed from Programs/Accessory views it renders
// without its own NavigationStack (`isPushed`); when presented as
// a sheet (Workout tab, Dashboard first-run) it provides its own.
// First-run mode (`isFirstRun`) has no Cancel/close control and
// is interactive-dismiss-disabled: the only way out is finishing
// via "Start This Program" or "Save to Library", which clears the
// first-run flag (see `saveProgram`). Normal launches keep normal
// dismiss behaviour.

/// UserDefaults key for the first-run program contract: owned by
/// Worker A in ProfileSetupView
/// (`ProfileSetupView.firstRunNeedsProgramKey`), set to `true`
/// when first-run macros are confirmed, then setup dismisses;
/// the Dashboard presents this wizard while the flag is set and
/// no program exists. The wizard clears it on finishing via that
/// same key, so the contract has exactly one spelling.
///
struct ProgramSetupWizardView: View {
    var onFinished: (TrainingProgram) -> Void
    /// True when this wizard is the mandatory first-run step: no
    /// Cancel control, no interactive dismissal, finish-only exit.
    var isFirstRun: Bool = false
    /// True when pushed onto a host NavigationStack (Programs /
    /// Accessory views): the host provides the stack, so this view
    /// renders no NavigationStack of its own and the system back
    /// arrow is the way back. False when sheet-presented.
    var isPushed: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    /// Explicit init with the finish handler LAST, so every call
    /// site can use trailing-closure form no matter which flags it
    /// passes. The memberwise init required `onFinished` first,
    /// which made `ProgramSetupWizardView(isPushed: true) { _ in }`
    /// resolve the closure to the wrong parameter (CI: "incorrect
    /// argument labels"). The @Query/@Environment/@State wrappers
    /// keep the initial values from their declarations.
    init(isFirstRun: Bool = false, isPushed: Bool = false, onFinished: @escaping (TrainingProgram) -> Void) {
        self.isFirstRun = isFirstRun
        self.isPushed = isPushed
        self.onFinished = onFinished
    }

    private enum Step: Int, CaseIterable {
        case trainingDays, prioritize, emphasis, workoutType, split, gym, injuries, summary
    }

    @State private var answers = ProgramAnswers()
    @State private var stepIndex = 0
    @State private var splitId = ""
    @State private var injuryAnswer: Bool?
    @State private var generation: ProgramGeneration?
    @State private var programName = ""

    private var steps: [Step] {
        // Fixed order (Patch 24): one training-days step and one
        // gym/equipment step — no conditional equipment step, since
        // the checklist lives inside the gym step.
        [.trainingDays, .prioritize, .emphasis, .workoutType, .split, .gym, .injuries, .summary]
    }

    private var step: Step { steps[min(stepIndex, steps.count - 1)] }

    private var canContinue: Bool {
        switch step {
        case .trainingDays:
            // 2–6 selected days required; the count IS the
            // days-per-week (derived in ProgramAnswers).
            return answers.availableWeekdays.count >= 2 && answers.availableWeekdays.count <= 6
        case .split:
            return !splitId.isEmpty
        case .gym:
            // At least one equipment item ticked, or the Bodyweight
            // preset (empty ticks = bodyweight-only, which is a
            // real selection). Custom with nothing ticked would
            // generate via the relaxed fallback: require a pick,
            // mirroring the injuries step.
            return answers.gymType == .bodyweight || !answers.customEquipmentTags.isEmpty
        case .injuries:
            // "Yes" with no part selected is not an answer: it must
            // never silently become "No" at generation time.
            guard let injuryAnswer else { return false }
            return injuryAnswer == false || !answers.injuries.isEmpty
        case .prioritize, .emphasis, .workoutType, .summary:
            // No gate on these steps: any selection (or none, for
            // the summary) continues. Stated explicitly per case
            // (SM-12) so a future Step case cannot slip through a
            // default arm continuable by accident.
            return true
        }
    }

    private var splitChoices: [SplitOption] {
        splitOptions(daysPerWeek: answers.daysPerWeek, workoutType: answers.workoutType)
    }

    var body: some View {
        if isPushed {
            // Host NavigationStack provides the chrome: no nested
            // stack, so the system back arrow works and there is
            // exactly one NavigationStack in the flow. The glass
            // field background is the pushed-page chrome (UH-1);
            // sheet mode keeps the opaque sheet background.
            PlatonSheet { wizardContent.background(PlatonField()) }
        } else {
            PlatonSheet {
                NavigationStack { wizardContent }
            }
            // First-run mode only: the sheet cannot be swiped away.
            // Programmatic dismiss on finishing still works, and
            // normal launches are unaffected (flag is false).
            .interactiveDismissDisabled(isFirstRun)
        }
    }

    /// The wizard flow itself, shared by the sheet and pushed
    /// presentations: one ScrollView, inline title, and a Cancel
    /// toolbar item that exists ONLY outside first-run mode AND
    /// only in sheet mode (UM-22: pushed pages use the back
    /// chevron). No other dismiss path exists in this view: Back
    /// only moves between steps, and finishing dismisses via
    /// `saveProgram`.
    private var wizardContent: some View {
        ScrollView {
            // Header rhythm from the reference flow (v.126
            // L2958–L2961, L1082): steps bar (margin-top 16,
            // bottom margin 4, collapsing with the title's
            // margin-top 14 into a 14pt gap), title `.pgm-q`
            // (20/700, tracking −0.3pt), subtitle `.set-note`
            // (faint, 14/500, margin 0 0 14px — no gap above it,
            // 14pt below it, which the step content's top
            // padding carries), step content (margin-top 14),
            // footer `.pgm-foot` (gap 10, margin-top 22).
            // Spacing is 0 with explicit top paddings so no gap
            // is double-counted. Line-height 1.45/1.55 is quoted
            // but not rendered: no verifiable pt conversion
            // exists, and no precedent in the codebase.
            VStack(alignment: .leading, spacing: 0) {
                stepsBar
                    .padding(.top, 16)
                Text(stepTitle)
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, 14)
                Text(stepSubtitle)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
                Group {
                    switch step {
                    case .trainingDays: trainingDaysStep
                    case .prioritize: prioritizeStep
                    case .emphasis: emphasisStep
                    case .workoutType: workoutTypeStep
                    case .split: splitStep
                    case .gym: gymStep
                    case .injuries: injuriesStep
                    case .summary: summaryStep
                    }
                }
                .padding(.top, 14)

                HStack(spacing: 10) {
                    if stepIndex > 0 {
                        // RETAINED on the summary step: the
                        // reference hides the whole foot there,
                        // but Back is the only way back to the
                        // injuries step, so removing it would
                        // strand the user.
                        Button("Back") { stepIndex -= 1 }
                            .buttonStyle(PgmGhostButtonStyle(minHeight: 52))
                            .frame(width: 110)
                    }
                    if step != .summary {
                        Button("Continue") { advance() }
                            .platonPrimary()
                            .disabled(!canContinue)
                    }
                }
                .padding(.top, 22)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .navigationTitle("Create a program")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            if !isFirstRun && !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    /// `.pgm-steps` (v.126 L2958–L2960, L42989): 8 segments
    /// (the native step count), gap 6, height 4, radius 99,
    /// surface-2 bg, link fill for completed/current
    /// (index ≤ stepIndex).
    private var stepsBar: some View {
        HStack(spacing: 6) {
            ForEach(steps.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 99)
                    .fill(index <= stepIndex ? PlatonColor.accent : PlatonColor.surface2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 4)
            }
        }
    }

    private var stepTitle: String {
        switch step {
        case .trainingDays: return "Which days do you train?"
        case .prioritize: return "Which muscle group do you want to prioritize?"
        case .emphasis: return "What's most important to you?"
        case .workoutType: return "What kind of workouts do you prefer?"
        case .split: return "Choose your workout split"
        case .gym: return "What gym will you train at?"
        case .injuries: return "Do you have any injuries?"
        case .summary: return "Your program"
        }
    }

    private var stepSubtitle: String {
        switch step {
        case .trainingDays: return "Tap the days you'll train. The days you pick are your training days — pick 2 to 6."
        case .prioritize: return "That muscle group is ordered first in each workout."
        case .emphasis: return "This shifts how many exercises upper- and lower-body days get."
        case .workoutType: return "Full body means every workout trains the whole body; targeted splits focus each day."
        case .split: return "The recommended split is picked for your days and preferences."
        case .gym: return "Pick a starting point, then tick exactly what you can use. Editing the ticks switches to Custom. Bodyweight exercises are always available."
        case .injuries: return "Injured areas are left out of the generated workouts. You can re-add exercises by hand later."
        case .summary: return "Review the plan, rename it if you like, then start it or save it for later."
        }
    }

    private func advance() {
        if step == .trainingDays || step == .workoutType {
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
        // Defence in depth for the gym rule: if the ticked tags do
        // not match the preset's tags, the selection is Custom with
        // exactly the ticked tags, whatever `gymType` currently
        // says. The wizard already maintains this invariant on
        // every tick/preset tap; this keeps a stale state honest.
        if !copy.customEquipmentTags.isEmpty,
           copy.customEquipmentTags != availableTags(gymType: copy.gymType, customTags: []) {
            copy.gymType = .custom
        }
        guard let split = splitChoices.first(where: { $0.id == splitId }) ?? splitChoices.first else { return }
        let result = generateProgram(answers: copy, entries: ExerciseLibrary.loadAll(), split: split)
        generation = result
        programName = result.name
    }

    // MARK: Steps

    /// Merged days step (Patch 24): the 7 days, Monday-first, as
    /// tap-to-select rows. Selected days ARE the training days;
    /// there is no separate "how many days" question. 2–6 required
    /// to continue; a 7th tap is ignored (the count text says so)
    /// rather than silently dropping a day.
    ///
    /// Geometry (Patch 59): `.pgm-daygrid` (v.126 L2964–L2965) —
    /// 4 columns, gap 8, `.wk-type` 12/4 centered, short weekday
    /// labels (`DOW_SHORT` in the reference; full names cannot fit
    /// a 4-column grid). No checkmark: selection is fill + border
    /// only (no checkmark is quoted for these rows). The count and
    /// hint texts are `.set-note` (faint, 14/500); the count note
    /// carries the reference's 12pt top margin. Copy is unchanged.
    private var trainingDaysStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                spacing: 8
            ) {
                ForEach(mondayFirstWeekdays, id: \.0) { weekday, label in
                    let selected = answers.availableWeekdays.contains(weekday)
                    Button {
                        if selected {
                            answers.availableWeekdays.remove(weekday)
                        } else if answers.availableWeekdays.count < 6 {
                            answers.availableWeekdays.insert(weekday)
                        }
                    } label: {
                        Text(label)
                    }
                    .buttonStyle(WkTypeButtonStyle(
                        isSelected: selected,
                        verticalPadding: 12,
                        horizontalPadding: 4,
                        centered: true
                    ))
                }
            }
            let count = answers.availableWeekdays.count
            Text("\(count) day\(count == 1 ? "" : "s") selected")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.faint)
                .padding(.top, 12)
            if count < 2 {
                Text("Pick at least 2 days to continue.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
            } else if count == 6 {
                Text("That's the most — deselect a day to pick another.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
            }
        }
    }

    private var mondayFirstWeekdays: [(Int, String)] {
        // Short weekday symbols ("Mon"), matching the reference
        // `DOW_SHORT` labels in the day grid.
        let symbols = Calendar.current.shortWeekdaySymbols
        return [2, 3, 4, 5, 6, 7, 1].map { ($0, symbols[$0 - 1]) }
    }

    /// One wizard option row (prioritize / emphasis / workout type /
    /// split / gym presets): a `.pg-goal-opt` row (Patch 67, V-74),
    /// NOT `.wk-type` geometry — `.wk-type` is correct only for
    /// the chiprow (multi-select) and day-grid steps. Surface
    /// fill, radius 18, padding 14/16, min-height 56; `.tn`
    /// 700/16 with −0.01em tracking; `.td` muted 14/500 with a
    /// 1pt top margin; the `.theme-check` volt circle when
    /// selected; selected fill link-soft-2 + link border per the
    /// governing `.sel` rule (v.126 L2432 — the inset ring has
    /// no SwiftUI equivalent, so the 1pt border is the
    /// approximation, as in `PlatonOptionRowStyle`). The shared
    /// `PlatonOptionRow` cannot express this row: it has no `.td`
    /// subtitle slot and renders a bare checkmark, not the
    /// `.theme-check` circle — so the row is built locally from
    /// tokens, reusing the Settings `themeOption` check
    /// rendering. Descriptions are the JS `wizRadio` `.td`
    /// strings verbatim and exist only for the emphasis step,
    /// whose three options map exactly onto the reference `ul`
    /// step. Split, gym, prioritize, and workout-type rows
    /// render title-only: the reference renders those choices
    /// as chips or under different ids, so no description is
    /// invented for them. The "Recommended" badge on split rows
    /// is retained as-is (caption / semibold, muted — no quoted
    /// badge rule exists for these rows). Row spacing comes
    /// from the step containers (8pt).
    private func optionRow<Selection: Equatable>(label: String, description: String? = nil, value: Selection, selection: Binding<Selection>, badge: String? = nil) -> some View {
        let isSelected = selection.wrappedValue == value
        return Button {
            selection.wrappedValue = value
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(label)
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(-0.16)
                        .foregroundStyle(PlatonColor.text)
                    if let description {
                        Text(description)
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.top, 1)
                    }
                }
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.system(size: PlatonType.caption, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                // `.theme-check` (Settings `themeOption`
                // rendering): 25×25, 2px surface-3 ring when
                // unselected; volt fill/border + volt-ink check
                // when selected.
                if isSelected {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.volt)
                            .frame(width: 25, height: 25)
                            .overlay(Circle().stroke(PlatonColor.volt, lineWidth: 2))
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(PlatonColor.voltInk)
                    }
                } else {
                    Circle()
                        .stroke(PlatonColor.surface3, lineWidth: 2)
                        .frame(width: 25, height: 25)
                }
            }
        }
        .buttonStyle(PgGoalOptRowStyle(isSelected: isSelected))
    }

    /// `.td` descriptions for the emphasis step, verbatim from the
    /// reference `ul` step in JS `renderWiz` (v.126 L43021–43025).
    /// Local to this file: the `ProgramEmphasis` enum (Logic)
    /// carries labels only, and no file outside this patch's
    /// three may be edited.
    private func emphasisDescription(_ emphasis: ProgramEmphasis) -> String {
        switch emphasis {
        case .upper: return "Upper-body days get an extra exercise; leg days run one lighter."
        case .balanced: return "Upper and lower body get equal emphasis."
        case .lower: return "Leg days get an extra exercise; upper-body days run one lighter."
        }
    }

    private var prioritizeStep: some View {
        VStack(spacing: 8) {
            ForEach(ProgramPrioritize.allCases, id: \.self) { option in
                optionRow(label: option.label, value: option, selection: $answers.prioritize)
            }
        }
    }

    private var emphasisStep: some View {
        VStack(spacing: 8) {
            ForEach(ProgramEmphasis.allCases, id: \.self) { option in
                optionRow(label: option.label, description: emphasisDescription(option), value: option, selection: $answers.emphasis)
            }
        }
    }

    private var workoutTypeStep: some View {
        VStack(spacing: 8) {
            ForEach(ProgramWorkoutType.allCases, id: \.self) { option in
                optionRow(label: option.label, value: option, selection: $answers.workoutType)
            }
        }
    }

    private var splitStep: some View {
        VStack(spacing: 8) {
            ForEach(splitChoices) { option in
                optionRow(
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

    /// Merged gym/equipment step (Patch 24): one coherent flow, no
    /// double-ask. The gym presets are STARTING POINTS that
    /// pre-tick their tags; the checklist below is the actual
    /// selection. Rule, documented here and in `availableTags`:
    /// tapping a preset sets the ticks to that preset's tags, and
    /// editing ANY tick switches the gym type to Custom with
    /// exactly the ticked tags. Generation is therefore always
    /// constrained to exactly what is ticked.
    ///
    /// Geometry (Patch 67, V-74): the preset rows go through
    /// `optionRow` and therefore the local `.pg-goal-opt` row
    /// (surface, radius 18, 14/16, min-height 56, `.theme-check`
    /// volt circle). The equipment `Toggle` rows below were
    /// measured on the Nov 29 gym screenshot, not assumed: the
    /// switches span 359–421pt on a 440pt screen, i.e. their right
    /// edge sits at the 20pt page margin, so the toggles do NOT
    /// overflow horizontally and no toggle geometry change is
    /// made. The scrollbar and the cut-off third toggle in that
    /// screenshot are the ordinary mid-scroll viewport: presets +
    /// all 15 toggle rows + footnotes + Back/Continue all live in
    /// the wizard's one ScrollView with the 96pt bottom clearance
    /// in `wizardContent`, so the whole step is reachable by
    /// scrolling. Device CHECK remains: confirm the full scroll
    /// (last group + footnotes + Back/Continue) on the phone.
    private var gymStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ProgramGymType.allCases, id: \.self) { option in
                optionRow(label: option.label, value: option, selection: gymPresetSelection)
            }
            ForEach(equipmentGroups, id: \.title) { group in
                Text(group.title)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .padding(.top, 8)
                ForEach(group.items, id: \.tag) { item in
                    Toggle(item.label, isOn: Binding(
                        get: { answers.customEquipmentTags.contains(item.tag) },
                        set: { isOn in
                            if isOn { answers.customEquipmentTags.insert(item.tag) }
                            else { answers.customEquipmentTags.remove(item.tag) }
                            // Editing ticks switches to Custom with
                            // exactly the ticked tags.
                            answers.gymType = .custom
                        }
                    ))
                }
            }
            if answers.customEquipmentTags.isEmpty && answers.gymType != .bodyweight {
                Text("Pick at least one item to continue, or choose Bodyweight.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
            Text("Bodyweight exercises need no equipment and are always available.")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
        }
        .onAppear { syncEquipmentTicksIfPreset() }
    }

    /// Preset selection: choosing a preset pre-ticks its tags.
    /// `availableTags(preset, customTags: [])` is the preset's tag
    /// set (empty for Bodyweight and Custom, which is exactly the
    /// starting state for both: Bodyweight needs nothing ticked,
    /// Custom needs the user to tick).
    private var gymPresetSelection: Binding<ProgramGymType> {
        Binding(
            get: { answers.gymType },
            set: { preset in
                answers.gymType = preset
                answers.customEquipmentTags = availableTags(gymType: preset, customTags: [])
            }
        )
    }

    /// On first arrival at the gym step, a fresh preset answer has
    /// no ticks yet (`customEquipmentTags` starts empty) while the
    /// preset grants tags: pre-tick them so the checklist shows the
    /// preset honestly. Never runs for Custom (edited ticks are
    /// the selection) or Bodyweight (empty is the selection), and
    /// never overwrites non-empty ticks.
    private func syncEquipmentTicksIfPreset() {
        guard answers.gymType != .custom, answers.gymType != .bodyweight,
              answers.customEquipmentTags.isEmpty else { return }
        answers.customEquipmentTags = availableTags(gymType: answers.gymType, customTags: [])
    }

    /// Presentation-only grouping of the one-row-per-tag checklist
    /// (assistant-chosen groups, Patch 24): grouping changes no
    /// tags. Every checklist tag appears in exactly one group.
    private var equipmentGroups: [(title: String, items: [(label: String, tag: String)])] {
        let byTag = Dictionary(customEquipmentChecklist.map { ($0.tag, $0) }, uniquingKeysWith: { first, _ in first })
        func items(for tags: [String]) -> [(label: String, tag: String)] {
            tags.compactMap { byTag[$0] }
        }
        return [
            ("Free weights", items(for: ["barbell", "dumbbell", "kettlebell", "plate"])),
            ("Machines & stations", items(for: ["cable", "machine", "smith", "pullup"])),
            ("Bench & accessories", items(for: ["bench", "box", "band", "medball", "ball", "trx", "sled"])),
        ]
    }

    private var injuriesStep: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Chip rows (`.pgm-chiprow .wk-type`, v.126 L2962):
            // padding 10/14, gap 8, content-sized. The part
            // Toggles and tail notes below are §10-excluded and
            // stay verbatim.
            HStack(spacing: 8) {
                Button("No") { injuryAnswer = false; answers.injuries = [] }
                    .buttonStyle(WkTypeButtonStyle(
                        isSelected: injuryAnswer == false,
                        verticalPadding: 10,
                        horizontalPadding: 14,
                        fullWidth: false
                    ))
                Button("Yes") { injuryAnswer = true }
                    .buttonStyle(WkTypeButtonStyle(
                        isSelected: injuryAnswer == true,
                        verticalPadding: 10,
                        horizontalPadding: 14,
                        fullWidth: false
                    ))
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

    /// Summary (Patch 59): `.pgm-sumday` / `.pgm-sumex` rows
    /// (v.126 L2973–L2978, L43030–L43044), NOT DisclosureGroups,
    /// and no separate "Rest days:" line — rest days render inline
    /// in Monday-first order. Sumday top margin 16; the title row
    /// puts `.sd-t` (700/16) and `.sd-d` (muted 600/14) on one
    /// baseline: training days show the workout name + full
    /// weekday name, rest days the weekday name + "Rest day".
    /// Sumex rows: exercise name left, right "\(sets) ×
    /// \(lower)–\(upper)" muted 600 tabular nowrap, padding 7/0,
    /// bottom divider except after the last row of each day.
    /// The program-name field (`PlatonPInput`, `.pinput`) and the
    /// generation notes stay verbatim. Finish buttons: Start via
    /// `.platonPrimary()` (top margin 14) + Save via the local
    /// ghost style (min-height 50, top margin 10).
    private var summaryStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            // `.pinput.pgm-namein` (Patch 67, V-90): the shared
            // `PlatonPInput` IS the `.pinput` component —
            // surface-2, radius 10, link 700/16, centered,
            // padding 10/4, 84pt (`.pinput input`, v.126 L913;
            // `.pgm-namein`, L3003, sizes the wrapper 100%).
            // The `.wide` variant (130pt, left-aligned, 10/12,
            // L833) applies only inside a `.prow` and does not
            // govern this field, so it is not used here. The
            // keyboard is the default text keyboard, not the
            // field's decimal-pad default.
            PlatonPInput(placeholder: "Program name", text: $programName, keyboardType: .default)
            if let generation {
                ForEach(generation.notes, id: \.self) { note in
                    Text(note)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                        .padding(.top, 12)
                }
                ForEach(summaryDays(generation), id: \.weekday) { day in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(day.isRest ? weekdayName(day.weekday) : day.workoutName)
                                .font(.system(size: PlatonType.body, weight: .bold))
                                .foregroundStyle(PlatonColor.text)
                            Text(day.isRest ? "Rest day" : weekdayName(day.weekday))
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                        }
                        ForEach(Array(day.exercises.enumerated()), id: \.offset) { offset, exercise in
                            let name = ExerciseLibrary.loadAll().first { $0.id == exercise.exerciseId }?.name ?? exercise.exerciseId
                            HStack(spacing: 12) {
                                Text(name)
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(PlatonColor.text)
                                Spacer()
                                Text("\(exercise.sets) × \(exercise.repRangeLower)–\(exercise.repRangeUpper)")
                                    .font(.system(size: PlatonType.sub, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 7)
                            if offset < day.exercises.count - 1 {
                                Rectangle()
                                    .fill(PlatonColor.line)
                                    .frame(height: 1)
                            }
                        }
                    }
                    .padding(.top, 16)
                }
            }
            Button("Start This Program") { saveProgram(start: true) }
                .platonPrimary()
                .disabled(programName.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.top, 14)
            Button("Save to Library") { saveProgram(start: false) }
                .buttonStyle(PgmGhostButtonStyle(minHeight: 50))
                .disabled(programName.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.top, 10)
        }
    }

    /// Generation days in Monday-first order, rest days included
    /// (the reference summary iterates `order2 = [1, 2, 3, 4, 5, 6,
    /// 0]`, Monday-first in JS weekday numbering).
    private func summaryDays(_ generation: ProgramGeneration) -> [ProgramDay] {
        generation.days.sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
    }

    private func weekdayName(_ weekday: Int) -> String {
        Calendar.current.weekdaySymbols[weekday - 1]
    }

    private func saveProgram(start: Bool) {
        guard let generation else { return }
        // First-run exit (Patch 24 contract): BOTH finish paths —
        // "Start This Program" and "Save to Library" — clear the
        // flag and enter the app. Normal launches (isFirstRun
        // false) never touch the flag.
        if isFirstRun {
            UserDefaults.standard.set(false, forKey: ProfileSetupView.firstRunNeedsProgramKey)
        }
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

// MARK: - Program local styles (Patch 59, Patch 67)
//
// The `.wk-type` / `.pgm-*` / `.exrow` / `.tm-chip` surfaces below
// are DISTINCT surfaces with their own reference values — they are
// deliberately NOT composed from `PlatonButtonStyle` (52pt/700),
// `PlatonCard` (14/16 padding), or `PlatonOptionRow` (56pt, always
// a checkmark when selected). The single-select wizard steps
// render `.pg-goal-opt` rows via `optionRow` / `PgGoalOptRowStyle`
// (Patch 67, V-74); `.wk-type` geometry applies only to the
// day-grid and chiprow steps. Each surface is built locally from
// tokens.

/// `.pg-goal-opt` row (v.126 L2417–L2432, governing `.sel`
/// L2432): surface fill, 1px transparent border, radius 18,
/// padding 14/16, min-height 56 (the §D unified rule L2637–2641:
/// `min-height: var(--row-btn-h)` = 56px — the base 52 is
/// superseded); selected: link-soft-2 fill + link border. The inset ring in `.sel` has no SwiftUI
/// equivalent and is not rendered (the 1pt border is the
/// approximation, as in `PlatonOptionRowStyle`). The label
/// (`.tn` / `.td` / `.theme-check`) is built by `optionRow`;
/// this style carries only geometry, fill, and border, and
/// makes the whole row rect tappable (`.contentShape`, the
/// Patch 42 dead-zone fix). Pressed opacity 0.8.
private struct PgGoalOptRowStyle: ButtonStyle {
    var isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
            .background(isSelected ? PlatonColor.linkSoft2 : PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                    .stroke(isSelected ? PlatonColor.accent : .clear, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// `.wk-type` (v.126 L1274–L1278 base, geometry governed by the
/// LATER unified rule L2642): surface bg, 1px transparent
/// border, radius 16, 600/16, padding 14/12, min-height 52;
/// selected: glass-line border, link-soft bg, link-light text.
/// Variants via parameters: day-grid (12/4, centered, L2965) and
/// chip rows (10/14, content-sized, L2963) — the more-specific
/// rules govern those, so their paddings are unchanged.
/// Pressed opacity 0.8. (Patch 67, V-89: L2642 supersedes the
/// base 15/12 + radius 18.)
private struct WkTypeButtonStyle: ButtonStyle {
    var isSelected: Bool
    var verticalPadding: CGFloat = 14
    var horizontalPadding: CGFloat = 12
    var centered: Bool = false
    var fullWidth: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .semibold))
            .foregroundStyle(isSelected ? PlatonColor.linkLight : PlatonColor.text)
            .multilineTextAlignment(centered ? .center : .leading)
            .padding(.vertical, verticalPadding)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 52, alignment: centered ? .center : .leading)
            .background(isSelected ? PlatonColor.linkSoft : PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(isSelected ? PlatonColor.glassLine : .clear, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// `.pgm-ghostbtn` (v.126 L2957): full width, line border,
/// surface-2 bg, text color, 700/16, radius 99, disabled opacity
/// 0.45, pressed 0.8. `minHeight` is 50 for the summary Save
/// button and 52 for the footer Back button (`.pgm-foot`
/// L2971); call sites control width (110 for the foot Back).
private struct PgmGhostButtonStyle: ButtonStyle {
    var minHeight: CGFloat = 52

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(PlatonColor.surface2)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(PlatonColor.line, lineWidth: 1))
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
    }
}

/// `.ed-rest` (v.126 L2990–L2991): min-height 38, padding 0/14,
/// radius 99, 700/12. Off: line border + surface-2 + text.
/// On: link-soft bg + link-light text + glass-line border.
/// Interactive in the day editor (toggles rest/training);
/// display-only in the week editor (`action` nil).
private struct EdRestPill: View {
    var isRest: Bool
    var action: (() -> Void)? = nil

    var body: some View {
        Group {
            if let action {
                Button(action: action) { label }
                    .buttonStyle(.plain)
            } else {
                label
            }
        }
    }

    private var label: some View {
        Text(isRest ? "Rest day" : "Training")
            .font(.system(size: PlatonType.footnote, weight: .bold))
            .foregroundStyle(isRest ? PlatonColor.linkLight : PlatonColor.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(isRest ? PlatonColor.linkSoft : PlatonColor.surface2)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(isRest ? PlatonColor.glassLine : PlatonColor.line, lineWidth: 1)
            )
    }
}

/// `.pgm-badge` (v.126 L2982): link-bg gradient + link-ink,
/// 12/700, padding 3/9, radius 99. Not `PlatonChip` (11/700
/// uppercase, different geometry).
private struct PgmBadge: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: PlatonType.footnote, weight: .bold))
            .foregroundStyle(PlatonColor.buttonInk)
            .padding(.vertical, 3)
            .padding(.horizontal, 9)
            .background(PlatonGradient.primaryButton)
            .clipShape(Capsule())
    }
}

/// `.pgm-cardbtns button` (v.126 L2983–L2986): flex 1,
/// min-width 86, min-height 44, radius 99, 700/14; normal =
/// line border + surface-2 + text; primary = link-bg/link-ink,
/// no border; danger = same geometry, danger text.
private struct PgmCardButtonStyle: ButtonStyle {
    enum Variant {
        case normal
        case primary
        case danger
    }

    var variant: Variant = .normal

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.sub, weight: .bold))
            .foregroundStyle(foreground)
            .frame(minWidth: 86, maxWidth: .infinity, minHeight: 44)
            .background(background)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(variant == .primary ? .clear : PlatonColor.line, lineWidth: 1)
            )
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
    }

    private var foreground: Color {
        switch variant {
        case .normal: return PlatonColor.text
        case .primary: return PlatonColor.buttonInk
        case .danger: return PlatonColor.danger
        }
    }

    @ViewBuilder
    private var background: some View {
        if variant == .primary {
            PlatonGradient.primaryButton
        } else {
            PlatonColor.surface2
        }
    }
}

/// `.tm-chip` (v.126 L1324–L1334): 250 wide, card bg/border
/// (glass-line + card shadow), radius 18, padding 12/16/12/12,
/// gap 14; art tile 100×108, radius 12, surface-2, holding the
/// first exercise's thumbnail for the group (no muscle-art
/// component exists in this file — the thumbnail is the honest
/// substitute, flagged device-only); name 600/14; meta
/// "N% of the work" muted 12/500 tabular, margin-top 2. The
/// card shadow is `--card-shadow` (Light rgba(31,78,140,0.13),
/// Dark black 0.35; radius 34, y 14) — the same values Phase 1
/// fixed for `PlatonCard`.
private struct TargetMuscleChip: View {
    var group: String
    var percent: Int
    var exerciseId: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(PlatonColor.surface2)
                ExerciseThumbnailView(exerciseId: exerciseId, showsFallbackBorder: false)
            }
            .frame(width: 100, height: 108)
            VStack(alignment: .leading, spacing: 0) {
                Text(group.capitalized)
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                    .lineLimit(1)
                Text("\(percent)% of the work")
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 2)
            }
        }
        .frame(width: 250)
        .padding(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 16))
        .background(.ultraThinMaterial)
        .background(PlatonCardBackground())
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                .stroke(PlatonColor.glassLine, lineWidth: 1)
        )
        .shadow(color: shadowColor, radius: 34, x: 0, y: 14)
    }

    private var shadowColor: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.35)
            : Color(red: 0.122, green: 0.306, blue: 0.549).opacity(0.13)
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

                        // UM-25: the header renders only when
                        // the list below it is non-empty — with
                        // exactly one active program it sat over
                        // zero rows.
                        if !programs.filter({ !$0.isActive }).isEmpty {
                            Text("My Programs")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                        }
                        if programs.isEmpty {
                            PlatonEmptyState(message: "No programs yet. Build your first one below.", systemImage: "dumbbell")
                        }
                        // Patch 28: the active program is NOT listed
                        // again here. It already has its own card
                        // under "Active Program" above; listing
                        // `programs` unfiltered rendered the active
                        // card twice (sweep §6 / §14, confirmed
                        // outstanding). With no active program the
                        // filter is the identity, so every program
                        // still appears exactly once.
                        ForEach(programs.filter { !$0.isActive }) { program in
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
                // Patch 24 single-stack rule: sub-screens PUSH onto
                // this NavigationStack (no nested sheets). The
                // wizard renders without its own stack (`isPushed`)
                // so the system back arrow is the way back; the
                // week editor likewise has no stack of its own.
                .navigationDestination(isPresented: $showWizard) {
                    ProgramSetupWizardView(isPushed: true) { _ in }
                }
                .navigationDestination(isPresented: Binding(
                    get: { viewingProgram != nil },
                    set: { if !$0 { viewingProgram = nil } }
                )) {
                    if let program = viewingProgram {
                        ProgramWeekEditorView(program: program)
                    }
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

    /// `.pgm-card` (v.126 L2979–L2986, L43138–L43142): surface
    /// bg, line border, radius 18, padding 14/16; margin-top 12
    /// comes from the list stack's 12pt gap — none is added here.
    /// Title `.pc-t` (700/16) with the badge inline after the
    /// name (no spacer — the reference puts the badge directly
    /// after the title); subtitle `.pc-s` (muted 14/500, top
    /// margin 3); button row `.pgm-cardbtns` (gap 8, top margin
    /// 12) via `PgmCardButtonStyle`. The button SET and order
    /// (View / Start / Delete) and the "Active Program" / "My
    /// Programs" headers are unchanged — only geometry moves.
    /// "Get a new program" / "Build program from scratch" are
    /// untouched (no quoted values for them).
    private func programCard(_ program: TrainingProgram) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(program.name)
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .foregroundStyle(PlatonColor.text)
                if program.isActive {
                    PgmBadge(text: "Active")
                } else if program.isCustom {
                    PgmBadge(text: "Custom")
                }
            }
            let trainingDays = program.days.filter { !$0.isRest }
            Text("\(trainingDays.count) days a week · Created \(program.createdAt, format: .dateTime.month().day().year())")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, 3)
            HStack(spacing: 8) {
                Button("View") { viewingProgram = program }
                    .buttonStyle(PgmCardButtonStyle(variant: .normal))
                if !program.isActive {
                    Button("Start this program") { activate(program) }
                        .buttonStyle(PgmCardButtonStyle(variant: .primary))
                }
                Button("Delete", role: .destructive) {
                    programToDelete = program
                    showDeleteConfirm = true
                }
                .buttonStyle(PgmCardButtonStyle(variant: .danger))
            }
            .padding(.top, 12)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                .stroke(PlatonColor.line, lineWidth: 1)
        )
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

    // Patch 24: no NavigationStack of its own — this view is
    // only ever pushed from ProgramsView, so the host stack
    // provides the chrome and the system back arrow.
    var body: some View {
        PlatonSheet {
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
                                    .platonField()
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
                        // Bare `.pgm-edday` rows (v.126 L2987–L2991):
                        // no card. Row gap 18 (`.pgm-edday`
                        // margin-top 18); the 6pt top padding
                        // composes with the outer stack's 12pt gap
                        // to give the first row its 18pt top
                        // margin. `.ed-dow`: short weekday label,
                        // 700/16, 38 wide. Training detail: name
                        // 600/16 + "· N exercises" muted 14/500.
                        // Rest rows show the display-only `.ed-rest`
                        // pill in its on-state instead of detail
                        // text (the interactive control lives in
                        // the day editor). Chevron 17pt faint.
                        // Navigation behavior is unchanged.
                        VStack(spacing: 18) {
                            ForEach(mondayFirstDays) { day in
                                Button {
                                    editingWeekday = day.weekday
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(Calendar.current.shortWeekdaySymbols[day.weekday - 1])
                                            .font(.system(size: PlatonType.body, weight: .bold))
                                            .foregroundStyle(PlatonColor.text)
                                            .frame(width: 38, alignment: .leading)
                                        if day.isRest {
                                            EdRestPill(isRest: true)
                                        } else {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(day.workoutName)
                                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                                    .foregroundStyle(PlatonColor.text)
                                                Text("\(day.exercises.count) exercises")
                                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                                    .foregroundStyle(PlatonColor.muted)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 17))
                                            .foregroundStyle(PlatonColor.faint)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 6)
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .background(PlatonField())
                .navigationTitle("View program")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                // Pushed page (UM-22): back chevron is the exit;
                // no Done toolbar item. The Programs list behind
                // it keeps the sheet's Done.
                // Patch 24: the day editor PUSHES (no nested
                // sheet). It renders without its own stack when
                // pushed (`isPushed`), so the back arrow works.
                .navigationDestination(isPresented: Binding(
                    get: { editingWeekday != nil },
                    set: { if !$0 { editingWeekday = nil } }
                )) {
                    if let weekday = editingWeekday {
                        ProgramDayEditorView(program: program, weekday: weekday, isPushed: true) {}
                    }
                }
        }
    }
}

// MARK: - Day editor

/// Edits one program day: name, rest toggle, and the exercise list
/// (add from the library, set counts, rep ranges, remove). Saving
/// writes the day back into the program. Patch 24: when pushed
/// (`isPushed`, from the week editor) the host NavigationStack
/// provides the chrome; when sheet-presented (Workout tab) it
/// provides its own, as before. The exercise picker PUSHES in
/// either mode.
struct ProgramDayEditorView: View {
    var program: TrainingProgram
    var weekday: Int
    /// True when pushed onto a host NavigationStack: render
    /// without a NavigationStack of its own.
    var isPushed: Bool = false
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
        if isPushed {
            // Glass field background is the pushed-page chrome
            // (UH-1); sheet mode keeps the opaque sheet
            // background.
            PlatonSheet { dayEditorContent.background(PlatonField()) }
        } else {
            PlatonSheet {
                NavigationStack { dayEditorContent }
            }
        }
    }

    private var dayEditorContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // `.ed-rest` pill (v.126 L2990–L2991) replaces
                // the Toggle: label "Rest day" when on /
                // "Training" when off. Show/hide behavior is
                // unchanged.
                HStack {
                    Text(Calendar.current.weekdaySymbols[weekday - 1])
                        .font(.system(size: PlatonType.title2, weight: .semibold))
                    Spacer()
                    EdRestPill(isRest: isRest) { isRest.toggle() }
                }
                if !isRest {
                    TextField("Workout name (e.g. Push)", text: $workoutName)
                        .platonField()
                    if !exercises.isEmpty {
                        targetMusclesBlock
                    }
                    VStack(spacing: 8) {
                        ForEach(exercises.indices, id: \.self) { index in
                            exerciseRow(index: index)
                        }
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
            // Cancel only in sheet mode (UM-22): pushed pages
            // use the back chevron. Save day is an in-body
            // commit and stays in both modes.
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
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
        // Patch 24: the exercise picker PUSHES (no nested sheet);
        // the picker has no NavigationStack of its own.
        .navigationDestination(isPresented: $showPicker) {
            ProgramExercisePickerView { entry in
                let range = defaultRepRange(for: entry) ?? 8...12
                exercises.append(ProgramExercise(exerciseId: entry.id, sets: 3, repRangeLower: range.lowerBound, repRangeUpper: range.upperBound))
            }
        }
    }

    /// "Target Muscles" row (Patch 59, W-27 reinterpretation —
    /// see the fix log): the reference `.tm-row` / `.tm-chip`
    /// (v.126 L1318–L1334, `renderWoBody` L36724, `wkTargetsFor`
    /// L36396) is the Target Muscles row of the workout-detail
    /// sheet, NOT a templates row — no template data exists
    /// natively, so no template entries are invented. Shares are
    /// computed from this day's own exercises exactly per
    /// `wkTargetsFor`: count per muscle group (the entry's
    /// `group`), percent = count / total × 100 rounded, percent
    /// descending with first-seen order breaking ties, top 4.
    /// Exercises whose id is no longer in the library are skipped
    /// (the reference would have no group for them either). The
    /// heading is `.wo-sec` (v.126 L1311: 18/700, tracking
    /// −0.27pt, margin 26 0 14): the 26 top is the outer 12pt
    /// gap + 14 here, the 14 bottom is the row's top padding,
    /// and the row's own 4/2/12 padding is carried inside the
    /// scroll row. The horizontal scroll has no indicators;
    /// snap behavior is not reproduced (no scroll-target API
    /// precedent in the codebase).
    private var targetMuscles: [(group: String, percent: Int, exerciseId: String)] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        var firstExercise: [String: String] = [:]
        for exercise in exercises {
            guard let entry = library.first(where: { $0.id == exercise.exerciseId }) else { continue }
            if counts[entry.group] == nil {
                order.append(entry.group)
                firstExercise[entry.group] = entry.id
            }
            counts[entry.group, default: 0] += 1
        }
        let total = counts.values.reduce(0, +)
        guard total > 0 else { return [] }
        let ranked = order.enumerated().map { index, group in
            (
                group: group,
                percent: Int((Double(counts[group]!) / Double(total) * 100).rounded()),
                exerciseId: firstExercise[group]!,
                firstIndex: index
            )
        }
        .sorted {
            if $0.percent != $1.percent { return $0.percent > $1.percent }
            return $0.firstIndex < $1.firstIndex
        }
        return Array(ranked.prefix(4)).map { (group: $0.group, percent: $0.percent, exerciseId: $0.exerciseId) }
    }

    private var targetMusclesBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Target Muscles")
                .font(.system(size: PlatonType.title3, weight: .bold))
                .tracking(-0.27)
                .foregroundStyle(PlatonColor.text)
                .padding(.top, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(targetMuscles, id: \.group) { target in
                        TargetMuscleChip(group: target.group, percent: target.percent, exerciseId: target.exerciseId)
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 2, bottom: 12, trailing: 2))
            }
            .padding(.top, 14)
        }
    }

    /// `.exrow` geometry (v.126 L1342–L1361): surface bg,
    /// transparent border, radius 24, padding 9/16, min-height
    /// 80, 60×60 thumb tile (surface-2, line border, radius 12)
    /// holding the 48pt `ExerciseThumbnailView` centered, name
    /// `.exn` 600/16 tracking −0.16pt, subline `.exs` muted
    /// 14/500 tabular ("N sets · A–B reps", the sets run
    /// semibold in the text color), delete as a 36×36 surface-2
    /// muted circle with a 17pt trash glyph, thumb-to-text gap
    /// 13. The steppers are RETAINED verbatim (labels, bindings,
    /// ranges 1...8 / 1...30, clamping, UM-26 vertical full-width
    /// layout): the editor must keep editing, and the
    /// `.pgm-edrow` number-input pattern is not in scope.
    private func exerciseRow(index: Int) -> some View {
        let exercise = exercises[index]
        let name = library.first { $0.id == exercise.exerciseId }?.name ?? exercise.exerciseId
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(PlatonColor.surface2)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(PlatonColor.line, lineWidth: 1)
                        )
                    ExerciseThumbnailView(exerciseId: exercise.exerciseId)
                }
                .frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .tracking(-0.16)
                        .foregroundStyle(PlatonColor.text)
                    (Text("\(exercise.sets) sets")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                     + Text(" · \(exercise.repRangeLower)–\(exercise.repRangeUpper) reps")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted))
                        .monospacedDigit()
                }
                Spacer()
                Button(role: .destructive) {
                    exercises.remove(at: index)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 17))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: 36, height: 36)
                        .background(PlatonColor.surface2)
                        .clipShape(Circle())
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
            // Vertical full-width stepper rows (UM-26):
            // side-by-side steppers truncated each other's
            // labels/buttons at larger Dynamic Type.
            VStack(spacing: 4) {
                Stepper("From: \(exercise.repRangeLower)", value: Binding(
                    get: { exercises[index].repRangeLower },
                    set: {
                        exercises[index].repRangeLower = min($0, exercises[index].repRangeUpper)
                    }
                ), in: 1...30)
                .frame(maxWidth: .infinity, alignment: .leading)
                Stepper("To: \(exercise.repRangeUpper)", value: Binding(
                    get: { exercises[index].repRangeUpper },
                    set: {
                        exercises[index].repRangeUpper = max($0, exercises[index].repRangeLower)
                    }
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
/// Add: each selection is handed to `onAdd` in order. Patch 24:
/// no NavigationStack of its own — only ever pushed from the day
/// editor and the accessory editor, so the host stack provides
/// the chrome and the system back arrow.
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
            VStack(spacing: 0) {
                    PlatonSearchField(placeholder: "Search exercises", text: $query)
                        .padding(PlatonLayout.margin)
                    // `.pgm-pickrow` rows (v.126 L3000–L3002,
                    // L43187): gap 10, no bg/border, bottom
                    // divider on every row, padding 11/2; name
                    // `.pk-n` 14/600 flex-1; meta `.pk-m` muted
                    // 12/500 — the native meta content ("group ·
                    // equipment") is kept as the analog of the
                    // reference's "muscle · equipment". The
                    // selection checkmark is RETAINED as the
                    // existing affordance (no reference
                    // selected-state is quoted for pickrows).
                    // The quoted empty note renders when no
                    // entries match. `List` is replaced by a
                    // plain scroll stack: the reference rows are
                    // not list rows, and `List` chrome (insets,
                    // separators) would fight the quoted
                    // geometry. Multi-select logic is unchanged.
                    ScrollView {
                        VStack(spacing: 0) {
                            if entries.isEmpty {
                                Text("No exercises match that search.")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.faint)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, PlatonLayout.margin)
                                    .padding(.top, 12)
                            }
                            ForEach(entries, id: \.id) { entry in
                                Button {
                                    if let index = selected.firstIndex(of: entry) {
                                        selected.remove(at: index)
                                    } else {
                                        selected.append(entry)
                                    }
                                } label: {
                                    VStack(spacing: 0) {
                                        HStack(spacing: 10) {
                                            Text(entry.name)
                                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                                .foregroundStyle(PlatonColor.text)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            Text("\(entry.group) · \(entry.equipment)")
                                                .font(.system(size: PlatonType.footnote, weight: .medium))
                                                .foregroundStyle(PlatonColor.muted)
                                                .lineLimit(1)
                                            if selected.contains(entry) {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(PlatonColor.accent)
                                            }
                                        }
                                        .padding(.vertical, 11)
                                        .padding(.horizontal, 2)
                                        Rectangle()
                                            .fill(PlatonColor.line)
                                            .frame(height: 1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Button("Add \(selected.count) exercise\(selected.count == 1 ? "" : "s")") {
                        for entry in selected { onAdd(entry) }
                        dismiss()
                    }
                    .platonPrimary()
                    .disabled(selected.isEmpty)
                    .padding(.top, 10)
                    .padding(.horizontal, PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.margin)
                }
                .background(PlatonField())
                .navigationTitle("Add exercise")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                // Pushed page (UM-22): back chevron is the exit;
                // no Cancel toolbar item. The in-body Add button
                // is the commit and stays.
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
/// The ONE progress-dot row in this file (UM-32): no shared
/// dots component exists in Design.swift, so this single local
/// helper serves every dot site in ProgramViews (currently one:
/// the Coming Up list). Filled dots use the accent; the
/// remainder use the neutral remainder token.
private struct ReviewProgressDots: View {
    var filled: Int
    var total: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { dot in
                Circle()
                    .fill(dot < filled ? PlatonColor.accent : PlatonColor.remainder)
                    .frame(width: 10, height: 10)
            }
        }
    }
}

struct ProgressReviewsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \WorkoutSession.date) private var sessions: [WorkoutSession]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var reviewingWorkout: String?
    /// Review rows cached by block key (UM-30, caller-side
    /// hoist): the exact rows rendered on first appear are
    /// reused, so a parent re-render cannot mint fresh row
    /// UUIDs and resurrect decided Confirm/Keep buttons. The
    /// stable-identity keying inside QuickOptimizationsView
    /// itself is that file's fix; this cache is what this file
    /// can do without touching it.
    @State private var cachedReviewRows: [String: [OptimizationRow]] = [:]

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

                        // UM-25: the header renders only when
                        // the list below it is non-empty.
                        if !comingUp.isEmpty {
                            Text("Coming Up")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            ForEach(comingUp, id: \.name) { item in
                                PlatonCard {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(item.name)
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                        HStack(spacing: 6) {
                                            ReviewProgressDots(filled: item.count % 4, total: 4)
                                            Text("\(item.count % 4) of 4")
                                                .font(.system(size: PlatonType.sub))
                                                .foregroundStyle(.secondary)
                                        }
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
                // Patch 24: the review PUSHES (no nested sheet).
                // CORRECTION (Patch 28): the Patch 24 comment here
                // claimed QuickOptimizationsView still carried its
                // own NavigationStack. Its header in the current
                // tree states it has none — the caller presents it
                // inside the flow's single NavigationStack — and a
                // grep of that file finds no NavigationStack, so
                // this push IS single-stack as written. No change
                // needed; the stale claim is corrected, not the
                // navigation.
                .navigationDestination(isPresented: Binding(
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

    /// The review view for one workout, from the shared plateau
    /// computation (kept in a helper so the push destination stays a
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
        let cacheKey = blockKey + (alreadyConsumed ? "#consumed" : "#ready")
        let review = plateauReviewRows(workoutName: name, priorSessions: prior, currentExercises: [], program: activeProgram, weekday: reviewWeekday)
        let freshRows: [OptimizationRow] = alreadyConsumed
            ? review.rows.map {
                OptimizationRow(
                    exerciseId: $0.exerciseId, exerciseName: $0.exerciseName,
                    suggestion: $0.suggestion, change: $0.change, showsDecisionButtons: false
                )
            }
            : review.rows
        let rows = cachedReviewRows[cacheKey] ?? freshRows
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
        .onAppear {
            // Hoist row identity (UM-30): cache the exact rows
            // rendered on first appear, so later re-renders reuse
            // their UUIDs instead of minting fresh ones.
            if cachedReviewRows[cacheKey] == nil {
                cachedReviewRows[cacheKey] = freshRows
            }
        }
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
                // Patch 24 single-stack rule: the editor and the
                // wizard PUSH (no nested sheets). Both render
                // without their own NavigationStack when pushed
                // (editor: stack-less; wizard: `isPushed`).
                .navigationDestination(isPresented: $showEditor) {
                    if let program = activeProgram {
                        AccessoryRoutineEditorView(program: program, routine: editingRoutine ?? AccessoryRoutine(name: ""))
                    }
                }
                .navigationDestination(isPresented: $showWizard) {
                    ProgramSetupWizardView(isPushed: true) { _ in }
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
                // RETAINED (Patch 24, flagged to the coordinator):
                // opening a routine starts a live workout, which is
                // a full-screen flow (the Workout tab presents live
                // workouts the same way). It is not a sheet stack,
                // and pushing a workout onto the navigation stack
                // would change its full-screen semantics — a
                // coordinator/Worker C decision, not a silent one.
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
/// Patch 24: no NavigationStack of its own — only ever pushed from
/// AccessoryWorkoutsView, so the host stack provides the chrome
/// and the system back arrow. The exercise picker PUSHES.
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
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    TextField("Routine name (e.g. Arms)", text: $name)
                            .platonField()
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
                .background(PlatonField())
                .navigationTitle("Accessory workout")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                // Always pushed (UM-22): back chevron is the
                // exit; no Cancel toolbar item. Save routine is
                // an in-body commit and stays.
                .onAppear {
                    guard !loaded else { return }
                    loaded = true
                    name = routine.name
                    exercises = routine.exercises
                }
                // Patch 24: the exercise picker PUSHES (no nested
                // sheet); the picker has no NavigationStack of its own.
                .navigationDestination(isPresented: $showPicker) {
                    ProgramExercisePickerView { entry in
                        let range = defaultRepRange(for: entry) ?? 8...12
                        exercises.append(ProgramExercise(exerciseId: entry.id, sets: 3, repRangeLower: range.lowerBound, repRangeUpper: range.upperBound))
                    }
                }
        }
    }

    /// One routine exercise, with the same working sets and
    /// rep-range steppers as the day editor: sets 1–8, From/To
    /// clamped against each other. The picker appends the honest
    /// defaults (3 sets, the exercise's default rep range); the
    /// steppers here are what make a different choice stick.
    ///
    /// Row geometry mirrors the day editor's `.exrow` rebuild
    /// (Patch 59, W-18 extension — same row type, same quoted
    /// values); the steppers are retained verbatim, as there.
    private func exerciseRow(index: Int) -> some View {
        let exercise = exercises[index]
        let entryName = ExerciseLibrary.loadAll().first { $0.id == exercise.exerciseId }?.name ?? exercise.exerciseId
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(PlatonColor.surface2)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(PlatonColor.line, lineWidth: 1)
                        )
                    ExerciseThumbnailView(exerciseId: exercise.exerciseId)
                }
                .frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entryName)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .tracking(-0.16)
                        .foregroundStyle(PlatonColor.text)
                    (Text("\(exercise.sets) sets")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                     + Text(" · \(exercise.repRangeLower)–\(exercise.repRangeUpper) reps")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted))
                        .monospacedDigit()
                }
                Spacer()
                Button(role: .destructive) {
                    exercises.remove(at: index)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 17))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: 36, height: 36)
                        .background(PlatonColor.surface2)
                        .clipShape(Circle())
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
            // Vertical full-width stepper rows (UM-26):
            // side-by-side steppers truncated each other's
            // labels/buttons at larger Dynamic Type.
            VStack(spacing: 4) {
                Stepper("From: \(exercise.repRangeLower)", value: Binding(
                    get: { exercises[index].repRangeLower },
                    set: {
                        exercises[index].repRangeLower = min($0, exercises[index].repRangeUpper)
                    }
                ), in: 1...30)
                .frame(maxWidth: .infinity, alignment: .leading)
                Stepper("To: \(exercise.repRangeUpper)", value: Binding(
                    get: { exercises[index].repRangeUpper },
                    set: {
                        exercises[index].repRangeUpper = max($0, exercises[index].repRangeLower)
                    }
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
