import SwiftUI
import SwiftData

// MARK: - Program setup wizard
//
// First-run program setup, following the reference flow (v.126,
// `WZ_STEPS`, L42919): availability -> days per week -> muscle
// priority -> upper/lower emphasis -> training types -> split ->
// gym -> equipment -> injuries -> summary. Finishing saves a
// TrainingProgram (active when "Start This Program", library-only
// when "Save to Library"). The summary shows the generated days
// and the generation notes.
//
// The reference generation mapping (templates, slot filling,
// equipment/injury filtering, spaced day picking, default naming)
// lives in the reference JS `generateProgram` (L42832+) and
// CANNOT be rebuilt faithfully from this file alone: the native
// generator (`generateProgram` in Logic/ProgramTemplates.swift,
// another worker's file) uses curated kind pools, a single-select
// priority, tag-based equipment matching with a relaxed fallback,
// and id-substring injury exclusions. This wizard therefore
// collects the reference's 10 answers verbatim and ADAPTS them to
// the current generator (see `generate()` for the exact mapping
// and its flagged gaps); it does not invent option sets,
// descriptions, or generation rules.
//
// Navigation (Patch 24, single-stack rule): the wizard's steps
// live in ONE NavigationStack/flow with the shared `.sheet-top`
// chrome and an in-flow Back/Continue foot; there are no nested
// sheets inside the wizard. When pushed from Programs/Accessory
// views it renders without its own NavigationStack (`isPushed`);
// when presented as a sheet (Workout tab, Dashboard first-run)
// it provides its own. First-run mode (`isFirstRun`) has no
// Cancel/close control and is interactive-dismiss-disabled: the
// only way out is finishing via "Start This Program" or "Save to
// Library", which clears the first-run flag (see `saveProgram`).
// Normal launches keep normal dismiss behaviour.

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
        case avail, days, priority, ul, types, split, gym, equip, injuries, summary
    }

    /// Reference wizard answers (v.126 `openWizard`, L42960–42966):
    /// availability defaults to Mon–Fri, days defaults to 4,
    /// types default to ["Build muscle"], split defaults to
    /// "auto", gym defaults to "full". `answers` carries only
    /// what the native generator consumes; the reference-shaped
    /// answers below are mapped onto it in `generate()`.
    @State private var answers = ProgramAnswers(availableWeekdays: [2, 3, 4, 5, 6])
    @State private var stepIndex = 0
    /// Days per week (`.pgm-stepper`, L42996+): 2...min(6,
    /// available days), default 4.
    @State private var daysPerWeek = 4
    /// Prioritized muscles (`PGM_PRIORITIES`, L42937), multi-select.
    @State private var priority: Set<String> = []
    @State private var emphasis: ProgramEmphasis = .balanced
    /// Training types (`PGM_TYPES`, L42938), multi-select.
    @State private var types: Set<String> = ["Build muscle"]
    /// Split id (`PGM_SPLITS`, L42939–42945), default "auto".
    @State private var splitId = "auto"
    /// Gym id (`PGM_GYMS`, L42773–42778), default "full".
    @State private var gymId = "full"
    /// Equipment ids (`PGM_EQUIP`, L42761–42771), seeded from the
    /// gym preset (see `applyGymPreset`).
    @State private var equipIds: Set<String> = ["barbell", "dumbbell", "cable", "machine", "smith", "ezbar", "kb", "trx", "band", "bench"]
    /// Injuries yes/no (`wz.injuriesYN`): nil until answered.
    @State private var injuriesYN: String?
    /// Injured areas (`PGM_INJURY_AREAS`, L42779), multi-select.
    @State private var injuryAreas: Set<String> = []
    @State private var generation: ProgramGeneration?
    @State private var programName = ""

    private var steps: [Step] {
        [.avail, .days, .priority, .ul, .types, .split, .gym, .equip, .injuries, .summary]
    }

    private var step: Step { steps[min(stepIndex, steps.count - 1)] }

    /// `wizValid` (v.126 L42967–42972): only avail, types, and
    /// injuries gate. Days is clamped by its stepper, priority is
    /// optional, and split/gym/equip carry defaults.
    private var canContinue: Bool {
        switch step {
        case .avail:
            return answers.availableWeekdays.count >= 2
        case .types:
            return !types.isEmpty
        case .injuries:
            return injuriesYN == "no" || (injuriesYN == "yes" && !injuryAreas.isEmpty)
        case .days, .priority, .ul, .split, .gym, .equip, .summary:
            return true
        }
    }

    var body: some View {
        if isPushed {
            // Host NavigationStack provides the chrome: no nested
            // stack, so the back circle works and there is exactly
            // one NavigationStack in the flow. The chrome paints
            // the field background (Patch 73, SH-02).
            PlatonSheet {
                wizardContent
                    .platonSheetTopChrome(title: "Create a program", onBack: wizardBack, paintsField: true) { EmptyView() }
            }
        } else {
            PlatonSheet {
                NavigationStack {
                    wizardContent
                        .platonSheetTopChrome(title: "Create a program", onBack: wizardBack, paintsField: false) { EmptyView() }
                }
            }
            // First-run mode only: the sheet cannot be swiped away.
            // Programmatic dismiss on finishing still works, and
            // normal launches are unaffected (flag is false).
            .interactiveDismissDisabled(isFirstRun)
        }
    }

    /// The chrome bar's back action (reference `wizGoBack`,
    /// L43114–43117): step back while inside the flow; on the
    /// first step, exit — except in first-run mode, where there
    /// is no exit before finishing (the chrome back then does
    /// nothing). The swipe-back gesture cannot be intercepted in
    /// SwiftUI and still pops a pushed wizard; that pre-existing
    /// hole is unchanged.
    private func wizardBack() {
        if stepIndex > 0 {
            stepIndex -= 1
        } else if !isFirstRun {
            dismiss()
        }
    }

    /// The wizard flow itself, shared by the sheet and pushed
    /// presentations: one ScrollView, the 10-segment steps bar,
    /// `.pgm-q` title, `.set-note` subtitle, step content, and
    /// the in-content `.pgm-foot` (hidden on the summary step,
    /// where the reference hides the whole foot, L43046+ and
    /// `wizFoot.hidden = s === "summary"`, L43099). The chrome
    /// bar above is the only top chrome; there is no Cancel
    /// toolbar item — the chrome back is the exit (see
    /// `wizardBack`).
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
                    case .avail: availStep
                    case .days: daysStep
                    case .priority: priorityStep
                    case .ul: ulStep
                    case .types: typesStep
                    case .split: splitStep
                    case .gym: gymStep
                    case .equip: equipStep
                    case .injuries: injuriesStep
                    case .summary: summaryStep
                    }
                }
                .padding(.top, 14)

                // `.pgm-foot` (v.126 L2969–2972): gap 10,
                // margin-top 22, Back ghost 110×52, Continue
                // flex-1. HIDDEN on the summary step (the
                // reference hides the whole foot there; the
                // summary's own Start/Save buttons are the way
                // forward, and the chrome back is the way back).
                // The foot button reads "Cancel" on the first
                // step and "Back" after it (`wizBack.textContent`,
                // L43100); on the first step it exits the flow
                // (first-run excepted — see `wizardBack`).
                if step != .summary {
                    HStack(spacing: 10) {
                        Button(stepIndex == 0 ? "Cancel" : "Back") { wizardBack() }
                            .buttonStyle(PgmGhostButtonStyle(minHeight: 52))
                            .frame(width: 110)
                        Button("Continue") { advance() }
                            .platonPrimary()
                            .disabled(!canContinue)
                    }
                    .padding(.top, 22)
                }
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
    }

    /// `.pgm-steps` (v.126 L2958–L2960, L42989): 10 segments,
    /// gap 6, height 4, radius 99, surface-2 bg, link fill for
    /// completed/current (index ≤ stepIndex).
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

    /// `WZ_TITLES` (v.126 L42920–42924), verbatim.
    private var stepTitle: String {
        switch step {
        case .avail: return "Which days can you train?"
        case .days: return "How many days a week?"
        case .priority: return "Prioritize a muscle?"
        case .ul: return "Upper or lower body?"
        case .types: return "What kind of training?"
        case .split: return "Pick your split"
        case .gym: return "Where do you train?"
        case .equip: return "What equipment do you have?"
        case .injuries: return "Any injuries?"
        case .summary: return "Your program"
        }
    }

    /// `WZ_SUBS` (v.126 L42925–42928), verbatim.
    private var stepSubtitle: String {
        switch step {
        case .avail: return "Pick every day you could train — your program needs at least 2."
        case .days: return "Training days per week, between 2 and 6."
        case .priority: return "Optional — a prioritized muscle gets extra work wherever it fits. Tap again to undo."
        case .ul: return "Where should the emphasis sit?"
        case .types: return "Pick any that fit — Strength also adds a set to your main lifts."
        case .split: return "How your training days are organized."
        case .gym: return "This sets the equipment checklist — you can fine-tune it on the next step."
        case .equip: return "Only exercises using this equipment (plus bodyweight) go into your program."
        case .injuries: return "Exercises that load an injured area are left out of your program entirely — never swapped back in as a fallback."
        case .summary: return "Built from your answers, the exercise database, your equipment and your injury limits."
        }
    }

    private func advance() {
        if step == .avail {
            // The days stepper caps at the available count: clamp
            // now so a deselection behind us never strands a
            // days value above the cap (the reference clamps in
            // the days render, L42996–42997).
            daysPerWeek = min(max(daysPerWeek, 2), maxDaysPerWeek)
        }
        if step == .injuries {
            // Defence in depth with canContinue: never generate
            // from "Yes" with no area selected.
            guard injuriesYN == "no" || !injuryAreas.isEmpty else { return }
            generate()
        }
        stepIndex = min(stepIndex + 1, steps.count - 1)
    }

    /// The most training days the stepper can offer: min(6,
    /// available days) (reference `maxD`, L42996).
    private var maxDaysPerWeek: Int {
        min(6, answers.availableWeekdays.count)
    }

    /// Training weekdays, evenly spaced through the available
    /// days (reference `generateProgram`, L42836–42839): with n
    /// training days over the available list, day ci is
    /// `avail[floor(ci * avail.length / n)]`. When n covers the
    /// whole available list this is the list itself. Returned in
    /// Calendar weekday numbering.
    private var chosenWeekdays: Set<Int> {
        let jsAvail = answers.availableWeekdays
            .map { ($0 + 6) % 7 }
            .sorted()
        let n = min(max(daysPerWeek, 2), jsAvail.count)
        guard n > 0, !jsAvail.isEmpty else { return [] }
        var chosen: [Int] = []
        for ci in 0..<n {
            chosen.append(jsAvail[(ci * jsAvail.count) / n])
        }
        return Set(chosen.map { $0 == 0 ? 1 : $0 + 1 })
    }

    // MARK: Reference option sets (verbatim, v.126)

    /// `PGM_PRIORITIES` (L42937), in reference order.
    private let wizardPriorities = ["Chest", "Back", "Shoulders", "Biceps", "Triceps", "Quadriceps", "Hamstrings", "Glutes", "Calves", "Core"]
    /// `PGM_TYPES` (L42938), in reference order.
    private let wizardTypes = ["Strength", "Build muscle", "Athletic power", "General fitness", "Endurance"]
    /// `PGM_SPLITS` (L42939–42945): id, label, `.td`.
    private let wizardSplits: [(id: String, label: String, td: String)] = [
        ("auto", "Let the app decide", "A proven layout for your number of days."),
        ("fullbody", "Full body", "Every session trains everything — best for 2–3 days."),
        ("upperlower", "Upper / Lower", "Upper-body days alternate with lower-body days."),
        ("ppl", "Push / Pull / Legs", "Push muscles, pull muscles, then legs, on rotation."),
        ("bodypart", "Body part split", "Each day spotlights one or two muscle groups."),
    ]
    /// `PGM_GYMS` (L42773–42778): id, label, `.td`, preset
    /// equipment ids.
    private let wizardGyms: [(id: String, label: String, td: String, equip: [String])] = [
        ("full", "Full commercial gym", "Barbells, racks, cables and machines — everything is available.", ["barbell", "dumbbell", "cable", "machine", "smith", "ezbar", "kb", "trx", "band", "bench"]),
        ("machines", "Machines & cables gym", "Planet Fitness style — machines, cables, dumbbells and a Smith machine, no free barbell racks.", ["dumbbell", "cable", "machine", "smith", "band"]),
        ("home", "Home gym", "Your own setup — the checklist starts from a barbell, dumbbells, a bench and bands; adjust it next.", ["barbell", "dumbbell", "bench", "band"]),
        ("minimal", "Dumbbells & bodyweight", "Dumbbells and bodyweight movements only.", ["dumbbell", "band"]),
    ]
    /// `PGM_EQUIP` (L42761–42771): id + label. The `eq` strings
    /// are the reference equipment names each id grants; the
    /// native tag mapping in `equipTags` is the closest available
    /// analog (flagged in `generate()`).
    private let wizardEquip: [(id: String, label: String)] = [
        ("barbell", "Barbell & rack"), ("dumbbell", "Dumbbells"),
        ("cable", "Cable station"), ("machine", "Machines"),
        ("smith", "Smith machine"), ("ezbar", "EZ bar"),
        ("kb", "Kettlebells"), ("trx", "Suspension trainer"),
        ("band", "Resistance bands"), ("bench", "Bench, plates & extras"),
    ]
    /// `PGM_INJURY_AREAS` (L42779), in reference order.
    private let wizardInjuryAreas = ["Lower back", "Shoulder", "Knee", "Elbow", "Wrist", "Hip", "Ankle", "Neck"]

    /// `applyGymPreset` (v.126 L42954–42958): choosing a gym
    /// resets the equipment checklist to that gym's preset.
    private func applyGymPreset(_ gymId: String) {
        equipIds = Set(wizardGyms.first { $0.id == gymId }?.equip ?? [])
    }

    /// Native equipment tags granted by the selected reference
    /// equipment ids. Approximate by construction: the native
    /// tag set (15 tags, keyword-derived) and the reference
    /// equipment names do not line up 1:1 — EZ bar maps to the
    /// `barbell` tag (native `equipmentTags` folds EZ-bar into
    /// barbell), and "Bench, plates & extras" maps to bench +
    /// plate + stability-ball tags. There is no pull-up, medicine
    /// ball, or sled tag in the reference presets, so a
    /// full-gym selection grants FEWER native tags than the
    /// native full-gym preset would; exercises needing those
    /// tags then fall to the generator's relaxed fallback (with
    /// its note). Flagged generation gap (see `generate()`).
    private var equipTags: Set<String> {
        var tags: Set<String> = []
        for id in equipIds {
            switch id {
            case "barbell", "ezbar": tags.insert("barbell")
            case "dumbbell": tags.insert("dumbbell")
            case "cable": tags.insert("cable")
            case "machine": tags.insert("machine")
            case "smith": tags.insert("smith")
            case "kb": tags.insert("kettlebell")
            case "trx": tags.insert("trx")
            case "band": tags.insert("band")
            case "bench": tags.formUnion(["bench", "plate", "ball"])
            default: break
            }
        }
        return tags
    }

    /// The native split option for a reference split id, from
    /// `splitOptions` for the chosen day count. "auto" takes the
    /// recommended (first) option. The others take the first
    /// option whose kind pattern matches (fb/ul/ppl/bro),
    /// falling back to the recommended option when the day
    /// count has no such split — the native split catalog is
    /// day-count-specific and has no 4-template body-part cycle
    /// (reference `pgmTemplates`, L42808+). Flagged generation
    /// gap (see `generate()`).
    private func nativeSplit(for referenceSplitId: String, options: [SplitOption]) -> SplitOption? {
        guard let first = options.first else { return nil }
        switch referenceSplitId {
        case "fullbody": return options.first { $0.id.hasPrefix("fb") } ?? first
        case "upperlower": return options.first { $0.id.hasPrefix("ul") } ?? first
        case "ppl": return options.first { $0.id.hasPrefix("ppl") } ?? first
        case "bodypart": return options.first { $0.id.hasPrefix("bro") } ?? first
        default: return first
        }
    }

    /// Maps the reference wizard answers onto the current native
    /// generator and runs it. FLAGGED GENERATION GAPS (the flow,
    /// copy, and controls above are the reference's; the mapping
    /// below is an adaptation, and these rules are UNPROVEN
    /// against the reference because the generator lives in
    /// Logic/ProgramTemplates.swift, outside this file):
    /// 1. Templates/slots: the reference fills muscle slots
    ///    (`pgmTemplates`, L42808+) with compound-first,
    ///    name-ordered pools, rotating per day and never
    ///    repeating an exercise within the week; the native
    ///    generator uses fixed curated pools per split kind
    ///    with no rotation or week-uniqueness rule.
    /// 2. Spaced days: implemented here (`chosenWeekdays`).
    /// 3. Priority: the reference is MULTI-select with +1 slot
    ///    on the first day training each prioritized muscle
    ///    (or appended to day 1); the native generator takes
    ///    ONE priority and only sorts pools + adds a set. This
    ///    mapping keeps the FIRST selected priority in
    ///    reference order; further selections are dropped, and
    ///    "Core" has no native priority value (mapped to
    ///    balanced). "Biceps"/"Triceps" both map to arms;
    ///    "Quadriceps"/"Hamstrings"/"Calves" all map to legs.
    /// 4. Upper/lower: the reference adds a slot on the favored
    ///    side's first muscle and sheds one (never below a
    ///    4-exercise day) on the other side; the native
    ///    generator changes whole-day exercise counts (6/4).
    /// 5. Types: the reference's "Strength" adds a set to main
    ///    (compound) lifts; the native generator has no types
    ///    concept, so the types answers have NO generation
    ///    effect and are not persisted. The subtitle's
    ///    Strength promise is therefore unfulfilled natively.
    /// 6. Split: see `nativeSplit(for:options:)` — approximate
    ///    kind-pattern mapping, not the reference templates.
    /// 7. Equipment: see `equipTags` — approximate tag mapping;
    ///    the reference filters by equipment NAME against the
    ///    checklist only, with no fallback. The native
    ///    generator RELAXES equipment filtering when a pool is
    ///    short (injury exclusions are never relaxed) and
    ///    reports it in a note; the reference instead leaves
    ///    the day shorter and reports a per-slot shortfall.
    /// 8. Injuries: the reference excludes by NAME regex
    ///    (`INJURY_PATTERNS`, L42781+) absolutely, counts
    ///    excluded exercises, and reports shortfalls. The
    ///    native generator excludes by exercise-ID substring
    ///    with a different pattern set, and has no excluded
    ///    count or shortfall notes. "Neck" has no native
    ///    `InjuryPart` and is dropped (no generation effect).
    /// 9. Name: the reference default is "My Program · N-day"
    ///    for "auto" or "{split label} · N-day" otherwise
    ///    (L43030–43032); the native generation name ("Beginner
    ///    Phase 1: ...") is NOT used — the wizard applies the
    ///    reference formula below. The split label and answers
    ///    are not persisted (no native fields); that is why
    ///    `pgmMeta` cannot show a split label (see W-49).
    private func generate() {
        guard injuriesYN == "no" || !injuryAreas.isEmpty else { return }
        var copy = answers
        copy.availableWeekdays = chosenWeekdays
        let firstPriority = wizardPriorities.first { priority.contains($0) }
        switch firstPriority {
        case "Chest": copy.prioritize = .chest
        case "Back": copy.prioritize = .back
        case "Shoulders": copy.prioritize = .shoulders
        case "Biceps", "Triceps": copy.prioritize = .arms
        case "Quadriceps", "Hamstrings", "Calves": copy.prioritize = .legs
        case "Glutes": copy.prioritize = .glutes
        default: copy.prioritize = .balanced
        }
        copy.emphasis = emphasis
        copy.workoutType = .noPreference
        copy.gymType = .custom
        copy.customEquipmentTags = equipTags
        let mappedInjuries: Set<InjuryPart> = Set(injuryAreas.compactMap { area in
            switch area {
            case "Lower back": return InjuryPart.back
            case "Shoulder": return .shoulder
            case "Knee": return .knee
            case "Elbow": return .elbow
            case "Wrist": return .wrist
            case "Hip": return .hip
            case "Ankle": return .ankle
            default: return nil // "Neck": no native InjuryPart.
            }
        })
        copy.injuries = injuriesYN == "yes" ? mappedInjuries : []
        let options = splitOptions(daysPerWeek: chosenWeekdays.count, workoutType: .noPreference)
        guard let split = nativeSplit(for: splitId, options: options) else { return }
        let result = generateProgram(answers: copy, entries: ExerciseLibrary.loadAll(), split: split)
        generation = result
        // Reference default name (L43030–43032): only when the
        // user has not typed a name yet (`if (!wz.name)`), so a
        // name typed on the summary survives going back and
        // forward again.
        if programName.isEmpty {
            let splitLabel = wizardSplits.first { $0.id == splitId }?.label ?? "Program"
            let defName = splitId == "auto" ? "My Program" : splitLabel
            programName = defName + " · \(chosenWeekdays.count)-day"
        }
    }

    // MARK: Steps

    /// Availability step (reference `avail`, L42991–42995):
    /// `.pgm-daygrid` — 4 columns, gap 8, `.wk-type` 12/4
    /// centered, short weekday labels (`DOW_SHORT`), Monday-first
    /// (JS order [1, 2, 3, 4, 5, 6, 0]). No checkmark: selection
    /// is fill + border only. The count note is `.set-note`
    /// (faint, 14/500) with the reference's 12pt top margin, in
    /// its single-sentence form.
    private var availStep: some View {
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
                        } else {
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
            Text("\(count) day\(count == 1 ? "" : "s") selected" + (count < 2 ? " — pick at least 2 to continue." : "."))
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.faint)
                .padding(.top, 12)
        }
    }

    private var mondayFirstWeekdays: [(Int, String)] {
        // Short weekday symbols ("Mon"), matching the reference
        // `DOW_SHORT` labels in the day grid.
        let symbols = Calendar.current.shortWeekdaySymbols
        return [2, 3, 4, 5, 6, 7, 1].map { ($0, symbols[$0 - 1]) }
    }

    /// Days step (reference `days`, L42996–42999): `.pgm-stepper`
    /// — 48px round buttons + value 24/700 + "days / week"
    /// `.set-note` — gap 18, margin-top 16; the explanatory note
    /// carries the reference's 12pt top margin. The value clamps
    /// to 2...min(6, available) on appear and in `advance()`.
    private var daysStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                Button {
                    if daysPerWeek > 2 { daysPerWeek -= 1 }
                } label: {
                    Text("−")
                        .font(.system(size: PlatonType.value, weight: .bold))
                        .foregroundStyle(PlatonColor.text)
                        .frame(width: 48, height: 48)
                        .background(PlatonColor.surface2)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(PlatonColor.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Fewer days")
                Text("\(daysPerWeek)")
                    .font(.system(size: PlatonType.display, weight: .bold))
                    .foregroundStyle(PlatonColor.text)
                    .frame(minWidth: 44)
                    .multilineTextAlignment(.center)
                Button {
                    if daysPerWeek < maxDaysPerWeek { daysPerWeek += 1 }
                } label: {
                    Text("+")
                        .font(.system(size: PlatonType.value, weight: .bold))
                        .foregroundStyle(PlatonColor.text)
                        .frame(width: 48, height: 48)
                        .background(PlatonColor.surface2)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(PlatonColor.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More days")
                Text("days / week")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
            }
            .padding(.top, 2)
            Text("You marked \(answers.availableWeekdays.count) days available, so this goes up to \(maxDaysPerWeek).")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.faint)
                .padding(.top, 12)
        }
        .onAppear {
            daysPerWeek = min(max(daysPerWeek, 2), maxDaysPerWeek)
        }
    }

    /// `wizChips` (v.126 L42973–42977): `.pgm-chiprow` — flex
    /// wrap, gap 8, margin-top 14 (carried by the step
    /// container's top padding) — with `.wk-type` chips at the
    /// chiprow padding 10/14, content-sized, multi-select with
    /// tap-again-to-undo. The wrap is a local `Layout` (the
    /// codebase has no shared flow layout; `BadgeFlow` in
    /// WorkoutView.swift is private to that file).
    private func wizardChips(labels: [String], selected: Set<String>, toggle: @escaping (String) -> Void) -> some View {
        WizChipFlow(spacing: 8) {
            ForEach(labels, id: \.self) { label in
                Button(label) { toggle(label) }
                    .buttonStyle(WkTypeButtonStyle(
                        isSelected: selected.contains(label),
                        verticalPadding: 10,
                        horizontalPadding: 14,
                        fullWidth: false
                    ))
            }
        }
    }

    /// One wizard option row (ul / split / gym / injuries radios):
    /// a `.pg-goal-opt` row (Patch 67, V-74), NOT `.wk-type`
    /// geometry — `.wk-type` is correct only for the chiprow
    /// (multi-select) and day-grid steps. Surface fill, radius
    /// 18, padding 14/16, min-height 56; `.tn` 700/16 with
    /// −0.01em tracking; `.td` muted 14/500 with a 1pt top
    /// margin; the `.theme-check` volt circle when selected;
    /// selected fill link-soft-2 + link border per the
    /// governing `.sel` rule (v.126 L2432 — the inset ring has
    /// no SwiftUI equivalent, so the 1pt border is the
    /// approximation, as in `PlatonOptionRowStyle`). The shared
    /// `PlatonOptionRow` cannot express this row: it has no `.td`
    /// subtitle slot and renders a bare checkmark, not the
    /// `.theme-check` circle — so the row is built locally from
    /// tokens, reusing the Settings `themeOption` check
    /// rendering. Descriptions are the JS `wizRadio` `.td`
    /// strings verbatim. Row spacing comes from the step
    /// containers (8pt).
    private func optionRow<Selection: Equatable>(label: String, description: String? = nil, value: Selection, selection: Binding<Selection>) -> some View {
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

    /// `.td` descriptions for the ul step, verbatim from the
    /// reference `ul` step in JS `renderWiz` (v.126 L43007–43011).
    private func emphasisDescription(_ emphasis: ProgramEmphasis) -> String {
        switch emphasis {
        case .upper: return "Upper-body days get an extra exercise; leg days run one lighter."
        case .balanced: return "Upper and lower body get equal emphasis."
        case .lower: return "Leg days get an extra exercise; upper-body days run one lighter."
        }
    }

    /// Reference labels for the ul step (v.126 L43007–43011),
    /// in reference order. The enum labels differ ("Upper body
    /// more") and are NOT used here.
    private func emphasisLabel(_ emphasis: ProgramEmphasis) -> String {
        switch emphasis {
        case .upper: return "Upper body matters more"
        case .balanced: return "Balanced"
        case .lower: return "Lower body matters more"
        }
    }

    private var priorityStep: some View {
        wizardChips(labels: wizardPriorities, selected: priority) { label in
            if priority.contains(label) { priority.remove(label) } else { priority.insert(label) }
        }
    }

    private var ulStep: some View {
        VStack(spacing: 8) {
            ForEach([ProgramEmphasis.upper, .balanced, .lower], id: \.self) { option in
                optionRow(label: emphasisLabel(option), description: emphasisDescription(option), value: option, selection: $emphasis)
            }
        }
    }

    private var typesStep: some View {
        wizardChips(labels: wizardTypes, selected: types) { label in
            if types.contains(label) { types.remove(label) } else { types.insert(label) }
        }
    }

    private var splitStep: some View {
        VStack(spacing: 8) {
            ForEach(wizardSplits, id: \.id) { option in
                optionRow(label: option.label, description: option.td, value: option.id, selection: $splitId)
            }
        }
    }

    private var gymStep: some View {
        VStack(spacing: 8) {
            ForEach(wizardGyms, id: \.id) { option in
                optionRow(label: option.label, description: option.td, value: option.id, selection: Binding(
                    get: { gymId },
                    set: { newId in
                        gymId = newId
                        applyGymPreset(newId)
                    }
                ))
            }
        }
    }

    private var equipStep: some View {
        wizardChips(
            labels: wizardEquip.map(\.label),
            selected: Set(wizardEquip.filter { equipIds.contains($0.id) }.map(\.label))
        ) { label in
            if let item = wizardEquip.first(where: { $0.label == label }) {
                if equipIds.contains(item.id) { equipIds.remove(item.id) } else { equipIds.insert(item.id) }
            }
        }
    }

    private var injuriesStep: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            VStack(spacing: 8) {
                optionRow(
                    label: "No injuries",
                    description: "Nothing is excluded — the full database is in play.",
                    value: "no",
                    selection: Binding(
                        get: { injuriesYN ?? "" },
                        set: { injuriesYN = $0; if $0 == "no" { injuryAreas = [] } }
                    )
                )
                optionRow(
                    label: "Yes, I have injuries",
                    description: "Pick the areas next — exercises that load them are excluded, with no exceptions.",
                    value: "yes",
                    selection: Binding(
                        get: { injuriesYN ?? "" },
                        set: { injuriesYN = $0 }
                    )
                )
            }
            if injuriesYN == "yes" {
                wizardChips(labels: wizardInjuryAreas, selected: injuryAreas) { label in
                    if injuryAreas.contains(label) { injuryAreas.remove(label) } else { injuryAreas.insert(label) }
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
    /// The name field carries the "Program name" LABEL
    /// (`.set-note`, margin-top 14, L43033) above the `.pinput`
    /// (`.pgm-namein`, L3003) prefilled with the reference
    /// default name ("split · N-day", L43030–43032 — see
    /// `generate()`); the reference's injury note (with
    /// excluded count) and per-slot shortfall notes cannot be
    /// rendered because the native generator reports neither —
    /// its own notes render instead (flagged in `generate()`).
    /// Finish buttons: Start via `.platonPrimary()` (top margin
    /// 14) + Save via the local ghost style (min-height 50, top
    /// margin 10), in the summary body — the `.pgm-foot` is
    /// hidden here (see `wizardContent`).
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
            Text("Program name")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.faint)
                .padding(.top, 14)
            PlatonPInput(placeholder: "", text: $programName, keyboardType: .default)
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
                .padding(.top, 14)
            Button("Save to Library") { saveProgram(start: false) }
                .buttonStyle(PgmGhostButtonStyle(minHeight: 50))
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
        // false) never touch the flag. A blank name falls back
        // to "My Program" (reference `finishWizard`, L43108).
        if isFirstRun {
            UserDefaults.standard.set(false, forKey: ProfileSetupView.firstRunNeedsProgramKey)
        }
        if start {
            for existing in programs { existing.isActive = false }
        }
        let trimmedName = programName.trimmingCharacters(in: .whitespaces)
        let program = TrainingProgram(
            name: trimmedName.isEmpty ? "My Program" : trimmedName,
            isCustom: false, isActive: start, days: generation.days
        )
        modelContext.insert(program)
        try? modelContext.save()
        onFinished(program)
        dismiss()
    }
}

