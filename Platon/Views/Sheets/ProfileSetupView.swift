import Foundation
import SwiftUI
import SwiftData
import UIKit

/// Shared first-run setup / profile edit sheet, as ONE flow inside a
/// single NavigationStack: steps advance in place (step state) with a
/// toolbar back chevron, and nothing inside setup presents a nested
/// sheet, full-screen cover, or popover.
/// Two presentations share one step-content view (`setupContent`):
/// the first-run SHEET from DashboardView (own PlatonSheet +
/// NavigationStack chrome), and the PUSHED Settings detail
/// (`isPushed: true`), which renders the same content directly in
/// the host stack with no nested stack — a nested NavigationStack
/// would hide the host back chevron and double the nav bar.
/// Patch 371: profile page only — locked in edit mode behind
/// the top-right pencil (Patch 371.1); goal + pace +
/// activity live in their own Settings section (`goalOnly`), and the macros step is
/// gone (Nutrition targets owns macros). First run saves the
/// profile alone; goal/activity defaults stand until changed
/// in Settings.
/// Profile: sex (Female/Male only, required), age, height, and current
/// weight — the weight field appears ONLY at first-run setup. In edit
/// mode step 1 shows the 7-day rolling median weight read-only
/// instead: weight is asked once at setup and afterwards comes from
/// logged weigh-ins (Dec 6, 2026 decision).
struct ProfileSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var profile: Profile
    /// True when opened as first-run setup: no dismiss until the
    /// macros step is confirmed, and no prefill from a stored profile.
    var isFirstRun: Bool = false
    /// True when pushed inside a host NavigationStack (the Settings
    /// detail path): render `setupContent` directly, with no
    /// PlatonSheet / NavigationStack of its own. False (default)
    /// keeps the sheet chrome for the first-run sheet presentation
    /// from DashboardView. Never true together with `isFirstRun`:
    /// the pushed path is always edit mode.
    var isPushed: Bool = false
    /// Patch 371: Settings → Your goal pushes this view in
    /// goal-only mode — it opens on the goal/pace/activity page
    /// and never shows the profile fields or the pencil.
    var goalOnly: Bool = false

    init(profile: Profile, isFirstRun: Bool = false, isPushed: Bool = false, goalOnly: Bool = false) {
        self.profile = profile
        self.isFirstRun = isFirstRun
        self.isPushed = isPushed
        self.goalOnly = goalOnly
        _step = State(initialValue: goalOnly ? 2 : 1)
    }

    /// Patch 371: edit-mode profile fields are locked until the
    /// top-right pencil is tapped; tapping it again validates,
    /// saves, and re-locks. First-run setup is never locked.
    @State private var isEditingProfile = false
    private var profileFieldsLocked: Bool {
        !isFirstRun && !goalOnly && !isEditingProfile
    }
    /// Edit-mode prefill runs once, on first appear: a second
    /// onAppear (e.g. returning to a pushed page) must not reload
    /// stored values over in-progress drafts.
    @State private var didLoadFromProfile = false

    /// Logged weigh-ins, for the edit-mode weight display and the
    /// weigh-in-derived recommendation weight. First-run setup has
    /// none yet; the query is simply empty there.
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]

    /// The current weight for DISPLAY in edit mode (Patch 359):
    /// the rolling 7-day trend, re-anchored on the most recent
    /// past weigh-in when the last 7 days hold none, so the row
    /// updates from logged weigh-ins and never blanks while any
    /// past weigh-in exists. Read-only — there is no field.
    private var displayTrendWeight: Double? {
        Platon.currentTrendWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date(),
            days: 7
        )
    }

    /// True when the trend above comes from the last logged week
    /// rather than the trailing 7 days (no weigh-in this week),
    /// so the note under the row can say so honestly.
    private var displayTrendIsStale: Bool {
        guard let latestPast = weighIns.last(where: { $0.date.dayStart <= Date().dayStart }) else {
            return false
        }
        let days = Calendar.current.dateComponents(
            [.day], from: latestPast.date.dayStart, to: Date().dayStart).day ?? 0
        return days >= 7
    }

    /// The edit-mode trend weight as a display-units string, or nil
    /// when there is no trend value yet. One decimal always
    /// (Patch 359): the trend moves in tenths, and "145" hid
    /// whether it had updated at all.
    private var displayTrendText: String? {
        guard let trend = displayTrendWeight else { return nil }
        let display = profile.unitsWeight == .kilograms ? lbsToKg(trend) : trend
        return String(format: "%.1f", display)
    }

    /// Patch 359: the stored profile weight follows the trend.
    /// It was written once at setup and never moved again, so
    /// exports and the weigh-in prefill fallback carried a stale
    /// "current" weight forever. Syncing here (and on Settings
    /// appear / weigh-in save) keeps the stored value equal to
    /// what the read-only row shows. No trend, no write: the
    /// setup weight stands until weigh-ins exist.
    private func syncStoredWeightToTrend() {
        guard !isFirstRun, let trend = displayTrendWeight,
              abs((profile.weightLbs ?? 0) - trend) > 0.001 else { return }
        profile.weightLbs = trend
        modelContext.platonSaveChecked()
    }

    /// First-run handoff flag (contract with the program wizard):
    /// set to true when first-run profile setup is saved (Patch 371).
    /// The wizard reads and clears
    /// it; setup itself never presents the wizard. Edit-mode saves
    /// never touch it.
    static let firstRunNeedsProgramKey = "platon.firstRunNeedsProgram"

    @State private var step = 1
    @State private var firstName: String = ""
    @State private var sex: Sex?
    @State private var ageText: String = ""
    @State private var feetText: String = ""
    @State private var inchesText: String = ""
    // Patch 342: the ONE height field the user sees (6'1").
    // feetText/inchesText stay the parsed drafts every save,
    // validation, and recommendation path already reads.
    @State private var heightText: String = ""
    @State private var heightCmText: String = ""
    @State private var weightText: String = ""
    @State private var goal: Goal = .maintain
    @State private var paceText: String = "0.5"
    // Optional on purpose: first-run drafts start with NO activity
    // level selected (nothing is prefilled), and step 2 requires a
    // choice. Edit mode prefills it from the stored profile.
    @State private var activityLevel: ActivityLevel? = nil
    @State private var activityError: String?
    @State private var showSexRequired = false
    @State private var ageError: String?
    @State private var heightError: String?
    @State private var weightError: String?
    @State private var paceError: String?
    @State private var paceClampMessage: String?
    /// Custom pace as typed, in display units; `paceText` stays lb/week.
    @State private var customPaceText: String = ""
    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var setupKeyboardHeight: CGFloat = 0
    @State private var isSetupKeyboardUp = false

    /// The floating pills' lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.
    private var setupKeyboardLift: CGFloat {
        setupKeyboardHeight > 0.5 ? setupKeyboardHeight : 0
    }

    private var useMetricLength: Bool { profile.unitsLength == .centimeters }

    var body: some View {
        Group {
            if isPushed {
                setupContent
            } else {
                PlatonSheet {
                    PlatonInstantNavigationStack {
                        setupContent
                    }
                    // First run cannot be swipe-dismissed; edit mode can.
                    .interactiveDismissDisabled(isFirstRun)
                }
            }
        }
        .platonInstantTransition(value: step) // Patch 332: page swap cuts
        .onAppear {
            // Patch 359: stored current weight follows the trend
            // on every edit-mode appear, not only the first.
            syncStoredWeightToTrend()
            // Prefill runs in edit mode ONLY, and once. First-run
            // drafts stay at their blank @State initial values even
            // when a stored profile already holds values.
            guard !isFirstRun, !didLoadFromProfile else { return }
            didLoadFromProfile = true
            loadFromProfile()
        }
    }

    /// The step content, shared by both presentations. In pushed
    /// mode the host NavigationStack supplies the back chevron, so
    /// the custom Back toolbar item replaces it on steps 2–3
    /// (the system chevron would pop the whole page instead of
    /// stepping back) and step 1 relies on the host chevron alone
    /// (no separate Cancel). In sheet mode there is no host
    /// chevron, so the custom Back is the only back affordance and
    /// step 1 in edit mode keeps Cancel.
    /// The step title, shared by sheet and pushed chrome.
    private var stepTitle: String {
        step == 2 ? "Your goal" : (isFirstRun ? "Set up your profile" : "Your profile")
    }

    /// Edit-mode fields auto-save as made once unlocked (Patch
    /// 371: locked fields never write). Goal-page fields
    /// auto-save the same way. First-run drafts save only on
    /// Save profile. Only valid fields write.
    private func setupBackTapped() {
        flushAutoSaveProfileEdits()
        if !isFirstRun {
            dismiss()
        }
    }

    /// Patch 371: the little pencil at the top right, in the
    /// chrome bar's trailing slot (Patch 371.1). Locked ->
    /// unlock for editing. Editing ->
    /// validate, save, and lock again; invalid fields stay
    /// unlocked with their errors showing.
    private func profilePencilTapped() {
        if isEditingProfile {
            saveProfileChanges()
        } else {
            isEditingProfile = true
        }
    }

    /// Patch 371.2: the one save-and-lock path, shared by
    /// tapping the pencil again and the Save changes pill
    /// at the bottom while editing. Invalid fields stay
    /// unlocked with their errors showing.
    private func saveProfileChanges() {
        guard validateStepOne() else { return }
        flushAutoSaveProfileEdits()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        isEditingProfile = false
    }

    /// Patch 371.1: pencil in the top bar's trailing slot, at
    /// the top right of the window (44pt hit target, 36pt
    /// circle like back). Edit-mode profile only — first run
    /// is unlocked already and the goal page has no lock.
    @ViewBuilder
    private var profilePencilButton: some View {
        if !isFirstRun, !goalOnly {
            Button(action: profilePencilTapped) {
                Image(systemName: "pencil")
                    .font(.system(size: PlatonLayout.glyphIconButton, weight: .semibold))
                    .foregroundStyle(isEditingProfile ? PlatonColor.accent : PlatonColor.muted)
                    .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(isEditingProfile ? PlatonColor.accent : PlatonColor.glassLine, lineWidth: 1))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isEditingProfile ? "Lock profile" : "Edit profile")
        }
    }

    @State private var autoSaveTask: Task<Void, Never>?

    /// Patch 295: debounced — typing "35" used to save age
    /// 3 (and re-anchor ageRecordedAt) on the first
    /// keystroke, and feet-only height saved before inches
    /// were typed. Wait for a typing pause, and never save
    /// while the keyboard is still up; flush on back /
    /// Continue / disappear below.
    private func autoSaveProfileEdits() {
        guard !isFirstRun, didLoadFromProfile, !profileFieldsLocked else { return }
        autoSaveTask?.cancel()
        autoSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            if isSetupKeyboardUp {
                autoSaveProfileEdits()
                return
            }
            saveProfileFields(includeGoal: goalOnly)
            modelContext.platonSaveChecked()
        }
    }

    private func flushAutoSaveProfileEdits() {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        guard !isFirstRun, didLoadFromProfile, !profileFieldsLocked else { return }
        saveProfileFields(includeGoal: goalOnly)
        modelContext.platonSaveChecked()
    }

    private var setupContent: some View {
        // ScrollView (not a plain VStack): when the keyboard
        // opens, the form scrolls instead of sliding up under the
        // large title and hiding Continue behind the keyboard.
        ScrollView {
            VStack(spacing: PlatonLayout.gap) {
                if step == 1 {
                    stepOne
                } else {
                    stepTwo
                }
            }
            .padding(PlatonLayout.margin)
            // Bottom clearance for the floating tab bar when pushed
            // (the tab bar overlays pushed pages too); harmless
            // extra scroll room in sheet mode.
            .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 59 (F-08): sheet mode renders the opaque
        // sheet background (the sheet's `sheetBg`), NOT the
        // glass field — the reference sheets are opaque. The
        // pushed path is unchanged (glass field). The sheet
        // blur/saturate treatment is not reproduced here; the
        // background color is the sheet background itself.
        .background {
            if isPushed {
                PlatonField()
            } else {
                PlatonColor.sheetBg
            }
        }
        // Patch 105: the keyboard's overlap with this page and
        // whether the keyboard is up at all, reported by
        // `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption. Visibility is driven
        // by keyboard-up (see `isSetupKeyboardUp`): the
        // container shrinks to the keyboard's top edge, so the
        // overlap alone reads zero once the keyboard settles. A
        // second `.background` layers the clear reader behind
        // the field/sheet background; both span the ScrollView.
        .background(KeyboardOverlapReader(overlap: $setupKeyboardHeight, isKeyboardUp: $isSetupKeyboardUp))
        .scrollDismissesKeyboard(.interactively)
        // Patch 206 (F239) VETO-FLAG chrome only: shared sheet
        // top chrome (back circle + title) replaces the system
        // toolbar. First-run step 1 keeps the bare page title —
        // no back/dismiss affordance is introduced there, and
        // the setup gate/flow logic is untouched.
        .setupChrome(
            title: stepTitle,
            showsBack: !(isFirstRun && step == 1),
            paintsField: isPushed,
            onBack: setupBackTapped
        ) {
            profilePencilButton
        }
        // Patch 105: the floating copy of the current step's
        // primary action plus the Done pill, offset to sit
        // directly above the keyboard — the reported overlap
        // plus a 12pt gap — with the page margin on the sides.
        // Both exist only while the keyboard is up; with the
        // keyboard down the in-flow button is the only one.
        // `.offset` (not padding) carries the lift, so only the
        // buttons' own rects are tappable. No toolbar of any
        // kind — the Patch 91.7 ban stands. Dual-host (sheet +
        // pushed, see `body`): the guide reads per-view, so the
        // same values hold in both hosts with no double-lift
        // concern.
        .overlay(alignment: .bottom) {
            if isSetupKeyboardUp {
                HStack(alignment: .bottom, spacing: 10) {
                    stepPrimaryButton
                    setupDonePill
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(setupKeyboardLift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
                // Patch 252: lift animation scoped to the floating
                // button(s) — container-level animation (Patch 104.3/105)
                // cross-faded scroll content while the keyboard settled,
                // ghosting/duplicating rows and the in-flow button
                // (user videos Dec 15, 2026; same root as Patch 129).
                .animation(PlatonMotion.keyboard, value: setupKeyboardLift)
            }
        }
        // Patch 206 (F202): edit-mode auto-save.
        .onChange(of: firstName) { _, _ in autoSaveProfileEdits() }
        .onChange(of: sex) { _, _ in autoSaveProfileEdits() }
        .onChange(of: ageText) { _, _ in autoSaveProfileEdits() }
        .onChange(of: feetText) { _, _ in autoSaveProfileEdits() }
        .onChange(of: inchesText) { _, _ in autoSaveProfileEdits() }
        .onChange(of: heightText) { old, new in syncHeightDraft(old: old, new: new) }
        .onChange(of: heightCmText) { _, _ in autoSaveProfileEdits() }
        .onChange(of: goal) { _, _ in autoSaveProfileEdits() }
        .onChange(of: paceText) { _, _ in autoSaveProfileEdits() }
        .onChange(of: activityLevel) { _, _ in autoSaveProfileEdits() }
        .onDisappear { flushAutoSaveProfileEdits() }
    }

    /// Patch 371 primary action: first-run Save profile (the
    /// post-Continue goal/macros flow is gone), goal-page Save.
    /// Patch 371.2: while the pencil has unlocked the profile,
    /// a Save changes pill sits at the bottom of the page
    /// (and floats above the keyboard with Done, via the
    /// Patch 105 overlay) — same validate/save/re-lock as
    /// tapping the pencil again. Locked, there is no button.
    private var stepPrimaryButton: some View {
        Group {
            if step == 1, isEditingProfile {
                Button("Save changes") {
                    saveProfileChanges()
                }
                .platonPrimary()
            } else if step == 2 {
                Button("Save") {
                    guard validateStepTwo() else { return }
                    flushAutoSaveProfileEdits()
                    dismiss()
                }
                .platonPrimary()
            } else if isFirstRun {
                Button("Save profile") {
                    guard validateStepOne() else { return }
                    saveProfileFields(includeGoal: false)
                    guard modelContext.platonSaveChecked() else { return }
                    Self.recordFirstRunCompletion(isFirstRun: isFirstRun)
                    dismiss()
                }
                .platonPrimary()
            }
        }
    }

    /// The floating Done pill (Patch 105): capsule styling
    /// matching Patch 104.3's pills. The fields expose no
    /// focus binding, so the pill uses the global resign
    /// action; it never saves or advances the step.
    private var setupDonePill: some View {
        // Patch 206 (F169): the shared Done pill.
        PlatonDonePill {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }


    /// Patch 106 (F20): converts the entered height drafts when
    /// the step-1 length unit changes, so a typed number is never
    /// stranded in the other unit's (now hidden) field. Formats
    /// mirror `loadFromProfile` (feet whole, inches/cm 1 decimal).
    /// No-op when the source field is blank or unparseable.
    /// Patch 295: feet/inches text for a total, rounded to
    /// 0.1in FIRST so 71.96in reads 6ft 0.0in, never the
    /// invalid 5ft 12.0in prefill.
    private func feetInchesText(totalInches: Double) -> (feet: String, inches: String) {
        let rounded = (totalInches * 10).rounded() / 10
        let feet = Int(rounded / 12)
        let inches = rounded - Double(feet * 12)
        return (String(feet), String(format: "%.1f", inches))
    }

    private func convertHeightDraft(toMetric: Bool) {
        if toMetric {
            let feet = Double(feetText.trimmingCharacters(in: .whitespaces)) ?? 0
            let inches = Double(inchesText.trimmingCharacters(in: .whitespaces)) ?? 0
            guard !feetText.trimmingCharacters(in: .whitespaces).isEmpty
                    || !inchesText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            heightCmText = String(format: "%.1f", (feet * 12 + inches) * 2.54)
        } else {
            guard let cm = Double(heightCmText.trimmingCharacters(in: .whitespaces)), cm > 0 else { return }
            let parts = feetInchesText(totalInches: cm / 2.54)
            feetText = parts.feet
            inchesText = parts.inches
            heightText = formatHeightFeetInches(totalInches: cm / 2.54)
        }
    }

    /// Patch 342: keep the parsed feet/inches drafts in step
    /// with the single height field, and auto-format while
    /// typing forward: "6" becomes "6'", then "6'1" becomes
    /// "6'1\"". Deleting never reformats, so backspace always
    /// removes a character instead of fighting the formatter.
    /// Unparseable text poisons the drafts ("?") so a stale
    /// valid height can never auto-save behind garbage text;
    /// validation then asks for a height like 6'1".
    private func syncHeightDraft(old: String, new: String) {
        guard !useMetricLength else { return }
        guard let parsed = parseHeightFeetInches(new) else {
            feetText = "?"
            inchesText = ""
            return
        }
        feetText = parsed.feet
        inchesText = parsed.inches
        guard new.count > old.count else { return }
        // Mid-decimal (6'1. on the way to 6'1.5"): formatting
        // now would eat the dot. Wait for the next digit.
        if new.contains("."), !parsed.inches.contains(".") { return }
        let formatted: String?
        if !parsed.feet.isEmpty, !parsed.inches.isEmpty,
           let feet = Double(parsed.feet), let inches = Double(parsed.inches),
           inches < 12 {
            formatted = formatHeightFeetInches(totalInches: feet * 12 + inches)
        } else if !parsed.feet.isEmpty, parsed.inches.isEmpty,
                  new.trimmingCharacters(in: .whitespaces) == parsed.feet {
            formatted = "\(parsed.feet)'"
        } else {
            formatted = nil
        }
        if let formatted, formatted != new {
            heightText = formatted
        }
    }

    /// Patch 106 (F20): converts the entered weight draft when the
    /// step-1 weight unit changes, via the shared Logic factors.
    /// No-op when the field is blank or unparseable.
    private func convertWeightDraft(toKilograms: Bool) {
        guard let value = Double(weightText.trimmingCharacters(in: .whitespaces)), value > 0 else { return }
        weightText = String(format: "%.1f", toKilograms ? lbsToKg(value) : kgToLbs(value))
    }

    private var stepOne: some View {
        Group {
            // Web reference (first run): "Nothing is prefilled — sex,
            // age, height, current weight and activity level are
            // yours to enter." Edit mode prefills from the stored
            // profile, so the text must not appear there.
            if isFirstRun {
                Text("Nothing is prefilled — sex, age, height, and current weight are yours to enter.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Patch 106 (F20): units + week start FIRST — they
            // decide how the measurements below are entered
            // (height mode, weight unit + conversion). Same
            // option rows as Settings → Preferences, writing
            // the stored profile immediately like Preferences
            // does; entered drafts convert on switch so a typed
            // number is never stranded in a hidden field.
            // Patch 106.3 (F39): first-run setup ONLY — the
            // card must not appear when editing the profile
            // from Settings; units stay editable there under
            // Settings → Preferences.
            if isFirstRun {
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Units & week start")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                    Text("These decide how you enter the measurements below.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                        Text("Weight")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        mesoPctRow(
                            labels: ["Pounds (lbs)", "Kilograms (kg)"],
                            selectedIndex: profile.unitsWeight == .kilograms ? 1 : 0,
                            onSelect: { index in
                                let toMetric = index == 1
                                convertWeightDraft(toKilograms: toMetric)
                                profile.unitsWeight = toMetric ? .kilograms : .pounds
                                modelContext.platonSaveChecked()
                            }
                        )
                    }
                    VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                        Text("Length & measurements")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        mesoPctRow(
                            labels: ["Inches (in)", "Centimeters (cm)"],
                            selectedIndex: profile.unitsLength == .centimeters ? 1 : 0,
                            onSelect: { index in
                                let toMetric = index == 1
                                convertHeightDraft(toMetric: toMetric)
                                profile.unitsLength = toMetric ? .centimeters : .inches
                                modelContext.platonSaveChecked()
                            }
                        )
                    }
                    VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                        Text("Distance")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        mesoPctRow(
                            labels: ["Miles (mi)", "Kilometers (km)"],
                            selectedIndex: profile.unitsDistance == .kilometers ? 1 : 0,
                            onSelect: { index in
                                profile.unitsDistance = index == 1 ? .kilometers : .miles
                                modelContext.platonSaveChecked()
                            }
                        )
                    }
                    VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                        Text("Week starts on")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        mesoPctRow(
                            labels: ["Sunday", "Monday"],
                            selectedIndex: profile.weekStart == .monday ? 1 : 0,
                            onSelect: { index in
                                profile.weekStart = index == 1 ? .monday : .sunday
                                modelContext.platonSaveChecked()
                            }
                        )
                    }
                }
            }
            }

            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Patch 325: every label/value on this page is one
                    // font — PlatonType.body semibold. First name: label
                    // LEFT, field RIGHT, box width fits the name.
                    // (no placeholder text, no "optional" wording).
                    // The box is empty on fresh setup; on edit it
                    // shows the stored name.
                    HStack {
                        Text("First name")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        Spacer()
                        // Patch 67 (V-82): `.pinput input.wide`
                        // (L833): width 130, LEFT-aligned,
                        // padding 10/12 — over the `.pinput input`
                        // base (L913: surface-2, radius 10, link,
                        // 700/16, padding 10/4). `PlatonPInput`
                        // hard-codes centred text and 10/4
                        // padding, so the wide field is rendered
                        // locally here with the wide values.
                        // Patch 206 (F227): names take the shared
                        // text input, not a local copy.
                        PlatonTextInput(placeholder: "First name", text: $firstName, fitsContent: true)
                    }

                    Divider()

                    // Sex: section label + two big buttons. Female /
                    // Male only, required. Patch 67 (V-78):
                    // `.pf-sex` (L2482–2493) — `.meso-pct`
                    // buttons (governing L2642 geometry:
                    // min-height 52, padding 14/12, radius 16,
                    // 16/700), `.sel` link-bg fill + link-ink
                    // text + the `0 6px 16px rgba(31,78,140,0.25)`
                    // shadow; unselected surface + muted text +
                    // line border. The `.pf-check` badge (18×18,
                    // top 6 / right 8, volt/volt-ink) is kept.
                    // The capsule `PlatonButtonStyle` buttons are
                    // gone. The group label is `.pg-l` (muted
                    // 14/600, V-80).
                    Text("Sex")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                    // Patch 206 (F239): shared option rows
                    // (stacked; check shows the selection).
                    VStack(spacing: PlatonLayout.gapRow) {
                        PlatonOptionRow(
                            label: "Female",
                            isSelected: sex == .female,
                            action: { sex = .female; showSexRequired = false },
                            labelWeight: .semibold
                        )
                        PlatonOptionRow(
                            label: "Male",
                            isSelected: sex == .male,
                            action: { sex = .male; showSexRequired = false },
                            labelWeight: .semibold
                        )
                    }
                    if showSexRequired {
                        Text("Sex is required for the calculations.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.danger)
                    }
                }
                // Patch 371: locked until the pencil is tapped.
                .allowsHitTesting(!profileFieldsLocked)
            }

            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Label LEFT, field RIGHT rows. Units ride in
                    // pills beside the fields; no field relies on a
                    // placeholder that disappears while typing.
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text("Age")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Spacer()
                            // Patch 59 (F-03/F-04): `.pinput`, 84pt.
                            // Patch 325.1 (user, Dec 19, 2026):
                            // no "years" pill — Age says it.
                            PlatonPInput(text: $ageText, keyboardType: .numberPad, fontWeight: .semibold)
                        }
                        if let ageError {
                            Text(ageError)
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Height")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Spacer()
                            if useMetricLength {
                                // Patch 59 (F-03/F-04/F-05):
                                // `.pinput`, 84pt, + `.punit` pill.
                                PlatonPInput(text: $heightCmText, keyboardType: .decimalPad, fontWeight: .semibold)
                                PlatonUnitPill(text: "cm", fontWeight: .semibold)
                            } else {
                                // Patch 342: ONE elegant field,
                                // 6'1" — no ft/in boxes or pills.
                                // Numbers-and-punctuation keyboard
                                // so ' and " are one tap away;
                                // "6 1" and "6ft 1in" also parse.
                                PlatonPInput(placeholder: "6'1\"", text: $heightText, width: 110, keyboardType: .numbersAndPunctuation, fontWeight: .semibold)
                                    .accessibilityLabel("Height, feet and inches")
                            }
                        }
                        if let heightError {
                            Text(heightError)
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }

                    Divider()

                    // Weight is asked ONLY at initial setup. In edit
                    // mode this row shows the 7-day rolling median
                    // read-only: weight changes only by logging
                    // weigh-ins, never by typing here.
                    if isFirstRun {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Text("Current weight")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                Spacer()
                                // Patch 59 (F-03/F-04): `.pinput`,
                                // 84pt, + `.punit` pill.
                                PlatonPInput(text: $weightText, keyboardType: .decimalPad, fontWeight: .semibold)
                                PlatonUnitPill(text: profile.unitsWeight.label, fontWeight: .semibold)
                            }
                            if let weightError {
                                Text(weightError)
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.danger)
                            }
                        }
                    } else {
                        HStack(spacing: 7) {
                            Text("Current weight")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Spacer()
                            if let text = displayTrendText {
                                Text(text)
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .foregroundStyle(PlatonColor.accent)
                            } else {
                                Text("—")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                            PlatonUnitPill(text: profile.unitsWeight.label, fontWeight: .semibold)
                        }
                    }
                }
                // Patch 371: locked until the pencil is tapped
                // (current weight stays read-only either way).
                .allowsHitTesting(!profileFieldsLocked)
            }

            // Edit mode only: the weight row above is read-only, so
            // say where the number comes from (or why there is none
            // yet) instead of leaving the row unexplained.
            if !isFirstRun {
                Text(displayTrendWeight == nil
                     ? "Your weight comes from your logged weigh-ins. Log your weight for a few days to see your 7-day trend here."
                     : displayTrendIsStale
                     ? "Your 7-day trend from your last logged week. Log a weigh-in to update it."
                     : "Your 7-day trend from your logged weigh-ins. Log weigh-ins to update it.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
            }

            stepPrimaryButton
                // Patch 105: one combined disabled call (a second
                // `.disabled` would be shadowed) — the button
                // stays in the layout, invisible and untappable,
                // while the keyboard is up; the floating copy
                // above the keyboard is the live one.
                .disabled(isSetupKeyboardUp)
                .opacity(isSetupKeyboardUp ? 0 : 1)
                .accessibilityHidden(isSetupKeyboardUp)
        }
    }

    /// Pace presets per goal, mirroring the Goal picker in
    /// ProgressView: Lose Fat 0.5/1/1.5, Lean Bulk 0.25/0.5/0.75,
    /// Maintain has no pace at all. The free-text field stays
    /// alongside the presets, as in that picker.
    private var setupPresetPaces: [Double] {
        switch goal {
        case .loseFat: return [0.5, 1.0, 1.5]
        case .leanBulk: return [0.25, 0.5, 0.75]
        case .maintain: return []
        }
    }

    /// `.td` sublines for the step-2 option rows (Patch 67,
    /// F-07), verbatim from the reference: goal descriptions
    /// (static HTML L6023–6034), activity descriptions with
    /// ×-factors (L5988–6005), pace labels/descriptions
    /// (`GOAL_DEFS`, L6186–6194; pace `.td` format JS L42561).
    /// Activity subtitles are matched by FACTOR, not by the
    /// native level name: the native `active` level (×1.725)
    /// is the reference's "Very active", and `veryActive`
    /// (×1.90) is the reference's "Athlete" — and the row
    /// titles now use those same reference labels (Patch 73,
    /// SH-12), so title and subtitle agree.
    private func goalOptionSubtitle(for option: Goal) -> String {
        switch option {
        case .loseFat: return "Lose weight at a steady pace"
        case .maintain: return "Hold steady at your current weight"
        case .leanBulk: return "Gain slowly, mostly muscle"
        }
    }

    private func activityOptionSubtitle(for option: ActivityLevel) -> String {
        switch option {
        case .sedentary: return "Desk job, little or no exercise · ×1.20"
        case .light: return "Light exercise 1–3 days a week · ×1.375"
        case .moderate: return "Exercise 3–5 days a week · ×1.55"
        case .active: return "Hard exercise 6–7 days a week · ×1.725"
        case .veryActive: return "Twice-daily training or a physical job · ×1.90"
        }
    }

    private func paceOptionTitle(for preset: Double) -> String {
        var title = "\(preset.cleanNumber) lbs/week"
        if profile.unitsWeight == .kilograms {
            title += " · \(String(format: "%.2f", lbsToKg(preset))) kg/week"
        }
        return title
    }

    private func paceOptionSubtitle(for preset: Double) -> String? {
        let option: (label: String, desc: String)?
        switch goal {
        case .loseFat:
            switch preset {
            case 0.5: option = ("Gentle pace", "Easier to stick to, week after week")
            case 1.0: option = ("Moderate pace", "The standard rate for a cut")
            case 1.5: option = ("Fast pace", "Demanding — best for shorter pushes")
            default: option = nil
            }
        case .leanBulk:
            switch preset {
            case 0.25: option = ("Slow gain", "The leanest surplus — minimal fat gain")
            case 0.5: option = ("Steady gain", "The standard lean-bulk rate")
            case 0.75: option = ("Faster gain", "A bigger surplus, with more spillover")
            default: option = nil
            }
        case .maintain:
            option = nil
        }
        guard let option else { return nil }
        return "\(option.label) — \(option.desc)"
    }

    /// Patch 206 (W5-21b): display-unit pace text.
    private func paceDisplay(_ lbsPerWeek: Double) -> String {
        let value = profile.unitsWeight == .kilograms ? lbsToKg(lbsPerWeek) : lbsPerWeek
        let unit = profile.unitsWeight == .kilograms ? "kg" : "lbs"
        return "\(value.cleanNumber) \(unit)"
    }

    private func syncCustomPaceText() {
        guard let pace = Double(paceText), pace > 0 else {
            customPaceText = ""
            return
        }
        let display = profile.unitsWeight == .kilograms ? lbsToKg(pace) : pace
        customPaceText = display.cleanNumber
    }

    /// Patch 206 (F147/W5-21b): hoisted typed pace binding.
    private var customPaceBinding: Binding<String> {
        Binding(
            get: { customPaceText },
            set: { newValue in
                customPaceText = newValue
                let trimmed = newValue.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    paceText = ""
                } else if let value = Double(trimmed), value > 0 {
                    let lbs = profile.unitsWeight == .kilograms ? kgToLbs(value) : value
                    paceText = String(lbs)
                } else {
                    // Patch 331: "0"/unparseable must not silently
                    // keep (and save) the previous pace.
                    paceText = ""
                }
            }
        )
    }

    private var stepTwo: some View {
        Group {
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    Text("Goal")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                    ForEach([Goal.loseFat, Goal.maintain, Goal.leanBulk], id: \.self) { option in
                        // Patch 67 (F-07): the shared
                        // `PlatonOptionRow` with its `.td`
                        // subtitle slot + `.theme-check` volt
                        // circle (Design V-06/V-67), on the
                        // proven Button + `PlatonOptionRowStyle`
                        // construction. Device tap check still
                        // owed for the shared component here.
                        PlatonOptionRow(
                            label: option.label,
                            subtitle: goalOptionSubtitle(for: option),
                            isSelected: goal == option,
                            action: {
                                goal = option
                                if option == .maintain {
                                    // Clear the in-sheet pace too, so a
                                    // stored 0 sentinel never resurrects
                                    // as "0.0" when switching back.
                                    paceText = ""
                                    customPaceText = ""
                                    paceError = nil
                                    paceClampMessage = nil
                                } else {
                                    // Patch 206 (W5-21c) VETO-FLAG:
                                    // a pace above the new goal's
                                    // fastest preset clamps to it,
                                    // announced — 1.5 lb/week loss
                                    // pace no longer rides into a
                                    // lean bulk.
                                    let maxPreset = option == .loseFat ? 1.5 : 0.75
                                    if let pace = Double(paceText), pace > maxPreset {
                                        paceText = String(maxPreset)
                                        syncCustomPaceText()
                                        paceClampMessage = "Pace limited to \(paceDisplay(maxPreset)) per week for this goal."
                                    }
                                }
                            }
                        )
                    }
                    if goal == .maintain {
                        Text("Maintenance has no weekly pace — your calorie target is your estimated daily burn.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    // Patch 374: a hand-set/check-in target is
                    // disclosed here and survives goal changes —
                    // an exploratory tap used to silently delete
                    // it (auto-save cleared the override before
                    // pace validation even ran).
                    if let custom = profile.customCalorieCenter, custom.isFinite,
                       (800...8000).contains(custom) {
                        Text("Custom target active: \(cappedInt(custom)) Cal. Changing your goal updates the recommendation and check-in pace, but your custom target stays until you change it in Nutrition targets or accept a check-in adjustment.")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.amber)
                    }
                }
            }
            if goal != .maintain {
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                        Text(profile.unitsWeight == .kilograms ? "Pace (kg per week)" : "Pace (lbs per week)")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                        // Patch 67 (F-07): pace presets are
                        // `.pg-goal-opt` rows, not side-by-side
                        // chips — `.tn` "N lb/week" (+ the kg
                        // equivalent in kg mode) + `.td`
                        // "Label — desc" + `.theme-check` circle,
                        // as in JS L42557–42562. Selecting one
                        // sets the pace text, as before.
                        ForEach(setupPresetPaces, id: \.self) { preset in
                            PlatonOptionRow(
                                label: paceOptionTitle(for: preset),
                                subtitle: paceOptionSubtitle(for: preset),
                                isSelected: Double(paceText) == preset,
                                action: {
                                    paceText = String(preset)
                                    syncCustomPaceText()
                                }
                            )
                        }
                        HStack {
                            Text("Custom pace")
                                .font(.system(size: PlatonType.body))
                            Spacer()
                            // Patch 206 (W5-21b): typed in the
                            // display unit; paceText stays lb.
                            PlatonPInput(placeholder: "0.5", text: customPaceBinding)
                            PlatonUnitPill(text: profile.unitsWeight == .kilograms ? "kg" : "lbs")
                        }
                        .onAppear { syncCustomPaceText() }
                        if let paceError {
                            Text(paceError)
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.danger)
                        }
                        if let paceClampMessage {
                            Text(paceClampMessage)
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.amber)
                        }
                    }
                }
            }
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    Text("Activity level")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                    Text("Your typical week, workouts included. This sets your starting calorie burn estimate — logged steps and cardio refine it once a week of data exists, and the weekly check-in corrects it from your weight trend.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    ForEach(ActivityLevel.allCases, id: \.self) { option in
                        // Patch 67 (F-07): shared `PlatonOptionRow`
                        // as for the goal rows — `.tn` + `.td`
                        // subline (description + ×-factor) +
                        // `.theme-check` volt circle, 15pt glyph
                        // for activity rows (L5989, Patch 73,
                        // SH-06).
                        PlatonOptionRow(
                            label: option.label,
                            subtitle: activityOptionSubtitle(for: option),
                            isSelected: activityLevel == option,
                            action: {
                                activityLevel = option
                                activityError = nil
                            },
                            checkmarkSize: 15
                        )
                    }
                    if let activityError {
                        Text(activityError)
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.danger)
                    }
                }
            }
            stepPrimaryButton
                // Patch 105: one combined disabled call (a second
                // `.disabled` would be shadowed) — the button
                // stays in the layout, invisible and untappable,
                // while the keyboard is up; the floating copy
                // above the keyboard is the live one.
                .disabled(isSetupKeyboardUp)
                .opacity(isSetupKeyboardUp ? 0 : 1)
                .accessibilityHidden(isSetupKeyboardUp)
            // Back is the toolbar chevron (steps 2–3); no second
            // Back control here.
        }
    }

    /// Records a confirmed first-run profile save for the program wizard.
    /// Edit-mode calls are no-ops: the flag is neither set nor
    /// cleared by editing (the wizard owns consuming/clearing it).
    /// `defaults` is injectable so tests can use an isolated suite.
    static func recordFirstRunCompletion(isFirstRun: Bool, defaults: UserDefaults = .standard) {
        guard isFirstRun else { return }
        defaults.set(true, forKey: firstRunNeedsProgramKey)
    }

    private func loadFromProfile() {
        // Edit mode only (the onAppear call site gates on
        // !isFirstRun, and this guard is defence in depth): a
        // first-run call must never fill the blank drafts.
        guard !isFirstRun else { return }
        firstName = profile.firstName
        sex = profile.sex
        // Patch 331: effective age, matching every other surface.
        if let age = profile.effectiveAgeYears { ageText = String(age) }
        if let height = profile.heightInches {
            if useMetricLength {
                heightCmText = String(format: "%.1f", height * 2.54)
            } else {
                let parts = feetInchesText(totalInches: height)
                feetText = parts.feet
                inchesText = parts.inches
                heightText = formatHeightFeetInches(totalInches: height)
            }
        }
        // Weight is NEVER prefilled in edit mode: there is no weight
        // field to fill (the rolling trend shows read-only).
        goal = profile.goal
        // Maintain has no pace and the Goal picker clears the
        // stored pace to a 0 sentinel: never prefill "0.0" from
        // it. A blank pace is the honest Maintain state, and
        // calorieTargetCenter ignores pace for Maintain.
        paceText = (profile.goal == .maintain || profile.paceLbsPerWeek == 0) ? "" : String(profile.paceLbsPerWeek)
        activityLevel = profile.activityLevel
    }

    // MARK: - Validation (assistant-chosen bounds)
    //
    // Bounds: age 1–120; height 24–96 in as stored; weight 50–600 lb
    // as stored, reusing the Dashboard weigh-in range (50–600 lb)
    // for consistency. Sex, age, and height are REQUIRED in both
    // modes: a blank field blocks Continue instead of silently
    // letting calculations reuse an old stored value
    // (Patch 24 — this supersedes the earlier blank-keeps-stored
    // validation rule; `saveProfileFields` still guards its
    // assignments as defence in depth, and edit mode exits without
    // saving via Cancel). Weight is REQUIRED only at first-run
    // setup: edit mode has no weight field (the rolling median
    // shows read-only), so there is nothing to validate there.
    // Activity level is likewise required on
    // the goal page: no level is preselected in first-run setup. A field
    // that does not parse, is negative, or is out of range is an
    // error and blocks advancing. Pace: blank, non-numeric, zero,
    // or negative is an error; over 2.0 is clamped to 2.0 with a
    // visible message.

    private var trimmedAgeText: String {
        ageText.trimmingCharacters(in: .whitespaces)
    }

    private var parsedAgeValue: Int? {
        trimmedAgeText.isEmpty ? nil : Int(trimmedAgeText)
    }

    private func validateStepOne() -> Bool {
        ageError = nil
        heightError = nil
        weightError = nil
        var valid = true
        guard sex != nil else {
            showSexRequired = true
            return false
        }
        showSexRequired = false
        if trimmedAgeText.isEmpty {
            ageError = "Enter your age."
            valid = false
        } else if let age = parsedAgeValue {
            if !(1...120).contains(age) {
                ageError = "Enter an age between 1 and 120."
                valid = false
            }
        } else {
            ageError = "Enter a whole-number age."
            valid = false
        }
        if let error = heightValidationError() {
            heightError = error
            valid = false
        }
        // Weight is asked only at initial setup: edit mode has no
        // weight field, so nothing to validate there.
        if isFirstRun, let error = weightValidationError() {
            weightError = error
            valid = false
        }
        return valid
    }

    private func heightValidationError() -> String? {
        if useMetricLength {
            let trimmed = heightCmText.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return "Enter your height." }
            guard let cm = Double(trimmed), cm > 0 else {
                return "Enter a height greater than 0 cm."
            }
            guard (24...96).contains(cm / 2.54) else {
                return "Enter a height between 24 and 96 inches (61–244 cm)."
            }
            return nil
        }
        let feetTrimmed = feetText.trimmingCharacters(in: .whitespaces)
        let inchesTrimmed = inchesText.trimmingCharacters(in: .whitespaces)
        guard !feetTrimmed.isEmpty || !inchesTrimmed.isEmpty else { return "Enter your height." }
        guard let feet = Double(feetTrimmed.isEmpty ? "0" : feetTrimmed),
              let inches = Double(inchesTrimmed.isEmpty ? "0" : inchesTrimmed) else {
            return "Enter your height like 6'1\"."
        }
        guard feet >= 0, inches >= 0 else {
            return "Height cannot be negative."
        }
        // Patch 206 (W5-21a): 5 ft 14 in is not a height.
        guard inches < 12 else {
            return "Inches must be under 12 — for example 6'1\", not 5'13\"."
        }
        guard (24...96).contains(feet * 12 + inches) else {
            return "Enter a height between 24 and 96 inches."
        }
        return nil
    }

    private func weightValidationError() -> String? {
        let trimmed = weightText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "Enter your current weight." }
        guard let entered = Double(trimmed) else {
            return "Enter a number for your weight."
        }
        let weightLbs = profile.unitsWeight == .kilograms ? kgToLbs(entered) : entered
        guard (50...600).contains(weightLbs) else {
            let lower = profile.unitsWeight == .kilograms ? lbsToKg(50) : 50
            let upper = profile.unitsWeight == .kilograms ? lbsToKg(600) : 600
            return "Enter a weight between \(lower.cleanNumber) and \(upper.cleanNumber) \(profile.unitsWeight.label)."
        }
        return nil
    }

    private func validateStepTwo() -> Bool {
        paceError = nil
        activityError = nil
        var valid = true
        // Activity level is required: first-run drafts start with
        // none selected, and a missing choice must block Continue
        // rather than fall back to a stored or default level.
        if activityLevel == nil {
            activityError = "Choose an activity level."
            valid = false
        }
        // Maintain needs no pace: requiring one here forced a
        // Maintain user to invent a pace to advance, while the
        // Goal picker correctly hides the field for Maintain.
        if goal == .maintain {
            paceClampMessage = nil
            return valid
        }
        let trimmed = paceText.trimmingCharacters(in: .whitespaces)
        guard let pace = Double(trimmed), pace > 0 else {
            paceError = "Enter a pace greater than 0 \(profile.unitsWeight == .kilograms ? "kg" : "lbs") per week."
            return false
        }
        let paceCeiling = paceCeilingLbsPerWeek(for: goal)
        if pace > paceCeiling {
            paceClampMessage = "A pace over \(paceDisplay(paceCeiling)) per week was limited to \(paceDisplay(paceCeiling)) for this goal."
            paceText = String(paceCeiling)
            syncCustomPaceText()
        } else {
            paceClampMessage = nil
        }
        return valid
    }

    /// Applies draft fields to the profile WITHOUT saving.
    /// Patch 371: `includeGoal` separates the two Settings
    /// sections — saving the profile must never overwrite the
    /// goal/pace/activity (its drafts are stale copies), and
    /// saving the goal page writes them.
    private func saveProfileFields(includeGoal: Bool) {
        // Trimmed: a spaces-only first name is blank, not a name.
        profile.firstName = firstName.trimmingCharacters(in: .whitespaces)
        profile.sex = sex
        // Patch 376: cycle tracking is female only. Saving a
        // non-female sex switches tracking (and discreet mode)
        // off in the same save; logged starts are kept, hidden,
        // and tracking must be opted into again if the profile
        // becomes female later.
        if sex != .female {
            profile.cycleTrackingEnabled = false
            profile.cycleDiscreetMode = false
        }
        // Only assign age when a value was entered and parsed.
        // Validation blocks blank/invalid input before this runs;
        // the guard here is defence in depth so a blank field can
        // never wipe a stored age if this function is ever called
        // without validation.
        if let age = parsedAgeValue, (1...120).contains(age) {
            // Patch 275: re-anchor only when age actually
            // changes, so effective age increments yearly.
            if profile.ageYears != age { profile.ageRecordedAt = Date() }
            profile.ageYears = age
        }
        if useMetricLength {
            let trimmed = heightCmText.trimmingCharacters(in: .whitespaces)
            if let cm = Double(trimmed), cm > 0 {
                let inches = cm / 2.54
                if (24...96).contains(inches) { profile.heightInches = inches }
            }
        } else {
            let feetTrimmed = feetText.trimmingCharacters(in: .whitespaces)
            let inchesTrimmed = inchesText.trimmingCharacters(in: .whitespaces)
            if !feetTrimmed.isEmpty || !inchesTrimmed.isEmpty {
                let feet = Double(feetTrimmed) ?? 0
                let inches = Double(inchesTrimmed) ?? 0
                let total = feet * 12 + inches
                if feet >= 0, inches >= 0, inches < 12, (24...96).contains(total) {
                    profile.heightInches = total
                }
            }
        }
        // Weight is typed ONLY at first-run setup: edit mode has no
        // weight field, and the stored weight must never be
        // overwritten by a draft (the draft is blank there). After
        // setup it follows the trend instead (Patch 359,
        // `syncStoredWeightToTrend`).
        if isFirstRun, let weight = Double(weightText.trimmingCharacters(in: .whitespaces)) {
            // Stored unit is pounds; convert with the shared Logic
            // factor (1 lb = 0.45359237 kg), not a rounded literal.
            let weightLbs = profile.unitsWeight == .kilograms ? kgToLbs(weight) : weight
            if (50...600).contains(weightLbs) { profile.weightLbs = weightLbs }
        }
        guard includeGoal else { return }
        // Patch 374 (reversing Patch 343's clear): changing goal,
        // pace, or activity no longer deletes a stored custom /
        // check-in target. Auto-save fired the clear 900 ms
        // after an exploratory tap — before pace validation, with
        // no warning or undo — so looking at another goal could
        // jump the target by 1,000+ Cal. The override is now
        // disclosed on this page and stays until Nutrition
        // targets or an accepted check-in changes it; the
        // recommendation and check-in pace follow the new goal
        // immediately either way.
        // Patch 343: never strand goal=Lose/Bulk with pace 0
        // (auto-save on goal tap, back out before pace entry
        // left maintenance calories under a Lose label). An
        // invalid pace keeps the prior goal+pace pair.
        if goal != .maintain,
           (Double(paceText.trimmingCharacters(in: .whitespaces)) ?? 0) <= 0 {
            if let activityLevel { profile.activityLevel = activityLevel }
            return
        }
        profile.goal = goal
        if goal == .maintain {
            // Mirror the Goal picker: Maintain clears the stored
            // pace to the 0 sentinel, so no stale pace resurrects
            // when switching back. calorieTargetCenter ignores
            // pace for Maintain, so this changes no target.
            profile.paceLbsPerWeek = 0
        } else if let pace = Double(paceText.trimmingCharacters(in: .whitespaces)), pace > 0 {
            // Cap at 2 lb/week: beyond that the calorie math can
            // drive the target non-positive, and no healthy plan
            // paces faster. The fixed pace pickers elsewhere are
            // already bounded; this free-text field is the open end.
            // Clamping is announced by validateStepTwo, never silent.
            profile.paceLbsPerWeek = min(pace, paceCeilingLbsPerWeek(for: goal))
        }
        // Validation guarantees a level was chosen; a nil here
        // leaves the stored level untouched rather than inventing one.
        if let activityLevel {
            profile.activityLevel = activityLevel
        }
        // No save here: callers save checked.
    }
}

