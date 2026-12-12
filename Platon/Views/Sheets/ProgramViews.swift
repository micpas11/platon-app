import SwiftUI
import SwiftData

// MARK: - Program setup wizard
//
// First-run program setup, following the reference flow (v.126,
// `WZ_STEPS`, L42919): availability (Patch 100: the picked days
// ARE the training days — the "How many days a week?" count step
// is removed, so the flow has 9 steps) -> muscle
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
// collects the reference's 9 answers verbatim and ADAPTS them to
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

    // Patch 100: 9 steps — the "How many days a week?" count step
    // is removed (user decision, N3). The picked availability days
    // ARE the training days; there is one day question only.
    private enum Step: Int, CaseIterable {
        case avail, priority, ul, types, split, gym, equip, injuries, summary
    }

    /// Reference wizard answers (v.126 `openWizard`, L42960–42966):
    /// availability defaults to Mon–Fri,
    /// types default to ["Build muscle"], split defaults to
    /// "auto", gym defaults to "full". `answers` carries only
    /// what the native generator consumes; the reference-shaped
    /// answers below are mapped onto it in `generate()`.
    @State private var answers = ProgramAnswers(availableWeekdays: [2, 3, 4, 5, 6])
    @State private var stepIndex = 0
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
    /// Selected summary day (Patch 100, Version B): the
    /// tapped chip's Calendar weekday, nil until tapped —
    /// `summarySelectedDay` then defaults to the first
    /// training day. Reset in `generate()`.
    @State private var summarySelectedWeekday: Int?

    private var steps: [Step] {
        [.avail, .priority, .ul, .types, .split, .gym, .equip, .injuries, .summary]
    }

    private var step: Step { steps[min(stepIndex, steps.count - 1)] }

    /// `wizValid` (v.126 L42967–42972): only avail, types, and
    /// injuries gate. Priority is optional, and split/gym/equip
    /// carry defaults.
    private var canContinue: Bool {
        switch step {
        case .avail:
            return answers.availableWeekdays.count >= 2
        case .types:
            return !types.isEmpty
        case .injuries:
            return injuriesYN == "no" || (injuriesYN == "yes" && !injuryAreas.isEmpty)
        case .priority, .ul, .split, .gym, .equip, .summary:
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
    /// presentations. Patch 100 (N5, user decision): the
    /// Back/Continue footer is PINNED at the bottom, OUTSIDE the
    /// ScrollView, on every step — content scrolls above it and
    /// the footer never floats up/down between steps. The
    /// progress bar stays at the top (with the title/subtitle,
    /// above the scroll area), and the step content sits at the
    /// TOP directly under the header (Patch 100.5 reverts the
    /// Patch 100 vertical centering: the user reports the pills
    /// belong at the top, and the centering was meant for a menu
    /// that no longer exists). The footer is hidden on the summary step,
    /// where the reference hides the whole foot, L43046+ and
    /// `wizFoot.hidden = s === "summary"`, L43099). The chrome
    /// bar above is the only top chrome; there is no Cancel
    /// toolbar item — the chrome back is the exit (see
    /// `wizardBack`).
    private var wizardContent: some View {
        VStack(spacing: 0) {
            // Header rhythm from the reference flow (v.126
            // L2958–L2961, L1082): steps bar (margin-top 16,
            // bottom margin 4, collapsing with the title's
            // margin-top 14 into a 14pt gap), title `.pgm-q`
            // (20/700, tracking −0.3pt), subtitle `.set-note`
            // (faint, 14/500, margin 0 0 14px — no gap above it,
            // 14pt below it, carried here as the header's bottom
            // padding now that the header sits outside the
            // ScrollView). Line-height 1.45/1.55 is quoted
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
                    .foregroundStyle(PlatonColor.muted)
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.bottom, 14)

            // Patch 100.5: top-anchored, no centering — the step
            // content (e.g. the day pills) sits directly under
            // the header. The ScrollView takes the remaining
            // space; long steps scroll as before.
            ScrollView {
                stepContent
                    .padding(.horizontal, PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.margin)
            }

            // `.pgm-foot` (v.126 L2969–2972): gap 10, Back ghost
            // 110×52, Continue flex-1. HIDDEN on the summary step
            // (the summary's own Start/Save buttons are the way
            // forward, and the chrome back is the way back).
            // The foot button reads "Cancel" on the first
            // step and "Back" after it (`wizBack.textContent`,
            // L43100); on the first step it exits the flow
            // (first-run excepted — see `wizardBack`). Pinned
            // (Patch 100): outside the ScrollView, sheet-bg
            // background, so it never moves between steps.
            if step != .summary {
                HStack(spacing: 10) {
                    Button(stepIndex == 0 ? "Cancel" : "Back") { wizardBack() }
                        .buttonStyle(PgmGhostButtonStyle(minHeight: 52))
                        .frame(width: 110)
                    Button("Continue") { advance() }
                        .platonPrimary()
                        .disabled(!canContinue)
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.top, 12)
                .padding(.bottom, 12)
                .background(PlatonColor.sheetBg)
            }
        }
        .animation(PlatonMotion.spring, value: stepIndex)
    }

    /// The step's content block, switched by step. Kept separate
    /// from `wizardContent` so the centered-scroll wrapper stays
    /// readable (Patch 100).
    private var stepContent: some View {
        Group {
            switch step {
            case .avail: availStep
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
    }

    /// `.pgm-steps` (v.126 L2958–L2960, L42989): 9 segments
    /// (Patch 100: was 10 — the count step is removed),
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
        case .avail: return "Which days will you train?"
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
        case .avail: return "Pick the days you'll train — the days you pick are your training days. Your program needs at least 2, and at most 6."
        case .priority: return "Optional — a prioritized muscle gets extra work wherever it fits. Tap again to undo."
        case .ul: return "Where should the emphasis sit?"
        case .types: return "Pick any that fit — Strength also adds a set to your main lifts."
        case .split: return "How your training days are organized."
        case .gym: return "This sets the equipment checklist — you can fine-tune it on the next step."
        case .equip: return "Only exercises using this equipment (plus bodyweight) go into your program."
        case .injuries: return "Exercises that load an injured area are left out of your program entirely — never swapped back in as a fallback."
        case .summary: return "Built from your answers, the Exercise Library, your equipment and your injury limits."
        }
    }

    private func advance() {
        if step == .injuries {
            // Defence in depth with canContinue: never generate
            // from "Yes" with no area selected.
            guard injuriesYN == "no" || !injuryAreas.isEmpty else { return }
            generate()
        }
        stepIndex = min(stepIndex + 1, steps.count - 1)
    }

    /// Training weekdays (Patch 100): the picked days ARE the
    /// training days — no evenly-spaced subset is derived from
    /// a count any more. Returned in Calendar weekday numbering,
    /// as `ProgramAnswers.availableWeekdays` already stores it.
    /// The avail step enforces the bounds (at least 2 to
    /// continue, at most 6 picked), so this set is 2...6
    /// whenever generation runs.
    private var chosenWeekdays: Set<Int> {
        Set(answers.availableWeekdays)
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
        // Patch 100 (Version B): a new generation resets the
        // summary selection, so the single card defaults to the
        // first training day again.
        summarySelectedWeekday = nil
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
    /// `.pgm-daygrid` — short weekday labels (`DOW_SHORT`),
    /// Monday-first (JS order [1, 2, 3, 4, 5, 6, 0]). No
    /// checkmark: selection is fill + border only. Patch 100
    /// (N3/N4, user decisions): the picked days ARE the training
    /// days, so this is the ONE day question. The pills are
    /// bigger and fill both rows: two rows (4 + 3) with each
    /// pill flexing to an equal share of the full width, so no
    /// empty slot sits on the second row. Selection caps at 6
    /// days (the old count step's maximum, preserved): tapping
    /// a seventh day adds nothing, and the cap note under the
    /// grid says so. The count note is `.set-note` (faint,
    /// 14/500) with the reference's 12pt top margin, in its
    /// single-sentence form.
    private var availStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            let weekdays = mondayFirstWeekdays
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(weekdays.prefix(4), id: \.0) { weekday, label in
                        availPill(weekday: weekday, label: label)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(weekdays.dropFirst(4), id: \.0) { weekday, label in
                        availPill(weekday: weekday, label: label)
                    }
                }
            }
            .animation(PlatonMotion.spring, value: answers.availableWeekdays)
            let count = answers.availableWeekdays.count
            Text(availCountNote(count: count))
                .font(.system(size: PlatonType.sub, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, 12)
        }
    }

    /// One availability pill: bigger tap target (60pt tall),
    /// full-width share of its row via the `.wk-type` style's
    /// flex frame. Tapping a picked day unpicks it; tapping an
    /// unpicked day picks it unless 6 are already picked (the
    /// Patch 100 cap — the tap then does nothing and the cap
    /// note under the grid explains why).
    private func availPill(weekday: Int, label: String) -> some View {
        let selected = answers.availableWeekdays.contains(weekday)
        return Button {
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
            verticalPadding: 18,
            horizontalPadding: 4,
            centered: true
        ))
        .frame(minHeight: 60)
        .accessibilityLabel("\(label), \(selected ? "selected" : "not selected")")
    }

    /// The count/cap note under the availability grid (Patch 100).
    private func availCountNote(count: Int) -> String {
        if count < 2 {
            return "\(count) day\(count == 1 ? "" : "s") selected — pick at least 2 to continue."
        }
        if count >= 6 {
            return "6 days selected — that's the most a program can have. Unpick a day to choose a different one."
        }
        return "\(count) days selected."
    }

    private var mondayFirstWeekdays: [(Int, String)] {
        // Short weekday symbols ("Mon"), matching the reference
        // `DOW_SHORT` labels in the day grid.
        let symbols = Calendar.current.shortWeekdaySymbols
        return [2, 3, 4, 5, 6, 7, 1].map { ($0, symbols[$0 - 1]) }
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
                    description: "Nothing is excluded — the full Exercise Library is in play.",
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

    /// Summary, Version B — one day at a time (Patch 100,
    /// the user's pick, Dec 6, 2026 — Version A shipped in
    /// Patch 100 as the flagged default). A row of day chips
    /// for all 7 days of the week (Monday-first), ONE card for
    /// the selected day, then the finish buttons — least
    /// scrolling, per `program-summary-mockups.html` Version B.
    /// Rest-day chips carry the word "rest" in small letters
    /// under the weekday abbreviation, per the pick ("include
    /// the rest of the weeks and label them as rest days (in
    /// small letters)"). The chips reuse the Version A strip's
    /// capsule pill geometry with the `WkTypeButtonStyle`
    /// selected / unselected colors — no new component. The
    /// Version A pills-strip card is dropped (FLAGGED): the
    /// split, count, and weekday information it carried is
    /// visible via the chips and the selected card instead.
    /// The name field carries the "Program name" LABEL
    /// (`.set-note`, L43033) above a FULL-WIDTH field: the old
    /// 84pt `PlatonPInput` was the bug (the field could never
    /// show a program name) — `PlatonTextInput` flexes to the
    /// full width in the same field styling (surface, radius
    /// 14), prefilled with the reference default name ("split ·
    /// N-day", L43030–43032 — see `generate()`). The reference's
    /// injury note (with excluded count) and per-slot shortfall
    /// notes cannot be rendered because the native generator
    /// reports neither — its own notes render instead (flagged
    /// in `generate()`). Finish buttons: Start via
    /// `.platonPrimary()` (top margin 14) + Save via the local
    /// ghost style (min-height 50, top margin 10), in the
    /// summary body — the `.pgm-foot` is hidden here (see
    /// `wizardContent`). Save behavior is unchanged.
    private var summaryStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Program name")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            // Patch 100: full-width field (was the 84pt
            // `PlatonPInput`). `PlatonTextInput` has no fixed
            // width, so it flexes to the full width here.
            PlatonTextInput(placeholder: "", text: $programName)
                .frame(maxWidth: .infinity)
                .padding(.top, 5)
            if let generation {
                ForEach(generation.notes, id: \.self) { note in
                    Text(note)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                        .padding(.top, 12)
                }
                // Version B day chips: all 7 days, Monday-first,
                // one row of equal shares so every day is
                // visible without scrolling. Rest days show
                // "rest" in small letters under the
                // abbreviation.
                HStack(spacing: 6) {
                    ForEach(summaryDays(generation), id: \.weekday) { day in
                        let selected = summarySelectedDay?.weekday == day.weekday
                        Button {
                            summarySelectedWeekday = day.weekday
                        } label: {
                            VStack(spacing: 0) {
                                Text(Calendar.current.shortWeekdaySymbols[day.weekday - 1])
                                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                                    .monospacedDigit()
                                if day.isRest {
                                    Text("rest")
                                        .font(.system(size: PlatonType.caption))
                                        .foregroundStyle(selected ? PlatonColor.linkLight : PlatonColor.muted)
                                }
                            }
                            .foregroundStyle(selected ? PlatonColor.linkLight : PlatonColor.text)
                            // Equal chip heights: training chips carry one
                            // line and rest chips two, so a 44pt content
                            // minimum keeps every capsule the same height
                            // and the tap target at 44pt.
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.vertical, 8)
                            .background(selected ? PlatonColor.linkSoft : PlatonColor.surface)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(selected ? PlatonColor.glassLine : PlatonColor.line, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 14)
                // One card for the selected day. Training days
                // reuse `summaryDayCard` unchanged; rest days
                // get the same-geometry card with no exercise
                // rows — nothing is invented.
                if let selectedDay = summarySelectedDay {
                    if selectedDay.isRest {
                        summaryRestDayCard(selectedDay)
                            .padding(.top, 12)
                    } else {
                        summaryDayCard(selectedDay)
                            .padding(.top, 12)
                    }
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

    /// One training-day card (Patch 100; reused unchanged by
    /// the Version B summary in Patch 100): header row +
    /// exercise rows with 38pt thumbnail tiles, in the
    /// program-card geometry. The tile mirrors the day-editor
    /// tile pattern at the mockup's 38pt size.
    private func summaryDayCard(_ day: ProgramDay) -> some View {
        let library = ExerciseLibrary.loadAll()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(day.workoutName)
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                Text("\(Calendar.current.shortWeekdaySymbols[day.weekday - 1]) · \(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            }
            ForEach(Array(day.exercises.enumerated()), id: \.offset) { offset, exercise in
                let name = library.first { $0.id == exercise.exerciseId }?.name ?? exercise.exerciseId
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(PlatonColor.surface2)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(PlatonColor.line, lineWidth: 1)
                            )
                        ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 38)
                    }
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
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

    /// The selected summary day (Patch 100, Version B):
    /// the tapped chip's day, defaulting to the first training
    /// day when nothing is tapped or the generation changed
    /// (`summarySelectedWeekday` is reset in `generate()`).
    private var summarySelectedDay: ProgramDay? {
        guard let generation else { return nil }
        let days = summaryDays(generation)
        if let selected = summarySelectedWeekday,
           let day = days.first(where: { $0.weekday == selected }) {
            return day
        }
        return days.first(where: { !$0.isRest }) ?? days.first
    }

    /// One rest-day card (Patch 100, Version B): the same
    /// geometry as `summaryDayCard` (surface fill, line
    /// border, `radiusS`, 14/16 padding), titled "Rest day"
    /// with the weekday — a rest day's `workoutName` is empty
    /// by construction (`generateProgram`), so the card never
    /// shows a blank name — and no exercise rows, ever.
    private func summaryRestDayCard(_ day: ProgramDay) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("Rest day")
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                Text(Calendar.current.shortWeekdaySymbols[day.weekday - 1])
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            }
            Text("No workout scheduled.")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
                .padding(.top, 8)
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

    /// Generation days in Monday-first order, rest days included
    /// (the reference summary iterates `order2 = [1, 2, 3, 4, 5, 6,
    /// 0]`, Monday-first in JS weekday numbering).
    private func summaryDays(_ generation: ProgramGeneration) -> [ProgramDay] {
        generation.days.sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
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
            // Patch 100 Delta 3 (beauty #9): light selection
            // tap when this option's selection changes.
            .sensoryFeedback(.selection, trigger: isSelected)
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
            // Patch 100 Delta 3 (beauty #9): light selection
            // tap when this chip/pill's selection changes
            // (day-grid pills, type chips, split options).
            .sensoryFeedback(.selection, trigger: isSelected)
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

/// Patch 100.10: anchors for the program-card ⋯ popovers,
/// keyed by the program's persistent id (mirrors the Workout
/// tab's `DayMenuAnchorKey` pattern, which is private to its
/// file). One key struct per menu surface: the three surfaces
/// key their anchors differently (program id / weekday /
/// exercise index), and the overlay helper below takes an
/// already-resolved anchor, so the key types never mix.
private struct PgmProgramMenuAnchorKey: PreferenceKey {
    static var defaultValue: [PersistentIdentifier: Anchor<CGRect>] = [:]
    static func reduce(value: inout [PersistentIdentifier: Anchor<CGRect>], nextValue: () -> [PersistentIdentifier: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Patch 100.10: anchors for the week-editor day-row ⋯
/// popovers, keyed by Calendar weekday.
private struct PgmDayMenuAnchorKey: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Patch 100.10: anchors for the day-editor exercise-row ⋯
/// popovers, keyed by the exercise's index in the day's list
/// (mirrors the Workout tab's live-menu index keying). The
/// menu closes on every action, so an index can never go
/// stale while a menu is open.
private struct PgmExerciseMenuAnchorKey: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Patch 100.10: vertical 3-dot kebab glyph, mirroring the
/// Workout tab's `WkKebabGlyph` (private to its file): three
/// filled dots in a column, 20x20, muted, in a 36x36 hit
/// area, no border or background.
private struct PgmKebabGlyph: View {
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

/// Patch 100.10: one row of an anchored kebab popover —
/// title + optional subtitle + trailing icon, mirroring the
/// Workout tab's `WkMenuPopoverRow` (private to its file).
/// Title-only rows (the program-card menu) use a 48pt floor;
/// rows with a subtitle use the 56pt floor.
private struct PgmMenuPopoverRow: View {
    var title: String
    var description: String? = nil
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
                    if let description {
                        Text(description)
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: icon)
                    .font(.system(size: 21))
                    .foregroundStyle(PlatonColor.muted)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: description == nil ? 48 : 56, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

/// Patch 100.10: the popover card container — 280pt wide,
/// surface-solid fill, radius 16, glass-line border, shadow —
/// mirroring the Workout tab's menu cards.
private struct PgmMenuCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(8)
        .frame(width: 280)
        .background(PlatonColor.surfaceSolid)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlatonColor.glassLine, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 24, x: 0, y: 12)
    }
}

/// Patch 100.10: the anchored-popover overlay itself, mirroring
/// the Workout tab's `dayMenuOverlay`: a full-size clear
/// tap-catcher that dismisses, and the card trailing-aligned
/// 16pt from the edge, opening below the anchor — or above it
/// when the anchor sits in the lower half of the container.
/// The caller resolves the anchor from its own preference key
/// and supplies the already-built card as `content`.
private struct PgmAnchoredMenu<Content: View>: View {
    var anchor: Anchor<CGRect>?
    var onDismiss: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let rect = anchor.map { proxy[$0] }
            let lowRow = (rect?.minY ?? 0) > proxy.size.height * 0.5
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(PlatonMotion.spring) { onDismiss() }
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
                        content()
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
    /// Patch 100.10: the program whose ⋯ anchored popover is
    /// open (Edit/Delete), keyed by persistent id.
    @State private var menuProgramID: PersistentIdentifier?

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
                                // Patch 100 Delta 3 (beauty #11):
                                // avatar form; the "New Program"
                                // footer below is the action — no
                                // new destination. Message split so
                                // the title carries the headline.
                                PlatonEmptyState(icon: "philosopher", title: "No Programs Yet", message: "Build your first with the setup wizard and it will live here.")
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
                // Patch 100.10: the program-card ⋯ anchored
                // popover (Edit/Delete), positioned from the
                // tapped kebab's anchor. Tap-outside dismisses.
                .overlayPreferenceValue(PgmProgramMenuAnchorKey.self) { anchors in
                    if let id = menuProgramID,
                       let anchor = anchors[id],
                       let program = programs.first(where: { $0.persistentModelID == id }) {
                        PgmAnchoredMenu(anchor: anchor, onDismiss: {
                            withAnimation(PlatonMotion.spring) { menuProgramID = nil }
                        }) {
                            programMenuCard(program)
                        }
                    }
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
                // Patch 126 (P10): the delete confirm is a custom
                // centered dialog, not a system alert.
                .overlay {
                    if showDeleteConfirm {
                        PlatonPopDialog(title: "Delete this program?", onClose: {
                            programToDelete = nil
                            showDeleteConfirm = false
                        }) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("If this was the active program, the newest remaining program becomes active.")
                                    .font(.system(size: PlatonType.body))
                                    .lineSpacing(16 * 0.55)
                                    .padding(.top, 8)
                                Button("Delete") {
                                    showDeleteConfirm = false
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
                                .platonPopStart()
                                .padding(.top, 14)
                                Button("Cancel") {
                                    programToDelete = nil
                                    showDeleteConfirm = false
                                }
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
        }
    }

    /// `.pgm-card` (v.126 L2979–L2986, L43138–L43142): surface
    /// bg, line border, radius 18, padding 14/16; margin-top 12
    /// comes from the list stack's 12pt gap — none is added here.
    /// Title `.pc-t` (700/16) with the badge inline after the
    /// name (no spacer — the reference puts the badge directly
    /// after the title); subtitle `.pc-s` (muted 14/500, top
    /// margin 3) from `pgmMeta` (L43123–43128). Only an
    /// "Active" badge renders — no "Custom" badge. Card geometry
    /// is verified and unchanged.
    ///
    /// Patch 100.10: the Edit/Delete buttons are gone — they
    /// live in the card's top-right ⋯ anchored popover
    /// (`programMenuCard`). Activate STAYS a card button
    /// (full-width, primary, non-active programs only), and
    /// tapping the title/subtitle opens the week editor (the
    /// same destination as the kebab's Edit).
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
            HStack(alignment: .top, spacing: 8) {
                Button {
                    viewingProgram = program
                } label: {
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
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                programKebabButton(program)
            }
            if !program.isActive {
                Button("Activate") { activate(program) }
                    .buttonStyle(PgmCardButtonStyle(variant: .primary))
                    .padding(.top, 12)
            }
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

    /// Patch 100.10: the card's ⋯ button — reports its bounds
    /// as the popover anchor and opens the menu for this
    /// program. Tapping the kebab while its menu is open hits
    /// the overlay's tap-catcher and closes it.
    private func programKebabButton(_ program: TrainingProgram) -> some View {
        Button {
            withAnimation(PlatonMotion.spring) { menuProgramID = program.persistentModelID }
        } label: {
            PgmKebabGlyph()
        }
        .buttonStyle(.plain)
        .anchorPreference(key: PgmProgramMenuAnchorKey.self, value: .bounds) { [program.persistentModelID: $0] }
    }

    /// Patch 100.10: the program-card ⋯ menu — Edit and Delete
    /// only (Activate stays on the card). Delete keeps the
    /// existing confirm dialog; Edit opens the week editor.
    private func programMenuCard(_ program: TrainingProgram) -> some View {
        PgmMenuCard {
            PgmMenuPopoverRow(title: "Edit", icon: "pencil") {
                withAnimation(PlatonMotion.spring) { menuProgramID = nil }
                viewingProgram = program
            }
            PgmMenuPopoverRow(title: "Delete", icon: "trash", isDanger: true) {
                withAnimation(PlatonMotion.spring) { menuProgramID = nil }
                programToDelete = program
                showDeleteConfirm = true
            }
        }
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
    /// Patch 100.10: the weekday whose day-row ⋯ anchored
    /// popover is open.
    @State private var menuWeekday: Int?
    /// Patch 100.10: the weekday the template workout picker
    /// is open for (Swap or Add); `pickerTitle` carries which
    /// one, since the picker itself behaves the same either
    /// way — pick a day from another program to copy in, or
    /// + New for a blank day editor.
    @State private var pickerWeekday: Int?
    @State private var pickerTitle: String = "Add Workout"

    private var mondayFirstDays: [ProgramDay] {
        program.days.sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
    }

    /// `pgmMeta` (v.126 L43123–43128) + the active-program
    /// suffix (L43226). The split label is omitted: the native
    /// model stores none (see the flag on `programCard`).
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

    /// Patch 100.10: one day card — weekday label outside the
    /// card, icon tile + name/count (or Rest + Add Workout link)
    /// + ⋯ kebab inside. The name area opens the day editor;
    /// the kebab opens the day menu. The icon tile is
    /// decorative: it sits outside the name button so the
    /// "+ Add Workout" link below it stays a separate,
    /// unambiguous tap target (no nested buttons).
    private func dayCard(_ day: ProgramDay) -> some View {
        HStack(spacing: 10) {
            Text(Calendar.current.shortWeekdaySymbols[day.weekday - 1].uppercased())
                .font(.system(size: PlatonType.body, weight: .bold))
                .foregroundStyle(PlatonColor.text)
                // Patch 100.10.3: 38pt wrapped MON (the widest
                // abbreviation at 16pt bold — M is the widest
                // capital) onto two lines; 42pt fits it.
                .frame(width: 42, alignment: .leading)
            HStack(spacing: 10) {
                dayIconTile(isRest: day.isRest)
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        editingWeekday = day.weekday
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            if day.isRest {
                                Text("Rest")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .foregroundStyle(PlatonColor.muted)
                            } else {
                                // Patch 144 (F86): a training day
                                // whose stored name is blank renders
                                // "Workout", never a blank label
                                // (the fallback other surfaces
                                // already use; `persist()` below
                                // stores the same fallback).
                                Text(day.workoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Workout" : day.workoutName)
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .foregroundStyle(PlatonColor.text)
                                Text("\(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    if day.isRest {
                        Button {
                            pickerTitle = "Add Workout"
                            pickerWeekday = day.weekday
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                Text("Add Workout")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                            }
                            .foregroundStyle(PlatonColor.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer()
                dayKebabButton(day)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                    .stroke(PlatonColor.line, lineWidth: 1)
            )
        }
    }

    /// Patch 100.10: the day card's icon tile — dumbbell for a
    /// training day, running figure for a rest day.
    private func dayIconTile(isRest: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(PlatonColor.surface2)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(PlatonColor.line, lineWidth: 1)
                )
            Image(systemName: isRest ? "figure.run" : "dumbbell")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isRest ? PlatonColor.muted : PlatonColor.accent)
        }
        .frame(width: 44, height: 44)
    }

    /// Patch 100.10: the day card's ⋯ button — reports its
    /// bounds as the popover anchor and opens the menu for
    /// this weekday.
    private func dayKebabButton(_ day: ProgramDay) -> some View {
        Button {
            withAnimation(PlatonMotion.spring) { menuWeekday = day.weekday }
        } label: {
            PgmKebabGlyph()
        }
        .buttonStyle(.plain)
        .anchorPreference(key: PgmDayMenuAnchorKey.self, value: .bounds) { [day.weekday: $0] }
    }

    /// Patch 100.10: the day-row ⋯ menu — Swap + Delete on a
    /// training day (the reference's open menu, in Platón's
    /// wording and styling), Add only on a rest day (the
    /// reference shows kebabs on rest rows but never the open
    /// menu; the link and the kebab do the same thing).
    private func dayMenuCard(_ day: ProgramDay) -> some View {
        PgmMenuCard {
            if day.isRest {
                PgmMenuPopoverRow(
                    title: "Add Workout",
                    description: "Copy a workout from another program, or create a new one.",
                    icon: "plus"
                ) {
                    withAnimation(PlatonMotion.spring) { menuWeekday = nil }
                    pickerTitle = "Add Workout"
                    pickerWeekday = day.weekday
                }
            } else {
                PgmMenuPopoverRow(
                    title: "Swap Workout",
                    description: "Replace this workout with one from your programs or saved workouts.",
                    icon: "arrow.left.arrow.right"
                ) {
                    withAnimation(PlatonMotion.spring) { menuWeekday = nil }
                    pickerTitle = "Swap Workout"
                    pickerWeekday = day.weekday
                }
                PgmMenuPopoverRow(
                    title: "Delete Workout",
                    description: "Remove this workout and make it a rest day.",
                    icon: "trash",
                    isDanger: true
                ) {
                    withAnimation(PlatonMotion.spring) { menuWeekday = nil }
                    deleteWorkout(weekday: day.weekday)
                }
            }
        }
    }

    /// Patch 100.10: the day kebab's Delete Workout — clears
    /// the day back to rest (name + exercises gone), keeping
    /// the day's stored id. No confirm: the day rebuilds with
    /// Add Workout. Template-only: date-scoped schedule
    /// additions for this weekday are untouched.
    private func deleteWorkout(weekday: Int) {
        var days = program.days
        let existing = days.first { $0.weekday == weekday }
        var day = ProgramDay(weekday: weekday, workoutName: "", isRest: true, exercises: [])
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

    /// Patch 100.10: copies a picked day from another program
    /// INTO this program's day (Swap/Add): the source name +
    /// exercises, as fresh `ProgramExercise` values (new ids;
    /// `isDayOnly` stays false — this is a template write, not
    /// a date-scoped addition). The target day's stored id is
    /// kept; the source program is never written.
    private func copyWorkout(from source: ProgramDay, toWeekday weekday: Int) {
        var days = program.days
        let existing = days.first { $0.weekday == weekday }
        let name = source.workoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        let copied = source.exercises.map { exercise in
            ProgramExercise(
                exerciseId: exercise.exerciseId,
                sets: exercise.sets,
                repRangeLower: exercise.repRangeLower,
                repRangeUpper: exercise.repRangeUpper,
                note: exercise.note,
                isSupersetWithNext: exercise.isSupersetWithNext
            )
        }
        var day = ProgramDay(
            weekday: weekday,
            workoutName: name.isEmpty ? "Workout" : name,
            isRest: false,
            exercises: copied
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
                            .foregroundStyle(PlatonColor.muted)
                        Spacer()
                        if program.isActive {
                            PgmBadge(text: "Active")
                        }
                    }
                    .padding(.top, 16)
                    // Patch 100.10.2: full-width field (was the 84pt
                    // `PlatonPInput` — the same bug Patch 100 fixed
                    // in the wizard summary: the field could never
                    // show a program name). `PlatonTextInput` has no
                    // fixed width, so it flexes to the full width
                    // here, matching the wizard's field.
                    PlatonTextInput(placeholder: "", text: $name)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 5)
                        .onAppear {
                            guard !nameLoaded else { return }
                            nameLoaded = true
                            name = program.name
                        }
                        .onSubmit { persistName() }
                    // Patch 100.10.3: no wording under the name
                    // field — the meta line ("N training days ·
                    // Created …") and the non-active note are both
                    // removed, so the day cards follow the field
                    // directly (their own top padding sets the
                    // gap). Editing a non-active program no longer
                    // carries an on-screen warning; the week
                    // editor still only edits the template.
                    // Patch 100.10: day CARDS (reference Weekly
                    // Schedule): the weekday label sits outside
                    // the card at the left; inside are an icon
                    // tile, the workout name + count (or "Rest"
                    // + an Add Workout link), and a ⋯ kebab at
                    // the right. Tapping the name area opens the
                    // day editor; the kebab holds Swap/Delete
                    // (training days) or Add (rest days). No
                    // chevron: the kebab is the row's action
                    // affordance now.
                    VStack(spacing: 12) {
                        ForEach(mondayFirstDays) { day in
                            dayCard(day)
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
            // Patch 100.10: the template workout picker (Swap /
            // Add from a day kebab or a rest day's link). Picking
            // copies the chosen day into this program's day.
            .sheet(isPresented: Binding(
                get: { pickerWeekday != nil },
                set: { if !$0 { pickerWeekday = nil } }
            )) {
                if let weekday = pickerWeekday {
                    TemplateWorkoutPickerView(program: program, weekday: weekday, title: pickerTitle) { picked in
                        copyWorkout(from: picked, toWeekday: weekday)
                    }
                }
            }
            // Patch 100.10: the day-row ⋯ anchored popover,
            // positioned from the tapped kebab's anchor.
            .overlayPreferenceValue(PgmDayMenuAnchorKey.self) { anchors in
                if let weekday = menuWeekday,
                   let anchor = anchors[weekday],
                   let day = mondayFirstDays.first(where: { $0.weekday == weekday }) {
                    PgmAnchoredMenu(anchor: anchor, onDismiss: {
                        withAnimation(PlatonMotion.spring) { menuWeekday = nil }
                    }) {
                        dayMenuCard(day)
                    }
                }
            }
            // Patch 73 (SH-02): shared `.sheet-top` chrome.
            // `paintsField: true` preserves the field background
            // this page previously painted itself.
            .platonSheetTopChrome(title: "View program", paintsField: true)
        }
    }
}

// MARK: - Template workout picker (Patch 100.10)

/// The Swap / Add workout picker for the week editor's day
/// kebabs and rest-day links: the Add-workout menu's
/// program/day listing (expandable cards, search) in a
/// TEMPLATE pick mode. It lists the days of the user's OTHER
/// saved programs only — the program being edited is excluded,
/// and Platón has no "saved workouts" entity, so other
/// programs' days are the honest source; built-in templates
/// are not offered. Picking a day reports it via `onPick`
/// (the caller copies its name + exercises into the target
/// program day); the picker itself writes nothing. "+ New"
/// pushes a blank day editor for the weekday (the day
/// editor loads the day as stored — a rest day opens empty,
/// ready to flip to training); returning from it dismisses
/// the picker, mirroring the Add-workout menu's builder
/// return. Rendered as its own sheet with its own
/// NavigationStack, like `AddWorkoutMenuView`.
struct TemplateWorkoutPickerView: View {
    var program: TrainingProgram
    var weekday: Int
    var title: String
    var onPick: (ProgramDay) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var query = ""
    @State private var expandedProgramIds: Set<PersistentIdentifier> = []
    @State private var showDayEditor = false
    @State private var dayEditorReturned = false

    /// The pickable source programs: every saved program
    /// except the one being edited.
    private var sourcePrograms: [TrainingProgram] {
        programs.filter { $0.persistentModelID != program.persistentModelID }
    }

    /// Programs matching the search (program name or any
    /// workout name); all source programs when the search is
    /// empty. Mirrors the Add-workout menu's rule.
    private var filteredPrograms: [TrainingProgram] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return sourcePrograms }
        return sourcePrograms.filter { source in
            source.name.lowercased().contains(trimmed)
                || source.days.contains { !$0.isRest && $0.workoutName.lowercased().contains(trimmed) }
        }
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Choose from an existing program, or create a new one.")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                                .padding(.top, 16)
                            Text("For \(Calendar.current.weekdaySymbols[weekday - 1])")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.top, 4)
                            PlatonSearchField(placeholder: "Search workouts...", text: $query)
                                .padding(.top, 14)
                            if sourcePrograms.isEmpty {
                                PlatonEmptyState(icon: "philosopher", title: "No Other Programs", message: "No other saved programs have workouts to pick — create a new workout to get started.")
                                .padding(.top, 16)
                            } else if filteredPrograms.isEmpty {
                                Text("No workouts match that search.")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.top, 16)
                            } else {
                                VStack(spacing: 12) {
                                    ForEach(filteredPrograms) { source in
                                        programCard(source)
                                    }
                                }
                                .padding(.top, 14)
                            }
                        }
                        .padding(.horizontal, PlatonLayout.margin)
                        .padding(.bottom, PlatonLayout.bottomClearance)
                    }
                }
                .navigationDestination(isPresented: $showDayEditor) {
                    ProgramDayEditorView(program: program, weekday: weekday, isPushed: true) {
                        dayEditorReturned = true
                    }
                }
                // Shared `.sheet-top` chrome, `paintsField:
                // false`: sheet-presented, so the sheet's
                // `sheetBg` governs. The "+ New" pill opens a
                // blank day editor for the weekday.
                .platonSheetTopChrome(title: title, paintsField: false) {
                    Button("+ New") { showDayEditor = true }
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(PlatonColor.surface2)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(PlatonColor.line, lineWidth: 1))
                }
                .onAppear {
                    // The day editor saved and popped back here:
                    // close the picker sheet so the week editor
                    // shows the new workout. (False on first
                    // appear, and when the editor is left
                    // without a save — the editor has no
                    // explicit save, so returning always means
                    // the draft was persisted.)
                    if dayEditorReturned { dismiss() }
                }
            }
        }
    }

    /// One expandable program card: chevron + name + "N
    /// workouts" count; expanded, its non-rest days in
    /// Monday-first order. Searching expands every shown
    /// program so matches are visible without tapping.
    /// Mirrors the Add-workout menu's card.
    private func programCard(_ source: TrainingProgram) -> some View {
        let workouts = menuWorkouts(for: source)
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isExpanded = searching || expandedProgramIds.contains(source.persistentModelID)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if expandedProgramIds.contains(source.persistentModelID) {
                    expandedProgramIds.remove(source.persistentModelID)
                } else {
                    expandedProgramIds.insert(source.persistentModelID)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PlatonColor.faint)
                        .frame(width: 20)
                    Text(source.name)
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Text("\(workouts.count) workout\(workouts.count == 1 ? "" : "s")")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded {
                ForEach(workouts) { day in
                    Button {
                        onPick(day)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Text(day.workoutName)
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.text)
                            Spacer()
                            Text("\(Calendar.current.shortWeekdaySymbols[day.weekday - 1]) · \(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.muted)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(PlatonColor.faint)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if day.id != workouts.last?.id {
                        Rectangle()
                            .fill(PlatonColor.line)
                            .frame(height: 1)
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                .stroke(PlatonColor.line, lineWidth: 1)
        )
    }

    /// A program's pickable workouts: non-rest days, in
    /// Monday-first order. Rest days are not listed.
    private func menuWorkouts(for source: TrainingProgram) -> [ProgramDay] {
        source.days
            .filter { !$0.isRest }
            .sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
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
    /// Patch 100: the ORIGINATING DATE this editor was opened
    /// from on the schedule, when there is one. The editor
    /// receives only the weekday by design, and "Start Workout"
    /// needs a date — so the schedule caller passes it through
    /// here rather than the editor silently picking one. Nil
    /// in the template context (Programs / week editor), where
    /// there is no originating date: the footer pills stay
    /// hidden there and editing stays template-only. Declared
    /// BEFORE `onSaved` so the memberwise init keeps
    /// `onSaved` last and every existing trailing-closure call
    /// site still compiles unchanged.
    var originatingDate: Date? = nil
    /// Patch 100: called when "Start Workout" is tapped in the
    /// footer pills. The caller owns starting (including the
    /// QO start gate and dismissing this editor) — this view
    /// only persists the draft and forwards the tap. Nil when
    /// the caller cannot start a workout; the Start pill is
    /// then disabled (see `showFooterPills`).
    var onStartWorkout: (() -> Void)? = nil
    var onSaved: () -> Void

    @Environment(\.modelContext) private var modelContext

    @State private var workoutName: String = ""
    @State private var isRest: Bool = true
    @State private var exercises: [ProgramExercise] = []
    @State private var showPicker = false
    @State private var showWarmup = false
    @State private var loaded = false
    /// Patch 100.10: the exercise whose ⋯ anchored popover is
    /// open (Reorder/Swap/Delete), by index in `exercises`.
    @State private var menuExerciseIndex: Int?
    /// Patch 100.10: reorder mode — rows show up/down arrows
    /// instead of their kebab until Done.
    @State private var isReordering = false
    /// Patch 100.10: the exercise being swapped (picker in
    /// swap mode) + its sheet state.
    @State private var swapExerciseIndex: Int?
    @State private var showSwapPicker = false

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    /// Patch 100.10: target-muscle shares over the draft's
    /// current exercises — the EXISTING `dayTargetMuscleShares`
    /// rule, the same card the +New builder renders.
    private var targets: [(name: String, percent: Int, exerciseId: String)] {
        dayTargetMuscleShares(exerciseIds: exercises.map(\.exerciseId))
    }

    /// Patch 100 footer pills (spec, Dec 5 ~8:23 PM): "See
    /// Warmup" + "Start Workout" appear in the Edit-day view
    /// once ≥1 exercise exists, hidden at 0 exercises — and
    /// only when an originating date was passed through (the
    /// schedule context). Template editing (no date) never
    /// shows them.
    private var showFooterPills: Bool {
        !isRest && !exercises.isEmpty && originatingDate != nil
    }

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
        // Patch 100: footer pills pinned below the ScrollView
        // (same pinned-footer shape as the wizard) so they stay
        // put while the exercise list scrolls above them.
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Patch 100.10.3: the `.ed-rest` pill shows only
                    // on a rest day, where it is the way back to
                    // training. On a training day it only restated
                    // the obvious ("Training"). Training → rest
                    // stays available from the week editor (day
                    // kebab → Delete Workout).
                    HStack {
                        Text(Calendar.current.weekdaySymbols[weekday - 1])
                            .font(.system(size: PlatonType.title2, weight: .semibold))
                        Spacer()
                        if isRest {
                            EdRestPill(isRest: isRest) { toggleRest() }
                        }
                    }
                    if !isRest {
                        // Patch 99.9: the name field uses the
                        // app's standard input (surface fill,
                        // radius 14) — the system `.roundedBorder`
                        // field painted a stark black box here.
                        PlatonTextInput(placeholder: "Workout name (e.g. Push)", text: $workoutName)
                            .onSubmit { persist() }
                        // Patch 100.10: "Target Muscles" card —
                        // the +New builder's block (same
                        // `DayTargetMusclesRow` + placeholder
                        // card at 0 exercises, so the empty
                        // state needs no separate line).
                        if targets.isEmpty {
                            Text("Target Muscles")
                                .font(.system(size: PlatonType.title3, weight: .bold))
                                .tracking(-0.3)
                                .foregroundStyle(PlatonColor.text)
                                .padding(.top, 26)
                            Text("Add an exercise to see the muscles this workout targets.")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.vertical, 14)
                                .padding(.horizontal, 16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PlatonColor.surface)
                                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
                                .overlay(
                                    RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                                        .stroke(PlatonColor.line, lineWidth: 1)
                                )
                                .padding(.top, 14)
                        } else {
                            DayTargetMusclesRow(targets: targets)
                        }
                        // Patch 100.10: reorder mode header —
                        // Done exits back to the kebabs.
                        if isReordering, !exercises.isEmpty {
                            HStack(spacing: 10) {
                                Text("Use the arrows to reorder the exercises.")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                                Spacer()
                                Button("Done") { isReordering = false }
                                    .font(.system(size: PlatonType.sub, weight: .bold))
                                    .foregroundStyle(PlatonColor.accent)
                                    .frame(minHeight: 44)
                                    .padding(.horizontal, 12)
                                    .contentShape(Rectangle())
                            }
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
                        // the inline picker (W-54). Hidden in
                        // reorder mode (Patch 100.10): the list
                        // must not mutate while reordering.
                        if !isReordering {
                            Button("Add exercise") { showPicker = true }
                                .buttonStyle(PgmGhostButtonStyle(minHeight: 44))
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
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
            // Patch 100.10: the exercise-row ⋯ anchored
            // popover, positioned from the tapped kebab's
            // anchor. The index is re-checked on every render,
            // so a menu can never address a removed row.
            .overlayPreferenceValue(PgmExerciseMenuAnchorKey.self) { anchors in
                if let index = menuExerciseIndex,
                   let anchor = anchors[index],
                   exercises.indices.contains(index) {
                    PgmAnchoredMenu(anchor: anchor, onDismiss: {
                        withAnimation(PlatonMotion.spring) { menuExerciseIndex = nil }
                    }) {
                        exerciseMenuCard(index: index)
                    }
                }
            }
            if showFooterPills {
                DayOnlyFooterPills(
                    onWarmup: { showWarmup = true },
                    onStart: {
                        persist()
                        onStartWorkout?()
                    },
                    startDisabled: onStartWorkout == nil
                )
                .animation(PlatonMotion.spring, value: exercises.count)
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
        // Patch 99.11: the exercise picker is a partial
        // sheet (the reference "Select Exercise" sheet),
        // reversing the Patch 24 push for this surface only —
        // the day editor itself stays a pushed page.
        .sheet(isPresented: $showPicker) {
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
        // Patch 100.10: the same picker in swap mode, from a
        // row's ⋯ menu. The swap rule mirrors the schedule's
        // `swapPlanExercise`: sets + rep range stay, the note
        // is cleared (it belonged to the old exercise), the
        // superset link stays positional. `addedIds` marks
        // every exercise already on the day — including the
        // one being swapped — so a swap can never duplicate.
        .sheet(isPresented: $showSwapPicker) {
            ProgramExercisePickerView(onAdd: { entry in
                if let index = swapExerciseIndex, exercises.indices.contains(index) {
                    exercises[index].exerciseId = entry.id
                    exercises[index].note = nil
                    persist()
                }
                swapExerciseIndex = nil
            }, addedIds: Set(exercises.map(\.exerciseId)))
        }
        // Patch 100: the warmup sheet for the footer pills (the
        // preview's warmup rows, shared via
        // `DayWarmupSheetView` — the preview's own sheet is
        // private to its file).
        .sheet(isPresented: $showWarmup) {
            DayWarmupSheetView(
                exerciseIds: exercises.map(\.exerciseId),
                workoutName: workoutName
            )
        }
    }

    /// Flips rest/training and persists immediately. Flipping a
    /// rest day to training with an empty name defaults the name
    /// to "Workout" (reference L43250–43251: a rest day named
    /// "Rest Day" becomes "Workout"; native rest days store an
    /// empty name, so emptiness is the equivalent trigger).
    private func toggleRest() {
        // Patch 100.10: leaving reorder mode with the rest
        // toggle — the rows it reorders are hidden on a rest
        // day, so the mode must not survive the flip.
        isReordering = false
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
    /// exists — see the flag on the picker), the ⋯ kebab
    /// (Patch 100.10) holding Reorder / Swap / Delete in an
    /// anchored popover — the × delete circle is gone, Delete
    /// lives in the kebab — thumb-to-text gap 13. The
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
                // Patch 100.10: the ⋯ kebab (Reorder / Swap /
                // Delete) replaces the × delete circle; in
                // reorder mode the kebab gives way to the
                // up/down arrows.
                if isReordering {
                    reorderArrows(index: index)
                } else {
                    exerciseKebabButton(index: index)
                }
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

    /// Patch 100.10: the exercise row's ⋯ button — reports
    /// its bounds as the popover anchor and opens the menu
    /// for this row's index.
    private func exerciseKebabButton(index: Int) -> some View {
        Button {
            withAnimation(PlatonMotion.spring) { menuExerciseIndex = index }
        } label: {
            PgmKebabGlyph()
        }
        .buttonStyle(.plain)
        .anchorPreference(key: PgmExerciseMenuAnchorKey.self, value: .bounds) { [index: $0] }
    }

    /// Patch 100.10: the exercise-row ⋯ menu — Reorder (enters
    /// reorder mode), Swap (picker in swap mode), Delete
    /// (removes the row, the old × behavior). Sets/rep-range
    /// editing stays inline on the row and is not duplicated
    /// here.
    private func exerciseMenuCard(index: Int) -> some View {
        PgmMenuCard {
            PgmMenuPopoverRow(
                title: "Reorder",
                description: "Change the order of the exercises on this day.",
                icon: "arrow.up.arrow.down"
            ) {
                withAnimation(PlatonMotion.spring) { menuExerciseIndex = nil }
                isReordering = true
            }
            PgmMenuPopoverRow(
                title: "Swap",
                description: "Replace this exercise with another from the library.",
                icon: "arrow.left.arrow.right"
            ) {
                withAnimation(PlatonMotion.spring) { menuExerciseIndex = nil }
                swapExerciseIndex = index
                showSwapPicker = true
            }
            PgmMenuPopoverRow(
                title: "Delete",
                description: "Remove this exercise from the workout.",
                icon: "trash",
                isDanger: true
            ) {
                withAnimation(PlatonMotion.spring) { menuExerciseIndex = nil }
                // Patch 144 (F81): delete repairs the superset
                // links through the shared helper, so the
                // remaining grouping survives the removal.
                let before = exercises
                exercises.remove(at: index)
                repairSupersetLinks(afterMutationFrom: before)
                persist()
            }
        }
    }

    /// Patch 100.10: up/down steppers for reorder mode — 36pt
    /// circles matching the old delete circle's geometry, one
    /// step per tap, persisted immediately. Disabled (dimmed)
    /// at the ends of the list.
    private func reorderArrows(index: Int) -> some View {
        HStack(spacing: 8) {
            Button {
                moveExercise(at: index, by: -1)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 17))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 36, height: 36)
                    .background(PlatonColor.surface2)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(index == 0)
            .opacity(index == 0 ? 0.45 : 1)
            Button {
                moveExercise(at: index, by: 1)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 36, height: 36)
                    .background(PlatonColor.surface2)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(index == exercises.count - 1)
            .opacity(index == exercises.count - 1 ? 0.45 : 1)
        }
    }

    /// Patch 144 (F81): the shared superset-link repair,
    /// used by BOTH delete (above) and reorder (below).
    /// Superset grouping is positional forward chain-links
    /// (`isSupersetWithNext`), so a removal or a move can
    /// leave a link pointing at an exercise that was never
    /// in the same group — Preview then renders a phantom
    /// group. `before` is the draft snapshot taken BEFORE
    /// the mutation; grouping is re-derived from it: two
    /// exercises stay linked only when they were in the
    /// same chain group before AND are still adjacent
    /// afterwards. Survivors of a deleted middle member
    /// re-link (A–B–C minus B stays A–C); a moved member
    /// keeps its group only with the neighbors it is still
    /// adjacent to. No new group is ever created: an
    /// exercise absent from `before` (freshly added) links
    /// to nothing, and the last exercise never links
    /// forward. This deliberately differs from
    /// `removePlanExercise` in WorkoutView, which splits a
    /// group on delete instead of re-linking the survivors
    /// — flagged in the Patch 144 companion.
    private func repairSupersetLinks(afterMutationFrom before: [ProgramExercise]) {
        var groupOf: [UUID: Int] = [:]
        var groupIndex = 0
        for exercise in before {
            groupOf[exercise.id] = groupIndex
            if !exercise.isSupersetWithNext { groupIndex += 1 }
        }
        for index in exercises.indices {
            guard index + 1 < exercises.count,
                  let group = groupOf[exercises[index].id],
                  groupOf[exercises[index + 1].id] == group else {
                exercises[index].isSupersetWithNext = false
                continue
            }
            exercises[index].isSupersetWithNext = true
        }
    }

    /// Patch 100.10: moves one exercise a single step earlier
    /// (-1) or later (+1) and persists immediately. Patch 144
    /// (F81): the superset links are repaired through the
    /// shared helper — the moved exercise's link no longer
    /// travels positionally into a new neighbor.
    private func moveExercise(at index: Int, by offset: Int) {
        let target = index + offset
        guard exercises.indices.contains(index), exercises.indices.contains(target) else { return }
        let before = exercises
        let item = exercises.remove(at: index)
        exercises.insert(item, at: target)
        repairSupersetLinks(afterMutationFrom: before)
        persist()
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
        // Patch 144 (F86): an empty training-day name falls
        // back to "Workout" on persist (the rest→training
        // toggle's convention), so a cleared name never
        // stores a blank label. Rest days keep the empty name.
        let trimmedName = workoutName.trimmingCharacters(in: .whitespaces)
        var day = ProgramDay(
            weekday: weekday,
            workoutName: isRest ? "" : (trimmedName.isEmpty ? "Workout" : trimmedName),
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

// MARK: - Add Workout (Patch 100)
//
// The "Add Workout" menu + create-new-workout builder (spec,
// Dec 5, 2026): schedule adds are DAY-ONLY — they land on the
// tapped date and never touch the repeating template. The
// template changes only inside the workout program itself
// (Programs / day editor). Picking a saved workout COPIES its
// name + exercises (not a link, and it does not switch the
// active program); the builder creates a fresh day-only
// workout. Persistence follows the `DayPlanAddition` pattern:
// exercises go to the `DayPlanAddition` store and the name to
// the date-keyed `DayPlanName(date:name:)` store, keyed by the
// day start of the originating date. `DayPlanName` must be in
// the app Schema (another agent's change — see the Patch 100
// report) before these writes can persist.
//
// SEAMS (WorkoutView.swift, another file — NOT built here):
// the "Add workout" button must present `AddWorkoutMenuView`
// as a sheet with the tapped date, rebuild the week on
// `onSaved`, and pass an `onStartWorkout` handler that starts
// the workout for that date; the schedule's week build must
// treat a date with a `DayPlanName` record as a non-rest day
// carrying that name, or a day-only workout on a rest-template
// weekday would still render as rest. The day editor's
// schedule caller must pass `originatingDate` +
// `onStartWorkout` (see `ProgramDayEditorView`).

/// The day kicker for the +New builder ("Today's Workout" /
/// "Tomorrow's Workout" / "Mon, Dec 7"), the preview eyebrow
/// rule without the completed/rest branches.
private func addWorkoutDayLabel(for date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "Today's Workout" }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()),
       calendar.isDate(date, inSameDayAs: tomorrow) {
        return "Tomorrow's Workout"
    }
    return "\(date.formatted(.dateTime.weekday(.abbreviated))), \(date.formatted(.dateTime.month(.abbreviated).day()))"
}

/// The pinned footer pills shared by the day editor and the
/// +New builder (Patch 100, spec Dec 5 ~8:23 PM): "See Warmup"
/// (outline, accent stroke, link-light text) + "Start Workout"
/// (shared primary), side by side as in the reference create
/// screen, in the preview footer's geometry (52pt, sheet-bg,
/// top hairline). Shown only once ≥1 exercise exists; the
/// callers gate that. Start is disabled when the caller
/// supplied no start handler.
private struct DayOnlyFooterPills: View {
    var onWarmup: () -> Void
    var onStart: () -> Void
    var startDisabled: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            Button("See Warmup", action: onWarmup)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.linkLight)
                .frame(maxWidth: .infinity, minHeight: 52)
                .overlay(
                    RoundedRectangle(cornerRadius: 99)
                        .stroke(PlatonColor.accent, lineWidth: 1.5)
                )
            Button("Start Workout", action: onStart)
                .platonPrimary()
                .frame(maxWidth: .infinity)
                .disabled(startDisabled)
                .opacity(startDisabled ? 0.45 : 1)
        }
        .padding(EdgeInsets(top: 14, leading: PlatonLayout.margin, bottom: 4, trailing: PlatonLayout.margin))
        .background(PlatonColor.sheetBg)
        .overlay(alignment: .top) {
            Rectangle().fill(PlatonColor.line).frame(height: 1)
        }
    }
}

/// The warmup sheet for the footer pills: the preview's
/// verbatim warmup rows (`.warm-sheet`, v.126), resolved from
/// the current exercises only. The preview's own sheet is
/// private to its file, so the rows live here once, shared by
/// the day editor and the +New builder — no new warmup content
/// is invented.
private struct DayWarmupSheetView: View {
    var exerciseIds: [String]
    var workoutName: String

    @Environment(\.dismiss) private var dismiss

    /// Lower-body check (preview `warmupRows`, v.126
    /// L36766–36768): any item whose group is Quadriceps /
    /// Hamstrings / Glutes & Hips / Calves (uppercase keys).
    private var isLowerBodyDay: Bool {
        let library = ExerciseLibrary.loadAll()
        let lowerGroups: Set<String> = ["QUADRICEPS", "HAMSTRINGS", "GLUTES", "CALVES"]
        return exerciseIds.contains { id in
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

    var body: some View {
        PlatonSheetScaffold(title: "Warmup", onDismiss: { dismiss() }, cancelLabel: nil) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Before \(workoutName.trimmingCharacters(in: .whitespaces).isEmpty ? "Workout" : workoutName)")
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

/// The "Add Workout" menu (Patch 100, spec Dec 5, 2026):
/// a partial-sheet menu over the schedule, replacing the
/// direct open of the day editor from "Add workout". Header
/// "Add Workout" + subline "Choose from an existing program,
/// or create a new one." + "+ New" + "Search workouts..."
/// field. Rows are ALL saved `TrainingProgram`s (not only the
/// active one), expandable by chevron; expanding shows that
/// program's non-rest days as pickable workouts. The count is
/// that program's non-rest days with a workout. Search filters
/// program names and workout names. No saved programs: the
/// honest empty state + "+ New" is the only path — no sample
/// programs are created and the reference's program names are
/// NOT copied. Accessory routines are not listed (they live
/// on a program but outside the weekly schedule).
///
/// The originating `date` is REQUIRED: schedule adds are
/// day-only and this view never silently picks a date. Picking
/// a saved workout copies it into that date (see
/// `pickWorkout`); "+ New" pushes the builder, which saves
/// back through `onSaved` and this menu then dismisses itself.
struct AddWorkoutMenuView: View {
    var date: Date
    var onSaved: () -> Void = {}
    /// Called when "Start Workout" is tapped in the builder's
    /// footer pills. The schedule caller owns starting (QO
    /// gate + live workout); forwarded to the builder.
    var onStartWorkout: (() -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]
    @Query private var dayAdditions: [DayPlanAddition]
    @Query private var dayNames: [DayPlanName]

    @State private var query = ""
    @State private var expandedProgramIds: Set<PersistentIdentifier> = []
    @State private var showBuilder = false
    @State private var builderSaved = false

    /// Programs matching the search (program name or any
    /// workout name); all programs when the search is empty.
    private var filteredPrograms: [TrainingProgram] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return programs }
        return programs.filter { program in
            program.name.lowercased().contains(trimmed)
                || program.days.contains { !$0.isRest && $0.workoutName.lowercased().contains(trimmed) }
        }
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Choose from an existing program, or create a new one.")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                                .padding(.top, 16)
                            Text("For \(date.formatted(date: .abbreviated, time: .omitted))")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.top, 4)
                            PlatonSearchField(placeholder: "Search workouts...", text: $query)
                                .padding(.top, 14)
                            if programs.isEmpty {
                                // Patch 100 Delta 3 (beauty #11):
                                // avatar form. Creating a workout
                                // happens from this screen's own
                                // flows — no destination invented.
                                PlatonEmptyState(icon: "philosopher", title: "No Saved Programs", message: "No saved programs yet — create a new workout to get started.")
                                .padding(.top, 16)
                            } else if filteredPrograms.isEmpty {
                                Text("No workouts match that search.")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.top, 16)
                            } else {
                                VStack(spacing: 12) {
                                    ForEach(filteredPrograms) { program in
                                        programCard(program)
                                    }
                                }
                                .padding(.top, 14)
                            }
                        }
                        .padding(.horizontal, PlatonLayout.margin)
                        .padding(.bottom, PlatonLayout.bottomClearance)
                    }
                }
                .navigationDestination(isPresented: $showBuilder) {
                    AddWorkoutBuilderView(
                        date: date,
                        isPushed: true,
                        onSaved: { builderSaved = true },
                        onStartWorkout: onStartWorkout
                    )
                }
                // Shared `.sheet-top` chrome, `paintsField:
                // false`: sheet-presented, so the sheet's
                // `sheetBg` governs. The "+ New" pill (44pt)
                // opens the builder.
                .platonSheetTopChrome(title: "Add Workout", paintsField: false) {
                    Button("+ New") { showBuilder = true }
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(PlatonColor.surface2)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(PlatonColor.line, lineWidth: 1))
                }
                .onAppear {
                    // The builder saved and popped back here:
                    // close the menu sheet so the schedule shows
                    // the new workout. (False on first appear,
                    // and when the builder is left unsaved.)
                    if builderSaved { dismiss() }
                }
            }
        }
    }

    /// One expandable program card: chevron + name + "N
    /// workouts" count; expanded, its non-rest days in
    /// Monday-first order. Searching expands every shown
    /// program so matches are visible without tapping.
    private func programCard(_ program: TrainingProgram) -> some View {
        let workouts = menuWorkouts(for: program)
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isExpanded = searching || expandedProgramIds.contains(program.persistentModelID)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if expandedProgramIds.contains(program.persistentModelID) {
                    expandedProgramIds.remove(program.persistentModelID)
                } else {
                    expandedProgramIds.insert(program.persistentModelID)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PlatonColor.faint)
                        .frame(width: 20)
                    Text(program.name)
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Text("\(workouts.count) workout\(workouts.count == 1 ? "" : "s")")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded {
                ForEach(workouts) { day in
                    Button { pickWorkout(day) } label: {
                        HStack(spacing: 10) {
                            Text(day.workoutName)
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.text)
                            Spacer()
                            Text("\(Calendar.current.shortWeekdaySymbols[day.weekday - 1]) · \(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.muted)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(PlatonColor.faint)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if day.id != workouts.last?.id {
                        Rectangle()
                            .fill(PlatonColor.line)
                            .frame(height: 1)
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                .stroke(PlatonColor.line, lineWidth: 1)
        )
    }

    /// A program's pickable workouts: non-rest days, in
    /// Monday-first order. Rest days are not listed.
    private func menuWorkouts(for program: TrainingProgram) -> [ProgramDay] {
        program.days
            .filter { !$0.isRest }
            .sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
    }

    /// Copies a saved workout into the originating date ONLY
    /// (Patch 100, day-only rule): the source day's name goes
    /// to the date-keyed `DayPlanName` store (replacing any
    /// name already stored for that date) and its exercises
    /// become `DayPlanAddition` rows for that date, in source
    /// order. Copy, not link: later edits to the day do not
    /// edit the source program, and picking does not switch
    /// the active program (no `isActive` write here, and the
    /// template is never written). Dedupe (day-editor picker
    /// rule): exercises already on the day — template rows
    /// for the weekday plus day-only rows already stored for
    /// the date — are not added twice.
    private func pickWorkout(_ day: ProgramDay) {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: date)
        let existingDayOnly = dayAdditions
            .filter { calendar.startOfDay(for: $0.date) == dayStart }
            .sorted { $0.orderIndex < $1.orderIndex }
        var existingIds = Set(existingDayOnly.map(\.exerciseId))
        if let active = programs.first(where: { $0.isActive }),
           let templateDay = active.day(forWeekday: weekday),
           !templateDay.isRest {
            existingIds.formUnion(templateDay.exercises.map(\.exerciseId))
        }
        for record in dayNames where calendar.startOfDay(for: record.date) == dayStart {
            modelContext.delete(record)
        }
        let name = day.workoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        modelContext.insert(DayPlanName(date: dayStart, name: name.isEmpty ? "Workout" : name))
        var orderIndex = (existingDayOnly.map(\.orderIndex).max() ?? -1) + 1
        for exercise in day.exercises where !existingIds.contains(exercise.exerciseId) {
            modelContext.insert(DayPlanAddition(
                date: dayStart,
                exerciseId: exercise.exerciseId,
                sets: exercise.sets,
                repRangeLower: exercise.repRangeLower,
                repRangeUpper: exercise.repRangeUpper,
                note: exercise.note,
                isSupersetWithNext: exercise.isSupersetWithNext,
                orderIndex: orderIndex
            ))
            orderIndex += 1
            existingIds.insert(exercise.exerciseId)
        }
        try? modelContext.save()
        onSaved()
        dismiss()
    }
}

/// The +New builder (Patch 100, spec Dec 5, 2026): a pushed
/// page replacing the day editor for the Add-workout flow.
/// Day kicker ("Tomorrow's Workout" style), editable
/// workout-name field, "Target Muscles" card, exercise count +
/// Undo, "+ Add Exercises" opening the shared library picker,
/// exercise rows with sets/reps + delete, and a Save that
/// returns to the schedule with the new workout on that date
/// only. The day editor itself stays for editing existing
/// template days — it is not deleted. The builder works on a
/// DRAFT: nothing persists until Save (or Start), unlike the
/// day editor's immediate-save model; Save replaces any
/// day-only name/rows already stored for that date (fresh
/// create semantics — the builder always starts empty).
struct AddWorkoutBuilderView: View {
    var date: Date
    /// True when pushed onto a host NavigationStack (the menu's
    /// stack): render without a NavigationStack of its own.
    var isPushed: Bool = false
    var onSaved: () -> Void = {}
    /// Called when "Start Workout" is tapped in the footer
    /// pills, after the draft is persisted day-only. The
    /// caller owns starting; nil disables the pill.
    var onStartWorkout: (() -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var dayAdditions: [DayPlanAddition]
    @Query private var dayNames: [DayPlanName]
    // Patch 144 (F76): the active program, read-only — only
    // to dedupe the builder picker against the template day
    // for this date (mirrors `pickWorkout`'s template lookup
    // in the menu above). The builder never writes it.
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var workoutName: String = ""
    @State private var exercises: [ProgramExercise] = []
    @State private var showPicker = false
    @State private var showWarmup = false

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    /// Target-muscle shares over the builder's current
    /// exercises, recomputed on every add/remove (the EXISTING
    /// `dayTargetMuscleShares` weighted rule — primary 1.0,
    /// secondary 0.5, largest-remainder percents, top 4).
    private var targets: [(name: String, percent: Int, exerciseId: String)] {
        dayTargetMuscleShares(exerciseIds: exercises.map(\.exerciseId))
    }

    private var dayStart: Date { Calendar.current.startOfDay(for: date) }

    /// Patch 144 (F76): the exercise ids already on this
    /// date's template day (the active program's day for
    /// the date's weekday, when it is a training day) —
    /// the same lookup `pickWorkout` uses. The builder
    /// persists day-only, so template rows survive Save:
    /// adding one of these ids to the draft would show
    /// the exercise twice.
    private var templateExerciseIds: Set<String> {
        let weekday = Calendar.current.component(.weekday, from: date)
        guard let active = programs.first(where: { $0.isActive }),
              let templateDay = active.day(forWeekday: weekday),
              !templateDay.isRest else { return [] }
        return Set(templateDay.exercises.map(\.exerciseId))
    }

    var body: some View {
        if isPushed {
            PlatonSheet {
                builderContent
                    .platonSheetTopChrome(title: "New Workout", paintsField: true)
            }
        } else {
            PlatonSheet {
                NavigationStack {
                    builderContent
                        .platonSheetTopChrome(title: "New Workout", paintsField: false)
                }
            }
        }
    }

    private var builderContent: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Day kicker (reference create screen).
                    Text(addWorkoutDayLabel(for: date))
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, 16)
                    // Editable workout-name field, full width.
                    PlatonTextInput(placeholder: "Enter Workout Name", text: $workoutName)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                    // "Target Muscles" card: the existing
                    // preview row (muscle name + % with the
                    // muscle-art tiles — Platón's own artwork,
                    // nothing invented). NOTE: that row's doc
                    // says preview-only; the spec requires this
                    // card in the builder, so the builder is the
                    // second surface that renders it. Empty
                    // state: the placeholder card, with no
                    // muscles claimed.
                    if targets.isEmpty {
                        Text("Target Muscles")
                            .font(.system(size: PlatonType.title3, weight: .bold))
                            .tracking(-0.3)
                            .foregroundStyle(PlatonColor.text)
                            .padding(.top, 26)
                        Text("Add an exercise to see the muscles this workout targets.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.vertical, 14)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PlatonColor.surface)
                            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
                            .overlay(
                                RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                                    .stroke(PlatonColor.line, lineWidth: 1)
                            )
                            .padding(.top, 14)
                    } else {
                        DayTargetMusclesRow(targets: targets)
                    }
                    // Exercise count + Undo (reference: "1
                    // exercise  +  Undo" top-right). Undo
                    // removes the last added exercise.
                    HStack(spacing: 10) {
                        Text("\(exercises.count) exercise\(exercises.count == 1 ? "" : "s")")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.muted)
                        Spacer()
                        if !exercises.isEmpty {
                            Button("Undo") { exercises.removeLast() }
                                .font(.system(size: PlatonType.sub, weight: .bold))
                                .foregroundStyle(PlatonColor.accent)
                                .frame(minHeight: 44)
                                .padding(.horizontal, 12)
                                .contentShape(Rectangle())
                        }
                    }
                    .padding(.top, 8)
                    VStack(spacing: 8) {
                        ForEach(exercises.indices, id: \.self) { index in
                            builderExerciseRow(index: index)
                        }
                    }
                    .padding(.top, 8)
                    // "+ Add Exercises" opens the shared library
                    // in pick mode (the 99.11 browser).
                    Button("+ Add Exercises") { showPicker = true }
                        .buttonStyle(PgmGhostButtonStyle(minHeight: 44))
                        .padding(.top, 12)
                    if exercises.isEmpty {
                        Text("Tap here to start building your workout by adding your first exercise")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                    }
                    Button("Save Workout") { saveAndClose() }
                        .platonPrimary()
                        .disabled(exercises.isEmpty)
                        .padding(.top, 14)
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
            }
            // Footer pills (spec): appear once ≥1 exercise
            // exists, hidden at 0 — pinned below the ScrollView.
            if !exercises.isEmpty {
                DayOnlyFooterPills(
                    onWarmup: { showWarmup = true },
                    onStart: {
                        persistDayOnly()
                        onStartWorkout?()
                    },
                    startDisabled: onStartWorkout == nil
                )
                .animation(PlatonMotion.spring, value: exercises.count)
            }
        }
        .sheet(isPresented: $showPicker) {
            ProgramExercisePickerView(onAdd: { entry in
                // Reference dedupe: an exercise already in the
                // builder is not added twice. Added exercises
                // default to 3 sets + `defaultRepRange`, as in
                // the day editor / preview `+` flows.
                // Patch 144 (F76): dedupe against the template
                // day as well as the draft — a template
                // exercise added here would otherwise appear
                // twice after Save (`persistDayOnly` leaves
                // template rows intact).
                guard !exercises.contains(where: { $0.exerciseId == entry.id }),
                      !templateExerciseIds.contains(entry.id) else { return }
                let range = defaultRepRange(for: entry) ?? 8...12
                exercises.append(ProgramExercise(exerciseId: entry.id, sets: 3, repRangeLower: range.lowerBound, repRangeUpper: range.upperBound))
            }, addedIds: Set(exercises.map(\.exerciseId)).union(templateExerciseIds))
        }
        .sheet(isPresented: $showWarmup) {
            DayWarmupSheetView(
                exerciseIds: exercises.map(\.exerciseId),
                workoutName: workoutName
            )
        }
    }

    /// One builder exercise row: the day-editor `.exrow`
    /// geometry (surface, radius 24, 60×60 thumb tile, name +
    /// "muscle · equipment" subline) with the same steppers
    /// (sets 1...8, reps 1...30, clamped) and delete control —
    /// the delete circle keeps its 36pt look inside a 44pt
    /// touch frame. Draft-only: stepper/delete changes do NOT
    /// persist until Save/Start.
    private func builderExerciseRow(index: Int) -> some View {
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
                } label: {
                    Text("×")
                        .font(.system(size: 17))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: 36, height: 36)
                        .background(PlatonColor.surface2)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .frame(width: 44, height: 44)
            }
            Stepper("Sets: \(exercise.sets)", value: Binding(
                get: { exercises[index].sets },
                set: { exercises[index].sets = $0 }
            ), in: 1...8)
            .font(.system(size: PlatonType.sub))
            .monospacedDigit()
            VStack(spacing: 4) {
                Stepper("From: \(exercise.repRangeLower)", value: Binding(
                    get: { exercises[index].repRangeLower },
                    set: { exercises[index].repRangeLower = min($0, exercises[index].repRangeUpper) }
                ), in: 1...30)
                .frame(maxWidth: .infinity, alignment: .leading)
                Stepper("To: \(exercise.repRangeUpper)", value: Binding(
                    get: { exercises[index].repRangeUpper },
                    set: { exercises[index].repRangeUpper = max($0, exercises[index].repRangeLower) }
                ), in: 1...30)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: PlatonType.sub))
            .monospacedDigit()
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow))
    }

    /// Persists the draft day-only (Patch 100): replaces the
    /// date-keyed name and the date's day-only rows, keyed by
    /// the day start of the originating date. The repeating
    /// template is never written. A blank name defaults to
    /// "Workout" (the day-editor convention).
    private func persistDayOnly() {
        let trimmed = workoutName.trimmingCharacters(in: .whitespaces)
        let name = trimmed.isEmpty ? "Workout" : trimmed
        for record in dayNames where Calendar.current.startOfDay(for: record.date) == dayStart {
            modelContext.delete(record)
        }
        modelContext.insert(DayPlanName(date: dayStart, name: name))
        for record in dayAdditions where Calendar.current.startOfDay(for: record.date) == dayStart {
            modelContext.delete(record)
        }
        for (offset, exercise) in exercises.enumerated() {
            modelContext.insert(DayPlanAddition(
                date: dayStart,
                exerciseId: exercise.exerciseId,
                sets: exercise.sets,
                repRangeLower: exercise.repRangeLower,
                repRangeUpper: exercise.repRangeUpper,
                note: exercise.note,
                isSupersetWithNext: exercise.isSupersetWithNext,
                orderIndex: offset
            ))
        }
        try? modelContext.save()
    }

    private func saveAndClose() {
        persistDayOnly()
        onSaved()
        dismiss()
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

    // Sheet content (Patch 99.11): the picker list in a
    // partial sheet — the reference "Select Exercise" sheet.
    // The detents live here, on the sheet content, so the one
    // presentation site (the day editor) needs none. The
    // pushed-page chrome is gone with the push: the browser's
    // header is the title now.
    var body: some View {
        PlatonSheet {
            ProgramExercisePickerList(onPick: { entry in
                onAdd(entry)
                dismiss()
            }, addedIds: addedIds)
        }
        // Patch 100 (N15): the picker sheet opens at ~80% of the
        // screen (the reference top edge), pinned there (Patch
        // 174) — the same height as the Edit Sets & Reps card.
        .presentationDetents([.fraction(0.8)])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
    }
}