/// Wrapping chip flow for `wizChips` (`.pgm-chiprow`, v.126
/// L2962: flex wrap, gap 8). Local `Layout` — the codebase has
/// no shared flow layout, and `BadgeFlow` (WorkoutView.swift)
/// is private to that file. Spacing is uniform (row and column
/// gap both 8, the single quoted chiprow gap).
private struct WizChipFlow: Layout {
    var spacing: CGFloat = 8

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
                height += rowHeight + spacing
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
                y += rowHeight + spacing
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

// MARK: - Program local styles (Patch 59, Patch 67)
//
// The `.wk-type` / `.pgm-*` / `.exrow` surfaces below
// are DISTINCT surfaces with their own reference values — they are
// deliberately NOT composed from `PlatonButtonStyle` (52pt/700),
// `PlatonCard` (14/16 padding), or `PlatonOptionRow` (56pt, always
// a checkmark when selected). The wizard radio steps render
// `.pg-goal-opt` rows via `optionRow` / `PgGoalOptRowStyle`
// (Patch 67, V-74); `.wk-type` geometry applies only to the
// day-grid and chiprow steps. Each surface is built locally from
// tokens. (The `.tm-chip` surface lived here until Patch 84,
// W-17b: muscle-percentage rows are preview-only, so the chip
// struct was removed with the day editor's target-muscles block;
// the preview's chip is `DayTargetMuscleChip` in
// WorkoutView.swift, another worker's surface.)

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
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                            // Reference `renderPgmList` (v.126
                            // L43130–43149): a FLAT newest-first list
                            // of `.pgm-card`s — no section headers,
                            // only an "Active" `.pgm-badge` on the
                            // active card. The @Query is already
                            // newest-first (order: .reverse), and the
                            // active program is NOT split out or
                            // listed twice.
                            if programs.isEmpty {
                                Text("No programs yet — build your first with the setup wizard and it will live here.")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.faint)
                                    .padding(.top, 16)
                            }
                            ForEach(programs) { program in
                                programCard(program)
                            }
                        }
                        .padding(PlatonLayout.margin)
                        .padding(.bottom, PlatonLayout.bottomClearance)
                    }
                    // ONE sticky `.logbtn` "New Program" in `.logwrap`
                    // (v.126 L939 + L43166): 18pt top padding, 2pt
                    // bottom padding, sheet-bg background — the
                    // explicit-footer pattern (Hydration Patch 71),
                    // last child of the root VStack, not a bottom
                    // safe-area inset. The "Build program from
                    // scratch" extra flow is removed (no reference
                    // counterpart); the wizard is the only way in.
                    Button("New Program") { showWizard = true }
                        .platonPrimary()
                        .padding(.horizontal, PlatonLayout.margin)
                        .padding(.top, 18)
                        .padding(.bottom, 2)
                        .background(PlatonColor.sheetBg)
                }
                // Patch 24 single-stack rule: sub-screens PUSH onto
                // this NavigationStack (no nested sheets). The
                // wizard renders without its own stack (`isPushed`)
                // so the chrome back circle is the way back; the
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
                // Patch 73 (SH-02): the shared `.sheet-top` chrome
                // (36pt back circle + centered title), with the
                // committing Done in the trailing slot (Mesocycle
                // pattern). `paintsField: false`: this view is
                // sheet-presented, so the sheet's `sheetBg`
                // governs. Title "Your Programs" is the
                // reference sheet title (v.126 L4875).
                .platonSheetTopChrome(title: "Your Programs", paintsField: false) {
                    Button("Done") { dismiss() }
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                        .frame(minHeight: 36)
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
    /// margin 3) from `pgmMeta` (L43123–43128); button row
    /// `.pgm-cardbtns` (gap 8, top margin 12) via
    /// `PgmCardButtonStyle`. Button set and order: Activate
    /// (non-active only, primary) / Edit / Delete. Only an
    /// "Active" badge renders — no "Custom" badge. Card geometry
    /// is verified and unchanged.
    ///
    /// FLAGGED: `pgmMeta` includes the split label (" · {label}")
    /// when the program has one, but the native model stores no
    /// split label or wizard answers (`TrainingProgram` has no
    /// such field, and Models.swift is outside this file), so
    /// the subtitle omits it. Restoring it needs a model field
    /// (or deriving it from the stored days, which would be a
    /// guess). The date renders with NO year, per the reference.
    private func programCard(_ program: TrainingProgram) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(program.name)
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .foregroundStyle(PlatonColor.text)
                if program.isActive {
                    PgmBadge(text: "Active")
                }
            }
            let trainingDays = program.days.filter { !$0.isRest }
            Text("\(trainingDays.count) training day\(trainingDays.count == 1 ? "" : "s") · Created \(program.createdAt, format: .dateTime.month().day())")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, 3)
            HStack(spacing: 8) {
                if !program.isActive {
                    Button("Activate") { activate(program) }
                        .buttonStyle(PgmCardButtonStyle(variant: .primary))
                }
                Button("Edit") { viewingProgram = program }
                    .buttonStyle(PgmCardButtonStyle(variant: .normal))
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
}