/// Patch 206 (F239): conditional setup chrome — shared
/// sheet-top chrome with back, or the bare page title when
/// no back affordance may show (first-run step 1). Patch
/// 371.1: the trailing slot carries the profile pencil at
/// the top right; it is empty on first run (bare title, no
/// chrome bar) and on the goal page.
private extension View {
    @ViewBuilder
    func setupChrome<Trailing: View>(
        title: String,
        showsBack: Bool,
        paintsField: Bool,
        onBack: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        if showsBack {
            platonSheetTopChrome(title: title, onBack: onBack, paintsField: paintsField) {
                trailing()
            }
        } else {
            platonPageTitle(title)
        }
    }
}

/// Patch 342: 73 -> 6'1", 73.5 -> 6'1.5". Rounded to 0.1in
/// first (Patch 295 rule) so 71.96in reads 6'0", never 5'12".
/// File scope, internal, so tests can pin the format.
func formatHeightFeetInches(totalInches: Double) -> String {
    let rounded = (totalInches * 10).rounded() / 10
    let feet = Int(rounded / 12)
    let inches = rounded - Double(feet * 12)
    let inchesText = inches.truncatingRemainder(dividingBy: 1) == 0
        ? String(Int(inches))
        : String(format: "%.1f", inches)
    return "\(feet)'\(inchesText)\""
}