/// The shared picker list (Patch 99.11): the shared
/// `ExerciseBrowserView` in pick mode — the reference "Select
/// Exercise" sheet's search + All / Muscle / Health segments +
/// drill-down buckets, with the picker's rules (40-cap,
/// Cardio included — Patch 100, M5 — "Added" rows). The list itself carries no chrome,
/// so the accessory editor can embed it inline while the
/// picker page wraps it in the sheet. The 99.9 flat-row form
/// is retired: rows are the one `ExRowView` card, as in the
/// Library — so the row meta is now the card's subline
/// (granular primary · equipment), not the group proxy; W-46
/// stands. The matching rules (cap, exclusion, ranking field
/// set) are unchanged — they live in the browser now.
/// `searchHorizontalPadding` distinguishes the hosts: the page
/// needs the page margin, the inline list sits inside the page
/// margin and needs none. `showHeader` hides the "Select
/// Exercise" header inline; `bottomPadding` is 0 inline (the
/// list ends the page) and 24 in the sheet.
struct ProgramExercisePickerList: View {
    var onPick: (ExerciseEntry) -> Void
    /// Ids already on the day/routine (Patch 93.4): those rows
    /// show "Added" and do not pick — tapping an already-added
    /// exercise previously closed the picker with no add and
    /// no feedback (the callers' dedupe guards swallowed it).
    var addedIds: Set<String> = []
    /// Horizontal padding for the search field, segments, and
    /// bucket rows. The page needs the page margin; the inline
    /// (accessory) list already sits inside the page margin,
    /// so it needs none.
    var searchHorizontalPadding: CGFloat = PlatonLayout.margin
    /// Whether the "Select Exercise" header shows. The page
    /// shows it; the inline list hides it (the editor page
    /// already has its title).
    var showHeader: Bool = true
    /// Bottom padding inside the scroll content. The sheet
    /// needs 24; the inline list ends the page and needs none.
    var bottomPadding: CGFloat = 24