// MARK: - Week editor

/// One program's week: rename (always-visible name field),
/// view each day, edit any day. Edits save immediately (the
/// reference editor has no Save button); the day editor is a
/// pushed page per the decided architecture override.
struct ProgramWeekEditorView: View {
    var program: TrainingProgram

    @Environment(\.modelContext) private var modelContext
    @State private var name: String = ""
    @State private var nameLoaded = false
    @State private var editingWeekday: Int?

    private var mondayFirstDays: [ProgramDay] {
        program.days.sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
    }

    /// `pgmMeta` (v.126 L43123–43128) + the active-program
    /// suffix (L43226). The split label is omitted: the native
    /// model stores none (see the flag on `programCard`).
    private var metaText: String {
        let trainingDays = program.days.filter { !$0.isRest }
        var text = "\(trainingDays.count) training day\(trainingDays.count == 1 ? "" : "s") · Created \(program.createdAt.formatted(.dateTime.month().day()))"
        if program.isActive {
            text += " · This is your active program — edits update this week as you make them."
        }
        return text
    }

    /// Reference name save (`change` event, L43241): the trimmed
    /// value wins, or the old name when the field is blank.
    /// Saved on submit and on leaving the page — not per
    /// keystroke, so typing (including trailing spaces) is
    /// never fought by a write.
    private func persistName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != program.name else { return }
        program.name = trimmed
        try? modelContext.save()
    }

    // Patch 24: no NavigationStack of its own — this view is
    // only ever pushed from ProgramsView, so the host stack
    // provides the chrome and the back circle is the exit.
    var body: some View {
        PlatonSheet {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Reference editor head (v.126 L43224–43226):
                    // always-visible "Program name" `.pinput`
                    // field + meta note. No Rename dialog and no
                    // "Start this program" button: neither has a
                    // reference counterpart in the editor
                    // (activation lives on the programs list).
                    // The "Active" signal uses the gradient
                    // `.pgm-badge` the program cards use, not the
                    // volt `PlatonChip`.
                    HStack(spacing: 8) {
                        Text("Program name")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                        Spacer()
                        if program.isActive {
                            PgmBadge(text: "Active")
                        }
                    }
                    .padding(.top, 16)
                    PlatonPInput(placeholder: "", text: $name, keyboardType: .default)
                        .onAppear {
                            guard !nameLoaded else { return }
                            nameLoaded = true
                            name = program.name
                        }
                        .onSubmit { persistName() }
                    Text(metaText)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                        .padding(.top, 10)
                    // Bare `.pgm-edday` rows (v.126 L2987–L2991):
                    // no card. Row gap 18 (`.pgm-edday`
                    // margin-top 18). `.ed-dow`: short weekday
                    // label, 700/16, 38 wide. Training detail:
                    // name 600/16 + "N exercises" muted 14/500.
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
                    .padding(.top, 18)
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .onDisappear { persistName() }
            // Pushed page (UM-22): the chrome back circle is the
            // exit; no Done toolbar item. The Programs list
            // behind it keeps the sheet's Done.
            // Patch 24: the day editor PUSHES (no nested
            // sheet). It renders without its own stack when
            // pushed (`isPushed`), so the back circle works.
            .navigationDestination(isPresented: Binding(
                get: { editingWeekday != nil },
                set: { if !$0 { editingWeekday = nil } }
            )) {
                if let weekday = editingWeekday {
                    ProgramDayEditorView(program: program, weekday: weekday, isPushed: true) {}
                }
            }
            // Patch 73 (SH-02): shared `.sheet-top` chrome.
            // `paintsField: true` preserves the field background
            // this page previously painted itself.
            .platonSheetTopChrome(title: "View program", paintsField: true)
        }
    }
}
// MARK: - Day editor