/// Patch 342: parse the one height field into the feet/inches
/// drafts. Accepts 6'1", 6'1, 6 1, 6ft 1in, 6 feet 1 inch,
/// curly quotes, a bare feet value (6), and a bare total in
/// inches (73). Empty returns empty drafts; anything else
/// unparseable returns nil. Inches are NOT range-checked here:
/// 5'13" parses so validation can explain the under-12 rule.
func parseHeightFeetInches(_ text: String) -> (feet: String, inches: String)? {
    var cleaned = text.lowercased()
        .replacingOccurrences(of: "\u{2019}", with: "'")
        .replacingOccurrences(of: "\u{2032}", with: "'")
        .replacingOccurrences(of: "\u{201D}", with: "\"")
        .replacingOccurrences(of: "\u{2033}", with: "\"")
    for word in ["feet", "foot", "ft"] {
        cleaned = cleaned.replacingOccurrences(of: word, with: "'")
    }
    for word in ["inches", "inch", "in"] {
        cleaned = cleaned.replacingOccurrences(of: word, with: "\"")
    }
    cleaned = cleaned.trimmingCharacters(in: .whitespaces)
    if cleaned.isEmpty { return (feet: "", inches: "") }

    func number(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed)
    }
    func draft(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(value))
            : String(format: "%.1f", value)
    }

    if let tick = cleaned.firstIndex(of: "'") {
        guard let feet = number(String(cleaned[..<tick])) else { return nil }
        let rest = String(cleaned[cleaned.index(after: tick)...])
            .replacingOccurrences(of: "\"", with: "")
        if rest.trimmingCharacters(in: .whitespaces).isEmpty {
            return (feet: draft(feet), inches: "")
        }
        guard let inches = number(rest) else { return nil }
        return (feet: draft(feet), inches: draft(inches))
    }
    let parts = cleaned.replacingOccurrences(of: "\"", with: "")
        .split(separator: " ").map(String.init)
    if parts.count == 2, let feet = number(parts[0]), let inches = number(parts[1]) {
        return (feet: draft(feet), inches: draft(inches))
    }
    if parts.count == 1, let value = number(parts[0]) {
        if value >= 24 {
            let feet = Int(value / 12)
            return (feet: String(feet), inches: draft(value - Double(feet * 12)))
        }
        if value >= 1, value < 10, value.truncatingRemainder(dividingBy: 1) == 0 {
            return (feet: draft(value), inches: "")
        }
    }
    return nil
}

