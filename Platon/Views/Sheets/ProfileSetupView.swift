import SwiftUI
import SwiftData
import UIKit

/// Shared first-run setup / profile edit sheet.
/// Step 1: sex (Female/Male only, required), age, height, current weight.
/// Step 2: goal + pace + activity level (the TDEE picker).
/// Step 3: macro recommendation — confirm it, or pick your own.
/// "Set up later" leaves the app fully usable.
struct ProfileSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var profile: Profile
    /// True when opened as first-run setup (shows the skip option).
    var isFirstRun: Bool = false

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
    @State private var activityLevel: ActivityLevel = .moderate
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
                .navigationTitle(step == 1 ? "Your profile" : step == 2 ? "Your goal" : "Your macros")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if isFirstRun {
                            Button("Set up later") { dismiss() }
                        } else {
                            Button("Cancel") { dismiss() }
                        }
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { dismissKeyboard() }
                    }
                }
            }
        }
        .onAppear { loadFromProfile() }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var stepOne: some View {
        Group {
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // First name: label above, EMPTY box (no
                    // placeholder text), per the standing design
                    // rule. The box is empty on fresh setup; on
                    // edit it shows the stored name.
                    VStack(alignment: .leading, spacing: 8) {
                        Text("First name")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                        TextField("", text: $firstName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: PlatonType.body))
                    }

                    VStack(alignment: .leading, spacing: 8) {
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
            }

            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Every field has a visible label above it:
                    // Age, Height, and Current weight were
                    // placeholder-only before, and the placeholder
                    // disappeared while typing.
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Age")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                        TextField("", text: $ageText)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: PlatonType.body))
                        if let ageError {
                            Text(ageError)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(useMetricLength ? "Height (cm)" : "Height")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                        if useMetricLength {
                            TextField("", text: $heightCmText)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: PlatonType.body))
                        } else {
                            HStack(spacing: PlatonLayout.gap) {
                                TextField("Feet", text: $feetText)
                                    .keyboardType(.numberPad)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: PlatonType.body))
                                TextField("Inches", text: $inchesText)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: PlatonType.body))
                            }
                        }
                        if let heightError {
                            Text(heightError)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Current weight (\(profile.unitsWeight.label))")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                        TextField("", text: $weightText)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: PlatonType.body))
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
                        Button(option.label) {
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
                        .buttonStyle(PlatonButtonStyle(isPrimary: goal == option))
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
                        Button(option.label) { activityLevel = option }
                            .buttonStyle(PlatonButtonStyle(isPrimary: activityLevel == option))
                    }
                }
            }
            Button("Continue") {
                guard validateStepTwo() else { return }
                saveProfileFields()
                step = 3
            }
            .platonPrimary()
            Button("Back") { step = 1 }
                .platonSecondary()
        }
    }

    /// The recommendation, computed from the profile WITHOUT any
    /// saved custom targets, so step 3 always shows the true
    /// recommendation even when the user previously picked their own.
    private var recommendation: (tdee: Double, center: Double, ranges: (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>))? {
        guard let tdee = PlatonTargets.tdee(profile: profile),
              let weight = profile.weightLbs else { return nil }
        let center = Double(calorieTargetCenter(tdee: tdee, goal: profile.goal, paceLbsPerWeek: profile.paceLbsPerWeek))
        let ranges = Platon.macroTargets(calorieCenter: Int(center.rounded()), weightLbs: weight)
        return (tdee: tdee, center: center, ranges: ranges)
    }

    /// Step 3: the macro recommendation from the entered profile.
    /// Confirm it, or pick your own numbers (advanced). Either choice
    /// becomes the Nutrition tab's targets.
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
                    // Picker-only: computed from the profile and the
                    // activity-level picker alone. Live targets
                    // blend in logged cardio activity, so they can
                    // differ for the same profile — this number is
                    // labelled as the picker-only one.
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

                    HStack(spacing: PlatonLayout.gap) {
                        Button("Use recommended") {
                            useCustomMacros = false
                        }
                        .buttonStyle(PlatonButtonStyle(isPrimary: !useCustomMacros))
                        Button("Pick my own") {
                            useCustomMacros = true
                            seedCustomFields(center: rec.center, ranges: rec.ranges)
                        }
                        .buttonStyle(PlatonButtonStyle(isPrimary: useCustomMacros))
                    }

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
                Button(useCustomMacros ? "Save my macros" : "Use recommended macros") {
                    finishTargets()
                }
                .platonPrimary()
                .disabled(useCustomMacros && !customMacrosValid)
            } else {
                PlatonCard {
                    Text("Add your age, height, and weight to see a macro recommendation.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                Button("Skip for now") { dismiss() }
                    .platonPrimary()
            }
            Button("Back") { step = 2 }
                .platonSecondary()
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
    private func seedCustomFields(center: Double, ranges: (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>)) {
        guard !customSeeded else { return }
        customSeeded = true
        if let custom = profile.customCalorieCenter,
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

    /// Commits the step-3 choice: recommended clears any custom
    /// targets; custom saves the entered numbers. Then closes.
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
        dismiss()
    }

    private func loadFromProfile() {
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
    // for consistency. Blank age/height/weight are VALID on edit:
    // leaving a field blank keeps the stored value (blank age must
    // never wipe a stored age). A non-blank field that does not
    // parse, is negative, or is out of range is an error and blocks
    // advancing. Pace: blank, non-numeric, zero, or negative is an
    // error; over 2.0 is clamped to 2.0 with a visible message.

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
        if !trimmedAgeText.isEmpty {
            if let age = parsedAgeValue {
                if !(1...120).contains(age) {
                    ageError = "Enter an age between 1 and 120."
                    valid = false
                }
            } else {
                ageError = "Enter a whole-number age."
                valid = false
            }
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
            guard !trimmed.isEmpty else { return nil }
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
        guard !feetTrimmed.isEmpty || !inchesTrimmed.isEmpty else { return nil }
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
        guard !trimmed.isEmpty else { return nil }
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
        // Maintain needs no pace: requiring one here forced a
        // Maintain user to invent a pace to advance, while the
        // Goal picker correctly hides the field for Maintain.
        if goal == .maintain {
            paceClampMessage = nil
            return true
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
        return true
    }

    /// Writes the step 1 + 2 fields to the profile and saves, WITHOUT
    /// dismissing: step 3 (the macro recommendation) still follows,
    /// and it reads these saved values.
    private func saveProfileFields() {
        // Trimmed: a spaces-only first name is blank, not a name.
        profile.firstName = firstName.trimmingCharacters(in: .whitespaces)
        profile.sex = sex
        // Only assign age when a value was entered and parsed: a
        // blank or non-numeric Age keeps the stored age instead of
        // wiping it. Validation blocks invalid input before this
        // runs; the range guard here is defence in depth.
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
        profile.activityLevel = activityLevel
        try? modelContext.save()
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