/// Edits one program day: name, rest toggle, and the exercise list
/// (add from the library, set counts, rep ranges, remove). Edits
/// save IMMEDIATELY (Patch 84, W-50: the reference editor has no
/// Save button — "Every change saves immediately", L43214–43216),
/// so there is no "Save day" commit button and backing out never
/// loses edits; see `persist()` for the exact save points and
/// the flagged cost (a SwiftData save per structural edit, no
/// undo). Patch 24: when pushed (`isPushed`, from the week
/// editor) the host NavigationStack provides the chrome; when
/// sheet-presented (Workout tab) it provides its own, as before.
/// The exercise picker PUSHES in either mode (Patch 24
/// architecture; the reference's inline picker is NOT rebuilt
/// here — see the flag on the Add button).
struct ProgramDayEditorView: View {
    var program: TrainingProgram
    var weekday: Int
    /// True when pushed onto a host NavigationStack: render
    /// without a NavigationStack of its own.
    var isPushed: Bool = false
    var onSaved: () -> Void

    @Environment(\.modelContext) private var modelContext

    @State private var workoutName: String = ""
    @State private var isRest: Bool = true
    @State private var exercises: [ProgramExercise] = []
    @State private var showPicker = false
    @State private var loaded = false

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    var body: some View {
        if isPushed {
            // The shared `.sheet-top` chrome paints the field
            // background (Patch 73, SH-02); sheet mode keeps the
            // opaque sheet background.
            PlatonSheet {
                dayEditorContent
                    .platonSheetTopChrome(title: "Edit day", paintsField: true)
            }
        } else {
            PlatonSheet {
                NavigationStack {
                    dayEditorContent
                        .platonSheetTopChrome(title: "Edit day", paintsField: false)
                }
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
                    EdRestPill(isRest: isRest) { toggleRest() }
                }
                if !isRest {
                    // Patch 99.9: the name field uses the
                    // app's standard input (surface fill,
                    // radius 14) — the system `.roundedBorder`
                    // field painted a stark black box here.
                    PlatonTextInput(placeholder: "Workout name (e.g. Push)", text: $workoutName)
                        .onSubmit { persist() }
                    if exercises.isEmpty {
                        Text("No exercises yet — add some below.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                    }
                    VStack(spacing: 8) {
                        ForEach(exercises.indices, id: \.self) { index in
                            exerciseRow(index: index)
                        }
                    }
                    // Ghost button (`.pgm-ghostbtn`, 44pt, v.126
                    // L43236 inline style). The reference label
                    // toggles "Add exercise" / "Close exercise
                    // list" for its INLINE picker; this editor
                    // keeps the pushed picker (Patch 24
                    // architecture), so the label stays "Add
                    // exercise" and the picker dismisses itself
                    // on tap (W-51 single-tap add). Flagged
                    // asymmetry: the accessory editor DOES use
                    // the inline picker (W-54).
                    Button("Add exercise") { showPicker = true }
                        .buttonStyle(PgmGhostButtonStyle(minHeight: 44))
                }
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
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
        // Safety net for the name field (which persists on
        // submit, not per keystroke): leaving the page writes
        // the current draft, so backing out never loses the
        // name either. `onSaved` fires once per visit, preserving
        // the old commit contract for the Workout tab caller
        // (rebuild the week from the edited program).
        .onDisappear {
            persist()
            onSaved()
        }
        // Patch 24: the exercise picker PUSHES (no nested sheet);
        // the picker has no NavigationStack of its own.
        .navigationDestination(isPresented: $showPicker) {
            ProgramExercisePickerView(onAdd: { entry in
                // Reference dedupe (L43296–43301): an exercise
                // already on the day is not added twice.
                guard !exercises.contains(where: { $0.exerciseId == entry.id }) else { return }
                let range = defaultRepRange(for: entry) ?? 8...12
                let updated = exercises + [ProgramExercise(exerciseId: entry.id, sets: 3, repRangeLower: range.lowerBound, repRangeUpper: range.upperBound)]
                exercises = updated
                persist(exercisesOverride: updated)
            }, addedIds: Set(exercises.map(\.exerciseId)))
        }
    }

    /// Flips rest/training and persists immediately. Flipping a
    /// rest day to training with an empty name defaults the name
    /// to "Workout" (reference L43250–43251: a rest day named
    /// "Rest Day" becomes "Workout"; native rest days store an
    /// empty name, so emptiness is the equivalent trigger).
    private func toggleRest() {
        isRest.toggle()
        if !isRest, workoutName.trimmingCharacters(in: .whitespaces).isEmpty {
            workoutName = "Workout"
        }
        persist()
    }

    /// `.exrow` geometry (v.126 L1342–L1361): surface bg,
    /// transparent border, radius 24, padding 9/16, min-height
    /// 80, 60×60 thumb tile (surface-2, line border, radius 12)
    /// holding the 60pt `ExerciseThumbnailView` edge-to-edge
    /// (W-28, coordinator: same construction as the library
    /// rows), name
    /// `.exn` 600/16 tracking −0.16pt, subline "muscle ·
    /// equipment" (`.er-m`, v.126 L2994 — the reference's
    /// display muscle; natively the entry's `group` is the
    /// display-level proxy, since no display-muscle field
    /// exists — see the flag on the picker), delete as a 36×36
    /// surface-2 muted circle with a 17pt "×" glyph
    /// (`.er-x`, v.126 L2998), thumb-to-text gap 13. The
    /// steppers are RETAINED verbatim (labels, bindings,
    /// ranges 1...8 / 1...30, clamping, UM-26 vertical full-width
    /// layout): the editor must keep editing, and the
    /// `.pgm-edrow` number-input pattern applies to the
    /// accessory editor, not here. Every stepper/delete change
    /// persists immediately (see `persist()`).
    private func exerciseRow(index: Int) -> some View {
        let exercise = exercises[index]
        let name = library.first { $0.id == exercise.exerciseId }?.name ?? exercise.exerciseId
        let meta: String = {
            guard let entry = library.first(where: { $0.id == exercise.exerciseId }) else { return "" }
            let muscle = entry.group.capitalized
            return entry.equipment.isEmpty ? muscle : "\(muscle) · \(entry.equipment)"
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(PlatonColor.surface2)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(PlatonColor.line, lineWidth: 1)
                        )
                    ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 60)
                }
                .frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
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
                Button(role: .destructive) {
                    exercises.remove(at: index)
                    persist()
                } label: {
                    Text("×")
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
                set: {
                    exercises[index].sets = $0
                    persist()
                }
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
                        persist()
                    }
                ), in: 1...30)
                .frame(maxWidth: .infinity, alignment: .leading)
                Stepper("To: \(exercise.repRangeUpper)", value: Binding(
                    get: { exercises[index].repRangeUpper },
                    set: {
                        exercises[index].repRangeUpper = max($0, exercises[index].repRangeLower)
                        persist()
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

    /// Immediate save (reference `renderPgmEditor`, L43214–43216:
    /// "Every change saves immediately"). Writes the current
    /// draft into the program and saves the context. Called
    /// from every structural mutation (rest toggle, delete,
    /// steppers, picker add) and from `onDisappear` (which also
    /// catches the name field — the name persists on submit and
    /// on leaving, not per keystroke). The day's stored id is
    /// preserved across saves (the old `save()` minted a fresh
    /// id on every commit). A rest day stores an empty exercise
    /// list (native convention); the in-memory draft keeps the
    /// list, so toggling back to training restores it.
    ///
    /// FLAGGED COST (user decision if this is unacceptable):
    /// every structural edit is a SwiftData save, and there is
    /// no undo/Cancel — backing out keeps the edits. That is
    /// exactly the reference model (no Save button, no cancel),
    /// but it replaces the old explicit-commit safety net.
    /// `exercisesOverride` lets the picker caller persist the
    /// already-updated list in the same action that appends it.
    private func persist(exercisesOverride: [ProgramExercise]? = nil) {
        guard loaded else { return }
        let currentExercises = exercisesOverride ?? exercises
        var days = program.days
        let existing = days.first { $0.weekday == weekday }
        var day = ProgramDay(
            weekday: weekday,
            workoutName: isRest ? "" : workoutName.trimmingCharacters(in: .whitespaces),
            isRest: isRest,
            exercises: isRest ? [] : currentExercises
        )
        if let existingId = existing?.id {
            day.id = existingId
        }
        if let index = days.firstIndex(where: { $0.weekday == weekday }) {
            days[index] = day
        } else {
            days.append(day)
        }
        program.days = days
        try? modelContext.save()
    }
}

// MARK: - Exercise picker (single-tap add)

/// Searchable library picker (reference `pgmPickerRows` /
/// `wirePgmPicker`, v.126 L43171–43197): SINGLE-tap add — tap a
/// row and the exercise is added immediately; no multi-select,
/// no checkmarks, no Add button. Patch 24: no NavigationStack of
/// its own — only ever pushed from the day editor, so the host
/// stack provides the chrome and the back circle is the exit.
/// The accessory editor embeds the same list inline via
/// `ProgramExercisePickerList`.
struct ProgramExercisePickerView: View {
    var onAdd: (ExerciseEntry) -> Void
    /// Ids already on the day, forwarded to the list so
    /// already-added rows show "Added" (Patch 93.4).
    var addedIds: Set<String> = []

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatonSheet {
            ProgramExercisePickerList(onPick: { entry in
                onAdd(entry)
                dismiss()
            }, addedIds: addedIds, emptyHorizontalPadding: PlatonLayout.margin)
            .padding(.top, PlatonLayout.margin)
            // Patch 73 (SH-02): shared `.sheet-top` chrome.
            // `paintsField: true` preserves the field background
            // this page previously painted itself.
            .platonSheetTopChrome(title: "Add exercise", paintsField: true)
            // Pushed page (UM-22): the chrome back circle is the
            // exit; no Cancel toolbar item.
        }
    }
}

/// The shared picker list (reference `pgmPickerHTML` +
/// `wirePgmPicker`, L43195–43197 + L43180–43193): a search
/// field (placeholder "Search exercises") over `.pgm-pickrow`
/// rows. `onPick` fires on a single tap. The list itself carries
/// no chrome, so the accessory editor can embed it inline while
/// the pushed page wraps it in the shared chrome.
///
/// Matching (`pgmPickerRows`, L43171–43179): results capped at
/// 40, the Cardio group excluded and NOTHING else, search
/// matches name + muscle + group, NO equipment. The reference
/// search concatenates "name muscle group" into one string and
/// substring-matches it; natively the three fields are matched
/// separately (OR) — a query spanning two fields (e.g. a name
/// fragment + a muscle) matches natively but not in the
/// reference, and vice versa for a query spanning a field
/// boundary in the concatenated string. Flagged as an
/// unresolvable-without-rewrite nuance; the field set and the
/// cap are exact.
///
/// "Muscle" (FLAGGED, ambiguous): the reference meta/search use
/// the display muscle `ex.m` (e.g. "Hamstrings", L43187, and
/// `EXERCISES` entries carry display-level `m` + `s`). The
/// native library has NO display-muscle field — only the
/// display-level `group` code (e.g. "CHEST") and granular
/// `primaryMuscles` free text (e.g. "pectoralis major
/// (sternal/mid)"). This picker therefore uses `group`
/// (capitalized) as the display-muscle proxy in the meta, and
/// matches search against name + `primaryMuscles` + `group`
/// (the current picker's recall, kept so granular muscle terms
/// still find exercises). A true display-muscle field needs a
/// data change in ExerciseLibrary/exercises.json, outside this
/// file — see also W-46 (owned elsewhere).
struct ProgramExercisePickerList: View {
    var onPick: (ExerciseEntry) -> Void
    /// Ids already on the day/routine (Patch 93.4): those rows
    /// show "Added" and do not pick — tapping an already-added
    /// exercise previously closed the picker with no add and
    /// no feedback (the callers' dedupe guards swallowed it).
    var addedIds: Set<String> = []
    /// Horizontal padding for the search field. The pushed page
    /// needs the page margin; the inline (accessory) list already
    /// sits inside the page margin, so it needs none.
    var searchHorizontalPadding: CGFloat = PlatonLayout.margin
    /// Horizontal padding for the empty note only. The pushed
    /// page's list is edge-to-edge (rows carry their own 2pt),
    /// so its empty note needs the page margin; the inline
    /// (accessory) list already sits inside the page margin, so
    /// it needs none.
    var emptyHorizontalPadding: CGFloat = 0

    @State private var query = ""

    private var entries: [ExerciseEntry] {
        // Excludes ONLY the Cardio group (reference L43174).
        // RECOVERY and FUNCTIONAL entries are now included:
        // FUNCTIONAL entries carry no rep range
        // (`defaultRepRange` returns nil), so callers assign the
        // 8...12 fallback to a timed/skill movement — the same
        // pre-existing fallback limitation, now reachable from
        // this picker too. Flagged, not re-litigated here.
        let all = ExerciseLibrary.loadAll().filter { $0.group != "CARDIO" }
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return Array(all.prefix(40)) }
        // Patch 99: same token ranking as the Library
        // (`searchMatchRank`) over this list's own field set
        // (name/group/primary muscles) — word order does not
        // matter. Ranked best-first, alphabetical within a
        // rank; the 40-cap and CARDIO exclusion are unchanged.
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let tokens = descriptionTokens(trimmed)
        var ranked: [(entry: ExerciseEntry, rank: Int)] = []
        for entry in all {
            let haystack = ([entry.name, entry.group] + entry.primaryMuscles).joined(separator: " ")
            if let rank = searchMatchRank(name: entry.name, haystack: haystack, query: trimmed, tokens: tokens) {
                ranked.append((entry: entry, rank: rank))
            }
        }
        ranked.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending
        }
        return Array(ranked.prefix(40).map(\.entry))
    }

