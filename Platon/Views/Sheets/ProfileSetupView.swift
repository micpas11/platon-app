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
/// Step 1: sex (Female/Male only, required), age, height, and current
/// weight — the weight field appears ONLY at first-run setup. In edit
/// mode step 1 shows the 7-day rolling median weight read-only
/// instead: weight is asked once at setup and afterwards comes from
/// logged weigh-ins (Dec 6, 2026 decision).
/// Step 2: goal + pace + activity level (the TDEE picker).
/// Step 3: macro recommendation — confirm it, or pick your own.
/// First run has NO skip: there is no "Set up later" / Cancel button
/// and swipe-to-dismiss is disabled until the macros step is
/// confirmed. This supersedes the earlier "Set up later leaves the
/// app fully usable" rule. Settings-initiated editing keeps Cancel
/// (sheet mode) or the host back chevron (pushed mode).
/// First-run setup never prefills from a stored profile: drafts start
/// blank and the onAppear prefill runs in edit mode only. The step-3
/// recommendation is computed from the entered drafts only at first
/// run; in edit mode it uses the weigh-in-derived weight (see
/// `tdeeWeight`), never the stored setup-time weight. Picker-only
/// in both modes (Mifflin-St Jeor BMR x activity picker, no
/// measured-activity blend).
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

    /// The weight the step-3 recommendation may use in edit mode:
    /// the rolling median once at least 3 distinct days in the last
    /// 7 carry a weigh-in, else nil (then the "few days" message
    /// shows instead of a recommendation).
    private var calculationWeight: Double? {
        Platon.tdeeWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date()
        )
    }

    /// The weight text the step-3 recommendation resolves from: the
    /// typed field at first-run setup; in edit mode the weigh-in
    /// derived weight in display units (or blank when there is not
    /// yet enough weigh-in data, so the recommendation is absent).
    /// The stored setup-time weight is never reused here.
    private var recommendationWeightText: String {
        guard !isFirstRun else { return weightText }
        guard let weight = calculationWeight else { return "" }
        let display = profile.unitsWeight == .kilograms ? lbsToKg(weight) : weight
        return String(format: "%.1f", display)
    }

    /// First-run handoff flag (contract with the program wizard):
    /// set to true when first-run setup is confirmed on the macros
    /// step. The wizard (owned by another worker) reads and clears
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
    @State private var useCustomMacros = false
    @State private var customCaloriesText: String = ""
    @State private var customProteinText: String = ""
    @State private var customCarbsText: String = ""
    @State private var customFatText: String = ""
    /// Patch 31 (SM-2): the fingerprint of the draft inputs the
    /// custom fields were last seeded from, and whether the user
    /// has hand-edited a custom field since (focus into a field
    /// marks it — seeding never focuses a field, so seeding
    /// itself cannot set the flag). Re-seeding happens on step-3
    /// entry only when the fingerprint changed and the user has
    /// not hand-edited.
    @State private var seededFingerprint: String?
    @State private var customEditedAfterSeed = false
    /// Patch 31 (UM-18/UH-5): step-3 discard guard state.
    @State private var showStepThreeDiscardAlert = false
    /// Patch 206 (W5-21d): confirming "Use recommended" when
    /// stored customs would be cleared.
    @State private var showUseRecommendedConfirm = false
    /// Patch 206 (W5-21b): custom pace as typed, in display
    /// units; `paceText` stays lb/week internally.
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

    /// Whether the current step's primary action is disabled:
    /// only step 3's custom-macro save has a validity guard;
    /// the Continue buttons and "Use recommended" validate in
    /// their actions instead. Applied per copy so the in-flow
    /// copy can combine it with the keyboard-up hide in one
    /// `.disabled` call.
    private var stepPrimaryDisabled: Bool {
        step == 3 && useCustomMacros && !customMacrosValid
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
        .platonInstantTransition(value: step) // Patch 332: step swap cuts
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
        step == 1 ? (isFirstRun ? "Set up your profile" : "Your profile") : step == 2 ? "Your goal" : "Your macros"
    }

    /// Patch 206 (F239): chrome back — step 3 discard guard,
    /// steps 2–3 step back, edit step 1 dismisses. First-run
    /// step 1 never shows the control.
    private func setupBackTapped() {
        flushAutoSaveProfileEdits()
        if step == 3, stepThreeHasUnsavedChanges {
            showStepThreeDiscardAlert = true
        } else if step > 1 {
            step -= 1
        } else if !isFirstRun {
            dismiss()
        }
    }

    /// Patch 206 (F202) VETO-FLAG: edit-mode step 1/2 fields
    /// auto-save as made (standing auto-save rule), so Back /
    /// Cancel no longer silently discards them. First-run
    /// drafts still save only at finishTargets (gate
    /// untouched); macro targets still confirm on step 3.
    /// Only valid fields write (saveProfileFields guards).
    @State private var autoSaveTask: Task<Void, Never>?

    /// Patch 295: debounced — typing "35" used to save age
    /// 3 (and re-anchor ageRecordedAt) on the first
    /// keystroke, and feet-only height saved before inches
    /// were typed. Wait for a typing pause, and never save
    /// while the keyboard is still up; flush on back /
    /// Continue / disappear below.
    private func autoSaveProfileEdits() {
        guard !isFirstRun, didLoadFromProfile else { return }
        autoSaveTask?.cancel()
        autoSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            if isSetupKeyboardUp {
                autoSaveProfileEdits()
                return
            }
            saveProfileFields()
            modelContext.platonSaveChecked()
        }
    }

    private func flushAutoSaveProfileEdits() {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        guard !isFirstRun, didLoadFromProfile else { return }
        saveProfileFields()
        modelContext.platonSaveChecked()
    }

    private var storedHasCustoms: Bool {
        profile.customCalorieCenter != nil
            && profile.customProteinTop != nil
            && profile.customCarbsTop != nil
            && profile.customFatTop != nil
    }

    private var setupContent: some View {
        // ScrollView (not a plain VStack): when the keyboard
        // opens, the form scrolls instead of sliding up under the
        // large title and hiding Continue behind the keyboard.
        ScrollView {
            VStack(spacing: PlatonLayout.gap) {
                if step == 1 {
                    stepOne
                } else if step == 2 {
                    stepTwo
                } else {
                    stepThree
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
        )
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
                        .disabled(stepPrimaryDisabled)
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
        // Patch 126 (P10): the step-3 discard confirm is a
        // custom centered dialog above the floating pills, not
        // a system alert.
        .overlay {
            if showStepThreeDiscardAlert {
                PlatonPopDialog(title: "Discard macro changes?", onClose: { showStepThreeDiscardAlert = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(isFirstRun
                            ? "Your profile and macro edits have not been saved yet. Going back discards the step 3 choice; your step 1 and 2 entries stay in the form."
                            : "Your macro choice has not been saved yet. Going back discards the step 3 choice; your profile entries are already saved.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(PlatonType.body * 0.55)
                            .padding(.top, 8)
                        Button("Discard changes") {
                            showStepThreeDiscardAlert = false
                            step = 2
                        }
                        .platonPopStart()
                        .padding(.top, 11)
                        Button("Keep editing") { showStepThreeDiscardAlert = false }
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .padding(PlatonLayout.dialogButtonPad)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                            .padding(.top, 11)
                    }
                }
            }
        }
        .overlay { useRecommendedConfirmOverlay }
    }

    /// Patch 206 (W5-21d) dialog, rendered by setupContent's
    /// second overlay below.
    private var useRecommendedConfirmOverlay: some View {
        Group {
            if showUseRecommendedConfirm {
                PlatonPopDialog(title: "Use the recommendation instead?", onClose: { showUseRecommendedConfirm = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Your hand-set macro targets will be cleared and the recommendation used instead.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(PlatonType.body * 0.55)
                            .padding(.top, 8)
                        Button("Use recommended") {
                            showUseRecommendedConfirm = false
                            finishTargets()
                        }
                        .platonPopStart()
                        .padding(.top, 11)
                        Button("Keep my targets") { showUseRecommendedConfirm = false }
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .padding(PlatonLayout.dialogButtonPad)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                            .padding(.top, 11)
                    }
                }
            }
        }
    }

    /// The current step's primary action (Patch 105): step 1
    /// and 2 "Continue" (validation lives in the actions, as
    /// before), step 3 "Save my macros" in custom mode or
    /// "Use recommended" otherwise — shared verbatim between
    /// the in-flow copy and the floating copy. The disabled
    /// state is applied per copy via `stepPrimaryDisabled`
    /// (the in-flow copy also hides while the keyboard is up).
    /// On step 3 with no recommendation, the manual path (F12)
    /// renders the fields and the primary button in-flow, so the
    /// keyboard (and the overlay) can be up there too.
    private var stepPrimaryButton: some View {
        Group {
            if step == 1 {
                Button("Continue") {
                    guard validateStepOne() else { return }
                    step = 2
                }
                .platonPrimary()
            } else if step == 2 {
                Button("Continue") {
                    guard validateStepTwo() else { return }
                    // Patch 31 (UH-5): NO save here. Steps 1–2 are
                    // drafts until finishTargets() on step 3 — the
                    // single save point — so Back/Cancel before then
                    // discards everything, as the affordances imply.
                    step = 3
                }
                .platonPrimary()
            } else if useCustomMacros {
                Button("Save my macros") {
                    finishTargets()
                }
                .platonPrimary()
            } else {
                Button("Use recommended") {
                    // Patch 206 (W5-21d): clearing stored
                    // customs asks first.
                    if !isFirstRun, storedHasCustoms {
                        showUseRecommendedConfirm = true
                    } else {
                        finishTargets()
                    }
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
                Text("Nothing is prefilled — sex, age, height, current weight and activity level are yours to enter.")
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
                .disabled(stepPrimaryDisabled || isSetupKeyboardUp)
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
                .disabled(stepPrimaryDisabled || isSetupKeyboardUp)
                .opacity(isSetupKeyboardUp ? 0 : 1)
                .accessibilityHidden(isSetupKeyboardUp)
            // Back is the toolbar chevron (steps 2–3); no second
            // Back control here.
        }
    }

    /// The recommendation, computed from the ENTERED DRAFTS only
    /// (see `SetupRecommendation.resolve`), WITHOUT any saved custom
    /// targets and WITHOUT reading stored profile values — so step 3
    /// always shows the true recommendation for what was just
    /// entered, even when the user previously picked their own, and
    /// a blank field yields no recommendation instead of silently
    /// reusing an old stored value. Picker-only by construction:
    /// `SetupRecommendation.compute` multiplies the Mifflin-St Jeor
    /// BMR by the activity picker factor and never calls the
    /// measured-activity blend.
    private var recommendation: (tdee: Double, center: Double, ranges: (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>))? {
        guard let inputs = SetupRecommendation.resolve(
            sex: sex,
            ageText: ageText,
            feetText: feetText,
            inchesText: inchesText,
            heightCmText: heightCmText,
            weightText: recommendationWeightText,
            goal: goal,
            paceText: paceText,
            activityLevel: activityLevel,
            useMetricLength: useMetricLength,
            unitsWeight: profile.unitsWeight
        ) else { return nil }
        return SetupRecommendation.compute(from: inputs)
    }

    /// The empty-state text for step 3 when there is no
    /// recommendation. At first run it names the missing drafts. In
    /// edit mode the drafts are prefilled, so a missing
    /// recommendation realistically means too little weigh-in data
    /// yet — unless the user blanked another field, in which case
    /// the text names that instead.
    private var stepThreeEmptyText: String {
        if isFirstRun {
            return "Add your age, height, and weight to see a macro recommendation."
        }
        let otherDraftsPresent = sex != nil && parsedAgeValue != nil
            && (!feetText.trimmingCharacters(in: .whitespaces).isEmpty
                || !inchesText.trimmingCharacters(in: .whitespaces).isEmpty
                || !heightCmText.trimmingCharacters(in: .whitespaces).isEmpty)
        if otherDraftsPresent {
            return "Your calorie and macro recommendations are calculated from your 7-day weight trend. Log your weight for a few days and they'll appear here."
        }
        return "Add your age and height to see a macro recommendation."
    }

    /// Step 3: the macro recommendation from the entered drafts.
    /// Confirm it, or pick your own numbers (advanced). Either choice
    /// becomes the Nutrition tab's targets. Back only (toolbar
    /// chevron) — never a dismiss control on this step.
    private var stepThree: some View {
        Group {
            // A clamped pace is announced here too, not only on
            // step 2: the user advances immediately after the
            // clamp, so a step-2-only message would never be seen.
            if let paceClampMessage {
                Text(paceClampMessage)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.amber)
            }
            if let rec = recommendation {
                PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Based on your profile, here is what we recommend.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    // Picker-only: computed from the entered drafts
                    // and the activity-level picker alone, with no
                    // measured-activity blend. Live targets blend in
                    // logged cardio activity, so they can differ for
                    // the same profile — this number is labelled as
                    // the picker-only one.
                    Text("Starting estimate from your profile and activity level. Logged steps and cardio refine it, and each weekly check-in corrects your target from your actual weight trend and intake.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    PlatonLabeledRow(label: "Estimated daily burn (TDEE)") {
                        Text("\(cappedInt(rec.tdee)) Cal")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                    }
                    PlatonLabeledRow(label: "Daily calories") {
                        Text("\(cappedInt(rec.center)) Cal (\(cappedInt(rec.center) - 50)–\(cappedInt(rec.center) + 50))")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                    }
                    PlatonLabeledRow(label: "Protein") {
                        Text("\(rec.ranges.protein.lowerBound)–\(rec.ranges.protein.upperBound) g")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                    }
                    PlatonLabeledRow(label: "Carbs") {
                        Text("\(rec.ranges.carbs.lowerBound)–\(rec.ranges.carbs.upperBound) g")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                    }
                    PlatonLabeledRow(label: "Fat") {
                        Text("\(rec.ranges.fat.lowerBound)–\(rec.ranges.fat.upperBound) g")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                    }
                    Text(goal == .loseFat ? "Protein 0.9–1.2 g per pound to protect muscle in a cut; fat 0.3–0.45 g per pound; carbs fill the remaining calories." : goal == .leanBulk ? "Protein 0.8–1.0 g and fat 0.3–0.45 g per pound of body weight; carbs fill the remaining calories." : "Protein 0.7–1.0 g and fat 0.3–0.45 g per pound of body weight; carbs fill the remaining calories.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)

                    if useCustomMacros {
                        customMacroRow(label: "Calories", text: $customCaloriesText, unit: "Cal")
                        customLockedMacroRow(label: "Protein", text: customProteinText, unit: "g")
                        customLockedMacroRow(label: "Carbs", text: customCarbsText, unit: "g")
                        customLockedMacroRow(label: "Fat", text: customFatText, unit: "g")
                    }
                }
                .onAppear {
                    if useCustomMacros {
                        seedCustomFields(center: rec.center, ranges: rec.ranges)
                    }
                }
                }
                // Exactly ONE primary action and ONE alternative, never
                // two "Use recommended" controls at once (the in-card
                // toggle + full-width button duplication is gone):
                // recommended mode offers primary "Use recommended"
                // + secondary "Pick my own"; custom mode offers
                // primary "Save my macros" + secondary "Back to
                // recommended". Back is the toolbar chevron.
                if useCustomMacros {
                    stepPrimaryButton
                        // Patch 105: one combined disabled call (a
                        // second `.disabled` would be shadowed) —
                        // the button stays in the layout, invisible
                        // and untappable, while the keyboard is up;
                        // the floating copy above the keyboard is
                        // the live one.
                        .disabled(stepPrimaryDisabled || isSetupKeyboardUp)
                        .opacity(isSetupKeyboardUp ? 0 : 1)
                        .accessibilityHidden(isSetupKeyboardUp)
                    Button("Back to recommended") {
                        useCustomMacros = false
                    }
                    .platonSecondary()
                } else {
                    stepPrimaryButton
                        .disabled(stepPrimaryDisabled || isSetupKeyboardUp)
                        .opacity(isSetupKeyboardUp ? 0 : 1)
                        .accessibilityHidden(isSetupKeyboardUp)
                    Button("Pick my own") {
                        useCustomMacros = true
                        seedCustomFields(center: rec.center, ranges: rec.ranges)
                    }
                    .platonSecondary()
                }
            } else {
                PlatonCard {
                    Text(stepThreeEmptyText)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
                // Patch 106 (F12): the manual path — without it
                // this page was a dead end (notice only, no
                // fields, no buttons). Calories are editable and
                // the macros follow the goal split (F18 rule);
                // saving writes the custom macros and finishes.
                // `useCustomMacros` is forced on appear so the
                // primary button reads "Save my macros" and
                // `finishTargets()` takes the custom branch.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Enter your calories — protein, carbs and fat follow your goal split automatically.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                        customMacroRow(label: "Calories", text: $customCaloriesText, unit: "Cal")
                        customLockedMacroRow(label: "Protein", text: customProteinText, unit: "g")
                        customLockedMacroRow(label: "Carbs", text: customCarbsText, unit: "g")
                        customLockedMacroRow(label: "Fat", text: customFatText, unit: "g")
                    }
                }
                .onAppear {
                    useCustomMacros = true
                    seedStoredCustomFields()
                }
                stepPrimaryButton
                    .disabled(stepPrimaryDisabled || isSetupKeyboardUp)
                    .opacity(isSetupKeyboardUp ? 0 : 1)
                    .accessibilityHidden(isSetupKeyboardUp)
                // Patch 206 (F159): edit mode can save the
                // profile alone — no calorie override is
                // invented when there is no recommendation.
                // First run keeps no-skip (gate untouched).
                if !isFirstRun {
                    Button("Save profile only") {
                        saveProfileFields()
                        modelContext.platonSaveChecked()
                        dismiss()
                    }
                    .platonSecondary()
                }
            }
        }
    }

    /// The Calories custom-macro row, on the shared labeled row
    /// (Patch 31, UM-32). Patch 59 (F-03/F-05): `.pinput` field
    /// (84pt) + `.punit` pill. The shared `PlatonPInput` carries
    /// no focus callback, so the SM-2 hand-edit flag is kept by
    /// routing the binding through here: any user-typed change
    /// marks the fields hand-edited, while programmatic writes
    /// (seeding, save, clear) assign the @State directly and
    /// bypass this binding, so seeding itself still cannot set
    /// the flag. Typing — not focus — is now the trigger; a
    /// focus without typing leaves nothing to protect, so the
    /// outcome is unchanged.
    /// Patch 106 (F18/F12): only Calories is editable — the
    /// macro rows are locked displays recomputed from the goal
    /// split, so there are no per-macro hand-edit flags.
    /// Patch 206 (F147): hoisted typed calorie binding.
    private func customCalorieBinding(_ text: Binding<String>) -> Binding<String> {
        Binding(
            get: { text.wrappedValue },
            set: { newValue in
                guard newValue != text.wrappedValue else { return }
                customEditedAfterSeed = true
                text.wrappedValue = newValue
                applySplitComputedMacros()
            }
        )
    }

    private func customMacroRow(label: String, text: Binding<String>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
        PlatonLabeledRow(label: label) {
            HStack(spacing: 7) {
                PlatonPInput(text: customCalorieBinding(text))
                PlatonUnitPill(text: unit)
            }
        }
        if customCaloriesOutOfRange {
            Text("Enter calories between 800 and 8,000.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.danger)
        }
        }
    }

    /// One locked macro display row (Patch 106, F18/F12): the
    /// split-derived value for the entered calories (or the
    /// seeded value), never typed. Same `.pinput` geometry as
    /// the editable row, value as text; the unit is plain
    /// text, not a `.punit` pill (Patch 106.5, F42).
    private func customLockedMacroRow(label: String, text: String, unit: String) -> some View {
        PlatonLabeledRow(label: label) {
            HStack(spacing: 7) {
                // Patch 106 (F22): the displayed value ceilings to
                // a whole number, so a fractional stored custom
                // never shows a decimal here; the stored value
                // itself is untouched.
                Text(text.isEmpty ? "—" : (Double(text)?.macroWholeNumber ?? text))
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                    .frame(width: 84, alignment: .leading)
                // Patch 106.5 (F42): plain text, not a unit
                // pill — a pill reads as editable, and these
                // values cannot be changed.
                Text(unit)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
            }
        }
    }

    private var customMacrosValid: Bool {
        // Patch 31 (UN-3h): finite check, mirroring `parsed()` in
        // SettingsView — "inf" must not count as a valid macro.
        // Patch 206 (F210): calories also within 800–8,000.
        guard let calories = Double(customCaloriesText),
              calories.isFinite, (800...8000).contains(calories) else { return false }
        return [customProteinText, customCarbsText, customFatText]
            .allSatisfy { text in
                guard let value = Double(text) else { return false }
                return value.isFinite && value > 0
            }
    }

    private var customCaloriesOutOfRange: Bool {
        guard let value = Double(customCaloriesText), value.isFinite, value > 0 else { return false }
        return !(800...8000).contains(value)
    }

    /// Fingerprint of the current draft inputs (Patch 31, SM-2):
    /// the hash the re-seed decision keys on. Raw draft texts, so
    /// a changed weight re-seeds even before it resolves.
    private var draftFingerprint: String {
        setupDraftFingerprint(
            sex: sex,
            ageText: ageText,
            feetText: feetText,
            inchesText: inchesText,
            heightCmText: heightCmText,
            weightText: weightText,
            goal: goal,
            paceText: paceText,
            activityLevel: activityLevel
        )
    }

    /// True when leaving step 3 would discard unsaved work: any
    /// draft input differs from the stored profile, or the macro
    /// choice differs from the stored customs. Used only by the
    /// step-3 Back discard guard (UM-18/UH-5).
    private var stepThreeHasUnsavedChanges: Bool {
        guard let inputs = SetupRecommendation.resolve(
            sex: sex,
            ageText: ageText,
            feetText: feetText,
            inchesText: inchesText,
            heightCmText: heightCmText,
            weightText: recommendationWeightText,
            goal: goal,
            paceText: paceText,
            activityLevel: activityLevel,
            useMetricLength: useMetricLength,
            unitsWeight: profile.unitsWeight
        ) else {
            // Patch 125 (P9): unresolved drafts. First-run drafts
            // start blank, so the old "any typed draft" rule stands
            // there: typed text is a real edit. In edit mode with
            // no calculation weight, resolve fails on the blank
            // derived weight alone — the prefilled drafts are
            // untouched — so compare drafts against the stored
            // profile instead (see below).
            if isFirstRun {
                return !(firstName.trimmingCharacters(in: .whitespaces).isEmpty
                    && ageText.trimmingCharacters(in: .whitespaces).isEmpty
                    && weightText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            return unresolvedStepThreeHasUnsavedChanges
        }
        let profileDiffers = profile.firstName != firstName.trimmingCharacters(in: .whitespaces)
            || profile.sex != inputs.sex
            || profile.ageYears != inputs.ageYears
            || abs((profile.heightInches ?? 0) - inputs.heightInches) > 0.001
            // Weight is compared only at first-run setup: in edit
            // mode the resolved weight is the weigh-in-derived one,
            // which legitimately differs from the stored setup-time
            // weight and must never read as an unsaved change.
            || (isFirstRun && abs((profile.weightLbs ?? 0) - inputs.weightLbs) > 0.001)
            || profile.goal != inputs.goal
            || abs(profile.paceLbsPerWeek - inputs.paceLbsPerWeek) > 0.001
            || profile.activityLevel != inputs.activityLevel
        let storedHasCustoms = profile.customCalorieCenter != nil
            && profile.customProteinTop != nil
            && profile.customCarbsTop != nil
            && profile.customFatTop != nil
        let macroDiffers: Bool
        if useCustomMacros {
            if storedHasCustoms {
                let parsed: [Double?] = [Double(customCaloriesText), Double(customProteinText), Double(customCarbsText), Double(customFatText)]
                let stored: [Double?] = [profile.customCalorieCenter, profile.customProteinTop, profile.customCarbsTop, profile.customFatTop]
                macroDiffers = zip(parsed, stored).contains { pair in
                    guard let value = pair.0, value.isFinite, let saved = pair.1 else { return true }
                    return abs(value - saved) > 0.001
                }
            } else {
                macroDiffers = [customCaloriesText, customProteinText, customCarbsText, customFatText]
                    .contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            }
        } else {
            // Confirming the recommendation would clear stored customs.
            macroDiffers = storedHasCustoms
        }
        return profileDiffers || macroDiffers
    }

    /// Draft-vs-profile comparison for the unresolved-inputs case
    /// (Patch 125, P9): edit mode with no calculation weight, where
    /// `SetupRecommendation.resolve` fails on the blank derived
    /// weight alone. Each draft field is compared against what
    /// `loadFromProfile()` wrote, so untouched prefilled drafts
    /// read as unchanged. Weight is excluded: edit mode has no
    /// weight field and never prefills `weightText`. Custom macro
    /// fields are unseeded in the manual (no-recommendation) path,
    /// so a blank field is untouched, not a cleared edit — only a
    /// typed value differing from the stored customs counts.
    private var unresolvedStepThreeHasUnsavedChanges: Bool {
        // Height: parse the draft the way `resolve` does (no range
        // check — an out-of-range entry is still a change), and
        // compare with a 0.06in tolerance: `loadFromProfile`
        // formats inches/cm to one decimal, so an untouched
        // prefill round-trips up to 0.05in from the stored value.
        let draftHeightInches: Double?
        if useMetricLength {
            draftHeightInches = Double(heightCmText.trimmingCharacters(in: .whitespaces)).map { $0 / 2.54 }
        } else {
            let feetTrimmed = feetText.trimmingCharacters(in: .whitespaces)
            let inchesTrimmed = inchesText.trimmingCharacters(in: .whitespaces)
            if feetTrimmed.isEmpty && inchesTrimmed.isEmpty {
                draftHeightInches = nil
            } else if let feet = Double(feetTrimmed.isEmpty ? "0" : feetTrimmed),
                      let inches = Double(inchesTrimmed.isEmpty ? "0" : inchesTrimmed) {
                draftHeightInches = feet * 12 + inches
            } else {
                draftHeightInches = nil
            }
        }
        let heightTextPresent = useMetricLength
            ? !heightCmText.trimmingCharacters(in: .whitespaces).isEmpty
            : !(feetText.trimmingCharacters(in: .whitespaces).isEmpty
                && inchesText.trimmingCharacters(in: .whitespaces).isEmpty)
        let heightDiffers: Bool
        if let draft = draftHeightInches, let stored = profile.heightInches {
            heightDiffers = abs(draft - stored) > 0.06
        } else if draftHeightInches == nil, profile.heightInches == nil {
            heightDiffers = heightTextPresent
        } else {
            heightDiffers = true
        }
        // Pace: compare against the prefill baseline
        // (`loadFromProfile` writes "" for Maintain / zero pace).
        let storedPaceText = (profile.goal == .maintain || profile.paceLbsPerWeek == 0)
            ? "" : String(profile.paceLbsPerWeek)
        let paceTrimmed = paceText.trimmingCharacters(in: .whitespaces)
        let paceDiffers: Bool
        if paceTrimmed.isEmpty {
            paceDiffers = !storedPaceText.isEmpty
        } else if storedPaceText.isEmpty {
            paceDiffers = true
        } else if let draft = Double(paceTrimmed), let stored = Double(storedPaceText) {
            paceDiffers = abs(draft - stored) > 0.001
        } else {
            paceDiffers = true
        }
        let storedHasCustoms = profile.customCalorieCenter != nil
            && profile.customProteinTop != nil
            && profile.customCarbsTop != nil
            && profile.customFatTop != nil
        let macroDiffers: Bool
        if useCustomMacros {
            if storedHasCustoms {
                let fields = [customCaloriesText, customProteinText, customCarbsText, customFatText]
                let stored = [profile.customCalorieCenter, profile.customProteinTop, profile.customCarbsTop, profile.customFatTop]
                macroDiffers = zip(fields, stored).contains { pair in
                    let trimmed = pair.0.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return false }
                    guard let value = Double(trimmed), value.isFinite, let saved = pair.1 else { return true }
                    return abs(value - saved) > 0.001
                }
            } else {
                macroDiffers = [customCaloriesText, customProteinText, customCarbsText, customFatText]
                    .contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            }
        } else {
            macroDiffers = storedHasCustoms
        }
        return profile.firstName != firstName.trimmingCharacters(in: .whitespaces)
            || profile.sex != sex
            || parsedAgeValue != profile.ageYears
            || heightDiffers
            || profile.goal != goal
            || paceDiffers
            || profile.activityLevel != activityLevel
            || macroDiffers
    }

    /// Split-computed macros for the calorie value currently in the
    /// custom Calories field (Patch 100.11, mirroring Patch 49 in
    /// the Settings nutrition-targets editor): the goal percentage
    /// split applied to the entered target, using the DRAFT goal.
    /// Nil when the calorie field holds no valid positive number.
    /// The recommendation engine is not involved.
    private var splitComputedMacros: (protein: Int, carbs: Int, fat: Int)? {
        let trimmed = customCaloriesText.trimmingCharacters(in: .whitespaces)
        guard let calories = Double(trimmed), calories.isFinite,
              (800...8000).contains(calories) else { return nil }
        return GoalMacroSplit.split(for: goal).macros(calories: cappedInt(calories))
    }

    /// Recomputes every custom macro field from the current
    /// calorie field, via the goal split (Patch 106, F18/F12:
    /// macros are locked to the split — only calories are
    /// editable). Called only from the Calories row's binding
    /// (a user edit), never from seeding, which writes the
    /// @State directly. No-op when the calorie field holds no
    /// valid number: stale computed text is left alone rather
    /// than wiped.
    private func applySplitComputedMacros() {
        guard let computed = splitComputedMacros else { return }
        customProteinText = "\(computed.protein)"
        customCarbsText = "\(computed.carbs)"
        customFatText = "\(computed.fat)"
    }

    /// Prefills the custom fields from the recommendation (or from
    /// saved custom values on the FIRST seed when editing).
    /// Patch 31 (SM-2): re-seeds on step-3 entry when the draft
    /// inputs changed (fingerprint), unless the user hand-edited
    /// a field — hand edits are never overwritten. First-run setup
    /// never seeds from stored custom values: the fields come from
    /// the recommendation just computed. On a re-seed after a
    /// draft change, the CURRENT recommendation wins over stored
    /// customs, which are stale for the new drafts.
    private func seedCustomFields(center: Double, ranges: (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>)) {
        let fingerprint = draftFingerprint
        guard fingerprint != seededFingerprint, !customEditedAfterSeed else { return }
        let isFirstSeed = seededFingerprint == nil
        seededFingerprint = fingerprint
        if !isFirstRun, isFirstSeed,
           let custom = profile.customCalorieCenter,
           let protein = profile.customProteinTop,
           let carbs = profile.customCarbsTop,
           let fat = profile.customFatTop {
            customCaloriesText = custom.cleanNumber
            customProteinText = protein.cleanNumber
            customCarbsText = carbs.cleanNumber
            customFatText = fat.cleanNumber
        } else {
            customCaloriesText = center.cleanNumber
            customProteinText = Double(ranges.protein.upperBound).cleanNumber
            customCarbsText = Double(ranges.carbs.upperBound).cleanNumber
            customFatText = Double(ranges.fat.upperBound).cleanNumber
        }
    }

    /// Patch 206 (F159): prefill stored customs in the
    /// no-recommendation manual path, so editing shows what
    /// is saved instead of blank fields. Hand edits win.
    private func seedStoredCustomFields() {
        guard !isFirstRun, !customEditedAfterSeed else { return }
        if let custom = profile.customCalorieCenter,
           let protein = profile.customProteinTop,
           let carbs = profile.customCarbsTop,
           let fat = profile.customFatTop {
            customCaloriesText = custom.cleanNumber
            customProteinText = protein.cleanNumber
            customCarbsText = carbs.cleanNumber
            customFatText = fat.cleanNumber
        } else if let custom = profile.customCalorieCenter {
            customCaloriesText = custom.cleanNumber
            applySplitComputedMacros()
        }
    }

    /// Records a confirmed first-run setup for the program wizard.
    /// Edit-mode calls are no-ops: the flag is neither set nor
    /// cleared by editing (the wizard owns consuming/clearing it).
    /// `defaults` is injectable so tests can use an isolated suite.
    static func recordFirstRunCompletion(isFirstRun: Bool, defaults: UserDefaults = .standard) {
        guard isFirstRun else { return }
        defaults.set(true, forKey: firstRunNeedsProgramKey)
    }

    /// Commits the step-3 choice: recommended clears any custom
    /// targets; custom saves the entered numbers. In first-run mode
    /// the wizard handoff flag is set, then the sheet closes.
    /// Setup itself never presents the wizard.
    ///
    /// Patch 31 (UH-5): THE single save point. This is the only
    /// place that writes the profile: it first applies the step
    /// 1–2 drafts (`saveProfileFields`, which saves nothing
    /// itself), then the step-3 macro choice, then ONE save.
    /// Nothing is written when advancing between steps, so
    /// Cancel/back before this point discards everything.
    private func finishTargets() {
        // Patch 206 (F159/F210): an invalid custom entry never
        // falls through to clearing stored customs.
        if useCustomMacros, !customMacrosValid { return }
        saveProfileFields()
        if useCustomMacros,
           let calories = Double(customCaloriesText), calories.isFinite,
           let protein = Double(customProteinText), protein.isFinite,
           let carbs = Double(customCarbsText), carbs.isFinite,
           let fat = Double(customFatText), fat.isFinite {
            profile.customCalorieCenter = calories
            profile.customProteinTop = protein
            profile.customCarbsTop = carbs
            profile.customFatTop = fat
        } else {
            profile.customCalorieCenter = nil
            profile.customProteinTop = nil
            profile.customCarbsTop = nil
            profile.customFatTop = nil
        }
        // Patch 295: a failed save keeps the form (and
        // does not hand off to the wizard) instead of
        // dismissing as if saved. The checked-save alert
        // reports the failure.
        guard modelContext.platonSaveChecked() else { return }
        Self.recordFirstRunCompletion(isFirstRun: isFirstRun)
        dismiss()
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
        // field to fill (the rolling median shows read-only), and
        // prefilling the draft from the stored setup-time weight
        // would let the step-3 recommendation silently reuse it.
        // The recommendation resolves from the weigh-in-derived
        // weight instead (see `recommendationWeightText`).
        goal = profile.goal
        // Maintain has no pace and the Goal picker clears the
        // stored pace to a 0 sentinel: never prefill "0.0" from
        // it. A blank pace is the honest Maintain state, and
        // calorieTargetCenter ignores pace for Maintain.
        paceText = (profile.goal == .maintain || profile.paceLbsPerWeek == 0) ? "" : String(profile.paceLbsPerWeek)
        activityLevel = profile.activityLevel
        useCustomMacros = profile.customCalorieCenter != nil
            && profile.customProteinTop != nil
            && profile.customCarbsTop != nil
            && profile.customFatTop != nil
        seededFingerprint = nil
        customEditedAfterSeed = false
    }

    // MARK: - Validation (assistant-chosen bounds)
    //
    // Bounds: age 1–120; height 24–96 in as stored; weight 50–600 lb
    // as stored, reusing the Dashboard weigh-in range (50–600 lb)
    // for consistency. Sex, age, and height are REQUIRED in both
    // modes: a blank field blocks Continue instead of silently
    // letting the step-3 recommendation reuse an old stored value
    // (Patch 24 — this supersedes the earlier blank-keeps-stored
    // validation rule; `saveProfileFields` still guards its
    // assignments as defence in depth, and edit mode exits without
    // saving via Cancel). Weight is REQUIRED only at first-run
    // setup: edit mode has no weight field (the rolling median
    // shows read-only), so there is nothing to validate there.
    // Activity level is likewise required on
    // step 2: no level is preselected in first-run setup. A field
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

    /// Applies the step 1 + 2 draft fields to the profile WITHOUT
    /// saving and WITHOUT dismissing. Patch 31 (UH-5): the single
    /// save point is `finishTargets()` — this function only stages
    /// the values in memory, so nothing is persisted if the user
    /// backs out before confirming step 3. Step 3 computes from
    /// the entered drafts, not from these staged values.
    private func saveProfileFields() {
        // Trimmed: a spaces-only first name is blank, not a name.
        profile.firstName = firstName.trimmingCharacters(in: .whitespaces)
        profile.sex = sex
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
        // Patch 343: changing goal, pace, or activity re-baselines
        // the target. A stored custom/check-in centre otherwise
        // froze the old goal's calories in place indefinitely —
        // switch cut to bulk and the cut target stayed. Clearing
        // the override lets the recommendation follow the new
        // goal immediately; step 3 can still pick custom numbers.
        let newPace: Double = goal == .maintain ? 0
            : min(Double(paceText.trimmingCharacters(in: .whitespaces)) ?? profile.paceLbsPerWeek,
                  paceCeilingLbsPerWeek(for: goal))
        if !isFirstRun,
           profile.goal != goal
            || abs(profile.paceLbsPerWeek - newPace) > 0.001
            || (activityLevel != nil && profile.activityLevel != activityLevel) {
            profile.customCalorieCenter = nil
            profile.customProteinTop = nil
            profile.customCarbsTop = nil
            profile.customFatTop = nil
        }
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
        // No save here (UH-5): finishTargets() saves once, after
        // the step-3 macro choice is applied.
    }
}

/// Patch 206 (F239): conditional setup chrome — shared
/// sheet-top chrome with back, or the bare page title when
/// no back affordance may show (first-run step 1).
private extension View {
    @ViewBuilder
    func setupChrome(
        title: String,
        showsBack: Bool,
        paintsField: Bool,
        onBack: @escaping () -> Void
    ) -> some View {
        if showsBack {
            platonSheetTopChrome(title: title, onBack: onBack, paintsField: paintsField) {
                EmptyView()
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

/// Fingerprint of the step 1–2 draft inputs (Patch 31, SM-2):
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

/// The step-3 recommendation inputs, resolved ONLY from the values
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
