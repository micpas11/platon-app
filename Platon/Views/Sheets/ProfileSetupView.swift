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
/// activity live on Progress (Patch 393), and the macros step is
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
    /// Patch 371: edit-mode profile fields are locked until the
    /// top-right pencil is tapped; tapping it again validates,
    /// saves, and re-locks. First-run setup is never locked.
    @State private var isEditingProfile = false
    /// Patch 524: real Save/Discard (mockup approved Dec 25,
    /// 2026). Unlocking snapshots the drafts; nothing writes
    /// until Save changes (or the pencil again). Discard
    /// reloads the stored profile and re-locks. Backing out
    /// dirty asks first (3A); a clean back leaves silently.
    @State private var editBaseline: String?
    @State private var showDiscardAlert = false
    @State private var showSavedPill = false
    @State private var savedPillTask: Task<Void, Never>?
    private var profileFieldsLocked: Bool {
        !isFirstRun && !isEditingProfile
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
    @State private var showSexRequired = false
    @State private var ageError: String?
    @State private var heightError: String?
    @State private var weightError: String?
    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var setupKeyboardHeight: CGFloat = 0
    @State private var isSetupKeyboardUp = false

    /// The floating action pill's lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.
    private var setupKeyboardLift: CGFloat {
        setupKeyboardHeight > 0.5 ? setupKeyboardHeight : 0
    }

    private var useMetricLength: Bool { profile.unitsLength == .centimeters }

    var body: some View {
        Group {
            if isPushed {
                setupContent
                    // Patch 566 (#14): the pushed form's
                    // left-edge swipe-back is the same
                    // bypass in navigation form — off while
                    // dirty, restored when clean or gone.
                    .background(
                        PlatonInteractivePopGuard(disabled: profileDraftsDirty))
            } else {
                PlatonSheet {
                    PlatonInstantNavigationStack {
                        setupContent
                    }
                    // First run cannot be swipe-dismissed.
                    // Patch 566 (Apple-feel #14): edit mode
                    // cannot be swipe-dismissed while dirty
                    // either — the swipe bypassed the Patch
                    // 524 discard question and dropped the
                    // drafts silently. Clean, it dismisses
                    // as before; dirty, Back/Discard asks.
                    .interactiveDismissDisabled(isFirstRun || profileDraftsDirty)
                }
            }
        }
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
        isFirstRun ? "Set up your profile" : "Your profile"
    }

    /// Patch 524: edit-mode fields are drafts once unlocked —
    /// nothing writes until Save. Backing out with unsaved
    /// changes asks first (mockup 3A, Michael's pick); a clean
    /// back leaves silently. First-run drafts save only on
    /// Save profile, unchanged.
    private func setupBackTapped() {
        if !isFirstRun, profileDraftsDirty {
            showDiscardAlert = true
        } else if !isFirstRun {
            dismiss()
        }
    }

    /// Patch 524: normalised fingerprint of the editable
    /// drafts, so retyping the same value in another format
    /// (age "035", height 6'1 vs the 6'1.0 prefill) is not
    /// dirty, while any real change is.
    private var draftFingerprint: String {
        func number(_ text: String) -> String {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard let value = Double(trimmed) else { return trimmed }
            return String(format: "%.3f", value)
        }
        // Patch 679: fingerprint the VISIBLE height text
        // (parsed), not the hidden feet/inches drafts — a
        // prefilled 6'1" whose drafts never synced read as
        // blank here and at Save ("Enter your height").
        // Smart-quote and 6'1 vs 6'1.0 spellings of the
        // same height fingerprint identically.
        let heightFingerprint: String = {
            if useMetricLength { return number(heightCmText) }
            guard let parsed = parseHeightFeetInches(heightText),
                  let feet = Double(parsed.feet) else {
                return heightText.trimmingCharacters(in: .whitespaces)
            }
            let inches = Double(parsed.inches) ?? 0
            return String(format: "%.3f", feet * 12 + inches)
        }()
        return [
            firstName.trimmingCharacters(in: .whitespaces),
            sex?.rawValue ?? "",
            number(ageText),
            heightFingerprint,
            number(heightCmText),
        ].joined(separator: "|")
    }

    private var profileDraftsDirty: Bool {
        guard isEditingProfile, let editBaseline else { return false }
        return draftFingerprint != editBaseline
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
            editBaseline = draftFingerprint
            isEditingProfile = true
        }
    }

    /// Patch 524: Discard puts every draft back to the stored
    /// profile, clears the errors, and re-locks, staying on
    /// the page. Nothing was written while editing, so there
    /// is nothing to undo in the store.
    private func discardProfileChanges() {
        loadFromProfile()
        showSexRequired = false
        ageError = nil
        heightError = nil
        weightError = nil
        PlatonKeyboard.resign() // Patch 658: shared resign
        editBaseline = draftFingerprint
        isEditingProfile = false
    }

    /// Patch 371.2 / 524: the one save-and-lock path, shared
    /// by tapping the pencil again and the Save changes pill
    /// at the bottom while editing — the ONLY edit-mode write.
    /// Invalid fields stay unlocked with their errors showing.
    private func saveProfileChanges() {
        guard validateStepOne() else { return }
        saveProfileFields()
        guard modelContext.platonSaveChecked() else { return }
        PlatonKeyboard.resign() // Patch 658: shared resign
        editBaseline = draftFingerprint
        isEditingProfile = false
        // Patch 524: the Saved pill (Michael's pick) floats
        // for about two seconds, then fades on its own.
        savedPillTask?.cancel()
        withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) { showSavedPill = true }
        savedPillTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) { showSavedPill = false }
        }
    }

    /// Patch 371.1: pencil in the top bar's trailing slot, at
    /// the top right of the window (44pt hit target, 36pt
    /// circle like back). Edit-mode profile only — first run
    /// is unlocked already and the goal page has no lock.
    @ViewBuilder
    private var profilePencilButton: some View {
        if !isFirstRun {
            Button(action: profilePencilTapped) {
                Image(systemName: "pencil")
                    .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(isEditingProfile ? PlatonColor.accent : PlatonColor.muted)
                    .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(isEditingProfile ? PlatonColor.accent : PlatonColor.glassLine, lineWidth: 1))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel(isEditingProfile ? "Lock profile" : "Edit profile")
        }
    }

    private var setupContent: some View {
        // ScrollView (not a plain VStack): when the keyboard
        // opens, the form scrolls instead of sliding up under the
        // large title and hiding Continue behind the keyboard.
        ScrollView {
            VStack(spacing: PlatonLayout.gap) {
                stepOne
            }
            // Patch 733: margin only — shell owns
            // the 106pt clearance when pushed (the
            // old margin+margin trapped the last
            // field/button behind the pill); sheet
            // mode resets it at the PlatonSheet
            // boundary and rests at margin.
            .padding(PlatonLayout.margin)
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
        // Patch 571 (#17): Return chains First name -> Age
        // and Height -> Current weight.
        .platonReturnAdvances()
        // Patch 206 (F239) VETO-FLAG chrome only: shared sheet
        // top chrome (back circle + title) replaces the system
        // toolbar. First-run step 1 keeps the bare page title —
        // no back/dismiss affordance is introduced there, and
        // the setup gate/flow logic is untouched.
        .setupChrome(
            title: stepTitle,
            showsBack: !isFirstRun,
            paintsField: isPushed,
            // Patch 570 (#14): sheet root exits with
            // X/Cancel, the pushed page with a chevron.
            exit: isPushed ? .back : .close("Cancel"),
            onBack: setupBackTapped
        ) {
            profilePencilButton
        }
        // Patch 105: the floating copy of the current step's
        // primary action, offset to sit directly above the
        // keyboard — the reported overlap plus a 12pt gap —
        // with the page margin on the sides. Patch 602: no
        // Done pill beside it (Apple way). It exists only
        // while the keyboard is up; with the
        // keyboard down the in-flow button is the only one.
        // `.offset` (not padding) carries the lift, so only the
        // button's own rect is tappable. No toolbar of any
        // kind — the Patch 91.7 ban stands. Dual-host (sheet +
        // pushed, see `body`): the guide reads per-view, so the
        // same values hold in both hosts with no double-lift
        // concern.
        .overlay(alignment: .bottom) {
            if isSetupKeyboardUp {
                HStack(alignment: .bottom, spacing: PlatonLayout.space10) {
                    stepPrimaryButton
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(setupKeyboardLift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
                // Patch 557: no lift animation — the pill tracks
                // the keyboard layout guide 1:1 (Patch 257).
            }
        }
        // Patch 524: no edit-mode auto-save — drafts write
        // only on Save changes. The height field still keeps
        // its parsed feet/inches drafts in step while typing.
        .onChange(of: heightText) { old, new in syncHeightDraft(old: old, new: new) }
        .overlay { profileDiscardDialog }
        .overlay(alignment: .bottom) { profileSavedPill }
    }

    /// Patch 524 (mockup 3A): backing out dirty asks first,
    /// the shared discard dialog Nutrition targets / DEXA
    /// already use. Discard changes leaves; Keep editing
    /// stays with drafts intact. Patch 568: native
    /// destructive confirm — no backdrop tap can answer it.
    private var profileDiscardDialog: some View {
        Color.clear.platonDialogHost()
            .platonNativeConfirm(
                isPresented: $showDiscardAlert,
                title: "Discard unsaved changes?",
                message: "Your profile edits have not been saved.",
                confirmLabel: "Discard changes",
                destructive: true,
                cancelLabel: "Keep editing",
                onConfirm: {
                    discardProfileChanges()
                    dismiss()
                },
                clear: { showDiscardAlert = false })
    }

    /// Patch 524: the Saved pill floats above the bottom
    /// margin after Save changes, then fades on its own.
    /// Nothing to tap; touches pass through it.
    @ViewBuilder
    private var profileSavedPill: some View {
        if showSavedPill {
            // Patch 565: the shared Saved pill (this pill's
            // Patch 524 look, now one component app-wide).
            // Caller timing/task above is unchanged.
            PlatonSavedPill()
        }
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
            if isEditingProfile {
                // Patch 524 (approved mockup): Discard beside
                // Save changes, in flow and floating above the
                // keyboard with Done via the Patch 105 overlay.
                HStack(spacing: PlatonLayout.space10) {
                    Button("Discard") {
                        discardProfileChanges()
                    }
                    .platonDangerPill()
                    .frame(width: 120)
                    Button("Save changes") {
                        saveProfileChanges()
                    }
                    .platonPrimary()
                }
            } else if isFirstRun {
                Button("Save profile") {
                    guard validateStepOne() else { return }
                    saveProfileFields()
                    guard modelContext.platonSaveChecked() else { return }
                    Self.recordFirstRunCompletion(isFirstRun: isFirstRun)
                    dismiss()
                }
                .platonPrimary()
            }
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
            // Patch 679: the visible field is the source
            // (see draftFingerprint); drafts are fallback.
            let parsed = parseHeightFeetInches(heightText)
            let feetSource = parsed.flatMap { $0.feet.isEmpty ? nil : $0.feet } ?? feetText
            let inchesSource = parsed.flatMap { $0.inches.isEmpty ? nil : $0.inches } ?? inchesText
            let feet = Double(feetSource.trimmingCharacters(in: .whitespaces)) ?? 0
            let inches = Double(inchesSource.trimmingCharacters(in: .whitespaces)) ?? 0
            guard feet > 0 || inches > 0 else { return }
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
    /// valid height can never save behind garbage text;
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
                    .platonFont(PlatonType.sub, weight: .medium)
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
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                    Text("These decide how you enter the measurements below.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                    VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                        Text("Weight")
                            .platonFont(PlatonType.sub, weight: .semibold)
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
                            .platonFont(PlatonType.sub, weight: .semibold)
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
                            .platonFont(PlatonType.sub, weight: .semibold)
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
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                        mesoPctRow(
                            labels: ["Sunday", "Monday"],
                            selectedIndex: profile.weekStart == .monday ? 1 : 0,
                            onSelect: { index in
                                // Patch 675: re-anchor preserving
                                // today's week/phase under the new
                                // week-start day, same as Settings
                                // → Preferences.
                                let newWeekStart: WeekStart = index == 1 ? .monday : .sunday
                                if let start = profile.mesocycleStartDate {
                                    // Patch 677: paused reference +
                                    // pending-edit shift, as Settings.
                                    let reference = profile.mesocyclePausedAt ?? Date()
                                    let oldWeekStart = mesocycleWeekStartDate(
                                        containing: reference, weekStart: profile.weekStart)
                                    let shiftedWeekStart = mesocycleWeekStartDate(
                                        containing: reference, weekStart: newWeekStart)
                                    let schedule = mesocycleReanchoredSchedule(
                                        startDate: start, today: reference,
                                        oldHardWeeks: profile.mesocycleHardWeeks,
                                        oldDeloadWeeks: profile.mesocycleDeloadWeeks,
                                        extraDeloadWeeks: max(0, profile.mesocycleDeloadExtensionWeeks ?? 0),
                                        newHardWeeks: profile.mesocycleHardWeeks,
                                        newDeloadWeeks: profile.mesocycleDeloadWeeks,
                                        weekStart: newWeekStart)
                                    profile.mesocycleStartDate = schedule.startDate
                                    profile.mesocycleDeloadExtensionWeeks = schedule.extraDeloadWeeks
                                    profile.shiftMesocyclePercentageSchedule(
                                        after: reference,
                                        byDays: Calendar(identifier: .gregorian).dateComponents(
                                            [.day], from: oldWeekStart, to: shiftedWeekStart).day ?? 0)
                                }
                                profile.weekStart = newWeekStart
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
                            .platonFont(PlatonType.body, weight: .semibold)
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
                        PlatonTextInput(placeholder: "First name", text: $firstName, plain: true)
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
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                    // Patch 206 (F239): shared option rows
                    // (stacked; check shows the selection).
                    // Patch 725 (mockup D, Michael Jan 1, 2027):
                    // Sex is the shared segmented control, equal
                    // halves. Optional selection: nothing is
                    // pre-picked on fresh setup (required, no
                    // skip); picking clears the required error.
                    PlatonSegmentControl(
                        options: [Sex.female, Sex.male] as [Sex?],
                        selection: Binding(
                            get: { sex },
                            set: { sex = $0; if $0 != nil { showSexRequired = false } }),
                        fillsWidth: true
                    ) { $0 == .female ? "Female" : "Male" }
                    if showSexRequired {
                        PlatonInlineError(message: "Sex is required for the calculations.")
                    }
                    Divider()

                    // Label LEFT, field RIGHT rows. Units ride in
                    // pills beside the fields; no field relies on a
                    // placeholder that disappears while typing.
                    VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                        HStack(spacing: PlatonLayout.space7) {
                            Text("Age")
                                .platonFont(PlatonType.body, weight: .semibold)
                            Spacer()
                            // Patch 59 (F-03/F-04): `.pinput`, 84pt.
                            // Patch 325.1 (user, Dec 19, 2026):
                            // no "years" pill — Age says it.
                            PlatonPInput(text: $ageText, width: 110, keyboardType: .numberPad, fontWeight: .semibold, accessibilityName: "Age", plain: true)
                        }
                        if let ageError {
                            PlatonInlineError(message: ageError)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                        HStack(spacing: PlatonLayout.space6) {
                            Text("Height")
                                .platonFont(PlatonType.body, weight: .semibold)
                            Spacer()
                            if useMetricLength {
                                // Patch 59 (F-03/F-04/F-05):
                                // `.pinput`, 84pt, + `.punit` pill.
                                PlatonPInput(text: $heightCmText, width: 84, keyboardType: .decimalPad, fontWeight: .semibold, accessibilityName: "Height in centimetres", plain: true)
                                Text("cm").platonFont(PlatonType.body, weight: .semibold).foregroundStyle(PlatonColor.accent)
                            } else {
                                // Patch 342: ONE elegant field,
                                // 6'1" — no ft/in boxes or pills.
                                // Numbers-and-punctuation keyboard
                                // so ' and " are one tap away;
                                // "6 1" and "6ft 1in" also parse.
                                // Patch 701: the placeholder is
                                // "—", never an example height.
                                // Patch 679 made this change and
                                // Patch 696's visual revert undid
                                // it, so an EMPTY field showed
                                // 6'1" as if entered and the
                                // first Save said "Enter your
                                // height" (reproduced at 699).
                                // The example lives in the
                                // accessibility name and the
                                // validation message instead.
                                PlatonPInput(placeholder: "—", text: $heightText, width: 110, keyboardType: .numbersAndPunctuation, fontWeight: .semibold, accessibilityName: "Height, feet and inches, for example 6 feet 1 inch", plain: true)
                            }
                        }
                        if let heightError {
                            PlatonInlineError(message: heightError)
                        }
                    }

                    Divider()

                    // Weight is asked ONLY at initial setup. In edit
                    // mode this row shows the 7-day rolling median
                    // read-only: weight changes only by logging
                    // weigh-ins, never by typing here.
                    if isFirstRun {
                        VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                            HStack(spacing: PlatonLayout.space7) {
                                Text("Current weight")
                                    .platonFont(PlatonType.body, weight: .semibold)
                                Spacer()
                                // Patch 59 (F-03/F-04): `.pinput`,
                                // 84pt, + `.punit` pill.
                                PlatonPInput(text: $weightText, width: 84, keyboardType: .decimalPad, fontWeight: .semibold, accessibilityName: "Current weight", plain: true)
                                Text(profile.unitsWeight.label).platonFont(PlatonType.body, weight: .semibold).foregroundStyle(PlatonColor.accent)
                            }
                            if let weightError {
                                PlatonInlineError(message: weightError)
                            }
                        }
                    } else {
                        HStack(spacing: PlatonLayout.space7) {
                            // Patch 481 (mockup 6A): this is
                            // the 7-day trend, not today's
                            // scale weight — label it so.
                            Text("Trend weight")
                                .platonFont(PlatonType.body, weight: .semibold)
                            Spacer()
                            if let text = displayTrendText {
                                Text(text)
                                    .platonFont(PlatonType.body, weight: .semibold)
                                    .foregroundStyle(PlatonColor.accent)
                            } else {
                                Text("—")
                                    .platonFont(PlatonType.body, weight: .semibold)
                                    .foregroundStyle(PlatonColor.muted)
                            }
                            Text(profile.unitsWeight.label).platonFont(PlatonType.body, weight: .semibold).foregroundStyle(PlatonColor.accent)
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
                    .platonFont(PlatonType.sub, weight: .medium)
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
        // Patch 701: commit the stored height into BOTH
        // representations — the visible ft/in field, its
        // hidden feet/inches drafts, and the cm field —
        // whichever unit is showing. Before, only the
        // showing unit was filled, so the other unit's
        // field stayed blank behind a height that looked
        // entered, and Save answered "Enter your height"
        // until it was retyped (reproduced at Patch 699).
        // No stored height clears every height draft, so
        // Discard cannot leave a typed height standing as
        // if it were the stored one.
        if let height = profile.heightInches {
            let parts = feetInchesText(totalInches: height)
            feetText = parts.feet
            inchesText = parts.inches
            heightText = formatHeightFeetInches(totalInches: height)
            heightCmText = String(format: "%.1f", height * 2.54)
        } else {
            feetText = ""
            inchesText = ""
            heightText = ""
            heightCmText = ""
        }
        // Weight is NEVER prefilled in edit mode: there is no weight
        // field to fill (the rolling trend shows read-only).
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
        // Patch 679: validate the VISIBLE field. A height
        // prefilled on screen (6'1") must save on the
        // first Save even if the hidden feet/inches
        // drafts never synced — they are a typing aid,
        // not the record. Empty visible field = no
        // height entered, whatever the drafts hold.
        let heightTrimmed = heightText.trimmingCharacters(in: .whitespaces)
        guard !heightTrimmed.isEmpty else { return "Enter your height." }
        guard let parsed = parseHeightFeetInches(heightTrimmed),
              let feet = Double(parsed.feet.isEmpty ? "0" : parsed.feet),
              let inches = Double(parsed.inches.isEmpty ? "0" : parsed.inches) else {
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

    /// Applies draft fields to the profile WITHOUT saving.
    /// Patch 419: profile fields only — goal/pace/activity
    /// live on Progress (Patch 393) and are never written here.
    private func saveProfileFields() {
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
        } else if let parsed = parseHeightFeetInches(
                    heightText.trimmingCharacters(in: .whitespaces)) {
            // Patch 679: save what the field shows (see
            // heightValidationError), drafts or no drafts.
            let feet = Double(parsed.feet) ?? 0
            let inches = Double(parsed.inches) ?? 0
            let total = feet * 12 + inches
            if feet >= 0, inches >= 0, inches < 12, (24...96).contains(total) {
                profile.heightInches = total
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
        exit: PlatonTopBarExit,
        onBack: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        if showsBack {
            platonSheetTopChrome(title: title, onBack: onBack, paintsField: paintsField, exit: exit) {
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
    // Patch 679: EVERY smart-quote spelling iOS can
    // produce or a paste can carry — opening quotes
    // (6\u{2018}1\u{201C}) were rejected while closing
    // ones (6\u{2019}1\u{201D}) parsed, so a typed
    // height could read as garbage depending on where
    // autocorrect decided the quote opened.
    var cleaned = text.lowercased()
    for quote in ["\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}",
                  "\u{2032}", "\u{00B4}", "`"] {
        cleaned = cleaned.replacingOccurrences(of: quote, with: "'")
    }
    for quote in ["\u{201C}", "\u{201D}", "\u{201E}", "\u{201F}",
                  "\u{2033}"] {
        cleaned = cleaned.replacingOccurrences(of: quote, with: "\"")
    }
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
