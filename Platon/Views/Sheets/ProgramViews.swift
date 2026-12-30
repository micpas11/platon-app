import SwiftUI
import SwiftData
import UIKit // Patch 269: drag-lift haptic

// MARK: - Patch 656 edit-day exit + feedback helpers

/// Patch 656: pencil hint overlaid on a name field's
/// trailing edge, so the field reads as editable at rest
/// (the bare field read as a label). Local to this file —
/// the shared `PlatonTextInput` is untouched, so no other
/// surface changes. Hit-testing is off: tapping the pencil
/// focuses the field underneath, exactly like tapping the
/// field itself. The surface-coloured backing lets a very
/// long name slide under the pencil instead of colliding
/// with it.
private extension View {
    func platonNameEditHint() -> some View {
        overlay(alignment: .trailing) {
            Image(systemName: "pencil")
                .platonFont(PlatonType.sub, weight: .semibold, maxScale: 1.3)
                .foregroundStyle(PlatonColor.faint)
                .padding(.leading, PlatonLayout.space6)
                .padding(.trailing, PlatonLayout.pillPadH)
                .padding(.vertical, PlatonLayout.space6)
                .background(PlatonColor.surface)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Patch 656: the "Saved automatically ✓" caption under a
/// name field (Edit day + View program). Both editors
/// already auto-save every change; this only says so, so
/// leaving never feels like losing the edit. It sits under
/// the name field, never at the bottom — the Edit-day
/// footer pills own the bottom edge.
private struct SavedAutomaticallyCaption: View {
    var body: some View {
        Text("Saved automatically ✓")
            .platonFont(PlatonType.caption, weight: .semibold)
            .foregroundStyle(PlatonColor.volt)
            .accessibilityLabel("Saved automatically")
    }
}

/// Patch 656: the trailing Done action for the Edit-day /
/// View-program chrome (mockup A — Done, not Save: the
/// edits are already saved, Done only leaves). Same
/// styling as the sheet-root Done actions this
/// replaced in spirit (body semibold, accent, 44pt
/// hit target); Patch 662 removed those sheet-root
/// Dones — a sheet root's X already dismisses, so a
/// trailing Done beside it was pure duplication
/// (Patch 106.6 precedent). Pushed editors keep
/// theirs: chevron goes back a page, Done leaves
/// the editor.
private struct EditorDoneButton: View {
    var action: () -> Void

    var body: some View {
        Button("Done", action: action)
            .platonFont(PlatonType.body, weight: .semibold)
            .foregroundStyle(PlatonColor.accent)
            .frame(minHeight: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
    }
}

// MARK: - Program setup wizard
//
// First-run program setup, following the reference flow (v.126,
// `WZ_STEPS`, L42919): availability (Patch 100: the picked days
// ARE the training days — the "How many days a week?" count step
// is removed, so the flow has 9 steps) -> muscle
// priority -> upper/lower emphasis -> training types -> split ->
// gym -> equipment -> injuries -> summary. Finishing saves a
// TrainingProgram (active when "Start this program", library-only
// when "Save to library"). The summary shows the generated days
// and the generation notes.
//
// The reference generation mapping (templates, slot filling,
// equipment/injury filtering, spaced day picking, default naming)
// lives in the reference JS `generateProgram` (L42832+) and
// CANNOT be rebuilt faithfully from this file alone: the native
// generator (`generateProgram` in Logic/ProgramTemplates.swift)
// uses curated kind pools, multi-select muscle priorities and
// training types (Patch 265: every pick affects generation),
// tag-based equipment matching with a relaxed fallback,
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
// only way out is finishing via "Start this program" or "Save to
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
    /// Patch 679: true only when pushed on a TAB stack
    /// under the floating tab pill (Workout tab). The
    /// Programs/Accessory sheet hosts also push this
    /// wizard, but their sheet covers the pill — they
    /// keep the default false so no blank strip opens
    /// under the footer (Patch 657).
    var footerClearsTabBar: Bool = false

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
    init(isFirstRun: Bool = false, isPushed: Bool = false, footerClearsTabBar: Bool = false, onFinished: @escaping (TrainingProgram) -> Void) {
        self.isFirstRun = isFirstRun
        self.isPushed = isPushed
        self.footerClearsTabBar = footerClearsTabBar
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
    /// Patch 275: wizard answers persist on the profile.
    @Query private var profiles: [Profile]
    /// Patch 295: unfinished wizard answers survive leaving
    /// the wizard (Cancel, swipe, relaunch) — reopening
    /// restores them instead of discarding every pick.
    /// Cleared only when a program actually saves.
    @AppStorage("platon.wizardDraft.v1") private var wizardDraftRaw = ""
    @State private var draftRestored = false
    @State private var draftSavedProgram = false

    private struct WizardDraft: Codable {
        var availableWeekdays: [Int]
        var priority: [String]
        var emphasis: String
        var types: [String]
        var splitId: String
        var gymId: String
        var equipIds: [String]
        var injuriesYN: String?
        var injuryAreas: [String]
        var programName: String
        var stepIndex: Int
    }

    private func restoreWizardDraft() {
        guard !draftRestored else { return }
        draftRestored = true
        guard let data = wizardDraftRaw.data(using: .utf8),
              let draft = try? JSONDecoder().decode(WizardDraft.self, from: data)
        else { return }
        answers.availableWeekdays = Set(draft.availableWeekdays.filter { (1...7).contains($0) })
        if answers.availableWeekdays.isEmpty { answers.availableWeekdays = [2, 3, 4, 5, 6] }
        priority = Set(draft.priority)
        emphasis = ProgramEmphasis(rawValue: draft.emphasis) ?? .balanced
        types = Set(draft.types)
        splitId = draft.splitId
        gymId = draft.gymId
        equipIds = Set(draft.equipIds)
        injuriesYN = draft.injuriesYN
        injuryAreas = Set(draft.injuryAreas)
        programName = draft.programName
        // Summary needs a generation; land back on injuries
        // so Continue regenerates from the restored answers.
        stepIndex = min(max(draft.stepIndex, 0), steps.count - 2)
    }

    private func persistWizardDraft() {
        guard draftRestored, !draftSavedProgram else { return }
        let draft = WizardDraft(
            availableWeekdays: Array(answers.availableWeekdays).sorted(),
            priority: Array(priority).sorted(),
            emphasis: emphasis.rawValue,
            types: Array(types).sorted(),
            splitId: splitId, gymId: gymId,
            equipIds: Array(equipIds).sorted(),
            injuriesYN: injuriesYN,
            injuryAreas: Array(injuryAreas).sorted(),
            programName: programName,
            stepIndex: stepIndex)
        if let data = try? JSONEncoder().encode(draft),
           let raw = String(data: data, encoding: .utf8) {
            wizardDraftRaw = raw
        }
    }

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

    /// Patch 565: the visible reason Continue is dim, in
    /// the same words the step itself asks for.
    private var continueDisabledReason: String? {
        switch step {
        case .avail where answers.availableWeekdays.count < 2:
            return "Pick at least 2 training days to continue."
        case .types where types.isEmpty:
            return "Pick at least one training type to continue."
        case .injuries where injuriesYN?.isEmpty ?? true: // Patch 560.1: unanswered (nil) reads as empty
            return "Answer the injury question to continue."
        case .injuries where injuriesYN == "yes" && injuryAreas.isEmpty:
            return "Pick the injured area, or choose No, to continue."
        default:
            return nil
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
                    .platonSheetTopChrome(title: "Create a program", onBack: wizardBack, showsBack: !(isFirstRun && stepIndex == 0), paintsField: true) { EmptyView() }
                    // Patch 567 (#9): swipe-back steps back
                    // through the wizard via the back button,
                    // never pops the whole flow mid-way (and
                    // never exits first-run).
                    .background(PlatonInteractivePopGuard(disabled: isFirstRun || stepIndex > 0))
            }
        } else {
            PlatonSheet {
                PlatonInstantNavigationStack {
                    wizardContent
                        // Patch 570 (#14): sheet root — X/Cancel
                        // on the first step, chevron once stepping
                        // back through the wizard.
                        .platonSheetTopChrome(title: "Create a program", onBack: wizardBack, showsBack: !(isFirstRun && stepIndex == 0), paintsField: false, exit: stepIndex == 0 ? .close("Cancel") : .back) { EmptyView() }
                }
            }
            // First-run mode: the sheet cannot be swiped away.
            // Patch 567 (#9): mid-wizard neither — swipe-down
            // at step 2+ discarded every answer; on the first
            // step it is still the Cancel it always was.
            // Programmatic dismiss on finishing still works.
            .interactiveDismissDisabled(isFirstRun || stepIndex > 0)
        }
    }

    /// The chrome bar's back action (reference `wizGoBack`,
    /// L43114–43117): step back while inside the flow; on the
    /// first step, exit — except in first-run mode, where there
    /// is no exit before finishing (the chrome back then does
    /// nothing). Patch 567 (#9): the swipe-back hole this
    /// comment used to record is closed by the pop guard in
    /// `body` — mid-wizard, only this back path moves.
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
                    .padding(.top, PlatonLayout.space13)
                Text(stepTitle)
                    .platonFont(PlatonType.title2, weight: .bold)
                    .tracking(PlatonType.trackingCardTitle)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, PlatonLayout.space11)
                Text(stepSubtitle)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.space14)

            // Patch 100.5: top-anchored, no centering — the step
            // content (e.g. the day pills) sits directly under
            // the header. The ScrollView takes the remaining
            // space; long steps scroll as before.
            ScrollView {
                // Patch 681: step content fills the
                // space above the pinned footer (spacer
                // spreads short steps; the summary
                // step's buttons rest above the pill
                // instead of stranding mid-page).
                VStack(alignment: .leading, spacing: 0) {
                    stepContent
                    Spacer(minLength: 0)
                }
                .platonFillMinHeight(
                    top: 0,
                    bottom: step == .summary && footerClearsTabBar
                        ? PlatonLayout.margin + PlatonLayout.bottomClearance
                        : PlatonLayout.margin)
                .padding(.horizontal, PlatonLayout.margin)
                    // Patch 679: the summary step has no
                    // pinned footer — its Start/Save
                    // buttons are the scroll's last rows,
                    // so on a tab push they need the same
                    // 118pt total clearance (margin here
                    // + bottomClearance = 118).
                    .padding(.bottom, step == .summary && footerClearsTabBar
                             ? PlatonLayout.margin + PlatonLayout.bottomClearance
                             : PlatonLayout.margin)
            }
            .platonViewportFill()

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
                VStack(spacing: PlatonLayout.gapRow) {
                // Patch 565: say why Continue is disabled
                // instead of leaving it silently dim.
                if let continueDisabledReason {
                    PlatonInlineError(message: continueDisabledReason)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: PlatonLayout.space10) {
                    // Patch 264: first-run step 1 has no exit
                    // (`wizardBack` no-ops there by design), so
                    // the dead "Cancel" is hidden and Continue
                    // takes the row. Every other step/state
                    // keeps Cancel/Back exactly as before. The
                    // first-run gate itself is untouched (F69).
                    if !(isFirstRun && stepIndex == 0) {
                        Button(stepIndex == 0 ? "Cancel" : "Back") { wizardBack() }
                            .platonSecondary()
                            .frame(width: 110)
                    }
                    Button("Continue") { advance() }
                        .platonPrimary()
                        .disabled(!canContinue)
                }
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.top, PlatonLayout.space12)
                .padding(.bottom, PlatonLayout.space12)
                // Patch 679: pinned footer clears the
                // tab pill on a tab push — space12 (12)
                // + floor bottomClearance (106) = the
                // 118pt total (Patch 615); sheet hosts
                // pass no floor and stay flush (657).
                // Before the background so sheetBg
                // paints the reserved strip.
                .platonPushedFooterClearance(
                    floor: footerClearsTabBar ? PlatonLayout.bottomClearance : 0)
                .background(PlatonColor.sheetBg)
            }
        }
        .platonInstantTransition(value: stepIndex) // Patch 332: step swap cuts, no spring cross-fade
        .onAppear { restoreWizardDraft() }
        .onDisappear { persistWizardDraft() }
        .onChange(of: stepIndex) { persistWizardDraft() }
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
        HStack(spacing: PlatonLayout.space6) {
            ForEach(steps.indices, id: \.self) { index in
                Capsule()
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
        case .avail: return "Pick the days you'll train — the days you pick are your training days. Your program needs at least 2 days and at most 6."
        case .priority: return "Optional — every muscle you pick is ordered first and gets an extra set and, where it fits, an extra exercise. Tap again to undo."
        case .ul: return "Where should the emphasis sit?"
        case .types: return "Pick any that fit — every pick changes your sets or reps, and picks combine."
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
        // Patch 285: benches included — a machines/cables gym
        // has them, and without the bench tag every dumbbell
        // bench press ranked as needing equipment the user
        // does not have.
        ("machines", "Machines & cables gym", "Planet Fitness style — machines, cables, dumbbells and a Smith machine, no free barbell racks.", ["dumbbell", "cable", "machine", "smith", "band", "bench"]),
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
    /// 3. Priority: Patch 265 — ALL picks map to granular
    ///    `ProgramPriorityMuscle` values (Core included;
    ///    Biceps/Triceps and Quadriceps/Hamstrings/Calves stay
    ///    distinct) and every one affects generation: ordered
    ///    first, +1 set, and an extra exercise on the first day
    ///    that trains it (see `generateProgram`). The legacy
    ///    single `prioritize` is still set from the first pick
    ///    for source compatibility; generation ignores it when
    ///    granular picks exist.
    /// 4. Upper/lower: the reference adds a slot on the favored
    ///    side's first muscle and sheds one (never below a
    ///    4-exercise day) on the other side; the native
    ///    generator changes whole-day exercise counts (6/4).
    /// 5. Types: Patch 265 — ALL picks map to
    ///    `ProgramTrainingType` values and every one affects
    ///    generation (sets/reps/extra exercise; picks combine
    ///    under the precedence documented on `generateProgram`,
    ///    and the summary notes say what each pick did). The
    ///    answers themselves are still not persisted on the
    ///    program (no native fields) — only their effect is.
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
    ///    count or shortfall notes. Patch 264: "Neck" maps to
    ///    `InjuryPart.neck` and excludes neck-loading exercises
    ///    like every other area (it was dropped, no effect).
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
        // Patch 265: every priority pick, granular (not just the
        // first), and every training-type pick. Generation uses
        // these; the legacy `prioritize` above is compat only.
        copy.prioritizedMuscles = Set(priority.compactMap { label -> ProgramPriorityMuscle? in
            switch label {
            case "Chest": return .chest
            case "Back": return .back
            case "Shoulders": return .shoulders
            case "Biceps": return .biceps
            case "Triceps": return .triceps
            case "Quadriceps": return .quadriceps
            case "Hamstrings": return .hamstrings
            case "Glutes": return .glutes
            case "Calves": return .calves
            case "Core": return .core
            default: return nil
            }
        })
        copy.trainingTypes = Set(types.compactMap { label -> ProgramTrainingType? in
            switch label {
            case "Strength": return .strength
            case "Build muscle": return .buildMuscle
            case "Athletic power": return .athleticPower
            case "General fitness": return .generalFitness
            case "Endurance": return .endurance
            default: return nil
            }
        })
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
            case "Neck": return .neck
            default: return nil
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
            VStack(spacing: PlatonLayout.gapRow) {
                HStack(spacing: PlatonLayout.gapRow) {
                    ForEach(weekdays.prefix(4), id: \.0) { weekday, label in
                        availPill(weekday: weekday, label: label)
                    }
                }
                HStack(spacing: PlatonLayout.gapRow) {
                    ForEach(weekdays.dropFirst(4), id: \.0) { weekday, label in
                        availPill(weekday: weekday, label: label)
                    }
                }
            }
            .animation(PlatonMotion.spring, value: answers.availableWeekdays)
            let count = answers.availableWeekdays.count
            Text(availCountNote(count: count))
                .platonFont(PlatonType.sub, weight: .medium)
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, PlatonLayout.space12)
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
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(selected ? PlatonColor.linkLight : PlatonColor.text)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        // Patch 206 (F238): shared option-row geometry
        // (was the local `.wk-type` style).
        .buttonStyle(PlatonOptionRowStyle(
            isSelected: selected,
            selectedFill: PlatonColor.linkSoft,
            selectedBorderColor: PlatonColor.glassLine,
            unselectedFill: PlatonColor.surface,
            showsInsetRing: false
        ))
        .frame(minHeight: 44)
        .accessibilityLabel("\(label), \(selected ? "selected" : "not selected")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The count/cap note under the availability grid (Patch 100).
    private func availCountNote(count: Int) -> String {
        if count < 2 {
            return "\(count) day\(count == 1 ? "" : "s") selected — pick at least 2 to continue."
        }
        if count >= 6 {
            return "6 days selected — that's the most a program can have. Deselect a day to choose a different one."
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
        // Patch 206 (F228): the shared chip is the label;
        // the button keeps a 44pt tap frame around it.
        WizChipFlow(spacing: PlatonLayout.gapRow) {
            ForEach(labels, id: \.self) { label in
                let isSelected = selected.contains(label)
                Button { toggle(label) } label: {
                    PlatonChip(
                        text: label,
                        color: isSelected ? PlatonColor.linkLight : PlatonColor.text,
                        background: isSelected ? PlatonColor.linkSoft : PlatonColor.surface
                    )
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .sensoryFeedback(.selection, trigger: isSelected)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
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
        // Patch 206 (F238): the shared option row (label +
        // `.td` subtitle + theme-check circle + selected
        // fill/border) — the local clone is deleted.
        PlatonOptionRow(
            label: label,
            subtitle: description,
            isSelected: selection.wrappedValue == value,
            action: { selection.wrappedValue = value }
        )
    }

    /// `.td` descriptions for the ul step, verbatim from the
    /// reference `ul` step in JS `renderWiz` (v.126 L43007–43011).
    private func emphasisDescription(_ emphasis: ProgramEmphasis) -> String {
        switch emphasis {
        case .upper: return "Upper-body days get an extra exercise; leg days have one fewer exercise."
        case .balanced: return "Upper and lower body get equal emphasis."
        case .lower: return "Leg days get an extra exercise; upper-body days have one fewer exercise."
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
        VStack(spacing: PlatonLayout.gapRow) {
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
        VStack(spacing: PlatonLayout.gapRow) {
            ForEach(wizardSplits, id: \.id) { option in
                optionRow(label: option.label, description: option.td, value: option.id, selection: $splitId)
            }
        }
    }

    private var gymStep: some View {
        VStack(spacing: PlatonLayout.gapRow) {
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
            VStack(spacing: PlatonLayout.gapRow) {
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
    /// capsule pill geometry (Patch 206: shared chip/button geometry)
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
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            // Patch 100: full-width field (was the 84pt
            // `PlatonPInput`). `PlatonTextInput` has no fixed
            // width, so it flexes to the full width here.
            PlatonTextInput(placeholder: "My Program", text: $programName)
                .frame(maxWidth: .infinity)
                .padding(.top, PlatonLayout.space5)
            if let generation {
                ForEach(generation.notes, id: \.self) { note in
                    Text(note)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, PlatonLayout.space12)
                }
                // Version B day chips: all 7 days, Monday-first,
                // one row of equal shares so every day is
                // visible without scrolling. Rest days show
                // "rest" in small letters under the
                // abbreviation.
                HStack(spacing: PlatonLayout.space6) {
                    ForEach(summaryDays(generation), id: \.weekday) { day in
                        let selected = summarySelectedDay?.weekday == day.weekday
                        Button {
                            summarySelectedWeekday = day.weekday
                        } label: {
                            VStack(spacing: 0) {
                                Text(Calendar.current.shortWeekdaySymbols[day.weekday - 1])
                                    .platonFont(PlatonType.footnote, weight: .semibold)
                                    .monospacedDigit()
                                if day.isRest {
                                    Text("Rest")
                                        .platonFont(PlatonType.caption, weight: .semibold)
                                        .foregroundStyle(selected ? PlatonColor.linkLight : PlatonColor.muted)
                                }
                            }
                            .foregroundStyle(selected ? PlatonColor.linkLight : PlatonColor.text)
                            // Equal chip heights: training chips carry one
                            // line and rest chips two, so a 44pt content
                            // minimum keeps every capsule the same height
                            // and the tap target at 44pt.
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.vertical, PlatonLayout.space8)
                            .background(selected ? PlatonColor.linkSoft : PlatonColor.surface)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(selected ? PlatonColor.glassLine : PlatonColor.line, lineWidth: 1)
                            )
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                    }
                }
                .padding(.top, PlatonLayout.gap)
                // One card for the selected day. Training days
                // reuse `summaryDayCard` unchanged; rest days
                // get the same-geometry card with no exercise
                // rows — nothing is invented.
                if let selectedDay = summarySelectedDay {
                    if selectedDay.isRest {
                        summaryRestDayCard(selectedDay)
                            .padding(.top, PlatonLayout.space12)
                    } else {
                        summaryDayCard(selectedDay)
                            .padding(.top, PlatonLayout.space12)
                    }
                }
            }
            // Patch 681: summary actions rest at the
            // bottom of the fill (wizardContent).
            Spacer(minLength: 0)
            Button("Start this program") { saveProgram(start: true) }
                .platonPrimary()
                .padding(.top, PlatonLayout.space11)
            Button("Save to library") { saveProgram(start: false) }
                .platonSecondary()
                .padding(.top, PlatonLayout.space10)
        }
    }

    /// One training-day card (Patch 100; reused unchanged by
    /// the Version B summary in Patch 100): header row +
    /// exercise rows with 38pt thumbnail tiles, in the
    /// program-card geometry. The tile mirrors the day-editor
    /// tile pattern at the mockup's 38pt size.
    private func summaryDayCard(_ day: ProgramDay) -> some View {
        return PlatonCard(density: .flat, flatFill: PlatonColor.surface) {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space4) {
                Text(day.workoutName)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                Text("\(Calendar.current.shortWeekdaySymbols[day.weekday - 1]) · \(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            }
            ForEach(Array(day.exercises.enumerated()), id: \.offset) { offset, exercise in
                let name = ExerciseLibrary.entry(forId: exercise.exerciseId)?.name ?? exercise.exerciseId
                HStack(spacing: PlatonLayout.gap) {
                    ZStack {
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                            .fill(PlatonColor.surface2)
                            .overlay(
                                RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                    .stroke(PlatonColor.line, lineWidth: 1)
                            )
                        ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: PlatonLayout.tileStandard)
                    }
                    .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                    Text(name)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Text("\(exercise.sets) × \(exercise.repRangeLower)–\(exercise.repRangeUpper)")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                }
                .padding(.vertical, PlatonLayout.space7)
                if offset < day.exercises.count - 1 {
                    Rectangle()
                        .fill(PlatonColor.line)
                        .frame(height: 1)
                }
            }
        }
        }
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
        PlatonCard(density: .flat, flatFill: PlatonColor.surface) {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space4) {
                Text("Rest day")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                Text(Calendar.current.shortWeekdaySymbols[day.weekday - 1])
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            }
            Text("No workout scheduled.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, PlatonLayout.space8)
        }
        }
    }

    /// Generation days in Monday-first order, rest days included
    /// (the reference summary iterates `order2 = [1, 2, 3, 4, 5, 6,
    /// 0]`, Monday-first in JS weekday numbering).
    private func summaryDays(_ generation: ProgramGeneration) -> [ProgramDay] {
        generation.days.sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
    }

    private func saveProgram(start: Bool) {
        guard let generation else { return }
        let trimmedName = programName.trimmingCharacters(in: .whitespaces)
        let program = TrainingProgram(
            name: trimmedName.isEmpty ? "My Program" : trimmedName,
            isCustom: false, isActive: start, days: generation.days
        )
        modelContext.insert(program)
        // Patch 648: "Start this program" switches through
        // the single-active writer like every other
        // activation path. "Save to library" touches no
        // flags.
        if start {
            ProgramGuardrail.makeSoleActive(program, among: programs + [program])
        }
        // Patch 275: equipment + injury answers persist on
        // the profile (they were discarded after generation),
        // so swap suggestions can use them later. Patch 285:
        // they seed the editable Settings profile — an empty
        // tick list stores the bodyweight-only sentinel, so
        // "answered: no kit" never reads as "never answered".
        if let profile = profiles.first {
            profile.equipmentProfileTags = equipmentProfileRaw(tags: equipTags)
            profile.injuryAreasRaw = injuriesYN == "yes"
                ? injuryAreasRaw(parts: injuryParts(
                    fromRaw: injuryAreas.sorted().joined(separator: ",")))
                : ""
        }
        // Patch 295: a failed save keeps the wizard (and its
        // answers) on screen — no dismiss, no finished
        // callback, and the first-run flag is cleared only
        // once the program is actually stored. The plain
        // failure alert is the global topmost one.
        guard modelContext.platonSaveChecked() else { return }
        draftSavedProgram = true
        wizardDraftRaw = ""
        // First-run exit (Patch 24 contract): BOTH finish paths —
        // "Start this program" and "Save to library" — clear the
        // flag and enter the app. Normal launches (isFirstRun
        // false) never touch the flag. A blank name falls back
        // to "My Program" (reference `finishWizard`, L43108).
        if isFirstRun {
            UserDefaults.standard.set(false, forKey: ProfileSetupView.firstRunNeedsProgramKey)
        }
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

// MARK: - Program local styles
//
// Patch 206 (F165/F166/F224/F228/F238): the local clones that
// lived here (`.pg-goal-opt` / `.wk-type` option styles, the
// ghost/card button styles, the rest pill, the Active badge,
// and the kebab/menu card/row/glyph) are deleted — those
// surfaces now use the shared `PlatonOptionRow`,
// `PlatonOptionRowStyle`, `.platonPrimary()` /
// `.platonSecondary()`, `PlatonChip`, and
// `PlatonKebabGlyph`. Patch 563 (Apple-feel #8): the kebab
// menus themselves are native SwiftUI `Menu`s on their
// triggers (descriptions as item subtitles), so the
// anchored-popover plumbing that used to position the
// custom cards is deleted.

/// Patch 546: the one superset link rule for draft
/// exercise lists (+New builder, accessory editor) —
/// Edit day's positional rule (Patch 295/331) as a pure
/// function over the `isSupersetWithNext` flags, so both
/// draft surfaces group identically and the rule is
/// unit-tested. Grouped = either adjacent link; removing
/// clears BOTH adjacent links (a middle member leaves
/// two singles, never a phantom pair); creating links
/// forward to the next row only, and the last row can
/// never create.
enum SupersetDraftLink {
    static func isLinked(_ links: [Bool], at index: Int) -> Bool {
        guard links.indices.contains(index) else { return false }
        let forward = index + 1 < links.count && links[index]
        let back = index > 0 && links[index - 1]
        return forward || back
    }

    static func toggling(_ links: [Bool], at index: Int) -> [Bool] {
        guard links.indices.contains(index) else { return links }
        var result = links
        if isLinked(links, at: index) {
            if index + 1 < result.count { result[index] = false }
            if index > 0 { result[index - 1] = false }
        } else if index + 1 < result.count {
            result[index] = true
        }
        return result
    }
}

/// Patch 546/563: the draft-row ⋮ menu (+New builder,
/// accessory editor) as a native `Menu` on Edit day's
/// kebab — Edit day's superset row (bolt, same titles,
/// description as the item subtitle) plus Delete, and
/// nothing else. The create description names the next
/// exercise, as approved in mockup A. The last row shows
/// no create row (nothing to group with); a grouped last
/// row still shows Remove. Delete keeps today's instant
/// draft behaviour (no confirmation — nothing is saved
/// yet on either surface).
private struct DraftSupersetMenuButton: View {
    var linked: Bool
    var nextName: String?
    var deleteDescription: String
    var onToggle: () -> Void
    var onDelete: () -> Void

    var body: some View {
        Menu {
            menuItems
        } label: {
            PlatonKebabGlyph()
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("Exercise options")
    }

    /// Patch 687: one builder for kebab + press-and-hold.
    @ViewBuilder
    var menuItems: some View {
            if linked || nextName != nil {
                Button {
                    onToggle()
                } label: {
                    Label(
                        linked ? "Remove from superset" : "Create superset with next",
                        systemImage: "bolt"
                    )
                    Text(linked
                        ? "Ungroup this exercise from its superset."
                        : "Group with \(nextName ?? "the next exercise") — one card, one rest.")
                }
            }
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Delete", systemImage: "trash")
                Text(deleteDescription)
            }
            .tint(PlatonColor.danger) // Patch 663: icon/ink red, not global volt
    }
}

/// Patch 546: the grouped-row badge — the reorder
/// list's SUPERSET chip (Patch 543 colours/symbol), so
/// a grouped draft row reads the same everywhere.
private struct DraftSupersetBadge: View {
    var body: some View {
        PlatonChip(
            text: "SUPERSET", color: PlatonColor.accent,
            uppercase: true, systemImage: "link", kind: .soft)
    }
}

// MARK: - Programs list

/// Active program + saved programs. Starting one deactivates the
/// rest; the Workout tab always reads the active program.
struct ProgramsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TrainingProgram.createdAt, order: .reverse) private var programs: [TrainingProgram]

    @State private var showWizard = false
    @State private var viewingProgram: TrainingProgram?
    @State private var programToDelete: TrainingProgram?
    @State private var showDeleteConfirm = false
    /// Patch 648: Activate is staged behind a native
    /// confirm naming the whole week — never applied blind.
    @State private var programToActivate: TrainingProgram?
    @State private var showActivateConfirm = false

    /// Patch 206 (F147): typed destination binding, hoisted
    /// out of `body` (Release type-check load).
    private var viewingProgramBinding: Binding<Bool> {
        Binding(get: { viewingProgram != nil }, set: { if !$0 { viewingProgram = nil } })
    }

    var body: some View {
        PlatonSheet {
            PlatonInstantNavigationStack {
                VStack(spacing: 0) {
                    // Patch 671: the list fills the sheet
                    // height it is given (no detent change,
                    // so pushing the week editor never
                    // jumps heights) — the empty state
                    // centres in the space instead of
                    // stranding at the top, and the scroll
                    // extent ends one margin above the
                    // sticky footer. The old
                    // `bottomClearance` (106pt, sized for
                    // the tab pill) sat inside this sheet
                    // above a footer that is already
                    // outside the scroll view, stranding
                    // ~118pt of dead scroll under the last
                    // card (the Patch 657 week-editor fix,
                    // applied here).
                    GeometryReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                            // Reference `renderPgmList` (v.126
                            // L43130–43149): a FLAT newest-first list
                            // of `.pgm-card`s — no section headers,
                            // only an "Active" chip on the
                            // active card. The @Query is already
                            // newest-first (order: .reverse), and the
                            // active program is NOT split out or
                            // listed twice.
                            // Patch 648: a pre-existing
                            // multiple-active state is surfaced,
                            // never auto-repaired — nothing
                            // changes until the user activates
                            // (or deletes) a program.
                            if programs.filter({ $0.isActive }).count > 1 {
                                programInfoLine("More than one program is marked Active. Activating one program will make it the only active program.")
                            }
                            if programs.isEmpty {
                                // Patch 100 Delta 3 (beauty #11):
                                // avatar form; the "New program"
                                // footer below is the action — no
                                // new destination. Message split so
                                // the title carries the headline.
                                // Patch 671: centred in the
                                // filled height (spacers above
                                // and below), not top-stranded.
                                Spacer(minLength: 0)
                                PlatonEmptyState(icon: "philosopher", title: "No programs yet", message: "Build your first with the setup wizard and it will live here.")
                                Spacer(minLength: 0)
                            }
                            ForEach(programs) { program in
                                programCard(program)
                            }
                            if !programs.isEmpty {
                                Spacer(minLength: 0)
                            }
                        }
                        .frame(minHeight: max(0, proxy.size.height - PlatonLayout.margin * 2), alignment: .top)
                        .padding(PlatonLayout.margin)
                    }
                    }
                    // ONE sticky `.logbtn` "New program" in `.logwrap`
                    // (v.126 L939 + L43166): 18pt top padding, 2pt
                    // bottom padding, sheet-bg background — the
                    // explicit-footer pattern (Hydration Patch 71),
                    // last child of the root VStack, not a bottom
                    // safe-area inset. The "Build program from
                    // scratch" extra flow is removed (no reference
                    // counterpart); the wizard is the only way in.
                    Button("New program") { showWizard = true }
                        .platonPrimary()
                        .padding(.horizontal, PlatonLayout.margin)
                        .padding(.top, PlatonLayout.space15)
                        .padding(.bottom, PlatonLayout.space2)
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
                .navigationDestination(isPresented: viewingProgramBinding) {
                    if let program = viewingProgram {
                        ProgramWeekEditorView(program: program)
                    }
                }

                // Patch 73 (SH-02): the shared `.sheet-top` chrome
                // (36pt exit circle + centered title). Patch 662:
                // no trailing Done — it ran the identical
                // `dismiss()` as the X (Patch 570 sheet root),
                // so it was pure duplication (Patch 106.6
                // precedent); the title stays centred in the
                // full row (ZStack chrome, empty trailing slot).
                // `paintsField: false`: this view is
                // sheet-presented, so the sheet's `sheetBg`
                // governs. Title "Your programs" is the
                // reference sheet title (v.126 L4875).
                .platonSheetTopChrome(title: "Your programs", paintsField: false, exit: .close("Close")) // Patch 570 (#14): sheet root; Patch 662: no trailing Done — the X already dismisses
                // Patch 568: native destructive confirm. A
                // failed save still deletes nothing and says
                // so (checked save); the alert itself
                // dismisses, as Apple's does.
                .overlay {
                    Color.clear.platonDialogHost()
                        .platonNativeConfirm(
                            isPresented: $showDeleteConfirm,
                            title: "Delete this program?",
                            // Patch 295: name everything that
                            // goes with the program.
                            message: deleteProgramWarning,
                            confirmLabel: "Delete",
                            destructive: true,
                            onConfirm: {
                                if let program = programToDelete {
                                    deleteProgram(program)
                                }
                            },
                            clear: {
                                programToDelete = nil
                                showDeleteConfirm = false
                            })
                }
                // Patch 648: Activate confirm — Apple's native
                // dialog naming the whole Mon–Sun week (and
                // any name/count mismatch) before anything
                // changes. One alert per host, so this is its
                // own clear host beside the Delete one.
                .overlay {
                    Color.clear.platonDialogHost()
                        .platonNativeConfirm(
                            isPresented: $showActivateConfirm,
                            title: "Make this your active program?",
                            message: activateConfirmMessage,
                            confirmLabel: "Activate",
                            destructive: false,
                            onConfirm: {
                                if let program = programToActivate {
                                    activate(program)
                                }
                            },
                            clear: {
                                programToActivate = nil
                                showActivateConfirm = false
                            })
                }
                // Patch 648: the shared Undo pill, rendered in
                // this sheet too — the root copy sits under
                // sheets (MainTabView), so without this the
                // Activate Undo would expire unseen. Same
                // pill, same centre: dismissing the sheet
                // inside the window hands it back to the root
                // copy. Bottom padding clears the sticky
                // "New program" footer (44pt + its paddings).
                .overlay(alignment: .bottom) {
                    PlatonUndoPill()
                        .padding(.bottom, PlatonLayout.hitTarget + PlatonLayout.space15 + PlatonLayout.gap)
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
        PlatonCard(density: .flat, flatFill: PlatonColor.surface) {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
                Button {
                    viewingProgram = program
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
                            // Patch 671: a long program name
                            // wraps to a second line instead
                            // of truncating against the
                            // Active chip / kebab; the chip
                            // keeps its full size. Locked
                            // type — wrap, never shrink.
                            Text(program.name)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                            if program.isActive {
                                PlatonChip(text: "Active", kind: .solid)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        // Patch 648: count the week the
                        // schedule renders (distinct weekdays,
                        // first entry wins) so meta, strip,
                        // and mismatch line always agree.
                        let trainingDays = ProgramGuardrail.trainingDayCount(days: program.days)
                        Text("\(trainingDays) training day\(trainingDays == 1 ? "" : "s") · Created \(program.createdAt, format: .dateTime.month().day())")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, PlatonLayout.space3)
                    }
                }
                .buttonStyle(PlatonPressOpacityStyle())
                Spacer()
                programKebabButton(program)
                    .fixedSize(horizontal: true, vertical: false)
            }
            // Patch 648: the card shows its week — Mon–Sun
            // strip under the meta line, training names in
            // text weight, Rest muted. A name that disagrees
            // with the stored week (the Dec 28 "6-Day" card
            // holding 4 training days) is visible here,
            // before Activate is ever tapped.
            programWeekStrip(program)
            if let mismatch = ProgramGuardrail.mismatchMessage(name: program.name, days: program.days) {
                programInfoLine(mismatch)
                    .padding(.top, PlatonLayout.space10)
            }
            if !program.isActive {
                Button("Activate") {
                    programToActivate = program
                    showActivateConfirm = true
                }
                .platonPrimary()
                .padding(.top, PlatonLayout.space12)
            }
        }
        }
        // Patch 570 (#16): long-press the card for the same
        // menu the kebab opens (Files/Photos grammar). Tap
        // still opens, Activate still activates, a scroll
        // drag cancels the press.
        .contextMenu {
            programMenuItems(program)
        }
    }

    /// Patch 563 (Apple-feel #8): the program-card ⋯ menu
    /// as a native `Menu` on the kebab — Edit and Delete
    /// only (Activate stays on the card). Delete keeps the
    /// existing confirm dialog; Edit opens the week editor.
    /// Patch 570 (#16): the same items, one builder, two
    /// entrances — kebab tap and card long-press.
    @ViewBuilder
    private func programMenuItems(_ program: TrainingProgram) -> some View {
        Button {
            viewingProgram = program
        } label: {
            Label("Edit", systemImage: "pencil")
        }
        Button(role: .destructive) {
            programToDelete = program
            showDeleteConfirm = true
        } label: {
            Label("Delete", systemImage: "trash")
        }
        .tint(PlatonColor.danger) // Patch 663: icon/ink red, not global volt
    }

    private func programKebabButton(_ program: TrainingProgram) -> some View {
        Menu {
            programMenuItems(program)
        } label: {
            PlatonKebabGlyph()
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("Program options")
    }

    /// Patch 671: the strip shows a day's FIRST WORD
    /// only ("Chest + Abs" reads "Chest", "Lower B"
    /// reads "Lower") — seven columns at locked type
    /// (296) cannot carry full names, and "Chest,…"
    /// truncation said less than the first word does.
    /// Display only, in this view: the stored name is
    /// untouched, Models/`ProgramGuardrail` are
    /// untouched, and VoiceOver still hears the full
    /// week (`weekSummary` below). A single very long
    /// word still tail-truncates as the backstop.
    private func stripDayLabel(_ dayLabel: String) -> String {
        let first = dayLabel.split(whereSeparator: { $0.isWhitespace }).first
        return first.map(String.init) ?? dayLabel
    }

    /// Patch 648: Mon–Sun strip — seven equal columns,
    /// caption weekday over the day's short name. Locked
    /// type (296): long names truncate, never shrink.
    /// Display only; the card title still opens the editor.
    /// Patch 671: first-word labels (above) and a small
    /// gutter between columns so neighbouring words
    /// never touch.
    private func programWeekStrip(_ program: TrainingProgram) -> some View {
        HStack(alignment: .top, spacing: PlatonLayout.space4) {
            ForEach(ProgramGuardrail.weekEntries(days: program.days), id: \.weekday) { entry in
                VStack(alignment: .leading, spacing: PlatonLayout.space3) {
                    Text(entry.weekdayLabel.uppercased())
                        .platonFont(PlatonType.caption, weight: .bold)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                    Text(stripDayLabel(entry.dayLabel))
                        .platonFont(PlatonType.sub, weight: entry.isRest ? .medium : .semibold)
                        .foregroundStyle(entry.isRest ? PlatonColor.muted : PlatonColor.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, PlatonLayout.space12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ProgramGuardrail.weekSummary(days: program.days))
    }

    /// Patch 648: quiet ⓘ information line (mismatch /
    /// multiple-active). Muted, never amber — it reports,
    /// it does not warn or block.
    private func programInfoLine(_ message: String) -> some View {
        HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
            Image(systemName: "info.circle")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .accessibilityHidden(true)
            Text(message)
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Patch 648: the Activate dialog names the whole week
    /// being switched to, repeats any name/count mismatch,
    /// and says what happens to the current program.
    private var activateConfirmMessage: String {
        guard let program = programToActivate else { return "" }
        var lines = [ProgramGuardrail.weekSummary(days: program.days) + "."]
        if let mismatch = ProgramGuardrail.mismatchMessage(name: program.name, days: program.days) {
            lines.append(mismatch)
        }
        let othersActive = programs.filter { $0.isActive && $0 !== program }.count
        if othersActive > 1 {
            lines.append("This will make it the only active program. Your other programs stay saved.")
        } else if othersActive == 1 {
            lines.append("Your current program stays saved.")
        }
        return lines.joined(separator: "\n")
    }

    private func activate(_ program: TrainingProgram) {
        // Patch 648: snapshot the exact prior flags for
        // Undo, switch through the single-active writer,
        // and only offer Undo once the save lands (Patch
        // 295 rollback + global alert on failure — no pill
        // for a change that never saved).
        let priorActiveIDs = Set(programs.filter { $0.isActive }.map { ObjectIdentifier($0) })
        let allPrograms = programs
        let context = modelContext
        ProgramGuardrail.makeSoleActive(program, among: allPrograms)
        guard context.platonSaveChecked() else { return }
        PlatonUndoCenter.shared.show(message: "Activated \(program.name)") {
            ProgramGuardrail.restoreActiveFlags(priorActiveIDs, among: allPrograms)
            return context.platonSaveChecked()
        }
    }

    /// Patch 669: deleting a program can be undone, the
    /// same shape as Activate above. Every stored field is
    /// snapshotted BEFORE the delete — name, custom flag,
    /// creation date, the whole week and the accessory
    /// routines (value types, so their day/exercise/routine
    /// ids ride along exactly) — plus the exact prior
    /// active flags. The delete itself is unchanged:
    /// promotion of the newest remaining program still
    /// goes through the single-active writer, and deleting
    /// an inactive program still touches no flags. Undo
    /// only appears once the delete's checked save lands
    /// (a failed save rolls back, the shared alert says
    /// so, and no pill is offered for a delete that never
    /// happened); tapping it re-inserts the snapshot and
    /// restores the prior flags — the promoted program
    /// steps back, the restored one takes its old Active
    /// state — under the same checked save. The pill is
    /// the one this list already hosts (Patch 648), so it
    /// shows here above the New-program footer, and
    /// closing the sheet inside the window hands it to
    /// the root copy.
    private func deleteProgram(_ program: TrainingProgram) {
        let name = program.name
        let isCustom = program.isCustom
        let createdAt = program.createdAt
        let days = program.days
        let accessoryRoutines = program.accessoryRoutines
        let wasActive = program.isActive
        let priorActiveIDs = Set(programs.filter { $0.isActive }.map { ObjectIdentifier($0) })
        let remaining = programs.filter { $0.id != program.id }
        let next = wasActive ? remaining.first : nil
        let context = modelContext
        modelContext.delete(program)
        // Patch 648: promotion goes through the
        // single-active writer, so deleting an active
        // program can never leave two marked Active.
        // Deleting an inactive one touches no flags (no
        // auto-repair).
        if let next {
            ProgramGuardrail.makeSoleActive(next, among: remaining)
        }
        guard context.platonSaveChecked() else { return }
        PlatonUndoCenter.shared.show(message: "Deleted \(name)") {
            // The restored program is a new object, so its
            // own prior flag comes from the snapshot; the
            // remaining programs get theirs back by
            // identity. Together that is the exact prior
            // state — including "none active" or a
            // pre-existing multiple-active state, which
            // Undo returns as it was rather than repairing
            // (the Activate Undo rule, Patch 648).
            let restored = TrainingProgram(
                name: name, isCustom: isCustom, isActive: wasActive,
                createdAt: createdAt, days: days,
                accessoryRoutines: accessoryRoutines)
            context.insert(restored)
            ProgramGuardrail.restoreActiveFlags(priorActiveIDs, among: remaining)
            return context.platonSaveChecked()
        }
    }

    /// Patch 295: the full cost of deleting the staged
    /// program — its days and any accessory routines stored
    /// on it go too; recorded workouts do not.
    private var deleteProgramWarning: String {
        guard let program = programToDelete else {
            return "If this is the active program, the newest remaining program becomes active."
        }
        var text = "\(program.name) and its scheduled days will be deleted."
        if !program.accessoryRoutines.isEmpty {
            text += " Its \(program.accessoryRoutines.count) accessory \(program.accessoryRoutines.count == 1 ? "routine" : "routines") will be deleted too."
        }
        if program.isActive {
            text += " The newest remaining program becomes active."
        }
        // Patch 669: the delete now offers Undo on the
        // pill, so the warning says so instead of claiming
        // it cannot be undone.
        text += " Workouts you already recorded are kept. You can undo this right after."
        return text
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
    /// Patch 656: the chrome Done action pops back to the
    /// programs list (persisting the name first).
    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var nameLoaded = false
    @State private var editingWeekday: Int?
    /// Patch 100.10: the weekday the template workout picker
    /// is open for (Swap or Add); `pickerTitle` carries which
    /// one, since the picker itself behaves the same either
    /// way — pick a day from another program to copy in, or
    /// + New for a blank day editor.
    @State private var pickerWeekday: Int?
    @State private var pickerTitle: String = "Add workout"
    /// Patch 295: weekday staged for Delete confirmation.
    @State private var pendingDeleteWeekday: Int?

    /// Patch 206 (F147): typed destination bindings, hoisted
    /// out of `body` (Release type-check load).
    private var editingWeekdayBinding: Binding<Bool> {
        Binding(get: { editingWeekday != nil }, set: { if !$0 { editingWeekday = nil } })
    }

    private var pickerWeekdayBinding: Binding<Bool> {
        Binding(get: { pickerWeekday != nil }, set: { if !$0 { pickerWeekday = nil } })
    }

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
        // Patch 295: on a failed save the field goes back
        // to the stored name instead of showing a rename
        // that never landed.
        if !modelContext.platonSaveChecked() {
            name = program.name
        }
    }

    /// Patch 100.10: one day card — weekday label outside the
    /// card, icon tile + name/count + ⋯ kebab inside. The
    /// name area opens the day editor; the kebab (and
    /// long-press, Patch 570) opens the day menu.
    ///
    /// Patch 671: a REST day is no longer a training card
    /// with different words. It reads as the empty slot it
    /// is — muted weekday and "Rest", the page's own fill
    /// instead of the card surface, a dashed outline (the
    /// app's existing dashed-add grammar, Patch 537) — and
    /// it carries ONE affordance: the whole row, weekday
    /// included, is the tap that opens the Add-workout
    /// picker. No kebab, no long-press menu, no separate
    /// link competing with the row: the old row offered
    /// Rest + Add link + ⋯ (three signals, two of them the
    /// same action), so a rest day looked like a real
    /// workout row. "Add workout" stays as the row's
    /// second line so the tap's destination is named, and
    /// the two-line content keeps the row the same height
    /// as a training row. Picking still copies into this
    /// weekday exactly as before (`copyWorkout`, Undo and
    /// all) — only the row's look and tap shape change.
    @ViewBuilder
    private func dayCard(_ day: ProgramDay) -> some View {
        if day.isRest {
            restDayRow(day)
        } else {
            trainingDayCard(day)
        }
    }

    /// Patch 671: the weekday label outside the card,
    /// shared by both row kinds — full-strength on a
    /// training day, muted on a rest day.
    private func dayWeekdayLabel(_ day: ProgramDay, muted: Bool) -> some View {
        Text(Calendar.current.shortWeekdaySymbols[day.weekday - 1].uppercased())
            .platonFont(PlatonType.body, weight: .bold)
            .foregroundStyle(muted ? PlatonColor.muted : PlatonColor.text)
            .lineLimit(1)
            // Patch 100.10.3: 38pt wrapped MON (the widest
            // abbreviation at 16pt bold — M is the widest
            // capital) onto two lines; 42pt fits it.
            .frame(width: 42, alignment: .leading)
    }

    private func trainingDayCard(_ day: ProgramDay) -> some View {
        HStack(spacing: PlatonLayout.space10) {
            dayWeekdayLabel(day, muted: false)
            PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: PlatonLayout.gap, horizontalPadding: PlatonLayout.cardPadV) {
            HStack(spacing: PlatonLayout.space10) {
                dayIconTile(isRest: false)
                Button {
                    editingWeekday = day.weekday
                } label: {
                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                        // Patch 144 (F86): a training day
                        // whose stored name is blank renders
                        // "Workout", never a blank label
                        // (the fallback other surfaces
                        // already use; `persist()` below
                        // stores the same fallback).
                        // Patch 671: a long name wraps to
                        // a second line at locked type
                        // instead of truncating against
                        // the kebab.
                        Text(day.workoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Workout" : day.workoutName)
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                        Text("\(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .layoutPriority(1)
                dayKebabButton(day)
                    .fixedSize(horizontal: true, vertical: false)
            }
            }
            // Patch 570 (#16): long-press the day card for
            // the same menu its kebab opens.
            .contextMenu {
                dayMenuItems(day)
            }
        }
    }

    /// Patch 671: the rest row — muted, dashed, no kebab,
    /// whole row taps through to the Add-workout picker
    /// (see `dayCard`).
    private func restDayRow(_ day: ProgramDay) -> some View {
        Button {
            pickerTitle = "Add workout"
            pickerWeekday = day.weekday
        } label: {
            HStack(spacing: PlatonLayout.space10) {
                dayWeekdayLabel(day, muted: true)
                PlatonCard(density: .flat, flatFill: PlatonColor.sheetBg, verticalPadding: PlatonLayout.gap, horizontalPadding: PlatonLayout.cardPadV) {
                HStack(spacing: PlatonLayout.space10) {
                    dayIconTile(isRest: true)
                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                        Text("Rest")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                            .lineLimit(1)
                        HStack(spacing: PlatonLayout.space4) {
                            Image(systemName: "plus.circle.fill")
                                .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                            Text("Add workout")
                                .platonFont(PlatonType.body, weight: .semibold)
                                .lineLimit(1)
                        }
                        .foregroundStyle(PlatonColor.accent)
                    }
                    Spacer()
                }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                        .strokeBorder(PlatonColor.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel(restDayAccessibilityLabel(day))
    }

    /// Patch 671: VoiceOver hears the whole rest row as
    /// one button naming its destination.
    private func restDayAccessibilityLabel(_ day: ProgramDay) -> String {
        let symbols = Calendar.current.weekdaySymbols
        let weekday = symbols.indices.contains(day.weekday - 1)
            ? symbols[day.weekday - 1] : "This day"
        return "\(weekday), Rest, Add workout"
    }

    /// Patch 100.10: the day card's icon tile — dumbbell for a
    /// training day, running figure for a rest day.
    private func dayIconTile(isRest: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                .fill(PlatonColor.surface2)
                .overlay(
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                        .stroke(PlatonColor.line, lineWidth: 1)
                )
            Image(systemName: isRest ? "figure.run" : "dumbbell")
                .platonFont(PlatonLayout.tileLargeGlyph, weight: .semibold, maxScale: 1.3)
                .foregroundStyle(isRest ? PlatonColor.muted : PlatonColor.accent)
        }
        .frame(width: PlatonLayout.tileLarge, height: PlatonLayout.tileLarge)
    }

    /// Patch 563 (Apple-feel #8): the day-row ⋯ menu as a
    /// native `Menu` on the kebab — Swap + Delete on a
    /// training day. Descriptions survive as item
    /// subtitles. Patch 570 (#16): one builder for kebab
    /// + long-press. Patch 671: rest rows have neither
    /// kebab nor long-press (the whole row opens the
    /// picker), so the rest branch below is unreachable
    /// from the row; it stays so this builder still
    /// answers Add if a rest day is ever passed to it.
    @ViewBuilder
    private func dayMenuItems(_ day: ProgramDay) -> some View {
            if day.isRest {
                Button {
                    pickerTitle = "Add workout"
                    pickerWeekday = day.weekday
                } label: {
                    Label("Add workout", systemImage: "plus")
                    Text("Copy a workout from this or another program, or create a new one.")
                }
            } else {
                Button {
                    pickerTitle = "Swap workout"
                    pickerWeekday = day.weekday
                } label: {
                    Label("Swap workout", systemImage: "arrow.left.arrow.right")
                    Text("Replace this workout with one from this or another program.")
                }
                Button(role: .destructive) {
                    // Patch 295: confirm first — this
                    // clears the repeating day for good.
                    pendingDeleteWeekday = day.weekday
                } label: {
                    Label("Delete workout", systemImage: "trash")
                    Text("Remove this workout and make it a rest day.")
                }
                .tint(PlatonColor.danger) // Patch 663: icon/ink red, not global volt
            }
    }

    private func dayKebabButton(_ day: ProgramDay) -> some View {
        Menu {
            dayMenuItems(day)
        } label: {
            PlatonKebabGlyph()
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("Day options")
    }

    /// Patch 100.10: the day kebab's Delete Workout — clears
    /// the day back to rest (name + exercises gone), keeping
    /// the day's stored id. No confirm: the day rebuilds with
    /// Add Workout. Template-only: date-scoped schedule
    /// additions for this weekday are untouched.
    @discardableResult
    private func deleteWorkout(weekday: Int) -> Bool {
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
        return modelContext.platonSaveChecked()
    }

    /// Patch 100.10: copies a picked day from this or another program
    /// INTO this program's day (Swap/Add): the source name +
    /// exercises, as fresh `ProgramExercise` values (new ids;
    /// `isDayOnly` stays false — this is a template write, not
    /// a date-scoped addition). The target day's stored id is
    /// kept; the source program is never written.
    ///
    /// Patch 668: the copy overwrites whatever the target day
    /// held — a training day the picker confirmed replacing,
    /// or a rest day filled instantly with no confirmation
    /// (kept: filling a rest day stays one tap). A rest day
    /// can still hold a hidden name + exercises under
    /// `isRest` (Patch 264), so "it looked empty" never meant
    /// nothing was lost. Either way the whole prior
    /// `program.days` is snapshotted before the write and
    /// offered back on the shared Undo pill, mirroring
    /// Activate (Patch 648): Undo only after the copy's
    /// checked save lands, and the restore itself is a
    /// checked save, so a failed save never shows a pill for
    /// a change that rolled back. The snapshot is the whole
    /// week, so Undo also brings back the hidden rest-day
    /// data and removes a day the copy appended where none
    /// was stored.
    @discardableResult
    private func copyWorkout(from source: ProgramDay, toWeekday weekday: Int) -> Bool {
        let priorDays = program.days
        var days = priorDays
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
        // Patch 668: mirror Activate — no Undo pill for a
        // copy that never saved (the checked save rolls back
        // and the shared alert says so).
        guard modelContext.platonSaveChecked() else { return false }
        let targetProgram = program
        let context = modelContext
        let weekdaySymbols = Calendar.current.weekdaySymbols
        let dayLabel = weekdaySymbols.indices.contains(weekday - 1)
            ? weekdaySymbols[weekday - 1] : "that day"
        // A training target was confirmed as a replacement;
        // a rest (or unstored) target was filled. The pill
        // names which one just happened.
        let message = existing?.isRest == false
            ? "Replaced \(dayLabel)'s workout with \(day.workoutName)"
            : "Added \(day.workoutName) to \(dayLabel)"
        PlatonUndoCenter.shared.show(message: message) {
            targetProgram.days = priorDays
            return context.platonSaveChecked()
        }
        return true
    }

    // Patch 24: no NavigationStack of its own — this view is
    // only ever pushed from ProgramsView, so the host stack
    // provides the chrome and the back circle is the exit.
    var body: some View {
        PlatonSheet {
            // Patch 671: the editor fills the height it
            // is given and the seven day rows spread over
            // it (flexible spacers between rows, floored
            // at the old `gap`), instead of stacking at
            // the top over a dead gap at the bottom. No
            // detent change — the sheet stays large, so
            // pushing here from the list (or opening the
            // picker) never jumps heights. On a short
            // screen, with the keyboard up, or when a
            // wrapped day name makes a row taller, the
            // spacers floor at `gap` and the page scrolls
            // exactly as before.
            GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Reference editor head (v.126 L43224–43226):
                    // always-visible "Program name" `.pinput`
                    // field + meta note. No Rename dialog and no
                    // "Start this program" button: neither has a
                    // reference counterpart in the editor
                    // (activation lives on the programs list).
                    // The "Active" signal is the shared solid
                    // `PlatonChip` the program cards use.
                    HStack(spacing: PlatonLayout.gapRow) {
                        Text("Program name")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                        Spacer()
                        if program.isActive {
                            PlatonChip(text: "Active", kind: .solid)
                        }
                    }
                    .padding(.top, PlatonLayout.gap)
                    // Patch 100.10.2: full-width field (was the 84pt
                    // `PlatonPInput` — the same bug Patch 100 fixed
                    // in the wizard summary: the field could never
                    // show a program name). `PlatonTextInput` has no
                    // fixed width, so it flexes to the full width
                    // here, matching the wizard's field.
                    // Patch 656: placeholder says "Program
                    // name" (it said "Workout name" under a
                    // "Program name" label) and a pencil hint
                    // marks the field as editable.
                    PlatonTextInput(placeholder: "Program name", text: $name)
                        .platonNameEditHint()
                        .frame(maxWidth: .infinity)
                        .padding(.top, PlatonLayout.space5)
                        .onAppear {
                            guard !nameLoaded else { return }
                            nameLoaded = true
                            name = program.name
                        }
                        .onSubmit { persistName() }
                    // Patch 656: the one line under the name
                    // field — edits here (name + day cards)
                    // save as they are made, and the caption
                    // says so. (Patch 100.10.3 removed the
                    // meta/non-active wording; that stays
                    // removed — this caption is the only
                    // addition.)
                    SavedAutomaticallyCaption()
                        .padding(.top, PlatonLayout.space5)
                    // Patch 100.10: day CARDS (reference Weekly
                    // Schedule): the weekday label sits outside
                    // the card at the left; inside are an icon
                    // tile and the workout name + count, with a
                    // ⋯ kebab at the right (Swap/Delete).
                    // Tapping the name area opens the day
                    // editor. Patch 671: rest days are muted
                    // dashed rows with no kebab — the whole
                    // row opens the Add-workout picker (see
                    // `dayCard`) — and the rows spread over
                    // the available height (spacers floored
                    // at `gap`) so no dead space strands
                    // under Sunday.
                    VStack(spacing: 0) {
                        ForEach(Array(mondayFirstDays.enumerated()), id: \.element.id) { index, day in
                            dayCard(day)
                            if index < mondayFirstDays.count - 1 {
                                Spacer(minLength: PlatonLayout.gap)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .padding(.top, PlatonLayout.gap)
                }
                // Height left after the margin padding
                // below plus its extra bottom margin
                // (three margins in total), so the spread
                // rows end exactly at the visible bottom
                // — Sunday never starts below the fold.
                .frame(minHeight: max(0, proxy.size.height - PlatonLayout.margin * 3), alignment: .top)
                .padding(PlatonLayout.margin)
                // Patch 657: inside the programs sheet
                // there is no tab pill to clear — the
                // 106pt `bottomClearance` stranded dead
                // space under the last day card. The
                // sheet bottom takes the margin token
                // (on top of the margin above, 24 total).
                .padding(.bottom, PlatonLayout.margin)
            }
            }
            .onDisappear { persistName() }
            // Pushed page (UM-22): the chrome back circle is
            // one exit; Patch 656 adds the trailing Done as
            // the other (persist + pop) so leaving reads as
            // finished, not abandoned. The Programs list
            // behind it keeps the sheet's Done.
            // Patch 24: the day editor PUSHES (no nested
            // sheet). It renders without its own stack when
            // pushed (`isPushed`), so the back circle works.
            .navigationDestination(isPresented: editingWeekdayBinding) {
                if let weekday = editingWeekday {
                    ProgramDayEditorView(program: program, weekday: weekday, isPushed: true) {}
                }
            }
            // Patch 100.10: the template workout picker (Swap
            // from a day kebab, Add from a rest row — Patch
            // 671: the whole row). Picking
            // copies the chosen day into this program's day.
            .sheet(isPresented: pickerWeekdayBinding) {
                if let weekday = pickerWeekday {
                    TemplateWorkoutPickerView(program: program, weekday: weekday, title: pickerTitle) { picked in
                        copyWorkout(from: picked, toWeekday: weekday)
                    }
                    // Patch 657: large only. The 0.8
                    // detent left a clipped peek of the
                    // week editor above the sheet, jumped
                    // to full height when the search
                    // keyboard rose, then shrank back —
                    // an editing/picker sheet opens at
                    // the one height it stays at, Apple
                    // style. (Supersedes the Patch 206 /
                    // 567 0.8 rule for this sheet.)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                }
            }
            .platonInstantTransition(value: pickerWeekdayBinding.wrappedValue) // Patch 324
            // Patch 295: Delete Workout confirmation.
            // Patch 568: native destructive confirm.
            .overlay {
                Color.clear.platonDialogHost()
                    .platonNativeConfirm(
                        isPresented: platonAlertBinding($pendingDeleteWeekday),
                        title: pendingDeleteWeekday.map {
                            "Delete \(Calendar.current.weekdaySymbols[$0 - 1])'s workout?"
                        } ?? "Delete workout?",
                        message: pendingDeleteWeekday.flatMap { weekday in
                            mondayFirstDays.first(where: { $0.weekday == weekday }).map { day in
                                let dayLabel = Calendar.current.weekdaySymbols[weekday - 1]
                                let workoutLabel = day.workoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "this workout" : day.workoutName
                                return "\(workoutLabel) and its \(day.exercises.count) \(day.exercises.count == 1 ? "exercise" : "exercises") will be removed from \(dayLabel) every week, making it a rest day. Workouts you already recorded are kept. This cannot be undone."
                            }
                        } ?? "",
                        confirmLabel: "Delete workout",
                        destructive: true,
                        onConfirm: {
                            if let weekday = pendingDeleteWeekday {
                                _ = deleteWorkout(weekday: weekday)
                            }
                        },
                        clear: { pendingDeleteWeekday = nil })
            }
            // Patch 668: the shared Undo pill, hosted here
            // too — the copy lands on this pushed page when
            // the picker sheet dismisses, and the programs
            // list's copy (Patch 648) sits on the list root
            // under this push, so without this host the
            // copy Undo would expire unseen. Same pill, same
            // centre: popping back to the list (or closing
            // the sheet) inside the window hands it to that
            // host. No sticky footer here, so the pill sits
            // one gap above the sheet's bottom edge.
            .overlay(alignment: .bottom) {
                PlatonUndoPill()
                    .padding(.bottom, PlatonLayout.gap)
            }
            // Patch 73 (SH-02): shared `.sheet-top` chrome.
            // `paintsField: true` preserves the field background
            // this page previously painted itself.
            // Patch 656: trailing Done — persist the name,
            // then pop to the programs list. (Day edits
            // already saved as they were made; `onDisappear`
            // re-persists the name as the safety net.)
            .platonSheetTopChrome(title: "View program", paintsField: true) {
                EditorDoneButton {
                    persistName()
                    dismiss()
                }
            }
        }
    }
}

// MARK: - Picker workout row (Patch 667)

/// Patch 667 (mockup panel 667, "Duplicates"): the one
/// workout-row label both pickers share — the Add-workout
/// menu and the template (Swap / Add) picker. Every row
/// carries its source under the workout name, "Mon ·
/// 6-Day" (plus "· Active" when that program is the
/// active one), so two workouts with the same name — the
/// video's identical duplicate rows — are told apart by
/// weekday and program without deleting or merging
/// anything: every saved program and day still lists,
/// and tapping a row still picks that exact source day.
/// The exercise count stays at the right; the weekday
/// moved from beside the count into the source line, so
/// nothing the row said before is lost. A long program
/// name truncates at the tail — the weekday leads the
/// line and is never the part cut.
private enum PickerWorkoutSource {
    /// "Mon · 6-Day" / "Mon · 6-Day · Active". An empty
    /// program name is omitted rather than invented; a
    /// stored weekday outside 1...7 omits the weekday
    /// instead of indexing past the symbol table (the
    /// old row indexed it directly).
    static func label(day: ProgramDay, program: TrainingProgram) -> String {
        var parts: [String] = []
        let symbols = Calendar.current.shortWeekdaySymbols
        if symbols.indices.contains(day.weekday - 1) {
            parts.append(symbols[day.weekday - 1])
        }
        let programName = program.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !programName.isEmpty {
            parts.append(programName)
        }
        if program.isActive {
            parts.append("Active")
        }
        return parts.joined(separator: " · ")
    }

    /// Whether a program has any pickable (non-rest) day —
    /// the auto-expand candidate test (Patch 667), read
    /// off the stored days so a search query cannot
    /// change which card opens by default.
    static func hasPickableWorkout(_ program: TrainingProgram) -> Bool {
        program.days.contains { !$0.isRest }
    }
}

private struct PickerWorkoutRowLabel: View {
    var day: ProgramDay
    var program: TrainingProgram

    var body: some View {
        HStack(spacing: PlatonLayout.space10) {
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                // Patch 671: a long workout name wraps
                // to a second line at locked type instead
                // of truncating; the source line below
                // still tail-truncates (weekday first).
                Text(day.workoutName)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Text(PickerWorkoutSource.label(day: day, program: program))
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Text("\(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                .platonFont(PlatonType.sub, weight: .medium)
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Image(systemName: "chevron.right")
                .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                .foregroundStyle(PlatonColor.faint)
        }
        .padding(.vertical, PlatonLayout.gapRow)
        .frame(minHeight: PlatonLayout.hitTarget)
        .contentShape(Rectangle())
        // VoiceOver hears the source even though it is the
        // quieter line: name, weekday, program, count.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(day.workoutName), \(PickerWorkoutSource.label(day: day, program: program)), \(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
    }
}

// MARK: - Template workout picker (Patch 100.10)

/// The Swap / Add workout picker for the week editor's day
/// kebabs and rest-day links: the Add-workout menu's
/// program/day listing (expandable cards, search) in a
/// TEMPLATE pick mode. Patch 528 (mockup A): this program's
/// own workouts list first under FROM THIS PROGRAM, then the
/// user's other saved programs under OTHER PROGRAMS — copying
/// Monday's workout to Friday in the same program works.
/// Platón has no "saved workouts" entity, so program days are
/// the honest source; built-in templates are not offered.
/// Picking a day reports it via `onPick`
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
    /// Patch 295: returns whether the copy saved — the
    /// picker stays open on failure.
    var onPick: (ProgramDay) -> Bool

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var query = ""
    @State private var expandedProgramIds: Set<PersistentIdentifier> = []
    /// Patch 667: cards the user collapsed by hand. The
    /// default-open card (below) is derived, not seeded,
    /// so collapsing it needs its own record — otherwise
    /// the derivation would reopen it on the next render.
    @State private var collapsedProgramIds: Set<PersistentIdentifier> = []
    @State private var showDayEditor = false
    @State private var dayEditorReturned = false
    /// Patch 295: pick staged while the replace
    /// confirmation is up (target day already trains).
    @State private var pendingPick: ProgramDay?
    /// Patch 667: the staged pick's source line ("Mon ·
    /// 6-Day"), so the replace confirmation names which
    /// same-named workout is coming in, not just its name.
    @State private var pendingPickSource = ""

    /// Patch 528: this program's own pickable workouts,
    /// Monday-first, search-filtered like the other
    /// programs. The target weekday itself is excluded —
    /// on Swap it is the workout being replaced, and on
    /// Add it is a rest day, which never lists anyway.
    private var thisProgramWorkouts: [ProgramDay] {
        menuWorkouts(for: program).filter { $0.weekday != weekday }
    }

    /// The other pickable programs: every saved program
    /// except the one being edited (listed separately
    /// above under FROM THIS PROGRAM).
    private var otherPrograms: [TrainingProgram] {
        programs.filter { $0.persistentModelID != program.persistentModelID }
    }

    /// Patch 667: the OTHER PROGRAMS card that opens by
    /// itself so the sheet does not sit mostly empty —
    /// the active program when it is among the others,
    /// else the first other program, either way only when
    /// it actually has workouts to show. Nil while THIS
    /// program has pickable workouts: its card is always
    /// open and already fills the sheet, so opening a
    /// second card would only push the rest down. Derived
    /// from the stored days (not the search-filtered
    /// lists), so typing cannot move the default.
    private var defaultExpandedProgramId: PersistentIdentifier? {
        let thisHasPickable = program.days.contains {
            !$0.isRest && $0.weekday != weekday
        }
        guard !thisHasPickable else { return nil }
        let candidates = otherPrograms.filter(PickerWorkoutSource.hasPickableWorkout)
        return (candidates.first(where: { $0.isActive }) ?? candidates.first)?
            .persistentModelID
    }

    /// Patch 667: searching still expands every shown
    /// program; otherwise a card is open when the user
    /// opened it or it is the default-open card and the
    /// user has not collapsed it by hand.
    private func isExpanded(_ source: TrainingProgram) -> Bool {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        if expandedProgramIds.contains(source.persistentModelID) { return true }
        return source.persistentModelID == defaultExpandedProgramId
            && !collapsedProgramIds.contains(source.persistentModelID)
    }

    /// Patch 667: one toggle for the derived default —
    /// collapsing records the hand-collapse (and clears
    /// any hand-open), opening does the reverse.
    private func toggleExpansion(_ source: TrainingProgram) {
        PlatonDisclosure.toggle {
            if isExpanded(source) {
                expandedProgramIds.remove(source.persistentModelID)
                collapsedProgramIds.insert(source.persistentModelID)
            } else {
                collapsedProgramIds.remove(source.persistentModelID)
                expandedProgramIds.insert(source.persistentModelID)
            }
        }
    }

    /// Other programs matching the search (program name or
    /// any workout name); all of them when the search is
    /// empty. Mirrors the Add-workout menu's rule.
    private var filteredOtherPrograms: [TrainingProgram] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return otherPrograms }
        return otherPrograms.filter { source in
            source.name.lowercased().contains(trimmed)
                || source.days.contains { !$0.isRest && $0.workoutName.lowercased().contains(trimmed) }
        }
    }

    var body: some View {
        PlatonSheet {
            PlatonInstantNavigationStack {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Choose from an existing program, or create a new one.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                                .padding(.top, PlatonLayout.gap)
                            Text("For \(Calendar.current.weekdaySymbols[weekday - 1])")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.top, PlatonLayout.space4)
                            PlatonSearchField(placeholder: "Search workouts...", text: $query)
                                .padding(.top, PlatonLayout.gap)
                            // Patch 528 (mockup A): FROM THIS
                            // PROGRAM first, then OTHER
                            // PROGRAMS. A section with nothing
                            // to show (or nothing matching the
                            // search) is hidden, header and all.
                            if thisProgramWorkouts.isEmpty && filteredOtherPrograms.isEmpty {
                                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    PlatonEmptyState(icon: "philosopher", title: "No workouts to pick", message: "This program has no other workouts yet, and no other saved programs have workouts to pick — create a new workout to get started.")
                                    .padding(.top, PlatonLayout.gap)
                                } else {
                                    // Patch 535: proper empty state;
                                    // Clear search clears the query
                                    // only (the filtered lists
                                    // recompute from it).
                                    PlatonEmptyState(
                                        icon: "magnifyingglass",
                                        title: "No workouts match \"\(query.trimmingCharacters(in: .whitespacesAndNewlines))\"",
                                        message: "Check the spelling, or try fewer words.",
                                        compact: true,
                                        actionTitle: "Clear search",
                                        action: { query = "" }
                                    )
                                    .padding(.top, PlatonLayout.gap)
                                }
                            } else {
                                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                                    if !thisProgramWorkouts.isEmpty {
                                        Text("FROM THIS PROGRAM")
                                            .platonEyebrow()
                                        thisProgramCard
                                    }
                                    if !filteredOtherPrograms.isEmpty {
                                        Text("OTHER PROGRAMS")
                                            .platonEyebrow()
                                        ForEach(filteredOtherPrograms) { source in
                                            programCard(source)
                                        }
                                    }
                                }
                                .padding(.top, PlatonLayout.gap)
                            }
                        }
                        .padding(.horizontal, PlatonLayout.margin)
                        // Patch 657: sheet bottom — margin,
                        // not the 106pt tab-pill clearance
                        // (no tab pill inside a sheet).
                        .padding(.bottom, PlatonLayout.margin)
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
                // Patch 657: this is a sheet root, so the
                // exit is the X (Patch 570 sheet grammar),
                // not the pushed-page back chevron it
                // carried — same circle, same dismiss.
                .platonSheetTopChrome(title: title, paintsField: false, exit: .close("Close")) {
                    Button("+ New") { showDayEditor = true }
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.accent)
                        .padding(.horizontal, PlatonLayout.pillPadH)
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
                // Patch 656: `onAppear` alone raced the pop —
                // it can run before the editor's `onDisappear`
                // sets `dayEditorReturned`, stranding the user
                // back on this picker after backing out of
                // Edit day. Watching the flag itself closes
                // the picker whenever the editor finishes,
                // whichever callback lands first; the
                // `onAppear` check above stays as the
                // belt-and-braces path.
                .onChange(of: dayEditorReturned) { _, returned in
                    if returned { dismiss() }
                }
                // Patch 295: replace confirmation.
                // Patch 568: native destructive confirm.
                .overlay {
                    Color.clear.platonDialogHost()
                        .platonNativeConfirm(
                            isPresented: platonAlertBinding($pendingPick),
                            title: "Replace \(Calendar.current.weekdaySymbols[weekday - 1])'s workout?",
                            message: pendingPick.flatMap { picked in
                                program.day(forWeekday: weekday).map { target in
                                    let dayLabel = Calendar.current.weekdaySymbols[weekday - 1]
                                    let currentLabel = target.workoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "the current workout" : target.workoutName
                                    // Patch 668: the copy now
                                    // offers Undo (see
                                    // `copyWorkout`), so the
                                    // confirm no longer claims
                                    // it cannot be undone.
                                    return "\(currentLabel) (\(target.exercises.count) \(target.exercises.count == 1 ? "exercise" : "exercises")) will be replaced by \(picked.workoutName) (\(pendingPickSource)) every week. Workouts you already recorded are kept. You can undo this right after."
                                }
                            } ?? "",
                            confirmLabel: "Replace workout",
                            destructive: true,
                            onConfirm: {
                                if let picked = pendingPick, onPick(picked) {
                                    dismiss()
                                }
                            },
                            clear: { pendingPick = nil; pendingPickSource = "" })
                }
            }
        }
        // Patch 602: no Done pill — swipe the keyboard
        // down or tap a row (Apple way).
    }

    /// Patch 528 (mockup A): this program's own workouts in
    /// one card, always open — no program header to expand,
    /// the FROM THIS PROGRAM eyebrow above it says whose
    /// they are. Same card and rows as an expanded other
    /// program.
    private var thisProgramCard: some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: PlatonLayout.gapRow) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(thisProgramWorkouts) { day in
                    workoutRow(day, source: program, isLast: day.id == thisProgramWorkouts.last?.id)
                }
            }
        }
    }

    /// One pickable workout row, shared by FROM THIS
    /// PROGRAM and the expanded OTHER PROGRAMS cards.
    /// Patch 667: the shared annotated label — name over
    /// "Mon · Program", exercise count at the right — so
    /// same-named workouts from different days/programs
    /// read as different rows. `source` is the program
    /// the day belongs to; picking still hands back that
    /// exact day, untouched.
    private func workoutRow(_ day: ProgramDay, source: TrainingProgram, isLast: Bool) -> some View {
        VStack(spacing: 0) {
            Button {
                // Patch 295: replacing a training day
                // confirms first; filling a rest day picks
                // straight away.
                if let target = program.day(forWeekday: weekday), !target.isRest {
                    pendingPick = day
                    pendingPickSource = PickerWorkoutSource.label(day: day, program: source)
                } else if onPick(day) {
                    dismiss()
                }
            } label: {
                PickerWorkoutRowLabel(day: day, program: source)
            }
            .buttonStyle(PlatonPressOpacityStyle())
            if !isLast {
                Rectangle()
                    .fill(PlatonColor.line)
                    .frame(height: 1)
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
        // Patch 667: derived default-open card included.
        let expanded = isExpanded(source)
        return PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: PlatonLayout.gapRow) {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                // Patch 569 (#12): shared disclosure — the
                // card cut and the chevron swapped glyph.
                toggleExpansion(source)
            } label: {
                HStack(spacing: PlatonLayout.space10) {
                    Image(systemName: "chevron.right")
                        .platonDisclosureChevron(expanded: expanded, pointsRightWhenCollapsed: true)
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.faint)
                        .frame(width: 20)
                    Text(source.name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Text("\(workouts.count) workout\(workouts.count == 1 ? "" : "s")")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            if expanded {
                ForEach(workouts) { day in
                    workoutRow(day, source: source, isLast: day.id == workouts.last?.id)
                }
                .padding(.top, PlatonLayout.space4)
            }
        }
        }
    }

    /// A program's pickable workouts: non-rest days, in
    /// Monday-first order. Rest days are not listed.
    /// Patch 295: while searching, only workouts matching
    /// the search are listed (unless the program name
    /// itself matched, which lists them all).
    private func menuWorkouts(for source: TrainingProgram) -> [ProgramDay] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return source.days
            .filter { day in
                guard !day.isRest else { return false }
                guard !trimmed.isEmpty else { return true }
                return source.name.lowercased().contains(trimmed)
                    || day.workoutName.lowercased().contains(trimmed)
            }
            .sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
    }
}

// MARK: - Day editor

/// Patch 504 (Edit day mockup A layout, mockup C pill
/// colors — Michael's pick, Dec 24, 2026): one compact
/// stepper pill — eyebrow label over a light-blue
/// (`linkSoft`) capsule holding −, the blue number, +. Three
/// of these sit in one row (Sets / Reps from / Reps to)
/// where three stacked grey system steppers used to be.
/// Shared by the day editor and the +New builder so both
/// editing windows keep one card look. The caller owns
/// clamping/persisting in `onChange`, exactly as the old
/// stepper bindings did; the pill only bounds its own taps
/// to `range` and dims the dead end.
/// Patch 666 (mockup panel 666): bigger −/+ glyphs (body
/// semibold, inside the locked 296 scale — was sub bold),
/// a selection haptic tick per real step, a pressed
/// segment wash, and a scroll-intent guard so a scroll
/// starting on the pill does not step it. The Patch 566
/// −4 negative padding is gone: each end is a true,
/// non-overlapping 44×44 target in layout, and the number
/// overlays the centre (never a control) so a two-digit
/// value can never truncate on a 375pt phone, where three
/// pills leave only ~14pt between the two targets.
/// Internal (was private) since Patch 666: the Preview
/// "Edit sets & reps" sheets fold onto this same pill
/// instead of grey native steppers.
struct EditDayStepperPill: View {
    var label: String
    var value: Int
    var range: ClosedRange<Int>
    var onChange: (Int) -> Void

    /// Patch 666: which segment is under the finger, for
    /// the press wash. Reported by the repeat buttons'
    /// opt-in `onPressChange`; clears the moment a scroll
    /// takes the touch, like an Apple segment highlight.
    @State private var pressedSide: Side?

    private enum Side {
        case minus
        case plus
    }

    // Patch 666: explicit init — the pill is built from
    // WorkoutPreviewView.swift now, and an explicit
    // internal init keeps that call independent of how
    // the synthesized memberwise init treats the private
    // `@State` above.
    init(
        label: String,
        value: Int,
        range: ClosedRange<Int>,
        onChange: @escaping (Int) -> Void
    ) {
        self.label = label
        self.value = value
        self.range = range
        self.onChange = onChange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space4) {
            // Patch 504.1: the shared eyebrow style (footnote
            // bold, trackingEyebrow, muted) — the pill label
            // was semibold, the one eyebrow in the app that
            // did not match the eyebrow role.
            Text(label.uppercased())
                .platonEyebrow()
                .lineLimit(1)
            HStack(spacing: 0) {
                PlatonRepeatButton(
                    action: { step(by: -1) },
                    scrollIntentGuard: true,
                    onPressChange: { pressChanged(.minus, $0) }
                ) {
                    glyph("minus")
                }
                .disabled(value <= range.lowerBound)
                .accessibilityLabel("Decrease \(label.lowercased())")
                Spacer(minLength: 0)
                PlatonRepeatButton(
                    action: { step(by: 1) },
                    scrollIntentGuard: true,
                    onPressChange: { pressChanged(.plus, $0) }
                ) {
                    glyph("plus")
                }
                .disabled(value >= range.upperBound)
                .accessibilityLabel("Increase \(label.lowercased())")
            }
            .background {
                ZStack {
                    Capsule().fill(PlatonColor.linkSoft)
                    // Patch 666: pressed segment wash — the
                    // row-highlight fill at the ONE pressed
                    // wash opacity (Patch 567), over the
                    // pressed half of the capsule, clipped
                    // to the capsule by the ZStack's shape
                    // below. Instant-feeling via the shared
                    // press motion, Reduce-Motion cut at
                    // source like every press state.
                    HStack(spacing: 0) {
                        wash(isPressed: pressedSide == .minus)
                        wash(isPressed: pressedSide == .plus)
                    }
                }
                .clipShape(Capsule())
                .animation(PlatonMotion.press, value: pressedSide)
            }
            .overlay {
                // Patch 666: centred over the spacer, not
                // in the layout — see the type comment.
                // Never hit-testable: a tap on the digits
                // falls through to whichever 44pt end is
                // underneath, and the spacer between the
                // ends stays dead, as the centre was
                // before.
                Text("\(value)")
                    .platonFont(PlatonType.body, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.accent)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Patch 666: one step, ticked. The bound guard is
    /// load-bearing, not just tidiness: holding into the
    /// bound keeps the repeat firing clamped actions, and
    /// without the guard each repeat would tick (and
    /// re-persist the same value) at a number that is not
    /// moving. `selection` is the Patch 566 grammar for a
    /// value change. A caller-side cross-clamp (Reps from
    /// already equals Reps to) can still tick without the
    /// number moving — the pill cannot see that bound;
    /// flagged in the Patch 666 companion, not papered
    /// over by widening this pill's API.
    private func step(by delta: Int) {
        let newValue = min(
            range.upperBound,
            max(range.lowerBound, value + delta))
        guard newValue != value else { return }
        PlatonHaptics.selection()
        onChange(newValue)
    }

    private func pressChanged(_ side: Side, _ pressed: Bool) {
        if pressed {
            pressedSide = side
        } else if pressedSide == side {
            // Only the side that owns the wash clears it,
            // so a second finger on the other end keeps
            // its highlight when the first lifts.
            pressedSide = nil
        }
    }

    /// Patch 666: body semibold glyph (locked scale) in a
    /// true 44×44 frame — no negative padding, so the two
    /// targets and the number's space never overlap.
    private func glyph(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .platonFont(PlatonType.body, weight: .semibold)
            .foregroundStyle(PlatonColor.accent)
            .frame(
                width: PlatonLayout.hitTarget,
                height: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
    }

    private func wash(isPressed: Bool) -> some View {
        PlatonColor.rowHighlight
            .opacity(isPressed ? 0.55 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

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
/// Patch 553: one draggable unit in the draft exercise
/// lists (Edit day / +New builder) — a single exercise
/// or a whole superset group, hold header and drag.
private struct ProgramExerciseUnit: Identifiable {
    var id: UUID
    var indices: [Int]
    var name: String
}

private func programExerciseUnits(
    _ exercises: [ProgramExercise]
) -> [ProgramExerciseUnit] {
    var units: [ProgramExerciseUnit] = []
    var current: [Int] = []
    for index in exercises.indices {
        current.append(index)
        if !exercises[index].isSupersetWithNext {
            units.append(ProgramExerciseUnit(
                id: exercises[current[0]].id,
                indices: current,
                name: ExerciseLibrary.entry(
                    forId: exercises[current[0]].exerciseId)?.name
                    ?? exercises[current[0]].exerciseId))
            current = []
        }
    }
    if !current.isEmpty {
        units.append(ProgramExerciseUnit(
            id: exercises[current[0]].id,
            indices: current,
            name: ExerciseLibrary.entry(
                forId: exercises[current[0]].exerciseId)?.name
                ?? exercises[current[0]].exerciseId))
    }
    return units
}

/// Patch 553: unit move through the one ExerciseReorder
/// rule, as a full permutation + links.
private func programUnitMove(
    exercises: [ProgramExercise], fromUnit: Int, toUnit: Int
) -> (order: [Int], linked: [Bool])? {
    let units = programExerciseUnits(exercises)
    guard units.indices.contains(fromUnit),
          units.indices.contains(toUnit), fromUnit != toUnit,
          let from = units[fromUnit].indices.first,
          let to = toUnit > fromUnit
            ? units[toUnit].indices.last
            : units[toUnit].indices.first
    else { return nil }
    return ExerciseReorder.moved(
        linkedWithNext: exercises.map(\.isSupersetWithNext),
        from: from, to: to, after: toUnit > fromUnit)
}

struct ProgramDayEditorView: View {
    var program: TrainingProgram
    var weekday: Int
    /// True when pushed onto a host NavigationStack: render
    /// without a NavigationStack of its own.
    var isPushed: Bool = false
    /// Patch 100: the ORIGINATING DATE this editor was opened
    /// from on the schedule, when there is one. The editor
    /// receives only the weekday by design, and "Start workout"
    /// needs a date — so the schedule caller passes it through
    /// here rather than the editor silently picking one. Nil
    /// in the template context (Programs / week editor), where
    /// there is no originating date: the footer pills stay
    /// hidden there and editing stays template-only. Declared
    /// BEFORE `onSaved` so the memberwise init keeps
    /// `onSaved` last and every existing trailing-closure call
    /// site still compiles unchanged.
    var originatingDate: Date? = nil
    /// Patch 100: called when "Start workout" is tapped in the
    /// footer pills. The caller owns starting (including the
    /// QO start gate and dismissing this editor) — this view
    /// only persists the draft and forwards the tap. Nil when
    /// the caller cannot start a workout; the Start pill is
    /// then disabled (see `showFooterPills`).
    var onStartWorkout: (() -> Void)? = nil
    /// Patch 613: true ONLY when the host is the Workout
    /// tab's pushed destination, where the footer pills
    /// sit under the floating tab bar and need their
    /// 118pt clearance floor (Patch 613.1). The Programs-sheet hosts
    /// leave it false (tab bar covered by the sheet; the
    /// pills don't even show there — no originating
    /// date), so no blank strip appears in a sheet.
    /// Declared before `onSaved` for the same
    /// memberwise-init reason as `originatingDate`.
    var footerClearsTabBar: Bool = false
    var onSaved: () -> Void

    /// Patch 656: seed the draft state from the stored day
    /// in `init` instead of `onAppear`. The old defaults
    /// (`isRest = true`, empty name/exercises) rendered the
    /// rest-day layout for the first frame of every
    /// training day, then flipped — a visible flash on
    /// open. Seeding here means the first frame is already
    /// the real day. `loaded` starts true: the draft IS
    /// the stored day, so `persist()` may write from the
    /// first interaction (and the `onDisappear` safety net
    /// writes back the same values it read). The parameter
    /// list mirrors the old memberwise init exactly
    /// (defaults included, `onSaved` last), so every call
    /// site compiles unchanged.
    init(
        program: TrainingProgram,
        weekday: Int,
        isPushed: Bool = false,
        originatingDate: Date? = nil,
        onStartWorkout: (() -> Void)? = nil,
        footerClearsTabBar: Bool = false,
        onSaved: @escaping () -> Void
    ) {
        self.program = program
        self.weekday = weekday
        self.isPushed = isPushed
        self.originatingDate = originatingDate
        self.onStartWorkout = onStartWorkout
        self.footerClearsTabBar = footerClearsTabBar
        self.onSaved = onSaved
        let day = program.day(forWeekday: weekday)
        _workoutName = State(initialValue: day?.workoutName ?? "")
        _isRest = State(initialValue: day?.isRest ?? true)
        _exercises = State(initialValue: day?.exercises ?? [])
        _loaded = State(initialValue: true)
    }

    @Environment(\.modelContext) private var modelContext
    /// Patch 656: the chrome Done action leaves the editor
    /// (pop when pushed, dismiss when sheet-presented).
    @Environment(\.dismiss) private var dismiss

    @State private var workoutName: String = ""
    @State private var isRest: Bool = true
    @State private var exercises: [ProgramExercise] = []
    @State private var showPicker = false
    @State private var showWarmup = false
    @State private var loaded = false
    /// Patch 553: simple hold-and-drag — hold a row
    /// header, drag the same card (superset = one unit),
    /// let go and it commits every week. No mode/Done/
    /// page. True only while lifted (scroll freeze).
    @State private var reorderDragging = false
    /// Patch 100.10: the exercise being swapped (picker in
    /// swap mode) + its sheet state.
    @State private var swapExerciseIndex: Int?
    @State private var showSwapPicker = false
    /// Patch 295: exercise staged for Delete confirmation.
    @State private var pendingDeleteExerciseIndex: Int?
    /// Patch 504 (Edit day mockup A): rows whose note field
    /// was opened with the small "+ Note" tap. A row with a
    /// saved note always shows its field; an empty note stays
    /// collapsed to "+ Note" instead of the giant empty box.
    @State private var expandedNoteIds: Set<UUID> = []
    /// Patch 659: reveal + ring the just-added exercise
    /// once the picker sheet has dismissed (see
    /// `PlatonNewRowReveal`). The proxy is captured on
    /// appear, the Hydration/Nutrition root pattern
    /// (Patch 579), so the sheet's `onDismiss` — which
    /// lives outside the reader — can scroll this page.
    @StateObject private var newRowReveal = PlatonNewRowReveal()
    @State private var revealScrollProxy: ScrollViewProxy?

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    /// Patch 100.10: target-muscle shares over the draft's
    /// current exercises — the EXISTING `dayTargetMuscleShares`
    /// rule, the same card the +New builder renders.
    private var targets: [(name: String, percent: Int, exerciseId: String)] {
        dayTargetMuscleShares(exerciseIds: exercises.map(\.exerciseId))
    }

    /// Patch 100 footer pills (spec, Dec 5 ~8:23 PM): "See
    /// Warmup" + "Start workout" appear in the Edit-day view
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
                    // Patch 656: trailing Done (mockup A) —
                    // persist, then leave. Edits already
                    // saved as they were made; Done is the
                    // clear "I'm finished" exit the back
                    // chevron alone never read as.
                    .platonSheetTopChrome(title: "Edit day", paintsField: true) {
                        EditorDoneButton {
                            persist()
                            dismiss()
                        }
                    }
            }
        } else {
            PlatonSheet {
                PlatonInstantNavigationStack {
                    dayEditorContent
                        .platonSheetTopChrome(title: "Edit day", paintsField: false) {
                            EditorDoneButton {
                                persist()
                                dismiss()
                            }
                        }
                }
            }
        }
    }

    private var dayEditorContent: some View {
        // Patch 100: footer pills pinned below the ScrollView
        // (same pinned-footer shape as the wizard) so they stay
        // put while the exercise list scrolls above them.
        // Patch 659: the reader only lends its proxy to the
        // reveal (captured below); layout is unchanged.
        ScrollViewReader { proxy in
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Patch 504 (mockup A): the weekday is a
                    // small eyebrow over the name field, not
                    // a second title.
                    Text(Calendar.current.weekdaySymbols[weekday - 1].uppercased())
                        .platonEyebrow()
                    if isRest {
                        // Patch 656: a rest day used to be a
                        // near-blank page — eyebrow + one small
                        // "Rest day" pill (Patch 100.10.3) that
                        // never read as tappable. Now a proper
                        // empty state names the day and offers
                        // the one clear way back to training,
                        // through the same `toggleRest()` the
                        // pill called — persist semantics are
                        // unchanged (a hidden workout under
                        // `isRest` still restores exactly,
                        // Patch 264). Training → rest stays
                        // available from the week editor (day
                        // kebab → Delete Workout).
                        PlatonEmptyState(
                            icon: "moon.zzz.fill",
                            title: "\(Calendar.current.weekdaySymbols[weekday - 1]) is a rest day",
                            message: "Rest is part of the program. Make it a training day whenever you're ready.",
                            actionTitle: "Make this a training day",
                            action: { toggleRest() }
                        )
                        .padding(.top, PlatonLayout.gap)
                    } else {
                        // Patch 99.9: the name field uses the
                        // app's standard input (surface fill,
                        // radius 14) — the system `.roundedBorder`
                        // field painted a stark black box here.
                        // Patch 656: pencil hint + the saved
                        // caption directly under the field.
                        PlatonTextInput(placeholder: "Workout name (e.g. Push)", text: $workoutName)
                            .platonNameEditHint()
                            .onSubmit { persist() }
                        SavedAutomaticallyCaption()
                        // Patch 100.10: "Target muscles" card —
                        // the +New builder's block (same
                        // `DayTargetMusclesRow` + placeholder
                        // card at 0 exercises, so the empty
                        // state needs no separate line).
                        if targets.isEmpty {
                            // Patch 504: eyebrow heading, same
                            // as the filled row (mockup A).
                            Text("TARGET MUSCLES")
                                .platonEyebrow()
                                .padding(.top, PlatonLayout.space13)
                            PlatonCard(density: .flat, flatFill: PlatonColor.surface) {
                                Text("Add an exercise to see the muscles this workout targets.")
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        } else {
                            DayTargetMusclesRow(targets: targets, fitsOnScreen: true)
                        }
                        // Patch 553: real cards, hold header
                        // and drag in place.
                        HoldDragReorderList(
                            items: programExerciseUnits(exercises),
                            spacing: PlatonLayout.gapRow,
                            accessibilityName: { $0.name },
                            onDraggingChanged: { dragging in
                                reorderDragging = dragging
                                if dragging {
                                    ExerciseReorderTip().invalidate(reason: .actionPerformed)
                                }
                            },
                            onCommit: { from, to, _ in
                                guard let result = programUnitMove(
                                    exercises: exercises,
                                    fromUnit: from, toUnit: to)
                                else { return false }
                                return commitEditorReorderDraft(
                                    order: result.order, linked: result.linked)
                            },
                            gestureOnWholeRow: false
                        ) { unit, _, handle in
                            VStack(spacing: PlatonLayout.gapRow) {
                                ForEach(unit.indices, id: \.self) { index in
                                    exerciseRow(index: index, dragHandle: handle)
                                }
                            }
                        }
                        // Secondary button (Patch 206 shared geometry; v.126
                        // L43236 inline style). The reference label
                        // toggles "Add exercise" / "Close exercise
                        // list" for its INLINE picker; this editor
                        // keeps the pushed picker (Patch 24
                        // architecture), so the label stays "Add
                        // exercise" and the picker dismisses itself
                        // on tap (W-51 single-tap add). Flagged
                        // asymmetry: the accessory editor DOES use
                        // the inline picker (W-54). Disabled while
                        // a hold-drag is lifted (Patch 553): the
                        // list must not mutate mid-drag.
                        // Patch 658: resign first — the
                        // name/note field behind must not
                        // get the keyboard back when the
                        // picker dismisses (see
                        // `PlatonKeyboard`).
                        Button("Add exercise") {
                            PlatonKeyboard.resign()
                            showPicker = true
                        }
                            .platonSecondary()
                            .disabled(reorderDragging)
                            // Patch 659: the reveal scrolls
                            // here — the new row sits
                            // directly above this button.
                            .id(PlatonRevealAnchor.addButton)
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
            }
            .scrollDisabled(reorderDragging)
            // Patch 656: no `onAppear` load — the draft is
            // seeded from the stored day in `init`, so the
            // first frame is the real day (no rest-layout
            // flash on training days).
            // Patch 295: Delete exercise confirmation.
            // Patch 568: native destructive confirm.
            .overlay {
                Color.clear.platonDialogHost()
                    .platonNativeConfirm(
                        isPresented: platonAlertBinding($pendingDeleteExerciseIndex),
                        title: "Remove this exercise?",
                        message: pendingDeleteExerciseIndex.flatMap { index in
                            exercises.indices.contains(index)
                                ? "\(ExerciseLibrary.entry(forId: exercises[index].exerciseId)?.name ?? exercises[index].exerciseId) will be removed from this workout every week. Workouts you already recorded are kept. This cannot be undone."
                                : nil
                        } ?? "",
                        confirmLabel: "Remove",
                        destructive: true,
                        onConfirm: {
                            if let index = pendingDeleteExerciseIndex,
                               exercises.indices.contains(index) {
                                // Patch 144 (F81): delete
                                // repairs superset links so
                                // the remaining grouping
                                // survives the removal.
                                let before = exercises
                                exercises.remove(at: index)
                                repairSupersetLinks(afterMutationFrom: before)
                                if !persist() {
                                    exercises = before
                                }
                            }
                        },
                        clear: { pendingDeleteExerciseIndex = nil })
            }
            if showFooterPills {
                DayOnlyFooterPills(
                    onWarmup: { showWarmup = true },
                    onStart: {
                        // Patch 295: never start from a
                        // draft that failed to save.
                        if persist() { onStartWorkout?() }
                    },
                    startDisabled: onStartWorkout == nil,
                    // Patch 613/613.1: 118pt floor only
                    // from the Workout-tab host (pill top
                    // 108.5pt above screen bottom + gap;
                    // 84 clipped on the phone).
                    clearanceFloor: footerClearsTabBar ? 118 : 0
                )
                .animation(PlatonMotion.spring, value: exercises.count)
            }
        }
        .onAppear { revealScrollProxy = proxy }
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
        // sheet (the reference "Select exercise" sheet),
        // reversing the Patch 24 push for this surface only —
        // the day editor itself stays a pushed page.
        // Patch 659: reveal in `onDismiss`, after the
        // sheet's slide — never during it.
        .sheet(isPresented: $showPicker, onDismiss: {
            newRowReveal.revealStaged(
                proxy: revealScrollProxy,
                target: .addButton,
                isDragging: reorderDragging)
        }) {
            ProgramExercisePickerView(onAdd: { entry in
                // Reference dedupe (L43296–43301): an exercise
                // already on the day is not added twice.
                guard !exercises.contains(where: { $0.exerciseId == entry.id }) else { return }
                let range = defaultRepRange(for: entry) ?? 8...12
                let newExercise = ProgramExercise(exerciseId: entry.id, sets: 3, repRangeLower: range.lowerBound, repRangeUpper: range.upperBound)
                let updated = exercises + [newExercise]
                let before = exercises
                exercises = updated
                // Patch 295: a failed save rolls the draft
                // back too — no phantom exercise.
                if !persist(exercisesOverride: updated) {
                    exercises = before
                } else {
                    // Patch 659: stage the new row's
                    // instance id; the reveal runs when
                    // the picker finishes dismissing.
                    newRowReveal.stage(rowID: newExercise.id, name: entry.name)
                }
            }, addedIds: Set(exercises.map(\.exerciseId)))
        }
        .platonInstantTransition(value: showPicker) // Patch 324
        // Patch 100.10: the same picker in swap mode, from a
        // row's ⋯ menu. The swap rule mirrors the schedule's
        // `swapPlanExercise`: sets + rep range stay, the note
        // is cleared (it belonged to the old exercise), the
        // superset link stays positional. `addedIds` marks
        // every exercise already on the day — including the
        // one being swapped — so a swap can never duplicate.
        .sheet(isPresented: $showSwapPicker) {
            // Patch 260: the shared swap sheet, so plan-editor
            // swaps get the same 8-week suggestions + reason
            // chips as live/preview swaps. Exercises already
            // on the day are excluded, so a swap can never
            // duplicate (the old picker's Added rule).
            if let index = swapExerciseIndex, exercises.indices.contains(index),
               let entry = ExerciseLibrary.entry(forId: exercises[index].exerciseId) {
                PlatonSheet {
                    SwapExerciseSheet(exerciseId: entry.id, exerciseName: entry.name,
                                      excludedExerciseIds: Set(exercises.map(\.exerciseId))) { replacement in
                        let before = exercises
                        exercises[index].exerciseId = replacement.id
                        exercises[index].note = nil
                        if persist() {
                            swapExerciseIndex = nil
                            showSwapPicker = false
                        } else {
                            exercises = before
                        }
                    }
                }
                .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                .presentationDragIndicator(.visible)
                // Patch 449: no background interaction —
                // it kept the search keyboard from rising
                // and let the page ghost around the sheet
                // (see live swap sheet).
            } else {
                // Patch 295: unresolved swap target is
                // never a blank sheet.
                PlatonSheetScaffold(title: "Not available", onDismiss: { showSwapPicker = false; swapExerciseIndex = nil }, cancelLabel: "Close") {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        PlatonEmptyState(message: "That exercise is no longer on this day or in your library, so there is nothing to swap.", compact: true, showsIcon: false)
                        Spacer()
                    }
                    .padding(.horizontal, PlatonLayout.margin)
                    .padding(.top, PlatonLayout.gap)
                }
                .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
            }
        }
        .platonInstantTransition(value: showSwapPicker) // Patch 324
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
        .platonInstantTransition(value: showWarmup) // Patch 324
    }

    /// Flips rest/training and persists immediately. Flipping a
    /// rest day to training with an empty name defaults the name
    /// to "Workout" (reference L43250–43251: a rest day named
    /// "Rest Day" becomes "Workout"; native rest days store an
    /// empty name, so emptiness is the equivalent trigger).
    private func toggleRest() {
        let wasRest = isRest
        let previousName = workoutName
        isRest.toggle()
        if !isRest, workoutName.trimmingCharacters(in: .whitespaces).isEmpty {
            workoutName = "Workout"
        }
        if !persist() {
            isRest = wasRest
            workoutName = previousName
        }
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
    /// lives in the kebab — thumb-to-text gap 13. Patch 504
    /// (mockup A/C): sets/reps edit in one row of compact
    /// pills (same ranges 1...8 / 1...30 and clamping the
    /// stacked steppers had) and an empty note collapses to
    /// "+ Note". Every pill/delete change persists
    /// immediately (see `persist()`).
    private func exerciseRow(index: Int, dragHandle: HoldDragHandle? = nil) -> some View {
        let exercise = exercises[index]
        // Patch 512: entry(forId:) resolves removed/merged
        // ids — never a raw slug in an existing row.
        let name = ExerciseLibrary.entry(forId: exercise.exerciseId)?.name ?? exercise.exerciseId
        let meta: String = {
            guard let entry = ExerciseLibrary.entry(forId: exercise.exerciseId) else { return "" }
            let muscle = exerciseMuscleLabel(entry)
            return entry.equipment.isEmpty ? muscle : "\(muscle) · \(entry.equipment)"
        }()
        return PlatonCard(density: .row, minHeight: PlatonLayout.rowCardHeight) {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            HStack(spacing: PlatonLayout.gap) {
                ZStack {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                        .fill(PlatonColor.surface2)
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                .stroke(PlatonColor.line, lineWidth: 1)
                        )
                    ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 55)
                }
                .frame(width: 55, height: 55)
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text(name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(PlatonColor.text)
                    if !meta.isEmpty {
                        Text(meta)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                Spacer()
                // Patch 100.10: the ⋯ kebab (Swap / Delete /
                // superset) replaces the × delete circle.
                // Reorder is hold-and-drag on the header
                // (Patch 553), never a menu row.
                // Patch 504 (mockup A): an empty note collapses
                // to a small "+ Note" under the kebab; tapping
                // it opens the note field below the header.
                if (exercise.note ?? "").isEmpty, !expandedNoteIds.contains(exercise.id) {
                    VStack(alignment: .trailing, spacing: 0) {
                        exerciseKebabButton(index: index)
                        Button("+ Note") {
                            // Patch 569 (#12): shared disclosure
                            // (was the same spring, no tick).
                            // formUnion returns Void; insert's
                            // result was unused (Patch 507).
                            PlatonDisclosure.toggle {
                                expandedNoteIds.formUnion([exercise.id])
                            }
                        }
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.accent)
                        // Patch 564: header controls disable
                        // while a card is lifted (see live).
                        .disabled(reorderDragging)
                        .frame(minHeight: 32)
                        .padding(.horizontal, PlatonLayout.space6)
                        .contentShape(Rectangle())
                    }
                } else {
                    exerciseKebabButton(index: index)
                }
            }
            // Patch 553: hold the header and drag.
            // Header only — note field/steppers below
            // never start it.
            .modifier(dragHandle ?? HoldDragHandle(gesture: nil))
            // Patch 687: press-and-hold header for the same
            // menu as the kebab. Hold-and-move still
            // reorders (Patch 570 precedent); tap unchanged.
            .platonContextMenu(isEnabled: !reorderDragging) {
                exerciseMenuItems(index: index)
            }
            .accessibilityActions {
                Button("Move exercise up") { _ = stepEditorExercise(at: index, direction: -1) }
                Button("Move exercise down") { _ = stepEditorExercise(at: index, direction: 1) }
            }
            // Patch 295: the note is editable here (it was
            // read-only text with no way to change or clear
            // it). Empty clears it; saves on submit and on
            // leaving, like the workout name.
            // Patch 504 (mockup A): the field only renders
            // when a note exists or "+ Note" opened it — no
            // giant empty box on every card.
            if !(exercise.note ?? "").isEmpty || expandedNoteIds.contains(exercise.id) {
                PlatonTextInput(placeholder: "Note (optional)", text: Binding(
                    get: { exercises.indices.contains(index) ? (exercises[index].note ?? "") : "" },
                    set: { newValue in
                        guard exercises.indices.contains(index) else { return }
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        exercises[index].note = trimmed.isEmpty ? nil : newValue
                    }
                ))
                .onSubmit { persist() }
            }
            // Patch 504 (mockup A layout, mockup C pill
            // colors): Sets / Reps from / Reps to in ONE row
            // of light-blue pills with blue numbers, instead
            // of three stacked grey stepper rows. Same
            // ranges, clamping and persist-or-rollback as
            // the steppers they replace.
            HStack(alignment: .top, spacing: PlatonLayout.space8) {
                EditDayStepperPill(label: "Sets", value: exercise.sets, range: 1...8) { newValue in
                    let before = exercises
                    exercises[index].sets = newValue
                    if !persist() { exercises = before }
                }
                EditDayStepperPill(label: "Reps from", value: exercise.repRangeLower, range: 1...30) { newValue in
                    let before = exercises
                    exercises[index].repRangeLower = min(newValue, exercises[index].repRangeUpper)
                    if !persist() { exercises = before }
                }
                EditDayStepperPill(label: "Reps to", value: exercise.repRangeUpper, range: 1...30) { newValue in
                    let before = exercises
                    exercises[index].repRangeUpper = max(newValue, exercises[index].repRangeLower)
                    if !persist() { exercises = before }
                }
            }
        }
        }
        // Patch 659: this row's reveal anchor (instance id,
        // never the library id) + the brief ring. Overlay
        // only — the card's layout and the hold-drag
        // height maths are untouched.
        .id(PlatonRevealAnchor.row(exercise.id))
        .platonRevealHighlight(newRowReveal.highlightedRowID == exercise.id)
    }

    /// Patch 563 (Apple-feel #8): the exercise-row ⋯ menu
    /// as a native `Menu` on the kebab — Swap (picker in
    /// swap mode), superset, Delete (removes the row, the
    /// old × behavior), descriptions as item subtitles.
    /// Sets/rep-range editing stays inline on the row and
    /// is not duplicated here.
    private func exerciseKebabButton(index: Int) -> some View {
        Menu {
            exerciseMenuItems(index: index)
        } label: {
            PlatonKebabGlyph()
        }
        .buttonStyle(PlatonPressOpacityStyle(dimsWhenDisabled: false)) // Patch 565: 564 drag-inert, no dim
        .disabled(reorderDragging)
        .accessibilityLabel("Exercise options")
    }

    /// Patch 687: one builder for kebab + press-and-hold.
    @ViewBuilder
    private func exerciseMenuItems(index: Int) -> some View {
            Button {
                // Patch 658: same resign chain as Add
                // exercise — name/note field included.
                PlatonKeyboard.resign()
                swapExerciseIndex = index
                showSwapPicker = true
            } label: {
                Label("Swap", systemImage: "arrow.left.arrow.right")
                Text("Replace this exercise with another from the library.")
            }
            // Patch 295: supersets can be created/removed
            // here (was preview/live only). Adjacent link
            // to the next exercise, the positional rule
            // every other surface uses.
            if exercises.indices.contains(index) {
                // Patch 331: grouped = either adjacent link.
                // Middle/last members could not be removed.
                let linkedForward = index + 1 < exercises.count && exercises[index].isSupersetWithNext
                let linkedBack = index > 0 && exercises[index - 1].isSupersetWithNext
                let linked = linkedForward || linkedBack
                if linked || index + 1 < exercises.count {
                    Button {
                        // Patch 546: using the superset menu
                        // anywhere retires its first-use tip.
                        SupersetCreationTip().invalidate(reason: .actionPerformed)
                        let before = exercises
                        if linked {
                            if index + 1 < exercises.count { exercises[index].isSupersetWithNext = false }
                            if index > 0 { exercises[index - 1].isSupersetWithNext = false }
                        } else {
                            exercises[index].isSupersetWithNext = true
                        }
                        if !persist() { exercises = before }
                    } label: {
                        Label(
                            linked ? "Remove from superset" : "Create superset with next",
                            systemImage: "bolt"
                        )
                        Text(linked
                            ? "Ungroup this exercise from its superset."
                            : "Group this exercise with the next one — one card, one rest timer.")
                    }
                }
            }
            Button(role: .destructive) {
                // Patch 295: confirm first.
                pendingDeleteExerciseIndex = index
            } label: {
                Label("Delete", systemImage: "trash")
                Text("Remove this exercise from the workout.")
            }
            .tint(PlatonColor.danger) // Patch 663: icon/ink red, not global volt
    }

    // MARK: - Patch 553 exercise hold-and-drag

    /// Commit a reorder draft (either surface) through
    /// the editor's checked persist — Edit day is the
    /// repeating program, so the new order is every week.
    /// An unchanged draft commits nothing.
    @discardableResult
    private func commitEditorReorderDraft(order: [Int], linked: [Bool]) -> Bool {
        guard order.count == exercises.count, linked.count == exercises.count,
              Set(order) == Set(exercises.indices) else { return false }
        if order == Array(exercises.indices),
           linked == exercises.map(\.isSupersetWithNext) {
            return true
        }
        // Patch 543: index-keyed row state must not point
        // at whichever exercise lands in the old slot.
        swapExerciseIndex = nil
        pendingDeleteExerciseIndex = nil
        return applyEditorReorder((order: order, linked: linked), animated: false)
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

    /// Patch 269: apply one `ExerciseReorder` permutation
    /// to the draft and persist it. Checked save: on
    /// failure the draft rolls back to the pre-drag order
    /// (the program object itself is rolled back by
    /// `platonSave`, and `platonSaveChecked` has already
    /// said so plainly), so the editor never shows an order
    /// that did not save.
    private func applyEditorReorder(_ result: (order: [Int], linked: [Bool])?, animated: Bool = true) -> Bool {
        guard let result, result.order.count == exercises.count else { return false }
        let before = exercises
        // Patch 553: hold-drag release already settled the
        // card; animating the commit too double-draws it.
        withAnimation(animated ? PlatonMotion.spring : nil) {
            exercises = result.order.enumerated().map { position, oldIndex in
                var row = before[oldIndex]
                row.isSupersetWithNext = result.linked[position]
                return row
            }
        }
        if !persist() {
            exercises = before
            return false
        }
        return true
    }

    /// Patch 269: accessibility move, one step.
    /// Patch 571 (#20): announces the landing position.
    private func stepEditorExercise(at index: Int, direction: Int) -> Bool {
        guard exercises.indices.contains(index) else { return false }
        let id = exercises[index].id
        let name = ExerciseLibrary.entry(
            forId: exercises[index].exerciseId)?.name ?? "Exercise"
        let moved = applyEditorReorder(ExerciseReorder.stepped(
            linkedWithNext: exercises.map(\.isSupersetWithNext),
            index: index, direction: direction))
        let position = exercises.firstIndex(where: { $0.id == id }) ?? index
        PlatonFeedback.announceReorder(
            name: name, position: position + 1,
            count: exercises.count, moved: moved)
        return moved
    }

    /// Immediate save (reference `renderPgmEditor`, L43214–43216:
    /// "Every change saves immediately"). Writes the current
    /// draft into the program and saves the context. Called
    /// from every structural mutation (rest toggle, delete,
    /// steppers, picker add) and from `onDisappear` (which also
    /// catches the name field — the name persists on submit and
    /// on leaving, not per keystroke). The day's stored id is
    /// preserved across saves (the old `save()` minted a fresh
    /// id on every commit). Patch 264: a rest day stores its
    /// name and exercise list under `isRest` (hidden, not
    /// deleted), so toggling back restores the day even after
    /// leaving the editor.
    ///
    /// FLAGGED COST (user decision if this is unacceptable):
    /// every structural edit is a SwiftData save, and there is
    /// no undo/Cancel — backing out keeps the edits. That is
    /// exactly the reference model (no Save button, no cancel),
    /// but it replaces the old explicit-commit safety net.
    /// `exercisesOverride` lets the picker caller persist the
    /// already-updated list in the same action that appends it.
    /// Patch 269: returns the checked save's result so the
    /// reorder handler can roll the draft back on failure.
    /// Not-loaded reports true (no write was attempted).
    /// Existing callers ignore the result.
    @discardableResult
    private func persist(exercisesOverride: [ProgramExercise]? = nil) -> Bool {
        guard loaded else { return true }
        var currentExercises = exercisesOverride ?? exercises
        // Patch 505: the last row never links forward —
        // a dangling link (imported, or its partner
        // deleted elsewhere) would group it with the
        // next exercise added to the day.
        if !currentExercises.isEmpty {
            currentExercises[currentExercises.count - 1].isSupersetWithNext = false
        }
        var days = program.days
        let existing = days.first { $0.weekday == weekday }
        // Patch 144 (F86): an empty training-day name falls
        // back to "Workout" on persist (the rest→training
        // toggle's convention), so a cleared name never
        // stores a blank label. Rest days keep the empty name.
        let trimmedName = workoutName.trimmingCharacters(in: .whitespaces)
        // Patch 264: a rest day HIDES its workout, it does not
        // delete it. The name and exercises stay stored under
        // `isRest`, so toggling back — in this visit or a later
        // one — restores the day exactly. Every reader already
        // branches on `isRest` for display (schedule row, day
        // card, summary), so nothing renders while rest. Only
        // Delete Workout clears a day. (Before, persist wrote
        // `[]`/"" for rest: the in-memory draft masked it until
        // the editor was left, then the day was empty for good.)
        var day = ProgramDay(
            weekday: weekday,
            workoutName: trimmedName.isEmpty ? (isRest ? "" : "Workout") : trimmedName,
            isRest: isRest,
            exercises: currentExercises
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
        return modelContext.platonSaveChecked()
    }
}

// MARK: - Add Workout (Patch 100)
//
// The "Add workout" menu + create-new-workout builder (spec,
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
/// +New builder (Patch 100, spec Dec 5 ~8:23 PM): "See warmup"
/// (outline, accent stroke, link-light text) + "Start workout"
/// (shared primary), side by side as in the reference create
/// screen, in the preview footer's geometry (52pt, sheet-bg,
/// top hairline). Shown only once ≥1 exercise exists; the
/// callers gate that. Start is disabled when the caller
/// supplied no start handler.
private struct DayOnlyFooterPills: View {
    var onWarmup: () -> Void
    var onStart: () -> Void
    var startDisabled: Bool = false
    /// Patch 613: clearance floor passed by the host.
    /// The day editor passes 118 only from the Workout
    /// tab (under the floating tab bar); the +New
    /// builder sheet keeps the default 0, so no blank
    /// strip under its pills.
    var clearanceFloor: CGFloat = 0

    var body: some View {
        HStack(spacing: PlatonLayout.space10) {
            // Patch 206 (F166): shared secondary geometry
            // (was a hand-rolled outline pill); the primary
            // style already dims when disabled.
            Button("See warmup", action: onWarmup)
                .platonSecondary()
                .frame(maxWidth: .infinity)
            Button("Start workout", action: onStart)
                .platonPrimary()
                .frame(maxWidth: .infinity)
                .disabled(startDisabled)
        }
        .padding(EdgeInsets(top: 14, leading: PlatonLayout.margin, bottom: 4, trailing: PlatonLayout.margin))
        // Patch 600: the footer pads ITSELF clear of
        // the floating tab bar. Patch 613: the
        // environment reserve still read 0 here on the
        // phone (Dec 28 audit), so the host passes an
        // explicit floor instead — 118 from the Workout
        // tab's Edit day, 0 in the builder sheet (no
        // blank strip). Before the background, so
        // sheetBg paints the reserved strip.
        .platonPushedFooterClearance(floor: clearanceFloor)
        .background(PlatonColor.sheetBg)
        .overlay(alignment: .top) {
            Rectangle().fill(PlatonColor.line).frame(height: 1)
        }
    }
}

/// Patch 283 (QA W51): the warmup content, shared by the
/// preview sheet and the day-editor / builder sheet so the
/// two surfaces can never drift apart again. The old code
/// was two fixed four-row lists (lower vs everything else),
/// a hardcoded "About 8 minutes", band pull-aparts whether
/// or not a band existed, and a lower-body check that
/// missed the library's LEGS group entirely.
///
/// The plan is derived from the day itself:
/// - Focus (push / pull / legs / upper / full body) comes
///   from the exercises' groups and primary muscles, with
///   the workout name only breaking ties. One stray
///   opposite-category exercise (rear delts on a pull day)
///   does not flip the day: a category needs a 3-to-1
///   majority to own a mixed day, otherwise the day reads
///   upper (push + pull) or full body (upper + lower).
/// - Lower detection covers LEGS and lower-body variants
///   by group and by primary muscle (quadriceps,
///   hamstrings, glutes, calves, adductors, hip flexors).
/// - Equipment is evidence-based: band work appears only
///   when the profile equipment tags or the day's own
///   exercises show a band, and is otherwise substituted
///   with a no-equipment movement. The cardio opener
///   names a bike / rower / treadmill only on the same
///   evidence, falls back to a choice of machines for a
///   machines-gym profile, and to a brisk walk otherwise.
/// - Every item carries a dose in sets and reps or time,
///   and the duration line is summed from the items
///   (including the ramp-up sets), never hardcoded.
struct WarmupPlan {
    var rows: [(String, String)]
    var subtitle: String
}

enum WarmupPlanner {
    private struct Item {
        var name: String
        var dose: String
        var seconds: Int
    }

    private enum Focus {
        case push, pull, legs, upper, full, general

        var label: String {
            switch self {
            case .push: return "Push focus"
            case .pull: return "Pull focus"
            case .legs: return "Legs focus"
            case .upper: return "Upper-body focus"
            case .full: return "Full-body focus"
            case .general: return "General mobility"
            }
        }
    }

    static func plan(exerciseIds: [String], workoutName: String, equipmentProfileTags: String) -> WarmupPlan {
        let entries = exerciseIds.compactMap { id in ExerciseLibrary.entry(forId: id) }
        let profileTags = Set(equipmentProfileTags.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty })
        let dayEquipment = Set(entries.flatMap(\.equipmentTagList).map { $0.lowercased() })
        let hasBand = profileTags.contains { $0.contains("band") }
            || dayEquipment.contains { $0.contains("band") }
        let focus = focus(entries: entries, workoutName: workoutName)
        let items = items(focus: focus, entries: entries, profileTags: profileTags,
                          dayEquipment: dayEquipment, hasBand: hasBand)
        let minutes = max(1, Int((Double(items.reduce(0) { $0 + $1.seconds }) / 60).rounded()))
        return WarmupPlan(
            rows: items.map { ($0.name, $0.dose) },
            subtitle: "\(focus.label) — about \(minutes) minute\(minutes == 1 ? "" : "s") before your first working set"
        )
    }

    // MARK: Focus detection

    private static func focus(entries: [ExerciseEntry], workoutName: String) -> Focus {
        var push = 0, pull = 0, lower = 0
        for entry in entries {
            switch category(entry) {
            case .push: push += 1
            case .pull: pull += 1
            case .legs: lower += 1
            case .upper, .full, .general: break
            }
        }
        let name = workoutName.lowercased()
        if push == 0 && pull == 0 && lower == 0 {
            if name.contains("push") { return .push }
            if name.contains("pull") { return .pull }
            if name.contains("leg") || name.contains("lower") { return .legs }
            if name.contains("upper") { return .upper }
            if name.contains("full") { return .full }
            return .general
        }
        // An explicit name wins when its category is at
        // least tied for the plurality (a "Push" day with a
        // rear-delt row is still a push day).
        let plurality = max(push, pull, lower)
        if name.contains("push"), push == plurality { return .push }
        if name.contains("pull"), pull == plurality { return .pull }
        if (name.contains("leg") || name.contains("lower")), lower == plurality { return .legs }
        if name.contains("upper"), lower == 0 { return .upper }
        if name.contains("full"), lower > 0, push + pull > 0 { return .full }

        let upperCount = push + pull
        if lower > 0 && upperCount > 0 {
            if lower >= 3 * upperCount { return .legs }
            if upperCount < 3 * lower { return .full }
            // Upper-owned mixed day: fall through to the
            // push/pull split below.
        } else if lower > 0 {
            return .legs
        }
        if push > 0 && pull > 0 {
            if push >= 3 * pull { return .push }
            if pull >= 3 * push { return .pull }
            return .upper
        }
        return push > 0 ? .push : .pull
    }

    /// One exercise's category. Group first (LEGS and
    /// lower-body variants included), primary muscles as
    /// the fallback for FUNCTIONAL / CARDIO / RECOVERY /
    /// ABS rows whose group says nothing about the day.
    private static func category(_ entry: ExerciseEntry) -> Focus {
        let group = entry.group.uppercased()
        // Core / neck / recovery rows never set the day's
        // focus (an abs row's hip-flexor primary would
        // otherwise read as a legs day).
        if group.contains("ABS") || group.contains("CORE")
            || group.contains("NECK") || group.contains("RECOVERY") {
            return .general
        }
        if group.contains("LEG") || group.contains("LOWER") || group.contains("QUAD")
            || group.contains("HAMSTRING") || group.contains("GLUTE") || group.contains("CALV") {
            return .legs
        }
        if group.contains("CHEST") || group.contains("SHOULDER") || group.contains("TRICEP") {
            return .push
        }
        if group.contains("BACK") || group.contains("BICEP") || group.contains("FOREARM") {
            return .pull
        }
        let muscles = Set(entry.primaryMuscles.map { $0.lowercased() })
        let lowerMuscles: Set<String> = ["quadriceps", "hamstrings", "glutes", "gluteus medius",
                                         "calves", "adductors", "hip flexors"]
        let pushMuscles: Set<String> = ["pec major", "anterior deltoid", "lateral deltoid",
                                        "triceps", "serratus"]
        let pullMuscles: Set<String> = ["lats", "rhomboids", "traps", "upper back",
                                        "posterior deltoid", "biceps", "brachialis",
                                        "brachioradialis"]
        if !muscles.isDisjoint(with: lowerMuscles) { return .legs }
        if !muscles.isDisjoint(with: pushMuscles) { return .push }
        if !muscles.isDisjoint(with: pullMuscles) { return .pull }
        return .general
    }

    // MARK: Routine items

    private static func items(focus: Focus, entries: [ExerciseEntry],
                              profileTags: Set<String>, dayEquipment: Set<String>,
                              hasBand: Bool) -> [Item] {
        var items = [opener(focus: focus, profileTags: profileTags, dayEquipment: dayEquipment)]
        let armCircles = Item(name: "Arm circles", dose: "1 × 10 each way", seconds: 30)
        let catCow = Item(name: "Cat-cow", dose: "1 × 8 reps", seconds: 45)
        // Band work only on positive band evidence; the
        // substitute needs no equipment at all.
        func bandOr(_ substitute: Item) -> Item {
            hasBand
                ? Item(name: "Band pull-aparts", dose: "2 × 12 reps", seconds: 75)
                : substitute
        }
        let scapSqueezes = Item(name: "Standing scapular squeezes", dose: "2 × 10 reps", seconds: 60)

        switch focus {
        case .push:
            items += [armCircles,
                      bandOr(Item(name: "Scapular push-ups", dose: "2 × 8 reps", seconds: 60)),
                      catCow,
                      Item(name: "Wrist circles", dose: "1 × 10 each way", seconds: 30)]
        case .pull:
            items += [armCircles, bandOr(scapSqueezes), catCow]
            if dayEquipment.contains(where: { $0.contains("pull-up bar") || $0.contains("pull up bar") }) {
                items.append(Item(name: "Dead hang", dose: "2 × 20 sec", seconds: 70))
            } else {
                items.append(Item(name: "Overhead lat stretch", dose: "1 × 30 sec each side", seconds: 60))
            }
        case .legs:
            // Activation and mobility follow the day's
            // dominant lower muscles.
            let muscles = Set(entries.flatMap(\.primaryMuscles).map { $0.lowercased() })
            let groups = Set(entries.map { $0.group.uppercased() })
            let calfLed = groups == ["CALVES"]
            items.append(Item(name: "Bodyweight squats", dose: "2 × 8 reps", seconds: 75))
            items.append(Item(name: "Leg swings, front-to-back", dose: "1 × 10 each side", seconds: 60))
            if muscles.contains("quadriceps") || groups.contains("QUADRICEPS") {
                items.append(Item(name: "Ankle rocks", dose: "1 × 10 each side", seconds: 50))
            } else {
                items.append(Item(name: "Hip openers", dose: "1 × 8 each side", seconds: 50))
            }
            if calfLed {
                items.append(Item(name: "Standing calf raises", dose: "2 × 12 reps", seconds: 75))
            } else if muscles.isDisjoint(with: ["glutes", "hamstrings", "gluteus medius"]) {
                items.append(Item(name: "Reverse lunges", dose: "1 × 6 each side", seconds: 60))
            } else {
                items.append(Item(name: "Glute bridges", dose: "2 × 10 reps", seconds: 75))
            }
        case .upper:
            items += [armCircles, bandOr(scapSqueezes),
                      Item(name: "Wall slides", dose: "2 × 8 reps", seconds: 75),
                      catCow]
        case .full:
            items += [catCow,
                      Item(name: "World's greatest stretch", dose: "1 × 4 each side", seconds: 90),
                      Item(name: "Bodyweight squats", dose: "1 × 8 reps", seconds: 40),
                      bandOr(scapSqueezes)]
        case .general:
            items += [catCow,
                      Item(name: "World's greatest stretch", dose: "1 × 4 each side", seconds: 90),
                      Item(name: "Glute bridges", dose: "2 × 10 reps", seconds: 75),
                      armCircles]
        }

        if let first = entries.first {
            if first.group.uppercased().contains("CARDIO") {
                items.append(Item(name: "Build-up: \(first.name)", dose: "2 × 1 min", seconds: 150))
            } else {
                items.append(Item(name: "Ramp-up sets: \(first.name)", dose: "2 light sets", seconds: 120))
            }
        }
        return items
    }

    /// The cardio opener names equipment only on evidence
    /// (the day's exercises, or a machines-gym profile
    /// offering a choice); otherwise it is a walk, which
    /// needs nothing.
    private static func opener(focus: Focus, profileTags: Set<String>,
                               dayEquipment: Set<String>) -> Item {
        let name: String
        if focus == .pull, dayEquipment.contains(where: { $0.contains("rowing") || $0.contains("rower") }) {
            name = "Easy rower"
        } else if dayEquipment.contains(where: { $0.contains("bike") }) {
            name = "Easy bike"
        } else if dayEquipment.contains(where: { $0.contains("treadmill") }) {
            name = "Incline walk"
        } else if profileTags.contains("machine") {
            name = (focus == .legs || focus == .full || focus == .general)
                ? "Easy bike or incline walk" : "Easy bike or rower"
        } else {
            name = "Brisk walk or marching in place"
        }
        return Item(name: name, dose: "3 min", seconds: 180)
    }
}

/// The warmup sheet for the footer pills (Patch 283,
/// QA W51): rows and duration from the shared
/// `WarmupPlanner` above, resolved from the current
/// exercises and the profile's equipment tags. The
/// preview sheet reads the same planner, so both
/// surfaces show the same routine for the same day.
private struct DayWarmupSheetView: View {
    var exerciseIds: [String]
    var workoutName: String

    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [Profile]

    private var warmupPlan: WarmupPlan {
        WarmupPlanner.plan(exerciseIds: exerciseIds, workoutName: workoutName,
                           equipmentProfileTags: profiles.first?.equipmentProfileTags ?? "")
    }

    var body: some View {
        PlatonSheetScaffold(title: "Warmup", onDismiss: { dismiss() }, cancelLabel: nil) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Before \(workoutName.trimmingCharacters(in: .whitespaces).isEmpty ? "Workout" : workoutName)")
                    .platonFont(PlatonType.title2, weight: .bold)
                    .tracking(PlatonType.trackingValue)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, PlatonLayout.gap)
                Text(warmupPlan.subtitle)
                    .platonFont(PlatonType.body, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space4)
                VStack(spacing: 0) {
                    ForEach(Array(warmupPlan.rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Rectangle().fill(PlatonColor.line).frame(height: 1)
                        }
                        HStack(spacing: PlatonLayout.space11) {
                            Text(row.0)
                                .platonFont(PlatonType.body, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                            Spacer()
                            Text(row.1)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        .padding(.vertical, PlatonLayout.gap)
                    }
                }
                .padding(.top, PlatonLayout.gap)
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
        }
    }
}

/// The "Add workout" menu (Patch 100, spec Dec 5, 2026):
/// a partial-sheet menu over the schedule, replacing the
/// direct open of the day editor from "Add workout". Header
/// "Add workout" + subline "Choose from an existing program,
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
    /// Called when "Start workout" is tapped in the builder's
    /// footer pills. The schedule caller owns starting (QO
    /// gate + live workout); forwarded to the builder.
    var onStartWorkout: (() -> Void)? = nil
    /// Patch 547: second-workout mode (completed day).
    /// Non-nil repeat name shows the Repeat shortcut on
    /// top; picks start a fresh live workout through
    /// `onStartSecondWorkout` and write NO day plan —
    /// the recorded session and repeating program are
    /// untouched. Nil = the ordinary Add workout menu.
    var repeatWorkoutName: String? = nil
    var onRepeatWorkout: (() -> Void)? = nil
    var onStartSecondWorkout: ((String, [ProgramExercise]) -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]
    @Query private var dayAdditions: [DayPlanAddition]
    @Query private var dayNames: [DayPlanName]

    @State private var query = ""
    @State private var expandedProgramIds: Set<PersistentIdentifier> = []
    /// Patch 667: cards the user collapsed by hand — the
    /// default-open card is derived (below), so collapsing
    /// it needs its own record or the derivation would
    /// reopen it on the next render.
    @State private var collapsedProgramIds: Set<PersistentIdentifier> = []
    @State private var showBuilder = false
    @State private var builderSaved = false
    /// Patch 295: pick staged while the merge/rename
    /// confirmation is up (the date already has a day-only
    /// workout or a template workout).
    @State private var pendingPick: ProgramDay?
    /// Patch 667: the staged pick's source line ("Mon ·
    /// 6-Day"), so the merge confirmation names which
    /// same-named workout is being added.
    @State private var pendingPickSource = ""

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

    /// Patch 667: the program card that opens by itself
    /// so the sheet does not sit mostly empty (the
    /// video's bottom-half dead space) — the active
    /// program, else the first saved program, either way
    /// only when it actually has workouts to show; an
    /// active program with no training days falls through
    /// to the first program that has some. Derived from
    /// the stored days (not the search-filtered list), so
    /// typing cannot move the default, and read-only: no
    /// program is activated, renamed, merged or deleted
    /// to choose it.
    private var defaultExpandedProgramId: PersistentIdentifier? {
        let candidates = programs.filter(PickerWorkoutSource.hasPickableWorkout)
        return (candidates.first(where: { $0.isActive }) ?? candidates.first)?
            .persistentModelID
    }

    /// Patch 667: searching still expands every shown
    /// program; otherwise a card is open when the user
    /// opened it or it is the default-open card and the
    /// user has not collapsed it by hand.
    private func isExpanded(_ program: TrainingProgram) -> Bool {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        if expandedProgramIds.contains(program.persistentModelID) { return true }
        return program.persistentModelID == defaultExpandedProgramId
            && !collapsedProgramIds.contains(program.persistentModelID)
    }

    /// Patch 667: one toggle for the derived default —
    /// collapsing records the hand-collapse (and clears
    /// any hand-open), opening does the reverse.
    private func toggleExpansion(_ program: TrainingProgram) {
        PlatonDisclosure.toggle {
            if isExpanded(program) {
                expandedProgramIds.remove(program.persistentModelID)
                collapsedProgramIds.insert(program.persistentModelID)
            } else {
                collapsedProgramIds.remove(program.persistentModelID)
                expandedProgramIds.insert(program.persistentModelID)
            }
        }
    }

    var body: some View {
        PlatonSheet {
            PlatonInstantNavigationStack {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if let repeatWorkoutName {
                                Button {
                                    onRepeatWorkout?()
                                } label: {
                                    HStack(spacing: PlatonLayout.space10) {
                                        Image(systemName: "arrow.counterclockwise")
                                            .platonFont(PlatonType.body, weight: .semibold)
                                            .foregroundStyle(PlatonColor.accent)
                                        VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                                            Text("Repeat \(repeatWorkoutName)")
                                                .platonFont(PlatonType.body, weight: .semibold)
                                                .foregroundStyle(PlatonColor.text)
                                            Text("Same exercises, fresh sets")
                                                .platonFont(PlatonType.sub, weight: .medium)
                                                .foregroundStyle(PlatonColor.muted)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                                            .foregroundStyle(PlatonColor.faint)
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PlatonPressOpacityStyle())
                                .padding(.top, PlatonLayout.gap)
                            }
                            Text(repeatWorkoutName == nil
                                 ? "Choose from an existing program, or create a new one."
                                 : "Or choose any other workout, or build a new one with + New.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                                .padding(.top, PlatonLayout.gap)
                            Text("For \(date.formatted(date: .abbreviated, time: .omitted))")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.top, PlatonLayout.space4)
                            PlatonSearchField(placeholder: "Search workouts...", text: $query)
                                .padding(.top, PlatonLayout.gap)
                            if programs.isEmpty {
                                // Patch 100 Delta 3 (beauty #11):
                                // avatar form. Creating a workout
                                // happens from this screen's own
                                // flows — no destination invented.
                                PlatonEmptyState(icon: "philosopher", title: "No saved programs", message: "No saved programs yet — create a new workout to get started.")
                                .padding(.top, PlatonLayout.gap)
                            } else if filteredPrograms.isEmpty {
                                // Patch 535: proper empty state;
                                // Clear search clears the query
                                // only (the filtered list
                                // recomputes from it).
                                PlatonEmptyState(
                                    icon: "magnifyingglass",
                                    title: "No workouts match \"\(query.trimmingCharacters(in: .whitespacesAndNewlines))\"",
                                    message: "Check the spelling, or try fewer words.",
                                    compact: true,
                                    actionTitle: "Clear search",
                                    action: { query = "" }
                                )
                                .padding(.top, PlatonLayout.gap)
                            } else {
                                VStack(spacing: PlatonLayout.gap) {
                                    ForEach(filteredPrograms) { program in
                                        programCard(program)
                                    }
                                }
                                .padding(.top, PlatonLayout.gap)
                            }
                        }
                        .padding(.horizontal, PlatonLayout.margin)
                        // Patch 657: sheet bottom — margin,
                        // not the 106pt tab-pill clearance
                        // (no tab pill inside a sheet).
                        .padding(.bottom, PlatonLayout.margin)
                    }
                }
                .navigationDestination(isPresented: $showBuilder) {
                    AddWorkoutBuilderView(
                        date: date,
                        isPushed: true,
                        onSaved: { builderSaved = true },
                        onStartWorkout: onStartWorkout,
                        onStartBuiltWorkout: onStartSecondWorkout
                    )
                }
                // Shared `.sheet-top` chrome, `paintsField:
                // false`: sheet-presented, so the sheet's
                // `sheetBg` governs. The "+ New" pill (44pt)
                // opens the builder.
                .platonSheetTopChrome(title: repeatWorkoutName == nil ? "Add workout" : "Start another workout", paintsField: false, exit: .close("Close")) { // Patch 570 (#14): sheet root
                    Button("+ New") { showBuilder = true }
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.accent)
                        .padding(.horizontal, PlatonLayout.pillPadH)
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
                // Patch 295: merge/rename confirmation.
                // Patch 568: native confirm (nothing is
                // removed, so not destructive red).
                .overlay {
                    Color.clear.platonDialogHost()
                        .platonNativeConfirm(
                            isPresented: platonAlertBinding($pendingPick),
                            title: "Add to this day?",
                            message: pendingPick.flatMap { picked in
                                existingDayDescription.map { existing in
                                    "This day already has \(existing). Adding \(picked.workoutName) (\(pendingPickSource)) renames the day to \(picked.workoutName) and merges its exercises in — exercises already there are not duplicated, and nothing is removed. Your repeating program is unchanged."
                                }
                            } ?? "",
                            confirmLabel: "Add and merge",
                            destructive: false,
                            onConfirm: {
                                if let picked = pendingPick {
                                    pickWorkout(picked)
                                }
                            },
                            clear: { pendingPick = nil; pendingPickSource = "" })
                }
            }
        }
        // Patch 602: no Done pill — swipe the keyboard
        // down or tap a row (Apple way).
    }

    /// One expandable program card: chevron + name + "N
    /// workouts" count; expanded, its non-rest days in
    /// Monday-first order. Searching expands every shown
    /// program so matches are visible without tapping.
    private func programCard(_ program: TrainingProgram) -> some View {
        let workouts = menuWorkouts(for: program)
        // Patch 667: derived default-open card included.
        let expanded = isExpanded(program)
        return PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: PlatonLayout.gapRow) {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                // Patch 569 (#12): shared disclosure — the
                // card cut and the chevron swapped glyph.
                toggleExpansion(program)
            } label: {
                HStack(spacing: PlatonLayout.space10) {
                    Image(systemName: "chevron.right")
                        .platonDisclosureChevron(expanded: expanded, pointsRightWhenCollapsed: true)
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.faint)
                        .frame(width: 20)
                    Text(program.name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Text("\(workouts.count) workout\(workouts.count == 1 ? "" : "s")")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            if expanded {
                ForEach(workouts) { day in
                    Button {
                        // Patch 547: second-workout mode —
                        // start fresh, write no day plan,
                        // no merge confirmation.
                        if let onStartSecondWorkout {
                            let name = day.workoutName.trimmingCharacters(in: .whitespacesAndNewlines)
                            onStartSecondWorkout(name.isEmpty ? "Workout" : name, day.exercises)
                        } else if existingDayDescription != nil {
                            // Patch 295: merging into / renaming
                            // an existing day confirms first.
                            pendingPick = day
                            pendingPickSource = PickerWorkoutSource.label(day: day, program: program)
                        } else {
                            pickWorkout(day)
                        }
                    } label: {
                        // Patch 667: shared annotated label
                        // (name over "Mon · Program") — the
                        // same row the template picker shows.
                        PickerWorkoutRowLabel(day: day, program: program)
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    if day.id != workouts.last?.id {
                        Rectangle()
                            .fill(PlatonColor.line)
                            .frame(height: 1)
                    }
                }
                .padding(.top, PlatonLayout.space4)
            }
        }
        }
    }

    /// A program's pickable workouts: non-rest days, in
    /// Monday-first order. Rest days are not listed.
    /// Patch 295: while searching, only matching workouts
    /// are listed (unless the program name matched).
    private func menuWorkouts(for program: TrainingProgram) -> [ProgramDay] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return program.days
            .filter { day in
                guard !day.isRest else { return false }
                guard !trimmed.isEmpty else { return true }
                return program.name.lowercased().contains(trimmed)
                    || day.workoutName.lowercased().contains(trimmed)
            }
            .sorted { (($0.weekday + 5) % 7) < (($1.weekday + 5) % 7) }
    }

    /// Patch 295: what picking would merge into / rename —
    /// nil when the date is a clean rest day with nothing
    /// day-only stored, so the pick goes straight through.
    private var existingDayDescription: String? {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: date)
        let storedName = dayNames.first { calendar.startOfDay(for: $0.date) == dayStart }.flatMap { $0.name.isEmpty ? nil : $0.name }
        let storedCount = dayAdditions.filter { calendar.startOfDay(for: $0.date) == dayStart }.count
        if let storedName {
            return "\(storedName) (\(storedCount) day-only \(storedCount == 1 ? "exercise" : "exercises"))"
        }
        if storedCount > 0 {
            return "\(storedCount) day-only \(storedCount == 1 ? "exercise" : "exercises") already added"
        }
        if let active = programs.first(where: { $0.isActive }),
           let templateDay = active.day(forWeekday: weekday), !templateDay.isRest {
            let label = templateDay.workoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Workout" : templateDay.workoutName
            return "\(label) (\(templateDay.exercises.count) \(templateDay.exercises.count == 1 ? "exercise" : "exercises"))"
        }
        return nil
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
        // Patch 529: picking onto a this-week-only override
        // date (drag reorder) replaces that date's whole
        // assignment — its stored exercises go, the template
        // stays ignored, and nothing merges underneath.
        let replacesTemplate = dayNames.contains {
            calendar.startOfDay(for: $0.date) == dayStart && $0.replacesTemplate == true
        }
        if replacesTemplate {
            for record in existingDayOnly {
                modelContext.delete(record)
            }
            existingIds = []
        }
        for record in dayNames where calendar.startOfDay(for: record.date) == dayStart {
            modelContext.delete(record)
        }
        let name = day.workoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        modelContext.insert(DayPlanName(
            date: dayStart,
            name: name.isEmpty ? "Workout" : name,
            isRestOverride: replacesTemplate ? false : nil,
            replacesTemplate: replacesTemplate ? true : nil
        ))
        var orderIndex = (existingDayOnly.map(\.orderIndex).max() ?? -1) + 1
        // Patch 505: decide copies first — a copied row
        // keeps its superset link only when the next
        // source exercise is copied too. A deduped group
        // mate used to leave the link pointing at
        // whatever copied exercise followed.
        var willCopy: [Bool] = []
        var seenIds = existingIds
        for exercise in day.exercises {
            let copy = !seenIds.contains(exercise.exerciseId)
            willCopy.append(copy)
            if copy { seenIds.insert(exercise.exerciseId) }
        }
        for (index, exercise) in day.exercises.enumerated() where willCopy[index] {
            modelContext.insert(DayPlanAddition(
                date: dayStart,
                exerciseId: exercise.exerciseId,
                sets: exercise.sets,
                repRangeLower: exercise.repRangeLower,
                repRangeUpper: exercise.repRangeUpper,
                note: exercise.note,
                isSupersetWithNext: exercise.isSupersetWithNext
                    && index + 1 < day.exercises.count
                    && willCopy[index + 1],
                orderIndex: orderIndex
            ))
            orderIndex += 1
            existingIds.insert(exercise.exerciseId)
        }
        // Patch 295: stay open on a failed save.
        guard modelContext.platonSaveChecked() else { return }
        onSaved()
        dismiss()
    }
}

/// The +New builder (Patch 100, spec Dec 5, 2026): a pushed
/// page replacing the day editor for the Add-workout flow.
/// Day kicker ("Tomorrow's Workout" style), editable
/// workout-name field, "Target muscles" card, exercise count +
/// Undo, "+ Add exercise" opening the shared library picker,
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
    /// Called when "Start workout" is tapped in the footer
    /// pills, after the draft is persisted day-only. The
    /// caller owns starting; nil disables the pill.
    var onStartWorkout: (() -> Void)? = nil
    /// Patch 547: second-workout Start — hands the draft
    /// (name + exercises) to the caller to start fresh
    /// WITHOUT persisting day-only rows, so the day's
    /// recorded session and plan stay untouched. Nil =
    /// ordinary builder (persist, then start).
    var onStartBuiltWorkout: ((String, [ProgramExercise]) -> Void)? = nil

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
    /// Patch 295: Save/Start staged while the overwrite
    /// confirmation is up (the date already has a day-only
    /// workout this draft would replace).
    @State private var pendingSaveAction: String?
    /// Patch 553: hold-and-drag lifted (scroll freeze).
    @State private var reorderDragging = false
    /// Patch 659: reveal + ring the just-added exercise
    /// once the picker sheet has dismissed (see
    /// `PlatonNewRowReveal` in Design.swift).
    @StateObject private var newRowReveal = PlatonNewRowReveal()
    @State private var revealScrollProxy: ScrollViewProxy?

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

    /// Patch 512: row ids of this date's template day. A
    /// day-only record carrying one of these ids is a
    /// Patch 505 date-scoped superset-link override for
    /// that template row — not a builder exercise — so
    /// Save preserves it and the replace warning does
    /// not count it as a day-only exercise.
    private var templateRowIds: Set<UUID> {
        let weekday = Calendar.current.component(.weekday, from: date)
        guard let active = programs.first(where: { $0.isActive }),
              let templateDay = active.day(forWeekday: weekday)
        else { return [] }
        return Set(templateDay.exercises.map(\.id))
    }

    /// Patch 295: the day-only workout already stored for
    /// this date, which Save would replace wholesale.
    private var existingDayOnlyDescription: String? {
        let storedName = dayNames.first { Calendar.current.startOfDay(for: $0.date) == dayStart }.flatMap { $0.name.isEmpty ? nil : $0.name }
        let storedCount = dayAdditions.filter {
            Calendar.current.startOfDay(for: $0.date) == dayStart
                && !templateRowIds.contains($0.rowId)
        }.count
        guard storedName != nil || storedCount > 0 else { return nil }
        if let storedName {
            return "\(storedName) (\(storedCount) \(storedCount == 1 ? "exercise" : "exercises"))"
        }
        return "\(storedCount) day-only \(storedCount == 1 ? "exercise" : "exercises")"
    }

    var body: some View {
        if isPushed {
            PlatonSheet {
                builderContent
                    .platonSheetTopChrome(title: "New workout", paintsField: true)
            }
        } else {
            PlatonSheet {
                PlatonInstantNavigationStack {
                    builderContent
                        .platonSheetTopChrome(title: "New workout", paintsField: false)
                }
            }
        }
    }

    private var builderContent: some View {
        // Patch 659: the reader only lends its proxy to
        // the reveal (captured below); layout unchanged.
        ScrollViewReader { proxy in
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Day kicker (reference create screen).
                    // Patch 504.1: same eyebrow as Edit day's
                    // weekday (was sub semibold — the two
                    // editing windows did not match).
                    Text(addWorkoutDayLabel(for: date).uppercased())
                        .platonEyebrow()
                        .padding(.top, PlatonLayout.gap)
                    // Editable workout-name field, full width.
                    PlatonTextInput(placeholder: "Enter workout name", text: $workoutName)
                        .frame(maxWidth: .infinity)
                        .padding(.top, PlatonLayout.space8)
                    // "Target muscles" card: the existing
                    // preview row (muscle name + % with the
                    // muscle-art tiles — Platón's own artwork,
                    // nothing invented). NOTE: that row's doc
                    // says preview-only; the spec requires this
                    // card in the builder, so the builder is the
                    // second surface that renders it. Empty
                    // state: the placeholder card, with no
                    // muscles claimed.
                    if targets.isEmpty {
                        // Patch 504: eyebrow heading, same as
                        // Edit day (mockup A).
                        Text("TARGET MUSCLES")
                            .platonEyebrow()
                            .padding(.top, PlatonLayout.gap)
                        PlatonCard(density: .flat, flatFill: PlatonColor.surface) {
                            Text("Add an exercise to see the muscles this workout targets.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                        }
                            .padding(.top, PlatonLayout.gap)
                    } else {
                        DayTargetMusclesRow(targets: targets, fitsOnScreen: true)
                    }
                    // Exercise count + Undo (reference: "1
                    // exercise  +  Undo" top-right). Undo
                    // removes the last added exercise.
                    HStack(spacing: PlatonLayout.space10) {
                        Text("\(exercises.count) exercise\(exercises.count == 1 ? "" : "s")")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.muted)
                        Spacer()
                        if !exercises.isEmpty {
                            Button("Undo") {
                                exercises.removeLast()
                                // Patch 505: never leave a
                                // forward link on the new
                                // last row.
                                if !exercises.isEmpty {
                                    exercises[exercises.count - 1].isSupersetWithNext = false
                                }
                            }
                                // Patch 504.1: text-action role
                                // (sub semibold), like Done/+ Note.
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                                .frame(minHeight: 44)
                                .padding(.horizontal, PlatonLayout.margin)
                                .contentShape(Rectangle())
                        }
                    }
                    .padding(.top, PlatonLayout.space8)
                    // Patch 553: hold a header and drag —
                    // draft only, nothing saves on release.
                    HoldDragReorderList(
                        items: programExerciseUnits(exercises),
                        spacing: PlatonLayout.gapRow,
                        accessibilityName: { $0.name },
                        onDraggingChanged: { dragging in
                            reorderDragging = dragging
                        },
                        onCommit: { from, to, _ in
                            guard let result = programUnitMove(
                                exercises: exercises,
                                fromUnit: from, toUnit: to)
                            else { return false }
                            exercises = result.order.map { index in
                                var exercise = exercises[index]
                                exercise.isSupersetWithNext =
                                    result.linked[result.order.firstIndex(of: index) ?? 0]
                                return exercise
                            }
                            return true
                        },
                        gestureOnWholeRow: false
                    ) { unit, _, handle in
                        VStack(spacing: PlatonLayout.gapRow) {
                            ForEach(unit.indices, id: \.self) { index in
                                builderExerciseRow(index: index, dragHandle: handle)
                            }
                        }
                    }
                    .padding(.top, PlatonLayout.space8)
                    // "+ Add exercise" opens the shared library
                    // in pick mode (the 99.11 browser).
                    // Patch 658: resign the builder name
                    // field before the picker presents
                    // (see `PlatonKeyboard`).
                    Button("+ Add exercise") {
                        PlatonKeyboard.resign()
                        showPicker = true
                    }
                        .platonSecondary()
                        .padding(.top, PlatonLayout.space12)
                        // Patch 659: the reveal scrolls
                        // here — the new row sits directly
                        // above this button. (Save workout
                        // below it may sit one short scroll
                        // further; the footer pills stay
                        // pinned either way.)
                        .id(PlatonRevealAnchor.addButton)
                    if exercises.isEmpty {
                        Text("Tap here to start building your workout by adding your first exercise")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.top, PlatonLayout.space8)
                    }
                    // Patch 547: no Save in second-workout
                    // mode — saving would replace the
                    // completed day's plan. Start only.
                    if onStartBuiltWorkout == nil {
                        Button("Save workout") { requestSave(action: "save") }
                            .platonPrimary()
                            .disabled(exercises.isEmpty)
                            .accessibilityHint(exercises.isEmpty ? "Add your first exercise before saving." : "")
                            .padding(.top, PlatonLayout.space11)
                    }
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
            }
            // Footer pills (spec): appear once ≥1 exercise
            // exists, hidden at 0 — pinned below the ScrollView.
            if !exercises.isEmpty {
                DayOnlyFooterPills(
                    onWarmup: { showWarmup = true },
                    onStart: { requestSave(action: "start") },
                    startDisabled: onStartWorkout == nil && onStartBuiltWorkout == nil
                )
                .animation(PlatonMotion.spring, value: exercises.count)
            }
        }
        .onAppear { revealScrollProxy = proxy }
        }
        // Patch 659: reveal in `onDismiss`, after the
        // sheet's slide — never during it.
        .sheet(isPresented: $showPicker, onDismiss: {
            newRowReveal.revealStaged(
                proxy: revealScrollProxy,
                target: .addButton,
                isDragging: reorderDragging)
        }) {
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
                let newExercise = ProgramExercise(exerciseId: entry.id, sets: 3, repRangeLower: range.lowerBound, repRangeUpper: range.upperBound)
                exercises.append(newExercise)
                // Patch 659: stage the new row's instance
                // id; the reveal runs when the picker
                // finishes dismissing.
                newRowReveal.stage(rowID: newExercise.id, name: entry.name)
            }, addedIds: Set(exercises.map(\.exerciseId)).union(templateExerciseIds))
        }
        .platonInstantTransition(value: showPicker) // Patch 324
        .sheet(isPresented: $showWarmup) {
            DayWarmupSheetView(
                exerciseIds: exercises.map(\.exerciseId),
                workoutName: workoutName
            )
        }
        .platonInstantTransition(value: showWarmup) // Patch 324
        // Patch 295: overwrite confirmation.
        // Patch 568: native destructive confirm.
        .overlay {
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: platonAlertBinding($pendingSaveAction),
                    title: "Replace this day's workout?",
                    message: existingDayOnlyDescription.map { existing in
                        "This day already has \(existing) added for this date only. Saving replaces it with this new workout — the old day-only exercises are deleted. Your repeating program and recorded workouts are unchanged. This cannot be undone."
                    } ?? "",
                    confirmLabel: "Replace workout",
                    destructive: true,
                    onConfirm: {
                        if let action = pendingSaveAction {
                            performSave(action: action)
                        }
                    },
                    clear: { pendingSaveAction = nil })
        }
        .scrollDisabled(reorderDragging)
    }

    /// Patch 546/563: the builder row menu — Create/Remove
    /// superset with next + Delete (mockup A) as a native
    /// Menu on the kebab. Draft-only: nothing persists
    /// until Save/Start, as before.
    private func builderDraftMenu(index: Int) -> DraftSupersetMenuButton {
        let links = exercises.map(\.isSupersetWithNext)
        let nextName = index + 1 < exercises.count
            ? ExerciseLibrary.entry(forId: exercises[index + 1].exerciseId)?.name
                ?? exercises[index + 1].exerciseId
            : nil
        return DraftSupersetMenuButton(
            linked: SupersetDraftLink.isLinked(links, at: index),
            nextName: nextName,
            deleteDescription: "Remove this exercise from the workout.",
            onToggle: {
                SupersetCreationTip().invalidate(reason: .actionPerformed)
                guard exercises.indices.contains(index) else { return }
                let toggled = SupersetDraftLink.toggling(
                    exercises.map(\.isSupersetWithNext), at: index)
                for position in exercises.indices {
                    exercises[position].isSupersetWithNext = toggled[position]
                }
            },
            onDelete: {
                guard exercises.indices.contains(index) else { return }
                // Patch 505: deleting a group's last
                // member clears the link into it, or
                // the previous exercise groups with
                // whatever follows.
                if !exercises[index].isSupersetWithNext, index > 0 {
                    exercises[index - 1].isSupersetWithNext = false
                }
                exercises.remove(at: index)
            }
        )
    }

    private func builderMenuButton(index: Int) -> some View {
        builderDraftMenu(index: index)
            .disabled(reorderDragging)
    }

    /// One builder exercise row: the day-editor `.exrow`
    /// geometry (surface, radius 24, 60×60 thumb tile, name +
    /// "muscle · equipment" subline) with the same steppers
    /// (sets 1...8, reps 1...30, clamped) and, Patch 546,
    /// the ⋮ superset menu (Create/Remove with next +
    /// Delete, mockup A) replacing the × delete circle.
    /// Draft-only: stepper/menu changes do NOT persist
    /// until Save/Start.
    private func builderExerciseRow(index: Int, dragHandle: HoldDragHandle? = nil) -> some View {
        let exercise = exercises[index]
        // Patch 512: entry(forId:) resolves removed/merged
        // ids — never a raw slug in an existing row.
        let name = ExerciseLibrary.entry(forId: exercise.exerciseId)?.name ?? exercise.exerciseId
        let meta: String = {
            guard let entry = ExerciseLibrary.entry(forId: exercise.exerciseId) else { return "" }
            let muscle = exerciseMuscleLabel(entry)
            return entry.equipment.isEmpty ? muscle : "\(muscle) · \(entry.equipment)"
        }()
        // Patch 546: grouped rows carry the SUPERSET
        // badge + accent outline (mockup A).
        let linked = SupersetDraftLink.isLinked(
            exercises.map(\.isSupersetWithNext), at: index)
        return PlatonCard(density: .row, minHeight: PlatonLayout.rowCardHeight) {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            HStack(spacing: PlatonLayout.gap) {
                ZStack {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                        .fill(PlatonColor.surface2)
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                .stroke(PlatonColor.line, lineWidth: 1)
                        )
                    ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 55)
                }
                .frame(width: 55, height: 55)
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text(name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(PlatonColor.text)
                    if !meta.isEmpty {
                        Text(meta)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    if linked {
                        DraftSupersetBadge()
                            .padding(.top, PlatonLayout.space2)
                    }
                }
                Spacer()
                // Patch 546: the ⋮ menu replaces the ×
                // delete circle (mockup A, Edit day's
                // language) — Delete lives in the menu.
                builderMenuButton(index: index)
            }
            // Patch 553: hold the header and drag.
            .modifier(dragHandle ?? HoldDragHandle(gesture: nil))
            .platonContextMenu(isEnabled: !reorderDragging) {
                builderDraftMenu(index: index).menuItems
            }
            .accessibilityActions {
                Button("Move exercise up") { _ = stepBuilderExercise(at: index, direction: -1) }
                Button("Move exercise down") { _ = stepBuilderExercise(at: index, direction: 1) }
            }
            // Patch 504: same one-row pills as Edit day
            // (mockup A layout, mockup C colors) — the two
            // editing windows share one card look. Draft-only
            // until Save/Start, as before.
            HStack(alignment: .top, spacing: PlatonLayout.space8) {
                EditDayStepperPill(label: "Sets", value: exercise.sets, range: 1...8) { newValue in
                    exercises[index].sets = newValue
                }
                EditDayStepperPill(label: "Reps from", value: exercise.repRangeLower, range: 1...30) { newValue in
                    exercises[index].repRangeLower = min(newValue, exercises[index].repRangeUpper)
                }
                EditDayStepperPill(label: "Reps to", value: exercise.repRangeUpper, range: 1...30) { newValue in
                    exercises[index].repRangeUpper = max(newValue, exercises[index].repRangeLower)
                }
            }
        }
        }
        // Patch 546: accent outline on grouped cards.
        .overlay {
            if linked {
                RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous)
                    .stroke(PlatonColor.accent.opacity(0.55), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        // Patch 546: first-use tip teaches the ⋮ menu
        // (app-wide first-use tips, Patch 536). Anchored
        // to the first row once grouping is possible.
        .platonTipAnchor(
            SupersetCreationTip(),
            isActive: index == 0 && exercises.count > 1,
            arrowEdge: .top
        ) {
            SupersetCreationTip().invalidate(reason: .actionPerformed)
        }
        // Patch 659: reveal anchor (instance id) + brief
        // ring, over the grouped outline when both show.
        .id(PlatonRevealAnchor.row(exercise.id))
        .platonRevealHighlight(newRowReveal.highlightedRowID == exercise.id)
    }

    /// Patch 553: VoiceOver step through the same unit
    /// move as hold-and-drag. Draft only.
    @discardableResult
    private func stepBuilderExercise(at index: Int, direction: Int) -> Bool {
        // Patch 571 (#20): every outcome announces the
        // position, including already-first/last.
        guard exercises.indices.contains(index) else { return false }
        let id = exercises[index].id
        let name = ExerciseLibrary.entry(
            forId: exercises[index].exerciseId)?.name ?? "Exercise"
        func announce(moved: Bool) {
            let position = exercises.firstIndex(where: { $0.id == id }) ?? index
            PlatonFeedback.announceReorder(
                name: name, position: position + 1,
                count: exercises.count, moved: moved)
        }
        let units = programExerciseUnits(exercises)
        guard let unit = units.firstIndex(where: { $0.indices.contains(index) })
        else { announce(moved: false); return false }
        let target = unit + direction
        guard units.indices.contains(target),
              let result = programUnitMove(
                exercises: exercises, fromUnit: unit, toUnit: target)
        else { announce(moved: false); return false }
        let before = exercises
        exercises = result.order.enumerated().map { position, source in
            var exercise = before[source]
            exercise.isSupersetWithNext = result.linked[position]
            return exercise
        }
        announce(moved: true)
        return true
    }

    /// Persists the draft day-only (Patch 100): replaces the
    /// date-keyed name and the date's day-only rows, keyed by
    /// the day start of the originating date. The repeating
    /// template is never written. A blank name defaults to
    /// "Workout" (the day-editor convention).
    @discardableResult
    private func persistDayOnly() -> Bool {
        let trimmed = workoutName.trimmingCharacters(in: .whitespaces)
        let name = trimmed.isEmpty ? "Workout" : trimmed
        // Patch 529: building onto a this-week-only override
        // date replaces that date's whole assignment (see
        // pickWorkout) — template stays ignored.
        let replacesTemplate = dayNames.contains {
            Calendar.current.startOfDay(for: $0.date) == dayStart && $0.replacesTemplate == true
        }
        for record in dayNames where Calendar.current.startOfDay(for: record.date) == dayStart {
            modelContext.delete(record)
        }
        modelContext.insert(DayPlanName(
            date: dayStart,
            name: name,
            isRestOverride: replacesTemplate ? false : nil,
            replacesTemplate: replacesTemplate ? true : nil
        ))
        // Patch 512: delete only the day-only exercises
        // this Save replaces. Patch 505 superset-link
        // override records (rowId = a template row's id)
        // belong to the template day's grouping for this
        // date and survive — deleting them silently broke
        // a superset spanning template + day-only rows.
        for record in dayAdditions
        where Calendar.current.startOfDay(for: record.date) == dayStart
            && (replacesTemplate || !templateRowIds.contains(record.rowId)) {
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
                // Patch 505: the last row never links
                // forward (a dangling link groups it with
                // the next exercise added to the day).
                isSupersetWithNext: exercise.isSupersetWithNext
                    && offset + 1 < exercises.count,
                orderIndex: offset
            ))
        }
        return modelContext.platonSaveChecked()
    }

    /// Patch 295: replacing an existing day-only workout
    /// confirms first; a clean date saves straight away.
    /// A failed save keeps the draft on screen.
    private func requestSave(action: String) {
        // Patch 547: second-workout Start never persists
        // and never asks about replacing the day.
        if action == "start", let onStartBuiltWorkout {
            let trimmed = workoutName.trimmingCharacters(in: .whitespaces)
            onStartBuiltWorkout(trimmed.isEmpty ? "Workout" : trimmed, exercises)
            return
        }
        if existingDayOnlyDescription != nil {
            pendingSaveAction = action
        } else {
            performSave(action: action)
        }
    }

    private func performSave(action: String) {
        guard persistDayOnly() else { return }
        if action == "start" {
            onStartWorkout?()
        } else {
            onSaved()
            dismiss()
        }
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
    // sheet — the reference "Select exercise" sheet.
    // The detents live here, on the sheet content, so the
    // presentation sites need none. The pushed-page
    // chrome is gone with the push: the browser's header
    // is the title now, and Patch 657 puts the shared
    // exit circle (X, "Close") in that header — the
    // sheet root previously had no visible way out but
    // the drag.
    var body: some View {
        PlatonSheet {
            // Patch 570 (#15): the sheet owns a stack, so
            // create-custom pushes inside it. Root look
            // unchanged; pushed pages carry shared chrome.
            PlatonInstantNavigationStack {
                ProgramExercisePickerList(onPick: { entry in
                    onAdd(entry)
                    dismiss()
                }, addedIds: addedIds, onClose: { dismiss() })
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
            }
            // Patch 527: sheet frame stays put when the search
            // keyboard rises/falls (see SwapExerciseSheet).
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        // Patch 657: large only (supersedes the Patch
        // 100/174/567 0.8 rule for this sheet). At 0.8
        // the parent peeked clipped above the sheet,
        // the search keyboard jumped it to full height,
        // and dismissing the keyboard shrank it back —
        // three heights for one picker. It now opens
        // full height and stays there; the list scrolls
        // before the sheet moves
        // (`presentationContentInteraction(.scrolls)`,
        // iOS 16.4+ — deployment target is 17.0), so a
        // scroll starting on a row never drags the
        // sheet. The X in the header is the close.
        .presentationDetents([.large])
        .presentationContentInteraction(.scrolls)
        .presentationDragIndicator(.visible)
        // Patch 449: no background interaction — it kept
        // the search keyboard from rising and let the
        // page ghost around the sheet (see live swap).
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
    /// Whether the "Select exercise" header shows. The page
    /// shows it; the inline list hides it (the editor page
    /// already has its title).
    var showHeader: Bool = true
    /// Bottom padding inside the scroll content. The sheet
    /// needs 24; the inline list ends the page and needs none.
    var bottomPadding: CGFloat = 24
    /// Patch 657: sheet-root close (the X in the browser
    /// header). Nil inline (accessory editor), where the
    /// page chrome is the exit and no X shows.
    var onClose: (() -> Void)? = nil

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
            showHeader: showHeader,
            // Patch 570 (#15): the inline accessory list
            // sits in a field-painted pushed page; the
            // picker sheet's list sits on sheetBg. The
            // header flag is exactly that distinction.
            pushedPaintsField: !showHeader,
            onClose: onClose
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
    @State private var failedOutcomes: Set<String> = []
    /// Patch 493 (mockup A): the intro paragraph lives behind
    /// this collapsed row instead of opening the sheet.
    @State private var showHowReviewsWork = false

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

    /// Patch 493 (mockup A): one workout's review data,
    /// computed once per render so the sheet can group by
    /// state — decisions first, then reviewed with no
    /// changes, then building toward a first review —
    /// instead of listing every workout in completion
    /// order with the same countdown repeated.
    private struct ReviewWorkout {
        let name: String
        let count: Int
        let plateaued: [OptimizationRow]
        let buildingCount: Int
        let readOnly: Bool
        let weekday: Int?
        let bests: [String: (weight: Double, reps: Int)]
    }

    private var reviewWorkouts: [ReviewWorkout] {
        let todayStart = Calendar.current.startOfDay(for: Date())
        return orderedWorkouts.map { item in
            let name = item.name
            let count = item.count
            guard count >= 4 else {
                return ReviewWorkout(
                    name: name, count: count, plateaued: [],
                    buildingCount: 0, readOnly: false,
                    weekday: nil, bests: [:]
                )
            }
            let prior = sessions.filter {
                $0.workoutName == name
                    && Calendar.current.startOfDay(for: $0.date) <= todayStart
            }.sorted { $0.date < $1.date }
            // Most-common weekday of the sessions under review
            // (earliest wins ties): template matching follows
            // the program day for that weekday even after a
            // rename.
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
            let review = plateauReviewRows(
                workoutName: name, priorSessions: prior,
                currentExercises: [], program: activeProgram,
                weekday: reviewWeekday
            )
            // Read-only when the block was consumed BEFORE this
            // visit. Once any row is decided in-session, the
            // section stays interactive so its decided notes
            // remain visible (see the decision-keying note on
            // the struct).
            let readOnly = isReviewConsumed(workoutName: name, count: count)
                && !decidedOutcomes.keys.contains { $0.hasPrefix("\(name)|\(count)|") }
            return ReviewWorkout(
                name: name, count: count,
                plateaued: review.rows.filter { $0.showsDecisionButtons },
                buildingCount: review.buildingCount,
                readOnly: readOnly, weekday: reviewWeekday,
                bests: bestByExercise(workoutName: name)
            )
        }
    }

    var body: some View {
        let workouts = reviewWorkouts
        let decisions = workouts.filter { $0.count >= 4 && !$0.plateaued.isEmpty }
        let upToDate = workouts.filter { $0.count >= 4 && $0.plateaued.isEmpty }
        // Closest to a first review first; ties keep
        // first-completion order.
        let building = workouts.enumerated()
            .filter { $0.element.count < 4 }
            .sorted {
                if $0.element.count != $1.element.count {
                    return $0.element.count > $1.element.count
                }
                return $0.offset < $1.offset
            }
            .map { $0.element }
        return PlatonSheet {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    howReviewsWorkCard
                    if workouts.isEmpty {
                        // Patch 100 Delta 3 (beauty #11): avatar
                        // form; no action — reviews appear once
                        // workouts are finished.
                        PlatonEmptyState(icon: "philosopher", title: "Nothing to review", message: "No workouts have been completed yet, so there is nothing to review. Finish a workout and its completions start counting toward its first review.")
                    }
                    if !decisions.isEmpty {
                        sectionEyebrow("NEEDS YOUR DECISION")
                        ForEach(decisions, id: \.name) { workout in
                            decisionGroup(workout)
                        }
                    }
                    if !upToDate.isEmpty {
                        sectionEyebrow("REVIEWED · NO CHANGES")
                        ForEach(upToDate, id: \.name) { workout in
                            upToDateRow(workout)
                        }
                    }
                    if !building.isEmpty {
                        sectionEyebrow("BUILDING TOWARD FIRST REVIEW")
                        ForEach(building, id: \.name) { workout in
                            buildingRow(workout)
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            // Patch 73 (SH-02): the shared `.sheet-top` chrome.
            // Patch 662: no trailing Done — identical
            // `dismiss()` to the X, pure duplication.
            // `paintsField: false`: this view is
            // sheet-presented, so the sheet's `sheetBg` governs.
            // No NavigationStack remains: nothing pushes from
            // this page anymore (the QO-view push is removed).
            .platonSheetTopChrome(title: "Progress reviews", paintsField: false, exit: .close("Close")) // Patch 570 (#14): sheet root; Patch 662: no trailing Done — the X already dismisses
        }
    }

    /// Patch 493: the old intro paragraph, tucked behind a
    /// collapsed row (mockup A) — decisions open the sheet,
    /// the explanation is one tap away.
    private var howReviewsWorkCard: some View {
        PlatonCard(density: .row) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    // Patch 569 (#12): shared disclosure.
                    PlatonDisclosure.toggle { showHowReviewsWork.toggle() }
                } label: {
                    HStack(spacing: PlatonLayout.gap) {
                        Text("How reviews work")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .platonDisclosureChevron(expanded: showHowReviewsWork, pointsRightWhenCollapsed: true) // Patch 569 (#12)
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .frame(minHeight: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel(showHowReviewsWork ? "Hide how reviews work" : "Show how reviews work")
                if showHowReviewsWork {
                    Text("After every 4th completion of the same workout, its exercises are checked for a plateau by comparing the best estimated 1RM of the last block with the best from before it. Nothing here changes your plan unless you confirm it.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                        .padding(.bottom, PlatonLayout.gap)
                }
            }
        }
    }

    private func sectionEyebrow(_ text: String) -> some View {
        Text(text)
            .platonEyebrow()
            .padding(.top, PlatonLayout.gapRow)
    }

    /// One workout's plateau suggestions under a name +
    /// completions chip header (mockup A).
    private func decisionGroup(_ workout: ReviewWorkout) -> some View {
        let completionsText = "\(workout.count) completions"
        return VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            HStack(spacing: PlatonLayout.gap) {
                Text(workout.name)
                    .platonFont(PlatonType.title3, weight: .bold)
                    .foregroundStyle(PlatonColor.text)
                PlatonChip(text: completionsText)
                Spacer()
            }
            ForEach(workout.plateaued) { row in
                reviewQoRow(
                    row: row, name: workout.name, count: workout.count,
                    best: workout.bests[row.exerciseId],
                    readOnly: workout.readOnly, weekday: workout.weekday
                )
            }
            if workout.buildingCount > 0 {
                Text(buildingNote(workout.buildingCount))
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)
            }
        }
    }

    private func buildingNote(_ count: Int) -> String {
        if count == 1 {
            return "1 newer exercise doesn't have enough finished workouts yet to show progress."
        }
        return "\(count) newer exercises don't have enough finished workouts yet to show progress."
    }

    /// A reviewed workout with no plateau: one compact row
    /// instead of a heading, a count and a paragraph.
    private func upToDateRow(_ workout: ReviewWorkout) -> some View {
        let completionsText = "\(workout.count) completions"
        return PlatonCard(density: .row) {
            HStack(spacing: PlatonLayout.gap) {
                Image(systemName: "checkmark.circle.fill")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.volt)
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text(workout.name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                    if workout.buildingCount > 0 {
                        Text(buildingNote(workout.buildingCount))
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(3)
                    }
                }
                Spacer()
                Text(completionsText)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .monospacedDigit()
            }
            .frame(minHeight: PlatonLayout.hitTarget)
        }
    }

    /// A workout still building toward its first review:
    /// name, four dots and the count — the repeated
    /// "First review after completion 4…" line is gone
    /// (the section header and the dots say it).
    private func buildingRow(_ workout: ReviewWorkout) -> some View {
        let countText = "\(workout.count)/4"
        return PlatonCard(density: .row) {
            HStack(spacing: PlatonLayout.gap) {
                Text(workout.name)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                HStack(spacing: PlatonLayout.space5) {
                    ForEach(0..<4, id: \.self) { index in
                        Circle()
                            .fill(index < workout.count ? PlatonColor.accent : PlatonColor.remainder)
                            .frame(width: 9, height: 9)
                    }
                }
                Text(countText)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
            .frame(minHeight: PlatonLayout.hitTarget)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(workout.name), \(workout.count) of 4 completions toward its first review")
    }

    /// One plateau suggestion card (mockup A): name +
    /// Plateau chip, short Best line, suggestion, and
    /// Confirm / Keep as is only while a decision is still
    /// open — a decided row shows its outcome note instead
    /// of dead disabled buttons.
    private func reviewQoRow(
        row: OptimizationRow, name: String, count: Int,
        best: (weight: Double, reps: Int)?, readOnly: Bool,
        weekday: Int?
    ) -> some View {
        let key = "\(name)|\(count)|\(row.exerciseId)"
        let decided = decidedOutcomes[key] ?? prDecision(workoutName: name, count: count, exerciseId: row.exerciseId)
        let blockCount = min(4, count)
        return PlatonCard(density: .flat, flatFill: PlatonColor.surface) {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: PlatonLayout.gap) {
                Text(row.exerciseName)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                PlatonChip(text: "Plateau", color: PlatonColor.amber, background: PlatonColor.amberSoft)
            }
            if let best {
                Text("Best \(best.weight.cleanNumber) lbs × \(best.reps) · no improvement in \(blockCount)")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space2)
            }
            Text(row.suggestion)
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
                .lineSpacing(3)
                .padding(.top, PlatonLayout.space10)
            if !readOnly && decided == nil {
                HStack(spacing: PlatonLayout.space10) {
                    Button("Confirm") {
                        decide(row: row, name: name, count: count, weekday: weekday, confirmed: true)
                    }
                    .platonPrimary()
                    Button("Keep as is") {
                        decide(row: row, name: name, count: count, weekday: weekday, confirmed: false)
                    }
                    .platonSecondary()
                }
                .padding(.top, PlatonLayout.space12)
            }
            if failedOutcomes.contains(key) {
                Text("Couldn't apply this change — it is not in your plan. The exercise may no longer be in your active program.")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.danger)
                    .padding(.top, PlatonLayout.space12)
            }
            if let confirmed = decided {
                HStack(spacing: PlatonLayout.space6) {
                    Image(systemName: "checkmark")
                        .platonFont(PlatonType.sub, weight: .bold)
                    Text(confirmed ? "Confirmed — this change is in your plan." : "Kept as is — your plan is unchanged.")
                        .platonFont(PlatonType.sub, weight: .bold)
                }
                .foregroundStyle(PlatonColor.volt)
                .padding(.top, PlatonLayout.space12)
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
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space12)
            }
        }
        }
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
        let key = "\(name)|\(count)|\(row.exerciseId)"
        if confirmed {
            // Patch 279 (QA W9): record Confirmed only when
            // the change actually applied and saved.
            guard let change = row.change,
                  applyOptimizationChange(change, row: row, workoutName: name, program: activeProgram, context: modelContext, weekday: weekday)
            else {
                failedOutcomes.insert(key)
                return
            }
            markReviewConsumed(workoutName: name, count: count)
            failedOutcomes.remove(key)
        }
        decidedOutcomes[key] = confirmed
        recordPRDecision(workoutName: name, count: count, exerciseId: row.exerciseId, confirmed: confirmed)
    }

    /// Best counting set per exercise, over this workout's
    /// own recorded sessions only. Patch 684: the shared
    /// Patch 678 history-engine reader
    /// (`exerciseBestSetByExercise`) — canonical ids,
    /// duplicate cards merged, nothing after today, no
    /// 0-load best on a loaded lift — replacing the copy
    /// of the old raw scan that lived here because the
    /// Quick Optimizations one was private to its file.
    /// Keyed by canonical id, matching the review rows.
    private func bestByExercise(workoutName: String) -> [String: (weight: Double, reps: Int)] {
        exerciseBestSetByExercise(
            sessions: sessions, workoutName: workoutName)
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
            "Finish the same workout four times and it earns a review. An exercise counts as plateaued when its best set — by estimated 1RM — across the last four completions hasn't beaten its best from before that block. The review proposes one small change per plateaued exercise: an added set, a shifted rep range, a close variation, or a pause. Nothing changes unless you tap Confirm for that change; Keep as is leaves your plan exactly as it is, and a decision is remembered so the same change can't be applied twice."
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
                            .platonFont(PlatonType.title3, weight: .bold)
                            .tracking(PlatonType.trackingCardTitle)
                            .foregroundStyle(PlatonColor.text)
                            .padding(.top, PlatonLayout.gap)
                        Text(section.body)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(3)
                            .padding(.top, PlatonLayout.gap)
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            // Patch 73 (SH-02): the shared `.sheet-top` chrome.
            // Patch 662: no trailing Done — identical
            // `dismiss()` to the X, pure duplication.
            // `paintsField: false`: this view is
            // sheet-presented, so the sheet's `sheetBg` governs.
            // No NavigationStack remains: nothing pushes from
            // this page.
            .platonSheetTopChrome(title: "How your plan evolves", paintsField: false, exit: .close("Close")) // Patch 570 (#14): sheet root; Patch 662: no trailing Done — the X already dismisses
        }
    }
}

