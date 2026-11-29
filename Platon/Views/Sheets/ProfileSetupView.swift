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
            // First name: label above, EMPTY box (no placeholder text),
            // per the standing design rule.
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
                        .foregroundStyle(.red)
                }
            }

            TextField("Age", text: $ageText)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)

            if useMetricLength {
                TextField("Height (cm)", text: $heightCmText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
            } else {
                HStack(spacing: PlatonLayout.gap) {
                    TextField("Feet", text: $feetText)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                    TextField("Inches", text: $inchesText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                }
            }

            TextField("Current weight (\(profile.unitsWeight.label))", text: $weightText)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)

            Button("Continue") {
                guard sex != nil else {
                    showSexRequired = true
                    return
                }
                step = 2
            }
            .platonPrimary()
        }
    }

    private var stepTwo: some View {
        Group {
            VStack(alignment: .leading, spacing: 8) {
                Text("Goal")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                ForEach([Goal.loseFat, Goal.maintain, Goal.leanBulk], id: \.self) { option in
                    Button(option.label) { goal = option }
                        .buttonStyle(PlatonButtonStyle(isPrimary: goal == option))
                }
            }
            HStack {
                Text("Pace (lb per week)")
                    .font(.system(size: PlatonType.body))
                Spacer()
                TextField("0.5", text: $paceText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
            }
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
            Button("Continue") {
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
            if let rec = recommendation {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Based on your profile, here is what we recommend.")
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
                Button(useCustomMacros ? "Save my macros" : "Use recommended macros") {
                    finishTargets()
                }
                .platonPrimary()
                .disabled(useCustomMacros && !customMacrosValid)
            } else {
                Text("Add your age, height, and weight to see a macro recommendation.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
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
        paceText = String(profile.paceLbsPerWeek)
        activityLevel = profile.activityLevel
        useCustomMacros = profile.customCalorieCenter != nil
            && profile.customProteinTop != nil
            && profile.customCarbsTop != nil
            && profile.customFatTop != nil
        customSeeded = false
    }

    /// Writes the step 1 + 2 fields to the profile and saves, WITHOUT
    /// dismissing: step 3 (the macro recommendation) still follows,
    /// and it reads these saved values.
    private func saveProfileFields() {
        profile.firstName = firstName
        profile.sex = sex
        profile.ageYears = Int(ageText)
        if useMetricLength {
            if let cm = Double(heightCmText) { profile.heightInches = cm / 2.54 }
        } else {
            let feet = Double(feetText) ?? 0
            let inches = Double(inchesText) ?? 0
            if feet > 0 || inches > 0 { profile.heightInches = feet * 12 + inches }
        }
        if let weight = Double(weightText) {
            // Stored unit is pounds; convert with the shared Logic
            // factor (1 lb = 0.45359237 kg), not a rounded literal.
            profile.weightLbs = profile.unitsWeight == .kilograms ? kgToLbs(weight) : weight
        }
        profile.goal = goal
        if let pace = Double(paceText), pace > 0 {
            // Cap at 2 lb/week: beyond that the calorie math can
            // drive the target non-positive, and no healthy plan
            // paces faster. The fixed pace pickers elsewhere are
            // already bounded; this free-text field is the open end.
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