/// Fingerprint of the profile/goal draft inputs (Patch 31, SM-2; kept for tests):
/// the re-seed decision keys on this string. Raw draft texts are
/// joined (trimmed), so any changed input — including one that
/// does not yet resolve — produces a different fingerprint.
/// Kept at file scope (internal, not private) so unit tests can
/// pin the change-detection without constructing SwiftUI views.
func setupDraftFingerprint(
    sex: Sex?,
    ageText: String,
    feetText: String,
    inchesText: String,
    heightCmText: String,
    weightText: String,
    goal: Goal,
    paceText: String,
    activityLevel: ActivityLevel?
) -> String {
    [
        sex?.rawValue ?? "nil",
        ageText.trimmingCharacters(in: .whitespaces),
        feetText.trimmingCharacters(in: .whitespaces),
        inchesText.trimmingCharacters(in: .whitespaces),
        heightCmText.trimmingCharacters(in: .whitespaces),
        weightText.trimmingCharacters(in: .whitespaces),
        goal.rawValue,
        paceText.trimmingCharacters(in: .whitespaces),
        activityLevel?.rawValue ?? "nil",
    ].joined(separator: "|")
}

/// Recommendation inputs, resolved ONLY from the values
/// entered in setup. There is deliberately no stored-profile fallback:
/// a missing or invalid draft field resolves to nil, so the
/// recommendation is absent instead of silently reusing an old
/// stored value. Kept at file scope (internal, not private) so unit
/// tests can exercise the parsing without constructing SwiftUI
/// views or SwiftData models.
struct SetupDraftInputs {
    let sex: Sex
    let ageYears: Int
    let heightInches: Double
    let weightLbs: Double
    let goal: Goal
    let paceLbsPerWeek: Double
    let activityLevel: ActivityLevel
}