// MARK: - Accessory workouts

/// Short routines alongside the program (reference HTML L4955–
/// 4966 + JS `renderAccList`/`renderAccEditor`, v.126 L43404+):
/// verbatim intro, `.pgm-card` list with Edit/Delete only,
/// "N exercise(s) · name, name, name" subtitles, ONE sticky
/// `.logbtn` "New routine" footer, and the "New routine" /
/// "Edit routine" editor with `pgmItemRow`-style rows, the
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
    /// Patch 275: launch a routine as a live workout.
    var onLaunch: (AccessoryRoutine) -> Void = { _ in }
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var showEditor = false
    @State private var editingRoutine: AccessoryRoutine?
    @State private var showWizard = false
    @State private var routineToDelete: AccessoryRoutine?
    @State private var showDeleteConfirm = false

    /// Host program for NEW routines: active first, newest
    /// otherwise. Never the first/oldest program by default.
    private var hostProgram: TrainingProgram? {
        programs.first { $0.isActive } ?? programs.last
    }

    /// Patch 295: every routine on every program, deduped
    /// by id. Routines used to live only on the active
    /// program's card list, so switching programs made the
    /// previous program's routines vanish (still stored,
    /// unreachable). Edit/Delete resolve the owning
    /// program; Start runs the routine as-is.
    private var allRoutines: [AccessoryRoutine] {
        var seen: Set<UUID> = []
        var routines: [AccessoryRoutine] = []
        for program in programs {
            for routine in program.accessoryRoutines where !seen.contains(routine.id) {
                seen.insert(routine.id)
                routines.append(routine)
            }
        }
        return routines
    }

    private func ownerProgram(of routine: AccessoryRoutine) -> TrainingProgram? {
        programs.first { $0.accessoryRoutines.contains { $0.id == routine.id } }
    }

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    var body: some View {
        PlatonSheet {
            PlatonInstantNavigationStack {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Short routines that sit alongside your program — extra arms, core, mobility. Build one here, then tap Start to run it as a live workout any day.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                                .padding(.top, PlatonLayout.gap)
                            if hostProgram != nil {
                                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                                    if allRoutines.isEmpty {
                                        // Patch 100 Delta 3 (beauty
                                        // #11): avatar form; the
                                        // "New routine" footer below
                                        // is the action.
                                        PlatonEmptyState(icon: "philosopher", title: "No accessory routines", message: "Create your first below.")
                                    }
                                    ForEach(allRoutines) { routine in
                                        accessoryCard(routine)
                                    }
                                }
                                .padding(.top, PlatonLayout.gap)
                            } else {
                                // Patch 100 Delta 3 (beauty #11):
                                // avatar form; the "Set up your
                                // program" button below is the
                                // action.
                                PlatonEmptyState(icon: "philosopher", title: "No accessory routines", message: "Create your first below.")
                                    .padding(.top, PlatonLayout.gap)
                                Button("Set up your program") { showWizard = true }
                                    .platonSecondary()
                                    .padding(.top, PlatonLayout.gap)
                            }
                        }
                        .padding(PlatonLayout.margin)
                        .padding(.bottom, PlatonLayout.bottomClearance)
                    }
                    // ONE sticky `.logbtn` "New routine" in `.logwrap`
                    // (v.126 L939 + L43409): 18pt top, 2pt bottom,
                    // sheet-bg — the explicit-footer pattern
                    // (Hydration Patch 71), last child of the root
                    // VStack. Shown only when a host program exists
                    // to save into; with zero programs the
                    // in-content setup path above applies.
                    if hostProgram != nil {
                        Button("New routine") {
                            editingRoutine = nil
                            showEditor = true
                        }
                        .platonPrimary()
                        .padding(.horizontal, PlatonLayout.margin)
                        .padding(.top, PlatonLayout.space15)
                        .padding(.bottom, PlatonLayout.space2)
                        .background(PlatonColor.sheetBg)
                    }
                }
                // Patch 24 single-stack rule: the editor and the
                // wizard PUSH (no nested sheets).
                .navigationDestination(isPresented: $showEditor) {
                    // Patch 295: editing writes back to the
                    // program that owns the routine, not
                    // whichever program is active now.
                    if let host = editingRoutine.flatMap({ ownerProgram(of: $0) }) ?? hostProgram {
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
                // Patch 73 (SH-02): the shared `.sheet-top` chrome.
                // Patch 662: no trailing Done — identical
                // `dismiss()` to the X, pure duplication.
                // `paintsField: false`: this view is
                // sheet-presented, so the sheet's `sheetBg` governs.
                .platonSheetTopChrome(title: "Accessory workouts", paintsField: false, exit: .close("Close")) // Patch 570 (#14): sheet root; Patch 662: no trailing Done — the X already dismisses
                // Patch 568: native destructive confirm above
                // the chrome. A failed save deletes nothing
                // and says so; the alert dismisses.
                .overlay {
                    Color.clear.platonDialogHost()
                        .platonNativeConfirm(
                            isPresented: $showDeleteConfirm,
                            title: "Delete this accessory workout?",
                            message: "\(routineToDelete?.name ?? "This routine") will be deleted. Workouts you already recorded with it are kept. This cannot be undone.",
                            confirmLabel: "Delete",
                            destructive: true,
                            onConfirm: {
                                if let routine = routineToDelete, let host = ownerProgram(of: routine) {
                                    var routines = host.accessoryRoutines
                                    routines.removeAll { $0.id == routine.id }
                                    host.accessoryRoutines = routines
                                    modelContext.platonSaveChecked()
                                }
                            },
                            clear: {
                                routineToDelete = nil
                                showDeleteConfirm = false
                            })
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
        let names = routine.exercises.map { entry in ExerciseLibrary.entry(forId: entry.exerciseId)?.name ?? entry.exerciseId }
        let subtitle = "\(routine.exercises.count) exercise\(routine.exercises.count == 1 ? "" : "s")"
            + (names.isEmpty ? "" : " · " + names.joined(separator: ", "))
        return PlatonCard(density: .flat, flatFill: PlatonColor.surface) {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: PlatonLayout.space4) {
                Text(routine.name)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Patch 685: Edit/Delete in press-and-hold
                // + kebab; Start stays visible.
                Menu { accessoryMenuItems(routine) } label: {
                    PlatonKebabGlyph()
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Routine options")
            }
            Text(subtitle)
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .lineSpacing(3)
                .padding(.top, PlatonLayout.space3)
            HStack(spacing: PlatonLayout.gapRow) {
                // Patch 275: routines can actually launch.
                Button("Start") {
                    onLaunch(routine)
                    dismiss()
                }
                .platonPrimary()
                .disabled(routine.exercises.isEmpty)
                .accessibilityHint(routine.exercises.isEmpty ? "Add an exercise to this routine before starting it." : "")
            }
            .padding(.top, PlatonLayout.space12)
        }
        }
        .contextMenu { accessoryMenuItems(routine) }
        .accessibilityActions {
            Button("Edit routine") {
                editingRoutine = routine
                showEditor = true
            }
            Button("Delete routine", role: .destructive) {
                routineToDelete = routine
                showDeleteConfirm = true
            }
        }
    }

    /// Patch 685: one builder for kebab + press-and-hold.
    @ViewBuilder
    private func accessoryMenuItems(_ routine: AccessoryRoutine) -> some View {
        Button {
            editingRoutine = routine
            showEditor = true
        } label: { Label("Edit", systemImage: "pencil") }
        Button(role: .destructive) {
            routineToDelete = routine
            showDeleteConfirm = true
        } label: { Label("Delete", systemImage: "trash") }
        .tint(PlatonColor.danger)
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
    /// Patch 295: same feedback for Reps (was a silent
    /// revert with no caption and no save hold).
    var repsOutOfRange: Bool = false
    // Patch 331: note/superset link ride the draft — editing
    // a routine silently dropped both.
    var note: String? = nil
    var isSupersetWithNext: Bool = false

    init(exerciseId: String, sets: Int, repLower: Int, repUpper: Int,
         note: String? = nil, isSupersetWithNext: Bool = false) {
        self.exerciseId = exerciseId
        // Patch 331: imported out-of-range values clamp on
        // load instead of reverting to themselves forever.
        self.sets = min(10, max(1, sets))
        self.setsText = "\(self.sets)"
        self.repLower = min(30, max(1, repLower))
        self.repUpper = min(30, max(self.repLower, repUpper))
        self.repsText = "\(self.repLower)-\(self.repUpper)"
        self.note = note
        self.isSupersetWithNext = isSupersetWithNext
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
            repsOutOfRange = false
        } else {
            repsText = "\(repLower)-\(repUpper)"
            repsOutOfRange = true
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

/// Patch 553: one draggable accessory unit — single
/// row or whole superset group.
private struct AccessoryUnit: Identifiable {
    var id: UUID
    var itemIds: [UUID]
    var name: String
}

private func accessoryUnits(_ items: [AccessoryItemDraft]) -> [AccessoryUnit] {
    var units: [AccessoryUnit] = []
    var current: [AccessoryItemDraft] = []
    for item in items {
        current.append(item)
        if !item.isSupersetWithNext {
            units.append(AccessoryUnit(
                id: current[0].id, itemIds: current.map(\.id),
                name: ExerciseLibrary.entry(forId: current[0].exerciseId)?.name
                    ?? current[0].exerciseId))
            current = []
        }
    }
    if !current.isEmpty {
        units.append(AccessoryUnit(
            id: current[0].id, itemIds: current.map(\.id),
            name: ExerciseLibrary.entry(forId: current[0].exerciseId)?.name
                ?? current[0].exerciseId))
    }
    return units
}

/// Creates or edits one accessory routine on the host program.
/// Always pushed (Patch 24 single-stack rule): the chrome top
/// bar carries the reference `acc-title` ("New routine" /
/// "Edit routine", L43433–43434) and the back chevron is the
/// exit; Cancel is an in-body secondary button that discards the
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
    @State private var showRepsError = false
    @State private var loaded = false
    /// Patch 553: hold-and-drag lifted (scroll freeze).
    @State private var reorderDragging = false
    /// Patch 659: reveal + ring the just-added exercise
    /// after the inline list collapses (see
    /// `PlatonNewRowReveal` in Design.swift).
    @StateObject private var newRowReveal = PlatonNewRowReveal()
    @State private var revealScrollProxy: ScrollViewProxy?

    private var library: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    var body: some View {
        PlatonSheet {
            // Patch 659: the reader only lends its proxy
            // to the reveal (captured below).
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Routine name")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(3)
                        .padding(.top, PlatonLayout.gap)
                    // Patch 100.10.2: full-width field, same 84pt
                    // `PlatonPInput` fix as the program-name field
                    // above — a routine name could never fit either.
                    PlatonTextInput(placeholder: "e.g. Arms & core finisher", text: $name)
                        .frame(maxWidth: .infinity)
                        .padding(.top, PlatonLayout.space4)
                    // Patch 553: hold the name area and
                    // drag — draft only, Save routine
                    // still decides. Same row views and
                    // stable ids, permuted once on release.
                    HoldDragReorderList(
                        items: accessoryUnits(items),
                        spacing: 0,
                        accessibilityName: { $0.name },
                        onDraggingChanged: { dragging in
                            reorderDragging = dragging
                            if dragging {
                                // Patch 658: the shared
                                // resign (was spelled out
                                // inline here).
                                PlatonKeyboard.resign()
                            }
                        },
                        onCommit: { from, to, _ in
                            commitAccessoryUnitMove(fromUnit: from, toUnit: to)
                        },
                        gestureOnWholeRow: false
                    ) { unit, _, handle in
                        VStack(spacing: 0) {
                            ForEach(unit.itemIds, id: \.self) { itemId in
                                accessoryItemRow(
                                    item: accessoryBinding(for: itemId),
                                    dragHandle: handle)
                            }
                        }
                    }
                    if items.isEmpty {
                        // Patch 206 (F223): shared message-only
                        // empty state (was bespoke text).
                        PlatonEmptyState(message: "No exercises yet — add some below.", compact: true, showsIcon: false)
                            .padding(.top, PlatonLayout.space12)
                    }
                    // Patch 658: resign on the way in AND
                    // out. In: the routine-name (or a
                    // Sets/Reps) field must not reclaim
                    // the keyboard when the inline list
                    // collapses after a pick. Out: the
                    // list's auto-focused search resigns
                    // with the collapse instead of handing
                    // focus back to the name field.
                    Button(showPicker ? "Close exercise list" : "Add exercise") {
                        PlatonKeyboard.resign()
                        // Patch 659: reopening the list
                        // inside the reveal's layout delay
                        // cancels that reveal — the page
                        // must not scroll under the list.
                        if !showPicker {
                            newRowReveal.discardStaged()
                        }
                        showPicker.toggle()
                    }
                    .platonSecondary()
                    .padding(.top, PlatonLayout.space12)
                    // Patch 659: the reveal scrolls here —
                    // the new row sits directly above.
                    .id(PlatonRevealAnchor.addButton)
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
                                let newItem = AccessoryItemDraft(
                                    exerciseId: entry.id, sets: 3,
                                    repLower: range.lowerBound, repUpper: range.upperBound
                                )
                                items.append(newItem)
                                showPicker = false
                                // Patch 659: no sheet to
                                // dismiss here — reveal once
                                // the collapsed list has laid
                                // out, so the scroll lands on
                                // the Add button's final spot.
                                newRowReveal.stage(rowID: newItem.id, name: entry.name)
                                newRowReveal.revealStagedAfterLayout(
                                    proxy: revealScrollProxy,
                                    target: .addButton,
                                    isDragging: reorderDragging)
                            },
                            addedIds: Set(items.map(\.exerciseId)),
                            searchHorizontalPadding: 0,
                            showHeader: false,
                            bottomPadding: 0
                        )
                        .padding(.top, PlatonLayout.gap)
                    }
                    // `.logwrap` (L939): 18pt top, 2pt bottom.
                    // Save is BLOCKED when the name is blank or
                    // the routine has no exercises (reference
                    // L43490–43492); the error shows only after
                    // a failed save attempt and clears on edit.
                    Button("Save routine") { save() }
                        .platonPrimary()
                        .padding(.top, PlatonLayout.space15)
                    Button("Cancel") { dismiss() }
                        .platonSecondary()
                        .padding(.top, PlatonLayout.space10)
                    // Patch 144 (F-26): the Sets feedback at
                    // save time, in the same danger-caption
                    // shape as `showError` below.
                    if showRepsError {
                        Text("Reps must be a number or range between 1 and 30 (like 8-12) — the invalid values were changed back to their previous values.")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.danger)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.top, PlatonLayout.space10)
                    }
                    if showSetsError {
                        Text("Sets must be between 1 and 10 — the out-of-range values were changed back to their previous values.")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.danger)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.top, PlatonLayout.space10)
                    }
                    if showError {
                        Text("Give the routine a name and at least one exercise.")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.danger)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.top, PlatonLayout.space10)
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
            .platonSheetTopChrome(title: isNew ? "New routine" : "Edit routine", paintsField: true)
            .onAppear {
                guard !loaded else { return }
                loaded = true
                name = routine.name
                items = routine.exercises.map {
                    AccessoryItemDraft(
                        exerciseId: $0.exerciseId, sets: $0.sets,
                        repLower: $0.repRangeLower, repUpper: $0.repRangeUpper,
                        note: $0.note, isSupersetWithNext: $0.isSupersetWithNext
                    )
                }
            }
            .onChange(of: name) { showError = false }
            .onChange(of: items) { showError = false }
            .scrollDisabled(reorderDragging)
            .onAppear { revealScrollProxy = proxy }
            }
        }
    }

    /// Patch 553: stable-id binding so a row keeps its
    /// identity (and its Sets/Reps text) across a drag.
    private func accessoryBinding(for id: UUID) -> Binding<AccessoryItemDraft> {
        Binding(
            get: {
                items.first(where: { $0.id == id })
                    ?? AccessoryItemDraft(exerciseId: "", sets: 1, repLower: 1, repUpper: 1)
            },
            set: { newValue in
                if let index = items.firstIndex(where: { $0.id == id }) {
                    items[index] = newValue
                }
            })
    }

    /// Patch 553: release commit — permute the draft
    /// once through the one ExerciseReorder rule.
    /// Nothing saves until Save routine.
    @discardableResult
    private func commitAccessoryUnitMove(fromUnit: Int, toUnit: Int) -> Bool {
        let units = accessoryUnits(items)
        guard units.indices.contains(fromUnit),
              units.indices.contains(toUnit), fromUnit != toUnit,
              let fromId = units[fromUnit].itemIds.first,
              let toId = toUnit > fromUnit
                ? units[toUnit].itemIds.last
                : units[toUnit].itemIds.first,
              let from = items.firstIndex(where: { $0.id == fromId }),
              let to = items.firstIndex(where: { $0.id == toId }),
              let result = ExerciseReorder.moved(
                linkedWithNext: items.map(\.isSupersetWithNext),
                from: from, to: to, after: toUnit > fromUnit)
        else { return false }
        let before = items
        items = result.order.enumerated().map { position, source in
            var item = before[source]
            item.isSupersetWithNext = result.linked[position]
            return item
        }
        return true
    }

    /// Patch 553: VoiceOver step through the same move.
    @discardableResult
    private func stepAccessoryItem(at index: Int, direction: Int) -> Bool {
        guard items.indices.contains(index) else { return false }
        // Patch 571 (#20): announce the landing position.
        let id = items[index].id
        let name = ExerciseLibrary.entry(
            forId: items[index].exerciseId)?.name ?? "Exercise"
        let units = accessoryUnits(items)
        guard let unit = units.firstIndex(where: {
            $0.itemIds.contains(items[index].id)
        }) else {
            PlatonFeedback.announceReorder(
                name: name, position: index + 1,
                count: items.count, moved: false)
            return false
        }
        let moved = commitAccessoryUnitMove(
            fromUnit: unit, toUnit: unit + direction)
        let position = items.firstIndex(where: { $0.id == id }) ?? index
        PlatonFeedback.announceReorder(
            name: name, position: position + 1,
            count: items.count, moved: moved)
        return moved
    }

    /// Patch 546/563: the accessory row menu — Create/Remove
    /// superset with next + Delete (mockup A) as a native
    /// Menu on the kebab. Draft-only: nothing persists
    /// until Save routine, as before.
    private func accessoryDraftMenu(index: Int) -> DraftSupersetMenuButton {
        let links = items.map(\.isSupersetWithNext)
        let nextName = index + 1 < items.count
            ? ExerciseLibrary.entry(forId: items[index + 1].exerciseId)?.name
                ?? items[index + 1].exerciseId
            : nil
        return DraftSupersetMenuButton(
            linked: SupersetDraftLink.isLinked(links, at: index),
            nextName: nextName,
            deleteDescription: "Remove this exercise from the routine.",
            onToggle: {
                SupersetCreationTip().invalidate(reason: .actionPerformed)
                guard items.indices.contains(index) else { return }
                let toggled = SupersetDraftLink.toggling(
                    items.map(\.isSupersetWithNext), at: index)
                for position in items.indices {
                    items[position].isSupersetWithNext = toggled[position]
                }
            },
            onDelete: {
                guard items.indices.contains(index) else { return }
                // Patch 505: deleting a group's last
                // member clears the link into it — the
                // previous exercise must not group with
                // whatever follows.
                if !items[index].isSupersetWithNext, index > 0 {
                    items[index - 1].isSupersetWithNext = false
                }
                items.remove(at: index)
            }
        )
    }

    private func accessoryMenuButton(index: Int) -> some View {
        accessoryDraftMenu(index: index)
            .disabled(reorderDragging)
    }

    /// One `pgmItemRow` (v.126 L43199–43208, `.pgm-edrow`
    /// L2992–2998): name 14/600 + "muscle · equipment" 12/500
    /// meta (the display-muscle proxy flag from W-51 applies
    /// here too — `group` stands in for the reference's
    /// display muscle `ex.m`); Sets number input 52px and Reps
    /// text input 64px, surface-2 r10, 14/600 centered, with
    /// 12/600 muted labels; Patch 546: ⋮ superset menu
    /// (Create/Remove with next + Delete, mockup A)
    /// replacing the × delete circle; 9px vertical
    /// padding + bottom divider. Steppers
    /// are NOT retained here: W-54 prefers pgmItemRow parity,
    /// and the UM-26 retention was for the day editor. The
    /// old note line is dropped (no reference counterpart).
    private func accessoryItemRow(item: Binding<AccessoryItemDraft>, dragHandle: HoldDragHandle? = nil) -> some View {
        let entry = ExerciseLibrary.entry(forId: item.wrappedValue.exerciseId)
        let meta = entry.map { "\(exerciseMuscleLabel($0)) · \($0.equipment)" } ?? ""
        // Patch 546: this row's index/link state for the
        // ⋮ superset menu, badge and connector (mockup A).
        let rowIndex = items.firstIndex(where: { $0.id == item.wrappedValue.id })
        let linked = rowIndex.map {
            SupersetDraftLink.isLinked(items.map(\.isSupersetWithNext), at: $0)
        } ?? false
        // Patch 144 (F-26): the VStack wrapper carries the
        // out-of-range Sets caption under the row.
        return VStack(alignment: .leading, spacing: PlatonLayout.space4) {
            HStack(spacing: PlatonLayout.gapRow) {
            VStack(alignment: .leading, spacing: 0) {
                Text(entry?.name ?? item.wrappedValue.exerciseId)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                if !meta.isEmpty {
                    Text(meta)
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                if linked {
                    DraftSupersetBadge()
                        .padding(.top, PlatonLayout.space2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Patch 553: hold the name area and drag —
            // Sets/Reps inputs and kebab never start it.
            .modifier(dragHandle ?? HoldDragHandle(gesture: nil))
            .platonContextMenu(isEnabled: !reorderDragging && rowIndex != nil) {
                if let rowIndex {
                    accessoryDraftMenu(index: rowIndex).menuItems
                }
            }
            .accessibilityActions {
                Button("Move exercise up") {
                    if let rowIndex { _ = stepAccessoryItem(at: rowIndex, direction: -1) }
                }
                Button("Move exercise down") {
                    if let rowIndex { _ = stepAccessoryItem(at: rowIndex, direction: 1) }
                }
            }
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                Text("Sets")
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                // Patch 144 (F-26): editing the field clears
                // the out-of-range flag and the save-time
                // feedback, so the caption goes away as soon
                // as the user corrects the value; the next
                // commit re-checks it.
                // Patch 206 (F227): shared number field
                // (was a raw TextField). Commit still runs
                // on submit, on disappear, and at save.
                PlatonPInput(placeholder: "Sets", text: Binding(
                    get: { item.wrappedValue.setsText },
                    set: { newText in
                        var draft = item.wrappedValue
                        draft.setsText = newText
                        draft.setsOutOfRange = false
                        item.wrappedValue = draft
                        showSetsError = false
                    }
                ), width: 52, keyboardType: .numberPad, accessibilityName: "Sets")
                .onSubmit {
                    var draft = item.wrappedValue
                    draft.commitSets()
                    item.wrappedValue = draft
                }
            }
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                Text("Reps")
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                PlatonPInput(placeholder: "Reps", text: Binding(
                    get: { item.wrappedValue.repsText },
                    set: { newText in
                        var draft = item.wrappedValue
                        draft.repsText = newText
                        draft.repsOutOfRange = false
                        item.wrappedValue = draft
                        showRepsError = false
                    }
                ), width: 64, keyboardType: .numbersAndPunctuation, accessibilityName: "Reps")
                    .onSubmit {
                        var draft = item.wrappedValue
                        draft.commitReps()
                        item.wrappedValue = draft
                    }
            }
            // Patch 546: the ⋮ menu replaces the × delete
            // circle (mockup A, Edit day's language) —
            // Delete lives in the menu.
            if let rowIndex {
                accessoryMenuButton(index: rowIndex)
            }
            }
            // Patch 144 (F-26): the visible feedback for a
            // reverted Sets value — the rule and the value
            // it changed back to.
            if item.wrappedValue.setsOutOfRange {
                PlatonInlineError(message: "Sets must be between 1 and 10 — changed back to \(item.wrappedValue.sets).")
            }
            if item.wrappedValue.repsOutOfRange {
                PlatonInlineError(message: "Reps must be 1–30 or a range like 8-12 — changed back to \(item.wrappedValue.repLower)-\(item.wrappedValue.repUpper).")
            }
        }
        .padding(.vertical, PlatonLayout.rowPadV)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(PlatonColor.line)
                .frame(height: 1)
        }
        // Patch 546: accent connector in the margin on
        // grouped rows (mockup A) — offset into the
        // page margin so row content never shifts.
        .overlay(alignment: .leading) {
            if linked {
                Capsule()
                    .fill(PlatonColor.accent.opacity(0.55))
                    .frame(width: 3)
                    .padding(.vertical, PlatonLayout.rowPadV)
                    .offset(x: -8)
                    .allowsHitTesting(false)
            }
        }
        // Patch 546: first-use tip teaches the ⋮ menu
        // (app-wide first-use tips, Patch 536). Anchored
        // to the first row once grouping is possible.
        .platonTipAnchor(
            SupersetCreationTip(),
            isActive: rowIndex == 0 && items.count > 1,
            arrowEdge: .top
        ) {
            SupersetCreationTip().invalidate(reason: .actionPerformed)
        }
        .onDisappear {
            var draft = item.wrappedValue
            draft.commitSets()
            draft.commitReps()
            item.wrappedValue = draft
        }
        // Patch 659: reveal anchor (draft instance id) +
        // brief ring. These rows are flat divider rows,
        // not cards, so the ring takes the smaller radius.
        .id(PlatonRevealAnchor.row(item.wrappedValue.id))
        .platonRevealHighlight(
            newRowReveal.highlightedRowID == item.wrappedValue.id,
            cornerRadius: PlatonLayout.radiusM)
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
        // Patch 295: invalid Reps holds the save the same
        // way, with its own caption.
        if drafts.contains(where: { $0.repsOutOfRange }) {
            items = drafts
            showRepsError = true
            return
        }
        let saved = AccessoryRoutine(
            name: trimmed,
            exercises: drafts.enumerated().map { index, draft in
                ProgramExercise(
                    exerciseId: draft.exerciseId, sets: draft.sets,
                    repRangeLower: draft.repLower, repRangeUpper: draft.repUpper,
                    note: draft.note,
                    // Patch 505: the last row never links
                    // forward (see builder persist).
                    isSupersetWithNext: draft.isSupersetWithNext
                        && index + 1 < drafts.count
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
        // Patch 295: a failed save keeps the draft here.
        guard modelContext.platonSaveChecked() else { return }
        dismiss()
    }
}