    var body: some View {
        // Patch 100 (M5): no `excludeCardio` argument — the
        // default (false) applies, so Cardio appears in the fresh
        // "add exercise" pick list, matching the Swap menu. The
        // exclusion mechanism itself is untouched (it lives in
        // `ExerciseBrowserView`, another file).
        ExerciseBrowserView(
            mode: .pick,
            onSelect: onPick,
            addedIds: addedIds,
            horizontalPadding: searchHorizontalPadding,
            bottomPadding: bottomPadding,
            showHeader: showHeader
        )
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
/// DECISION KEYING (Patch 84, coordinator wiring; Patch 145
/// persistence): per-row decisions are recorded in the
/// `PR_DECISIONS` store (`qoDecisionKey` / `recordPRDecision` /
/// `prDecision`, keyed `name|count|ex`, values
/// confirmed/kept) — the reference store, now backed by
/// UserDefaults so outcomes survive relaunch (Patch 145; the
/// store was in-memory-only before, which is F83) — AND in the
/// session-only `decidedOutcomes` dict below, which drives the
/// in-visit re-render. The BLOCK-level UserDefaults marker
/// (`reviewBlockKey`/`isReviewConsumed`/`markReviewConsumed`,
/// keyed `name#count`, no program identity) still governs
/// consumption: the first applied Confirm consumes the whole
/// block. Consequences: (1) per-row outcomes survive leaving
/// and re-entering the sheet within the process lifetime AND
/// survive relaunch, rendering from the `PR_DECISIONS` store;
/// (2) a block already consumed on entry reopens read-only, but
/// its per-row outcome notes now render from the `PR_DECISIONS`
/// store, and a consumed row with no recorded outcome renders
/// an "Already reviewed" note instead of a dead, unexplained
/// row (Patch 145, F83); (3) a decision made in-session stays
/// visible until the sheet is dismissed, even after its block
/// is marked consumed.
struct ProgressReviewsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \WorkoutSession.date) private var sessions: [WorkoutSession]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    /// In-session per-row decisions, keyed `name|count|ex` (the
    /// reference `PR_DECISIONS` key format): true = Confirmed,
    /// false = Kept as is. Mirrored into the UserDefaults-backed
    /// `PR_DECISIONS` store on every decision (see `decide`,
    /// Patch 145 persistence), so outcomes survive re-entering
    /// the sheet within the process lifetime and relaunch; the
    /// dict itself drives re-renders.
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
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                        .padding(.top, 16)
                    if orderedWorkouts.isEmpty {
                        // Patch 100 Delta 3 (beauty #11): avatar
                        // form; no action — reviews appear once
                        // workouts are finished.
                        PlatonEmptyState(icon: "philosopher", title: "Nothing to Review", message: "No workouts have been completed yet, so there is nothing to review. Finish a workout and its completions start counting toward its first review.")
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
                .foregroundStyle(PlatonColor.muted)
                .lineSpacing(3)
            if count < 4 {
                Text("First review after completion 4 — \(4 - count) more completion\(4 - count == 1 ? "" : "s") to go.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)
                    .padding(.top, 14)
            } else if plateaued.isEmpty {
                Text("Everything in the last block beat or matched its benchmark — no changes suggested, your plan stays as it is.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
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
                    .foregroundStyle(PlatonColor.muted)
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
            } else if readOnly {
                // Patch 145 (F83): a consumed block's row with no
                // recorded outcome must not reopen as a dead,
                // unexplained row (no buttons, no note). This
                // note says only that the BLOCK was decided
                // earlier — it does not claim this row was
                // confirmed or kept, because no outcome was
                // recorded for it. Muted, not volt, for the same
                // reason: it is an explanation, not a decision.
                Text("Already reviewed — this block was decided earlier, so this row can no longer be changed.")
                    .font(.system(size: PlatonType.sub, weight: .bold))
                    .foregroundStyle(PlatonColor.muted)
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
    /// into the UserDefaults-backed `PR_DECISIONS` store
    /// (Patch 145 persistence).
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
                            .foregroundStyle(PlatonColor.muted)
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
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                                .padding(.top, 16)
                            if let host = hostProgram {
                                VStack(alignment: .leading, spacing: 12) {
                                    if host.accessoryRoutines.isEmpty {
                                        // Patch 100 Delta 3 (beauty
                                        // #11): avatar form; the
                                        // "New Routine" footer below
                                        // is the action.
                                        PlatonEmptyState(icon: "philosopher", title: "No Accessory Routines", message: "Create your first below.")
                                    }
                                    ForEach(host.accessoryRoutines) { routine in
                                        accessoryCard(routine)
                                    }
                                }
                                .padding(.top, 14)
                            } else {
                                // Patch 100 Delta 3 (beauty #11):
                                // avatar form; the "Set up your
                                // program" button below is the
                                // action.
                                PlatonEmptyState(icon: "philosopher", title: "No Accessory Routines", message: "Create your first below.")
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
                // W-18: the delete confirmation conversion is
                // this patch's dialog (Patch 126, P10).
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
                // Patch 126 (P10): the delete confirm is a custom
                // centered dialog above the chrome, not a system
                // alert.
                .overlay {
                    if showDeleteConfirm {
                        PlatonPopDialog(title: "Delete this accessory workout?", onClose: {
                            routineToDelete = nil
                            showDeleteConfirm = false
                        }) {
                            VStack(alignment: .leading, spacing: 0) {
                                Button("Delete") {
                                    showDeleteConfirm = false
                                    if let routine = routineToDelete, let host = hostProgram {
                                        var routines = host.accessoryRoutines
                                        routines.removeAll { $0.id == routine.id }
                                        host.accessoryRoutines = routines
                                        try? modelContext.save()
                                    }
                                    routineToDelete = nil
                                }
                                .platonPopStart()
                                .padding(.top, 14)
                                Button("Cancel") {
                                    routineToDelete = nil
                                    showDeleteConfirm = false
                                }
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
/// last committed value instead of being stored. Patch 144
/// (F-26): a reverted Sets value also raises
/// `setsOutOfRange`, so the row can show feedback instead of
/// reverting silently; editing the field clears it again.
private struct AccessoryItemDraft: Identifiable, Equatable {
    var id = UUID()
    var exerciseId: String
    var sets: Int
    var setsText: String
    var repLower: Int
    var repUpper: Int
    var repsText: String
    /// Patch 144 (F-26): true when the last Sets commit
    /// reverted an out-of-range value to `sets`.
    var setsOutOfRange: Bool = false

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
            setsOutOfRange = false
        } else {
            setsText = "\(sets)"
            setsOutOfRange = true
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
    /// Patch 144 (F-26): true when Save Routine was tapped
    /// with an out-of-range Sets value — the save is held
    /// so the feedback stays visible (see `save()`).
    @State private var showSetsError = false
    @State private var loaded = false

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    var body: some View {
        PlatonSheet {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Routine name")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                        .padding(.top, 16)
                    // Patch 100.10.2: full-width field, same 84pt
                    // `PlatonPInput` fix as the program-name field
                    // above — a routine name could never fit either.
                    PlatonTextInput(placeholder: "e.g. Arms & core finisher", text: $name)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                    ForEach($items) { $item in
                        accessoryItemRow(item: $item)
                    }
                    if items.isEmpty {
                        Text("No exercises yet — add some below.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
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
                            showHeader: false,
                            bottomPadding: 0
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
                    // Patch 144 (F-26): the Sets feedback at
                    // save time, in the same danger-caption
                    // shape as `showError` below.
                    if showSetsError {
                        Text("Sets must be between 1 and 10 — the out-of-range values were changed back to their previous values.")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.danger)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.top, 10)
                    }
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
        // Patch 144 (F-26): the VStack wrapper carries the
        // out-of-range Sets caption under the row.
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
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
                // Patch 144 (F-26): editing the field clears
                // the out-of-range flag and the save-time
                // feedback, so the caption goes away as soon
                // as the user corrects the value; the next
                // commit re-checks it.
                TextField("Sets", text: Binding(
                    get: { item.wrappedValue.setsText },
                    set: { newText in
                        var draft = item.wrappedValue
                        draft.setsText = newText
                        draft.setsOutOfRange = false
                        item.wrappedValue = draft
                        showSetsError = false
                    }
                ), onCommit: {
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
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS))
                    .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS).stroke(PlatonColor.line, lineWidth: 1))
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
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS))
                    .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS).stroke(PlatonColor.line, lineWidth: 1))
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
            // Patch 144 (F-26): the visible feedback for a
            // reverted Sets value — the rule and the value
            // it changed back to.
            if item.wrappedValue.setsOutOfRange {
                Text("Sets must be between 1 and 10 — changed back to \(item.wrappedValue.sets).")
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.danger)
            }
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
        // Patch 144 (F-26): a Sets value that reverted on
        // commit holds the save instead of reverting
        // silently — the reverted drafts are written back
        // so the row captions show, `showSetsError` names
        // the rule, and tapping Save Routine again (with
        // the now-valid values) saves. Editing a Sets
        // field clears the feedback (see the row below).
        if drafts.contains(where: { $0.setsOutOfRange }) {
            items = drafts
            showSetsError = true
            return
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