    var body: some View {
        VStack(spacing: 0) {
            PlatonSearchField(placeholder: "Search exercises", text: $query)
                .padding(.horizontal, searchHorizontalPadding)
            // `.pgm-pickrow` rows (v.126 L3000–L3002, L43187):
            // gap 10, no bg/border, bottom divider on every row,
            // padding 11/2; name `.pk-n` 14/600 flex-1; meta
            // `.pk-m` muted 12/500 ("muscle · equipment"). The
            // quoted empty note renders when no entries match.
            // Patch 99.9 REWORK (user: the plain rows were
            // "horrible"): rows now use the app's exercise-row
            // form — 60pt thumbnail + 16/600 name + muscle ·
            // equipment on its own line — keeping the
            // divider, the "Added" state, and the 40-cap.
            // `List` is replaced by a plain scroll stack: the
            // reference rows are not list rows, and `List`
            // chrome (insets, separators) would fight the quoted
            // geometry. Pickrow geometry is verified and kept.
            ScrollView {
                VStack(spacing: 0) {
                    if entries.isEmpty {
                        Text("No exercises match that search.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, emptyHorizontalPadding)
                            .padding(.top, 12)
                    }
                    ForEach(entries, id: \.id) { entry in
                        let isAdded = addedIds.contains(entry.id)
                        let meta = entry.equipment.isEmpty ? entry.group.capitalized : "\(entry.group.capitalized) · \(entry.equipment)"
                        Button {
                            onPick(entry)
                        } label: {
                            VStack(spacing: 0) {
                                HStack(spacing: 13) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(PlatonColor.surface2)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12)
                                                    .stroke(PlatonColor.line, lineWidth: 1)
                                            )
                                        ExerciseThumbnailView(exerciseId: entry.id, size: 60)
                                    }
                                    .frame(width: 60, height: 60)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.name)
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                            .tracking(-0.16)
                                            .foregroundStyle(PlatonColor.text)
                                            .lineLimit(1)
                                        Text(meta)
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .foregroundStyle(PlatonColor.muted)
                                            .lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    if isAdded {
                                        Text("Added")
                                            .font(.system(size: PlatonType.footnote, weight: .semibold))
                                            .foregroundStyle(PlatonColor.muted)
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
                        .disabled(isAdded)
                    }
                }
            }
        }
    }
}