/// Draft-only, picker-only recommendation computation for setup.
///
/// `resolve` parses the draft texts with the same bounds and
/// conversions as validation and `saveProfileFields` (age 1–120,
/// height 24–96 in as stored, weight 50–600 lb as stored, pace
/// clamped to 2.0 lb/week, Maintain pace 0). `compute` reuses the
/// Logic formulas unchanged — Mifflin-St Jeor BMR x activity-picker
/// factor, then `calorieTargetCenter`, then macro ranges — and
/// never calls the measured-activity blend, so the setup number is
/// picker-only by construction. No change to TDEE.swift is needed
/// for this routing.
enum SetupRecommendation {
    static func resolve(
        sex: Sex?,
        ageText: String,
        feetText: String,
        inchesText: String,
        heightCmText: String,
        weightText: String,
        goal: Goal,
        paceText: String,
        activityLevel: ActivityLevel?,
        useMetricLength: Bool,
        unitsWeight: UnitPreference
    ) -> SetupDraftInputs? {
        guard let sex, let activityLevel else { return nil }

        let ageTrimmed = ageText.trimmingCharacters(in: .whitespaces)
        guard !ageTrimmed.isEmpty,
              let age = Int(ageTrimmed),
              (1...120).contains(age) else { return nil }

        let heightInches: Double
        if useMetricLength {
            let trimmed = heightCmText.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty,
                  let cm = Double(trimmed), cm > 0 else { return nil }
            let inches = cm / 2.54
            guard (24...96).contains(inches) else { return nil }
            heightInches = inches
        } else {
            let feetTrimmed = feetText.trimmingCharacters(in: .whitespaces)
            let inchesTrimmed = inchesText.trimmingCharacters(in: .whitespaces)
            guard !feetTrimmed.isEmpty || !inchesTrimmed.isEmpty,
                  let feet = Double(feetTrimmed.isEmpty ? "0" : feetTrimmed),
                  let inches = Double(inchesTrimmed.isEmpty ? "0" : inchesTrimmed),
                  feet >= 0, inches >= 0, inches < 12 else { return nil }
            let total = feet * 12 + inches
            guard (24...96).contains(total) else { return nil }
            heightInches = total
        }

        let weightTrimmed = weightText.trimmingCharacters(in: .whitespaces)
        guard !weightTrimmed.isEmpty,
              let entered = Double(weightTrimmed) else { return nil }
        let weightLbs = unitsWeight == .kilograms ? kgToLbs(entered) : entered
        guard (50...600).contains(weightLbs) else { return nil }

        let paceLbsPerWeek: Double
        if goal == .maintain {
            paceLbsPerWeek = 0
        } else {
            let paceTrimmed = paceText.trimmingCharacters(in: .whitespaces)
            guard let pace = Double(paceTrimmed), pace > 0 else { return nil }
            paceLbsPerWeek = min(pace, paceCeilingLbsPerWeek(for: goal))
        }

        return SetupDraftInputs(
            sex: sex,
            ageYears: age,
            heightInches: heightInches,
            weightLbs: weightLbs,
            goal: goal,
            paceLbsPerWeek: paceLbsPerWeek,
            activityLevel: activityLevel
        )
    }

