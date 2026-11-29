import SwiftUI
import SwiftData
import UIKit

/// Shared first-run setup / profile edit sheet.
/// Step 1: sex (Female/Male only, required), age, height, current weight.
/// Step 2: goal + pace. "Set up later" leaves the app fully usable.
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
    @State private var showSexRequired = false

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
                        } else {
                            stepTwo
                        }
                    }
                    .padding(PlatonLayout.margin)
                }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(step == 1 ? "Your profile" : "Your goal")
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
            Button("Save") { save() }
                .platonPrimary()
            Button("Back") { step = 1 }
                .platonSecondary()
        }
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
    }

    private func save() {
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
            profile.paceLbsPerWeek = pace
        }
        try? modelContext.save()
        dismiss()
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