// MARK: - Progress reviews

/// Per-workout review sections (reference `renderReviews`, v.126
/// L43329+): one `.pgm-rev-sec` per completed workout, with the
/// verbatim intro note, completion counts, first-review countdown,
/// no-plateau note, INLINE `.qo-row`s (Best line + suggestion +
/// Confirm/Keep), decided notes, and the building-data note. No
/// groupings, no cards, no push-into-QO-view navigation.
///
/// The plateau analysis and suggestion texts come from the
/// EXISTING shared computation (`plateauReviewRows` in
/// QuickOptimizationsView.swift, another worker's file) unchanged:
/// its plateau rule and suggestion generation are known to differ
/// from the reference (`qoAnalysis`/`qoSuggestion`, L38022+ — see
/// W-57, owned elsewhere), so this sheet inherits those
/// divergences rather than re-litigating them here. The native
    /// `review` summary ("improving" / "Early signal" framing) is NOT
/// rendered: `renderReviews` has no summary line.
///
/// DECISION KEYING (Patch 84, coordinator wiring): per-row
/// decisions are recorded in the in-memory `PR_DECISIONS`
/// store (`qoDecisionKey` / `recordPRDecision` /
/// `prDecision`, keyed `name|count|ex`, values
/// confirmed/kept) — the reference store, same process
/// lifetime — AND in the session-only `decidedOutcomes`
/// dict below, which drives the in-visit re-render. The
/// BLOCK-level UserDefaults marker
/// (`reviewBlockKey`/`isReviewConsumed`/`markReviewConsumed`,
/// keyed `name#count`, no program identity) still governs
/// consumption: the first applied Confirm consumes the whole
/// block. Consequences: (1) per-row outcomes survive leaving
/// and re-entering the sheet within the process lifetime
/// (they do not survive relaunch — the reference store is
/// in-memory too); (2) a block already consumed on entry
/// reopens read-only, but its per-row outcome notes now
/// render from the `PR_DECISIONS` store; (3) a decision made
/// in-session stays visible until the sheet is dismissed,
/// even after its block is marked consumed.
struct ProgressReviewsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \WorkoutSession.date) private var sessions: [WorkoutSession]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    /// In-session per-row decisions, keyed `name|count|ex` (the
    /// reference `PR_DECISIONS` key format): true = Confirmed,
    /// false = Kept as is. Mirrored into the in-memory
    /// `PR_DECISIONS` store on every decision (see `decide`),
    /// so outcomes survive re-entering the sheet within the
    /// process lifetime; the dict itself drives re-renders.
    @State private var decidedOutcomes: [String: Bool] = [:]

    // No active program = no program: never fall back to the
    // first library-only program. With no active program the
    // review still renders, but Confirm applies nothing.
    private var activeProgram: TrainingProgram? {
        programs.first { $0.isActive }
    }

    /// Workouts in first-completion order (reference `names`:
    /// `WO_LOG` order, L43331–43333), with completion counts.
    /// Review counts follow the same date rule as the live
    /// review path: sessions dated after today never count
    /// toward a block.
    private var orderedWorkouts: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        let todayStart = Calendar.current.startOfDay(for: Date())
        for session in sessions where Calendar.current.startOfDay(for: session.date) <= todayStart {
            if counts[session.workoutName] == nil { order.append(session.workoutName) }
            counts[session.workoutName, default: 0] += 1
        }
        return order.map { (name: $0, count: counts[$0] ?? 0) }
    }

    var body: some View {
        PlatonSheet {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("After every 4th completion of the same workout, its exercises are checked for a plateau — the best estimated 1RM of the last block against the best from before it. Nothing here changes your plan unless you confirm it.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                        .lineSpacing(3)
                        .padding(.top, 16)
                    if orderedWorkouts.isEmpty {
                        Text("No workouts have been completed yet, so there is nothing to review. Finish a workout and its completions start counting toward its first review.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                            .lineSpacing(3)
                            .padding(.top, 16)
                    }
                    ForEach(orderedWorkouts, id: \.name) { item in
                        reviewSection(name: item.name, count: item.count)
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            // Patch 73 (SH-02): the shared `.sheet-top` chrome,
            // with the Done in the trailing slot (Mesocycle
            // pattern). `paintsField: false`: this view is
            // sheet-presented, so the sheet's `sheetBg` governs.
            // No NavigationStack remains: nothing pushes from
            // this page anymore (the QO-view push is removed).
            .platonSheetTopChrome(title: "Progress reviews", paintsField: false) {
                Button("Done") { dismiss() }
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(minHeight: 36)
            }
        }
    }

    /// One `.pgm-rev-sec` (v.126 L3004–3005: margin-top 20;
    /// `.rs-t` 18/700). Notes are `.set-note` (faint 14/500,
    /// margin 0 0 14, line-height 1.45 → `lineSpacing(3)`); the
    /// 14pt gaps below are the collapsed-margin values (a
    /// set-note's 14 bottom margin against the next element's
    /// top margin). The menu-day unshift (reference L43333:
    /// the ⋯-menu day is listed even with no completions) is
    /// NOT implemented: this view has no menu-day input, and
    /// no day with zero completions can be derived from
    /// sessions alone. Flagged.
    private func reviewSection(name: String, count: Int) -> some View {
        let todayStart = Calendar.current.startOfDay(for: Date())
        let prior = sessions.filter { $0.workoutName == name && Calendar.current.startOfDay(for: $0.date) <= todayStart }.sorted { $0.date < $1.date }
        // Most-common weekday of the sessions under review
        // (earliest wins ties): template matching follows the
        // program day for that weekday even after a rename.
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
        let review = plateauReviewRows(workoutName: name, priorSessions: prior, currentExercises: [], program: activeProgram, weekday: reviewWeekday)
        let plateaued = review.rows.filter { $0.showsDecisionButtons }
        // Patch 93.4: the building count comes from the analysis
        // (`qoCheckIn`), not from the row filter — every row
        // carries decision buttons, so the old
        // `rows.count - plateaued.count` was always 0 and the
        // "still building data" note could never appear.
        let buildingCount = review.buildingCount
        // Read-only when the block was consumed BEFORE this
        // visit. Once any row is decided in-session, the section
        // stays interactive so its decided notes remain visible
        // (see the decision-keying constraint on the struct).
        let readOnly = isReviewConsumed(workoutName: name, count: count)
            && !decidedOutcomes.keys.contains { $0.hasPrefix("\(name)|\(count)|") }
        let bests = bestByExercise(workoutName: name)
        return VStack(alignment: .leading, spacing: 0) {
            Text(name)
                .font(.system(size: PlatonType.title3, weight: .bold))
                .foregroundStyle(PlatonColor.text)
            Text("\(count) completion\(count == 1 ? "" : "s") recorded.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.faint)
                .lineSpacing(3)
            if count < 4 {
                Text("First review after completion 4 — \(4 - count) more completion\(4 - count == 1 ? "" : "s") to go.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
                    .lineSpacing(3)
                    .padding(.top, 14)
            } else if plateaued.isEmpty {
                Text("Everything in the last block beat or matched its benchmark — no changes suggested, your plan stays as it is.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
                    .lineSpacing(3)
                    .padding(.top, 14)
            } else {
                VStack(spacing: 12) {
                    ForEach(plateaued) { row in
                        reviewQoRow(
                            row: row, name: name, count: count,
                            best: bests[row.exerciseId], readOnly: readOnly,
                            weekday: reviewWeekday
                        )
                    }
                }
                .padding(.top, 14)
            }
            if count >= 4, buildingCount > 0 {
                Text("\(buildingCount) newer exercise\(buildingCount == 1 ? " is" : "s are") still building data — not enough completions to judge yet.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
                    .lineSpacing(3)
                    .padding(.top, plateaued.isEmpty ? 14 : 10)
            }
        }
        .padding(.top, 20)
    }

    /// One INLINE `.qo-row` (v.126 L2867–2876; geometry verified
    /// in QuickOptimizationsView.swift and mirrored here): surface
    /// /line r18, 14/16 padding; `.qn` 700/16; `.qb` muted
    /// 14/500, 2pt top margin, with the reviews sheet's suffix
    /// ("— no improvement over the last N completions", L43354);
    /// `.qs` 600/14, 1.5 line-height, 10pt top margin; `.qo-btns`
    /// gap 10, 12pt top margin, 46pt r99 700/14 buttons (Confirm
    /// gradient, Keep surface-2 + line, disabled opacity 0.55);
    /// `.qo-done-note` volt 700/14, 12pt top margin, with the
    /// REVIEWS wording from `renderReviews` (L43363–43364),
    /// which differs from the check-in sheet's note.
    private func reviewQoRow(
        row: OptimizationRow, name: String, count: Int,
        best: (weight: Double, reps: Int)?, readOnly: Bool,
        weekday: Int?
    ) -> some View {
        let key = "\(name)|\(count)|\(row.exerciseId)"
        let decided = decidedOutcomes[key] ?? prDecision(workoutName: name, count: count, exerciseId: row.exerciseId)
        return VStack(alignment: .leading, spacing: 0) {
            Text(row.exerciseName)
                .font(.system(size: PlatonType.body, weight: .bold))
                .foregroundStyle(PlatonColor.text)
            if let best {
                Text("Best: \(best.weight.cleanNumber) lb × \(best.reps) — no improvement over the last \(min(4, count)) completions")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 2)
            }
            Text(row.suggestion)
                .font(.system(size: PlatonType.sub, weight: .semibold))
                .foregroundStyle(PlatonColor.text)
                .lineSpacing(3)
                .padding(.top, 10)
            if !readOnly {
                HStack(spacing: 10) {
                    Button("Confirm") {
                        decide(row: row, name: name, count: count, weekday: weekday, confirmed: true)
                    }
                    .font(.system(size: PlatonType.sub, weight: .bold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(PlatonGradient.primaryButton)
                    .foregroundStyle(PlatonColor.buttonInk)
                    .clipShape(Capsule())
                    Button("Keep as is") {
                        decide(row: row, name: name, count: count, weekday: weekday, confirmed: false)
                    }
                    .font(.system(size: PlatonType.sub, weight: .bold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(PlatonColor.surfaceSecondary)
                    .foregroundStyle(PlatonColor.text)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(PlatonColor.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(decided != nil)
                .opacity(decided != nil ? 0.55 : 1)
                .padding(.top, 12)
            }
            if let confirmed = decided {
                Text(confirmed ? "Confirmed — this change is in your plan." : "Kept as is — your plan is unchanged.")
                    .font(.system(size: PlatonType.sub, weight: .bold))
                    .foregroundStyle(PlatonColor.volt)
                    .padding(.top, 12)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(PlatonColor.line, lineWidth: 1))
    }

    /// Records one row's decision through the EXISTING mechanism
    /// (see the decision-keying note on the struct): Confirm applies
    /// the change and marks the block consumed ONLY when a change
    /// was actually applied (a no-match Confirm must not consume
    /// the block); Keep never consumes. The outcome is recorded
    /// in-session under the reference key format, and mirrored
    /// into the in-memory `PR_DECISIONS` store.
    private func decide(row: OptimizationRow, name: String, count: Int, weekday: Int?, confirmed: Bool) {
        if confirmed, let change = row.change {
            if applyOptimizationChange(change, row: row, workoutName: name, program: activeProgram, context: modelContext, weekday: weekday) {
                markReviewConsumed(workoutName: name, count: count)
            }
        }
        decidedOutcomes["\(name)|\(count)|\(row.exerciseId)"] = confirmed
        recordPRDecision(workoutName: name, count: count, exerciseId: row.exerciseId, confirmed: confirmed)
    }

    /// Best completed working/drop set per exercise, over this
    /// workout's own recorded sessions only — mirroring
    /// `bestSetByExercise` in QuickOptimizationsView.swift
    /// (ranked by estimated 1RM). Duplicated here because that
    /// computation is private to that file, which is outside
    /// this patch's file list.
    private func bestByExercise(workoutName: String) -> [String: (weight: Double, reps: Int)] {
        var bests: [String: (weight: Double, reps: Int, oneRM: Double)] = [:]
        for session in sessions where session.workoutName == workoutName {
            for exercise in session.exercises {
                for set in exercise.sets where set.isComplete && (set.type == .working || set.type == .drop) {
                    let value = estimated1RM(weight: set.weight, reps: set.reps)
                    if value > (bests[exercise.exerciseId]?.oneRM ?? 0) {
                        bests[exercise.exerciseId] = (set.weight, set.reps, value)
                    }
                }
            }
        }
        return bests.mapValues { (weight: $0.weight, reps: $0.reps) }
    }
}

// MARK: - How your plan evolves

/// The explainer sheet (reference HTML L4919–4945): five
/// `.wo-sec` sections with verbatim `.set-note` paragraphs.
/// `.wo-sec` (v.126 L1311): 18/700, tracking −0.015em, margin
/// 26/0/14. `.set-note` (L1082): faint 14/500, line-height 1.45
/// (→ `lineSpacing(3)`, the file convention). No other content:
/// the Improving/Stalled/"Not enough data" cards, the
/// "Why not change more often?" disclosure, and the research
/// citations had no reference counterpart and are removed.
struct PlanEvolvesView: View {
    @Environment(\.dismiss) private var dismiss

    /// The five reference sections: heading + verbatim paragraph.
    private let sections: [(heading: String, body: String)] = [
        (
            "Your program is the plan",
            "This week's schedule comes from your active program, day by day. Workouts aren't improvised — you build a program once (the setup wizard, or any saved program under See All Programs), and each weekday shows the session that program assigns to it. Edit the program and the week updates with it."
        ),
        (
            "Session to session: the arrows",
            "Inside a workout, each set is compared with the same set last time. Beat the top of your rep range and the next session suggests a little more weight and a reset to the top of the range; fall short and it suggests a little less. The arrows only ever read your real previous session — no previous session, no suggestion."
        ),
        (
            "Every 4th completion: a Progress Review",
            "Finish the same workout four times and it earns a review. An exercise counts as plateaued when its best set — by estimated 1RM — across the last four completions hasn't beaten its best from before that block. The review proposes one small change per plateaued exercise: an added set, a shifted rep range, a close variation, or a pause. Nothing changes unless you tap Confirm on that change; Keep leaves your plan exactly as it is, and a decision is remembered so the same change can't be applied twice."
        ),
        (
            "Deload weeks",
            "If you turn the mesocycle on in Settings, your hard weeks build toward a final all-out week, then a deload week scales every exercise's targets back so you recover and come back stronger. The plan returns to full targets the week after."
        ),
        (
            "You stay in charge",
            "Swap, reorder or delete any day from its ⋯ menu, rebuild a day in its editor, or replace the whole program — the plan only ever changes when you change it, or when you confirm a review suggestion."
        ),
    ]

    var body: some View {
        PlatonSheet {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections, id: \.heading) { section in
                        Text(section.heading)
                            .font(.system(size: PlatonType.title3, weight: .bold))
                            .tracking(-0.27)
                            .foregroundStyle(PlatonColor.text)
                            .padding(.top, 26)
                        Text(section.body)
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                            .lineSpacing(3)
                            .padding(.top, 14)
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            // Patch 73 (SH-02): the shared `.sheet-top` chrome,
            // with the Done in the trailing slot (Mesocycle
            // pattern). `paintsField: false`: this view is
            // sheet-presented, so the sheet's `sheetBg` governs.
            // No NavigationStack remains: nothing pushes from
            // this page.
            .platonSheetTopChrome(title: "How your plan evolves", paintsField: false) {
                Button("Done") { dismiss() }
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(minHeight: 36)
            }
        }
    }
}

// MARK: - Accessory workouts

/// Short routines alongside the program (reference HTML L4955–
/// 4966 + JS `renderAccList`/`renderAccEditor`, v.126 L43404+):
/// verbatim intro, `.pgm-card` list with Edit/Delete only,
/// "N exercise(s) · name, name, name" subtitles, ONE sticky
/// `.logbtn` "New Routine" footer, and the "New Routine" /
/// "Edit Routine" editor with `pgmItemRow`-style rows, the
/// inline picker, Save Routine + Cancel, and the save-blocking
/// error. No "Open" live-workout launch (no reference
/// counterpart), no active-program gate.
///
/// HOST-PROGRAM PREMISE DISCREPANCY (FLAGGED LOUDLY): the
/// assignment brief stated "AccessoryRoutine already lives on
/// Profile, NOT per-program — verified." Code inspection proves
/// the opposite: `AccessoryRoutine` lives on
/// `TrainingProgram` (Models.swift:780–818,
/// `accessoryData`/`accessoryRoutines`), `Profile` carries NO
/// accessory fields, and the only other consumers are
/// ExportView/CSVExportService reading
/// `program.accessoryRoutines`. Models.swift is outside this
/// patch's file list, so truly global routines are NOT
/// achievable here. Fallback built below: the host is the
/// active program when one exists, else the NEWEST program
/// (`programs.last` under the ascending `createdAt` query) —
/// so the list stays reachable with no active program, and
/// routines keep the program they were built on. Zero programs
/// at all: the intro + empty note + a "Set up your program"
/// path to the wizard (the only remaining gate), since there
/// is no host to save a routine to and silently creating a
/// host program would invent data. Moving/copying accessory
/// storage to Profile (or a standalone model) needs a Models
/// change by the coordinator. The note-line slot of the old
/// `.exrow` rows is dropped (reference `pgmItemRow` has none).
struct AccessoryWorkoutsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var showEditor = false
    @State private var editingRoutine: AccessoryRoutine?
    @State private var showWizard = false
    @State private var routineToDelete: AccessoryRoutine?
    @State private var showDeleteConfirm = false

    /// Host program for the routines (see the premise note on
    /// the struct): active first, newest otherwise. Never the
    /// first/oldest program by default.
    private var hostProgram: TrainingProgram? {
        programs.first { $0.isActive } ?? programs.last
    }

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Short routines that sit alongside your program — extra arms, core, mobility. Build one here, then log it any day from Add activity → Accessory workout.")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.faint)
                                .lineSpacing(3)
                                .padding(.top, 16)
                            if let host = hostProgram {
                                VStack(alignment: .leading, spacing: 12) {
                                    if host.accessoryRoutines.isEmpty {
                                        Text("No accessory routines yet — create your first below.")
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .foregroundStyle(PlatonColor.faint)
                                            .lineSpacing(3)
                                    }
                                    ForEach(host.accessoryRoutines) { routine in
                                        accessoryCard(routine)
                                    }
                                }
                                .padding(.top, 14)
                            } else {
                                Text("No accessory routines yet — create your first below.")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.faint)
                                    .lineSpacing(3)
                                    .padding(.top, 14)
                                Button("Set up your program") { showWizard = true }
                                    .platonSecondary()
                                    .padding(.top, 16)
                            }
                        }
                        .padding(PlatonLayout.margin)
                        .padding(.bottom, PlatonLayout.bottomClearance)
                    }
                    // ONE sticky `.logbtn` "New Routine" in `.logwrap`
                    // (v.126 L939 + L43409): 18pt top, 2pt bottom,
                    // sheet-bg — the explicit-footer pattern
                    // (Hydration Patch 71), last child of the root
                    // VStack. Shown only when a host program exists
                    // to save into; with zero programs the
                    // in-content setup path above applies.
                    if hostProgram != nil {
                        Button("New Routine") {
                            editingRoutine = nil
                            showEditor = true
                        }
                        .platonPrimary()
                        .padding(.horizontal, PlatonLayout.margin)
                        .padding(.top, 18)
                        .padding(.bottom, 2)
                        .background(PlatonColor.sheetBg)
                    }
                }
                // Patch 24 single-stack rule: the editor and the
                // wizard PUSH (no nested sheets).
                .navigationDestination(isPresented: $showEditor) {
                    if let host = hostProgram {
                        AccessoryRoutineEditorView(
                            program: host,
                            routine: editingRoutine ?? AccessoryRoutine(name: ""),
                            isNew: editingRoutine == nil
                        )
                    }
                }
                .navigationDestination(isPresented: $showWizard) {
                    ProgramSetupWizardView(isPushed: true) { _ in }
                }
                // W-18: left untouched — the delete confirmation
                // conversion is queued as its own follow-up patch.
                .alert("Delete this accessory workout?", isPresented: $showDeleteConfirm) {
                    Button("Delete", role: .destructive) {
                        if let routine = routineToDelete, let host = hostProgram {
                            var routines = host.accessoryRoutines
                            routines.removeAll { $0.id == routine.id }
                            host.accessoryRoutines = routines
                            try? modelContext.save()
                        }
                        routineToDelete = nil
                    }
                    Button("Cancel", role: .cancel) { routineToDelete = nil }
                }
                // Patch 73 (SH-02): the shared `.sheet-top` chrome,
                // with the Done in the trailing slot (Mesocycle
                // pattern). `paintsField: false`: this view is
                // sheet-presented, so the sheet's `sheetBg` governs.
                .platonSheetTopChrome(title: "Accessory workouts", paintsField: false) {
                    Button("Done") { dismiss() }
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                        .frame(minHeight: 36)
                }
            }
        }
    }

    /// One `.pgm-card` (v.126 L2979–2986: 14/16 padding, r18;
    /// `.pc-t` 700/16; `.pc-s` muted 14/500, 3pt top margin,
    /// 1.5 line-height; `.pgm-cardbtns` gap 8, 12pt top margin,
    /// flex-1 86-min 44pt r99 700/14 buttons, danger Delete).
    /// Subtitle: "N exercise(s) · name, name, name" (L43413–
    /// 43414). Cards carry Edit/Delete only — no Open.
    private func accessoryCard(_ routine: AccessoryRoutine) -> some View {
        let names = routine.exercises.map { entry in library.first { $0.id == entry.exerciseId }?.name ?? entry.exerciseId }
        let subtitle = "\(routine.exercises.count) exercise\(routine.exercises.count == 1 ? "" : "s")"
            + (names.isEmpty ? "" : " · " + names.joined(separator: ", "))
        return VStack(alignment: .leading, spacing: 0) {
            Text(routine.name)
                .font(.system(size: PlatonType.body, weight: .bold))
                .foregroundStyle(PlatonColor.text)
            Text(subtitle)
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .lineSpacing(3)
                .padding(.top, 3)
            HStack(spacing: 8) {
                Button("Edit") {
                    editingRoutine = routine
                    showEditor = true
                }
                .font(.system(size: PlatonType.sub, weight: .bold))
                .frame(minWidth: 86, maxWidth: .infinity, minHeight: 44)
                .background(PlatonColor.surface2)
                .foregroundStyle(PlatonColor.text)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(PlatonColor.line, lineWidth: 1))
                Button("Delete", role: .destructive) {
                    routineToDelete = routine
                    showDeleteConfirm = true
                }
                .font(.system(size: PlatonType.sub, weight: .bold))
                .frame(minWidth: 86, maxWidth: .infinity, minHeight: 44)
                .background(PlatonColor.surface2)
                .foregroundStyle(PlatonColor.danger)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(PlatonColor.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(PlatonColor.line, lineWidth: 1))
    }
}

/// One draft row in the accessory editor: the exercise id plus
/// the canonical Sets value and rep-range bounds, each with its
/// editable text. Text edits commit on submit/disappear (the
/// reference `change` event, L43460–43472): a Sets value
/// outside 1...10, or an unparseable Reps value, reverts to the
/// last committed value instead of being stored.
private struct AccessoryItemDraft: Identifiable, Equatable {
    var id = UUID()
    var exerciseId: String
    var sets: Int
    var setsText: String
    var repLower: Int
    var repUpper: Int
    var repsText: String

    init(exerciseId: String, sets: Int, repLower: Int, repUpper: Int) {
        self.exerciseId = exerciseId
        self.sets = sets
        self.setsText = "\(sets)"
        self.repLower = repLower
        self.repUpper = repUpper
        self.repsText = "\(repLower)-\(repUpper)"
    }

    mutating func commitSets() {
        if let value = Int(setsText.trimmingCharacters(in: .whitespaces)), (1...10).contains(value) {
            sets = value
            setsText = "\(value)"
        } else {
            setsText = "\(sets)"
        }
    }

    mutating func commitReps() {
        if let (lower, upper) = Self.parseReps(repsText) {
            repLower = lower
            repUpper = upper
            repsText = "\(lower)-\(upper)"
        } else {
            repsText = "\(repLower)-\(repUpper)"
        }
    }

    /// Parses "A-B", "A–B" (en dash), or a bare "A" (→ A–A);
    /// clamps each bound to 1...30 and requires lower ≤ upper.
    static func parseReps(_ text: String) -> (Int, Int)? {
        let cleaned = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
        let parts = cleaned.split(separator: "-", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 1 || parts.count == 2,
              let lower = Int(parts[0]), (1...30).contains(lower) else { return nil }
        if parts.count == 1 { return (lower, lower) }
        guard let upper = Int(parts[1]), (1...30).contains(upper), lower <= upper else { return nil }
        return (lower, upper)
    }
}

/// Creates or edits one accessory routine on the host program.
/// Always pushed (Patch 24 single-stack rule): the chrome top
/// bar carries the reference `acc-title` ("New Routine" /
/// "Edit Routine", L43433–43434) and the back chevron is the
/// exit; Cancel is an in-body ghost button that discards the
/// draft. Nothing persists until Save Routine — unlike the
/// day editor's immediate-save model, the reference editor
/// works on a draft (`accDraft`, L43427) and only writes on
/// save (L43492–43499).
struct AccessoryRoutineEditorView: View {
    var program: TrainingProgram
    var routine: AccessoryRoutine
    var isNew: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var name: String = ""
    @State private var items: [AccessoryItemDraft] = []
    @State private var showPicker = false
    @State private var showError = false
    @State private var loaded = false

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    var body: some View {
        PlatonSheet {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Routine name")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                        .lineSpacing(3)
                        .padding(.top, 16)
                    PlatonPInput(placeholder: "e.g. Arms & core finisher", text: $name, keyboardType: .default)
                        .padding(.top, 4)
                    ForEach($items) { $item in
                        accessoryItemRow(item: $item)
                    }
                    if items.isEmpty {
                        Text("No exercises yet — add some below.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                            .lineSpacing(3)
                            .padding(.top, 12)
                    }
                    Button(showPicker ? "Close exercise list" : "Add exercise") {
                        showPicker.toggle()
                    }
                    .buttonStyle(PgmGhostButtonStyle(minHeight: 44))
                    .padding(.top, 12)
                    if showPicker {
                        ProgramExercisePickerList(
                            onPick: { entry in
                                // Dedupe (reference L43481–43486):
                                // picking an exercise already in
                                // the routine changes nothing.
                                guard !items.contains(where: { $0.exerciseId == entry.id }) else {
                                    showPicker = false
                                    return
                                }
                                let range = defaultRepRange(for: entry) ?? 8...12
                                items.append(AccessoryItemDraft(
                                    exerciseId: entry.id, sets: 3,
                                    repLower: range.lowerBound, repUpper: range.upperBound
                                ))
                                showPicker = false
                            },
                            addedIds: Set(items.map(\.exerciseId)),
                            searchHorizontalPadding: 0,
                            emptyHorizontalPadding: 0
                        )
                        .padding(.top, 16)
                    }
                    // `.logwrap` (L939): 18pt top, 2pt bottom.
                    // Save is BLOCKED when the name is blank or
                    // the routine has no exercises (reference
                    // L43490–43492); the error shows only after
                    // a failed save attempt and clears on edit.
                    Button("Save Routine") { save() }
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(17)
                        .background(PlatonGradient.primaryButton)
                        .foregroundStyle(PlatonColor.buttonInk)
                        .clipShape(Capsule())
                        .padding(.top, 18)
                    Button("Cancel") { dismiss() }
                        .buttonStyle(PgmGhostButtonStyle(minHeight: 50))
                        .padding(.top, 10)
                    if showError {
                        Text("Give the routine a name and at least one exercise.")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.danger)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.top, 10)
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            // Patch 73 (SH-02): the shared `.sheet-top` chrome.
            // `paintsField: true`: this pushed page previously
            // painted `PlatonField()` itself (the old editor
            // carried `.background(PlatonField())`). No trailing
            // action: Cancel lives in-body, per the reference.
            .platonSheetTopChrome(title: isNew ? "New Routine" : "Edit Routine", paintsField: true)
            .onAppear {
                guard !loaded else { return }
                loaded = true
                name = routine.name
                items = routine.exercises.map {
                    AccessoryItemDraft(
                        exerciseId: $0.exerciseId, sets: $0.sets,
                        repLower: $0.repRangeLower, repUpper: $0.repRangeUpper
                    )
                }
            }
            .onChange(of: name) { showError = false }
            .onChange(of: items) { showError = false }
        }
    }

    /// One `pgmItemRow` (v.126 L43199–43208, `.pgm-edrow`
    /// L2992–2998): name 14/600 + "muscle · equipment" 12/500
    /// meta (the display-muscle proxy flag from W-51 applies
    /// here too — `group` stands in for the reference's
    /// display muscle `ex.m`); Sets number input 52px and Reps
    /// text input 64px, surface-2 r10, 14/600 centered, with
    /// 12/600 muted labels; × delete, 36px surface-2 circle,
    /// 17pt; 9px vertical padding + bottom divider. Steppers
    /// are NOT retained here: W-54 prefers pgmItemRow parity,
    /// and the UM-26 retention was for the day editor. The
    /// old note line is dropped (no reference counterpart).
    private func accessoryItemRow(item: Binding<AccessoryItemDraft>) -> some View {
        let entry = library.first { $0.id == item.wrappedValue.exerciseId }
        let meta = entry.map { "\($0.group.capitalized) · \($0.equipment)" } ?? ""
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(entry?.name ?? item.wrappedValue.exerciseId)
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                if !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sets")
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                TextField("Sets", text: item.setsText, onCommit: {
                    var draft = item.wrappedValue
                    draft.commitSets()
                    item.wrappedValue = draft
                })
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 6)
                    .frame(width: 52)
                    .background(PlatonColor.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(PlatonColor.line, lineWidth: 1))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Reps")
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                TextField("Reps", text: item.repsText, onCommit: {
                    var draft = item.wrappedValue
                    draft.commitReps()
                    item.wrappedValue = draft
                })
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.center)
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 6)
                    .frame(width: 64)
                    .background(PlatonColor.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(PlatonColor.line, lineWidth: 1))
            }
            Button {
                items.removeAll { $0.id == item.wrappedValue.id }
            } label: {
                Text("×")
                    .font(.system(size: 17))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 36, height: 36)
                    .background(PlatonColor.surface2)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(PlatonColor.line)
                .frame(height: 1)
        }
        .onDisappear {
            var draft = item.wrappedValue
            draft.commitSets()
            draft.commitReps()
            item.wrappedValue = draft
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !items.isEmpty else {
            showError = true
            return
        }
        var drafts = items
        for index in drafts.indices {
            drafts[index].commitSets()
            drafts[index].commitReps()
        }
        let saved = AccessoryRoutine(
            name: trimmed,
            exercises: drafts.map {
                ProgramExercise(
                    exerciseId: $0.exerciseId, sets: $0.sets,
                    repRangeLower: $0.repLower, repRangeUpper: $0.repUpper
                )
            }
        )
        var routines = program.accessoryRoutines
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
