import Foundation
import SwiftUI
import SwiftData
import UIKit

/// Shared first-run setup / profile edit sheet, as ONE flow inside a
/// single NavigationStack: steps advance in place (step state) with a
/// toolbar back chevron, and nothing inside setup presents a nested
/// sheet, full-screen cover, or popover.
/// Step 1: sex (Female/Male only, required), age, height, current weight.
/// Step 2: goal + pace + activity level (the TDEE picker).
/// Step 3: macro recommendation — confirm it, or pick your own.
/// First run has NO skip: there is no "Set up later" / Cancel button
/// and swipe-to-dismiss is disabled until the macros step is
/// confirmed. This supersedes the earlier "Set up later leaves the
/// app fully usable" rule. Settings-initiated editing keeps Cancel.
/// First-run setup never prefills from a stored profile: drafts start
/// blank and the onAppear prefill runs in edit mode only. The step-3
/// recommendation is computed from the entered drafts only, picker-only
/// (Mifflin-St Jeor BMR x activity picker, no measured-activity blend).
struct ProfileSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var profile: Profile
    /// True when opened as first-run setup: no dismiss until the
    /// macros step is confirmed, and no prefill from a stored profile.
    var isFirstRun: Bool = false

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
    @State private var customSeeded = false

    private var useMetricLength: Bool { profile.unitsLength == .centimeters }

    var body: some View {
        PlatonSheet {
            NavigationStack {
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
                }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(step == 1 ? (isFirstRun ? "Set up your profile" : "Your profile") : step == 2 ? "Your goal" : "Your macros")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    // Back chevron on steps 2–3 (the web back arrow);
                    // Cancel only on step 1 in edit mode. First run
                    // has no leading dismiss control at any step.
                    if step > 1 {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button {
                                step -= 1
                            } label: {
                                HStack(spacing: 2) {
                                    Image(systemName: "chevron.left")
                                    Text("Back")
                                }
                            }
                        }
                    } else if !isFirstRun {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { dismiss() }
                        }
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { dismissKeyboard() }
                    }
                }
            }
            // First run cannot be swipe-dismissed; edit mode can.
            .interactiveDismissDisabled(isFirstRun)
        }
        .onAppear {
            // Prefill runs in edit mode ONLY. First-run drafts stay
            // at their blank @State initial values even when a stored
            // profile already holds values.
            if !isFirstRun { loadFromProfile() }
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// Small unit pill shown to the right of a row field
    /// ("years", "ft", "in", "cm", "lb"/"kg").
    private func unitPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: PlatonType.sub, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(PlatonColor.surfaceSecondary)
            .clipShape(Capsule())
    }

    /// One selectable option row (goal / activity level): label left,
    /// checkmark when selected, tinted fill when selected.
    private func optionRow(_ label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label)
                    .font(.system(size: PlatonType.body))
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(isSelected ? PlatonColor.accent.opacity(0.12) : PlatonColor.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    private var stepOne: some View {
        Group {
            // Web reference (first run): "Nothing is prefilled — sex,
            // age, height, current weight and activity level are
            // yours to enter." Edit mode prefills from the stored
            // profile, so the text must not appear there.
            if isFirstRun {
                Text("Nothing is prefilled — sex, age, height, current weight and activity level are yours to enter.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // First name: label LEFT, field RIGHT, EMPTY box
                    // (no placeholder text, no "optional" wording).
                    // The box is empty on fresh setup; on edit it
                    // shows the stored name.
                    HStack {
                        Text("First name")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                        Spacer()
                        TextField("", text: $firstName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: PlatonType.body))
                            .frame(width: 160)
                    }

                    Divider()

                    // Sex: section label + two big buttons. Female /
                    // Male only, required.
                    Text("Sex")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                    HStack(spacing: PlatonLayout.gap) {
                        ForEach([Sex.female, Sex.male], id: \.self) { option in
                            Button(option == .female ? "Female" : "Male") {
                                sex = option
                                showSexRequired = false
                            }
                            .buttonStyle(PlatonButtonStyle(isPrimary: sex == option))
                        }
                    }
                    if showSexRequired {
                        Text("Sex is required for the calculations.")
                            .font(.system(size: PlatonType.sub))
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
                        HStack {
                            Text("Age")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                            Spacer()
                            TextField("", text: $ageText)
                                .keyboardType(.numberPad)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: PlatonType.body))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 72)
                            unitPill("years")
                        }
                        if let ageError {
                            Text(ageError)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Height")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                            Spacer()
                            if useMetricLength {
                                TextField("", text: $heightCmText)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: PlatonType.body))
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 90)
                                unitPill("cm")
                            } else {
                                TextField("", text: $feetText)
                                    .keyboardType(.numberPad)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: PlatonType.body))
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 52)
                                unitPill("ft")
                                TextField("", text: $inchesText)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: PlatonType.body))
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 52)
                                unitPill("in")
                            }
                        }
                        if let heightError {
                            Text(heightError)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Current weight")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                            Spacer()
                            TextField("", text: $weightText)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: PlatonType.body))
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                            unitPill(profile.unitsWeight.label)
                        }
                        if let weightError {
                            Text(weightError)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }
                }
            }

            Button("Continue") {
                guard validateStepOne() else { return }
                step = 2
            }
            .platonPrimary()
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

    private var stepTwo: some View {
        Group {
            PlatonCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Goal")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                    ForEach([Goal.loseFat, Goal.maintain, Goal.leanBulk], id: \.self) { option in
                        optionRow(option.label, isSelected: goal == option) {
                            goal = option
                            if option == .maintain {
                                // Clear the in-sheet pace too, so a
                                // stored 0 sentinel never resurrects
                                // as "0.0" when switching back.
                                paceText = ""
                                paceError = nil
                                paceClampMessage = nil
                            }
                        }
                    }
                    if goal == .maintain {
                        Text("Maintain has no weekly pace — your calorie target is your estimated daily burn.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if goal != .maintain {
                PlatonCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Pace (lb per week)")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                        HStack(spacing: PlatonLayout.gap) {
                            ForEach(setupPresetPaces, id: \.self) { preset in
                                Button("\(preset.cleanNumber) lb/week") { paceText = String(preset) }
                                    .buttonStyle(PlatonButtonStyle(isPrimary: Double(paceText) == preset))
                            }
                        }
                        HStack {
                            Text("Custom pace")
                                .font(.system(size: PlatonType.body))
                            Spacer()
                            TextField("0.5", text: $paceText)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: PlatonType.body))
                                .frame(width: 90)
                        }
                        if let paceError {
                            Text(paceError)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                        if let paceClampMessage {
                            Text(paceClampMessage)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.amber)
                        }
                    }
                }
            }
            PlatonCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Activity level")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                    Text("How active you are outside of workouts. This sets your calorie burn estimate.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    ForEach(ActivityLevel.allCases, id: \.self) { option in
                        optionRow(option.label, isSelected: activityLevel == option) {
                            activityLevel = option
                            activityError = nil
                        }
                    }
                    if let activityError {
                        Text(activityError)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.danger)
                    }
                }
            }
            Button("Continue") {
                guard validateStepTwo() else { return }
                saveProfileFields()
                step = 3
            }
            .platonPrimary()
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
            weightText: weightText,
            goal: goal,
            paceText: paceText,
            activityLevel: activityLevel,
            useMetricLength: useMetricLength,
            unitsWeight: profile.unitsWeight
        ) else { return nil }
        return SetupRecommendation.compute(from: inputs)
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
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.amber)
            }
            if let rec = recommendation {
                PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Based on your profile, here is what we recommend.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    // Picker-only: computed from the entered drafts
                    // and the activity-level picker alone, with no
                    // measured-activity blend. Live targets blend in
                    // logged cardio activity, so they can differ for
                    // the same profile — this number is labelled as
                    // the picker-only one.
                    Text("Estimated daily burn is picker-only — before any logged cardio activity.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    recommendedRow(label: "Estimated daily burn (TDEE)", value: "\(Int(rec.tdee.rounded())) cal")
                    recommendedRow(label: "Daily calories", value: "\(Int(rec.center.rounded())) cal (\(Int(rec.center.rounded()) - 50)–\(Int(rec.center.rounded()) + 50))")
                    recommendedRow(label: "Protein", value: "\(rec.ranges.protein.lowerBound)–\(rec.ranges.protein.upperBound) g")
                    recommendedRow(label: "Carbs", value: "\(rec.ranges.carbs.lowerBound)–\(rec.ranges.carbs.upperBound) g")
                    recommendedRow(label: "Fat", value: "\(rec.ranges.fat.lowerBound)–\(rec.ranges.fat.upperBound) g")
                    Text("Protein 0.7–1.0 g and fat 0.3–0.45 g per lb of body weight; carbs fill the remaining calories.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)

                    if useCustomMacros {
                        customMacroField(label: "Calories", text: $customCaloriesText, unit: "cal")
                        customMacroField(label: "Protein", text: $customProteinText, unit: "g")
                        customMacroField(label: "Carbs", text: $customCarbsText, unit: "g")
                        customMacroField(label: "Fat", text: $customFatText, unit: "g")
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
                    Button("Save my macros") {
                        finishTargets()
                    }
                    .platonPrimary()
                    .disabled(!customMacrosValid)
                    Button("Back to recommended") {
                        useCustomMacros = false
                    }
                    .platonSecondary()
                } else {
                    Button("Use recommended") {
                        finishTargets()
                    }
                    .platonPrimary()
                    Button("Pick my own") {
                        useCustomMacros = true
                        seedCustomFields(center: rec.center, ranges: rec.ranges)
                    }
                    .platonSecondary()
                }
            } else {
                PlatonCard {
                    Text("Add your age, height, and weight to see a macro recommendation.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                // No skip/dismiss here in either mode: validation
                // blocks reaching this step incomplete, and the
                // toolbar chevron (or Cancel on step 1 in edit mode)
                // is the way out.
            }
        }
    }

    private func recommendedRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: PlatonType.body))
            Spacer()
            Text(value)
                .font(.system(size: PlatonType.body, weight: .semibold))
        }
    }

    private func customMacroField(label: String, text: Binding<String>, unit: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: PlatonType.body))
            Spacer()
            TextField("", text: text)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: PlatonType.body))
                .frame(width: 90)
            Text(unit)
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
        }
    }

    private var customMacrosValid: Bool {
        [customCaloriesText, customProteinText, customCarbsText, customFatText]
            .allSatisfy { Double($0) ?? 0 > 0 }
    }

    /// Prefills the custom fields from the recommendation the first
    /// time the user picks "Pick my own" (or from saved custom
    /// values when editing). Never overwrites the user's own edits.
    /// First-run setup never seeds from stored custom values: the
    /// fields come from the recommendation just computed.
    private func seedCustomFields(center: Double, ranges: (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>)) {
        guard !customSeeded else { return }
        customSeeded = true
        if !isFirstRun,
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
    private func finishTargets() {
        if useCustomMacros,
           let calories = Double(customCaloriesText),
           let protein = Double(customProteinText),
           let carbs = Double(customCarbsText),
           let fat = Double(customFatText) {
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
        try? modelContext.save()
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
        if let age = profile.ageYears { ageText = String(age) }
        if let height = profile.heightInches {
            if useMetricLength {
                heightCmText = String(format: "%.1f", height * 2.54)
            } else {
                feetText = String(Int(height / 12))
                inchesText = String(format: "%.1f", height.truncatingRemainder(dividingBy: 12))
            }
        }
        if let weight = profile.weightLbs {
            // Display follows the units preference: a stored pound
            // value shown in a kilogram field (and multiplied again
            // on save) corrupted the weight on every round trip.
            let display = profile.unitsWeight == .kilograms ? lbsToKg(weight) : weight
            weightText = String(format: "%.1f", display)
        }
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
        customSeeded = false
    }

    // MARK: - Validation (assistant-chosen bounds)
    //
    // Bounds: age 1–120; height 24–96 in as stored; weight 50–600 lb
    // as stored, reusing the Dashboard weigh-in range (50–600 lb)
    // for consistency. Sex, age, height, and weight are REQUIRED in
    // both modes: a blank field blocks Continue instead of silently
    // letting the step-3 recommendation reuse an old stored value
    // (Patch 24 — this supersedes the earlier blank-keeps-stored
    // validation rule; `saveProfileFields` still guards its
    // assignments as defence in depth, and edit mode exits without
    // saving via Cancel). Activity level is likewise required on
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
        if let error = weightValidationError() {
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
            return "Enter numbers for feet and inches."
        }
        guard feet >= 0, inches >= 0 else {
            return "Height cannot be negative."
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
            paceError = "Enter a pace greater than 0 lb per week."
            return false
        }
        if pace > 2.0 {
            paceClampMessage = "A pace over 2.0 lb per week was limited to 2.0."
        } else {
            paceClampMessage = nil
        }
        return valid
    }

    /// Writes the step 1 + 2 fields to the profile and saves, WITHOUT
    /// dismissing: step 3 (the macro recommendation) still follows.
    /// Step 3 computes from the entered drafts, not from these saved
    /// values; saving here persists the profile so a later edit
    /// starts from what was entered.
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
                if feet >= 0, inches >= 0, (24...96).contains(total) {
                    profile.heightInches = total
                }
            }
        }
        if let weight = Double(weightText.trimmingCharacters(in: .whitespaces)) {
            // Stored unit is pounds; convert with the shared Logic
            // factor (1 lb = 0.45359237 kg), not a rounded literal.
            let weightLbs = profile.unitsWeight == .kilograms ? kgToLbs(weight) : weight
            if (50...600).contains(weightLbs) { profile.weightLbs = weightLbs }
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
            profile.paceLbsPerWeek = min(pace, 2.0)
        }
        // Validation guarantees a level was chosen; a nil here
        // leaves the stored level untouched rather than inventing one.
        if let activityLevel {
            profile.activityLevel = activityLevel
        }
        try? modelContext.save()
    }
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
                  feet >= 0, inches >= 0 else { return nil }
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
            paceLbsPerWeek = min(pace, 2.0)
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
            calorieCenter: Int(center.rounded()),
            weightLbs: inputs.weightLbs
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
    var label: String {
        switch self {
        case .sedentary: return "Sedentary"
        case .light: return "Lightly active"
        case .moderate: return "Moderately active"
        case .active: return "Active"
        case .veryActive: return "Very active"
        }
    }
}