    static func compute(from inputs: SetupDraftInputs) -> (
        tdee: Double,
        center: Double,
        ranges: (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>)
    ) {
        let bmr = bmrMifflin(
            sex: inputs.sex,
            ageYears: inputs.ageYears,
            heightInches: inputs.heightInches,
            weightLbs: inputs.weightLbs
        )
        let tdee = bmr * activityFactor(inputs.activityLevel)
        let center = Double(calorieTargetCenter(
            tdee: tdee,
            goal: inputs.goal,
            paceLbsPerWeek: inputs.paceLbsPerWeek
        ))
        let ranges = Platon.macroTargets(
            calorieCenter: cappedInt(center),
            weightLbs: inputs.weightLbs,
            goal: inputs.goal
        )
        return (tdee: tdee, center: center, ranges: ranges)
    }
}

extension Goal {
    var label: String {
        switch self {
        case .loseFat: return "Lose fat"
        case .maintain: return "Maintain"
        case .leanBulk: return "Lean bulk"
        }
    }
}

extension ActivityLevel {
    /// Row titles, verbatim from the reference (L5988–6005,
    /// Patch 73, SH-12): the ×-factor subtitles are matched by
    /// factor, and the titles match them. This extension is the
    /// ONE source of activity-level labels — `ProgressView`'s
    /// duplicate `activityLevelLabel` is deleted; no calculation
    /// reads labels (TDEE math uses `factor`, in TDEE.swift).
    var label: String {
        switch self {
        case .sedentary: return "Sedentary"
        case .light: return "Lightly active"
        case .moderate: return "Moderately active"
        case .active: return "Very active"
        case .veryActive: return "Athlete"
        }
    }
}
