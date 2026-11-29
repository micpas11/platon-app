import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [Profile]

    @AppStorage("platonAppearance") private var appearanceRaw: String = PlatonAppearance.light.rawValue

    @State private var showProfileSetup = false
    @State private var showExport = false
    @State private var legalDocument: LegalView.Document?
    @State private var healthStatus: HealthSyncStatus = .notConnected
    @State private var showHealthNote = false

    private var profile: Profile? { profiles.first }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                List {
                    // Profile row FIRST.
                    if let profile {
                        Section {
                            Button {
                                showProfileSetup = true
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.firstName.isEmpty ? "Profile" : profile.firstName)
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                        if profile.sex == nil && profile.ageYears == nil {
                                            Text("Not set up yet")
                                                .font(.system(size: PlatonType.sub))
                                                .foregroundStyle(.secondary)
                                        } else {
                                            Text(profileSummary(profile))
                                                .font(.system(size: PlatonType.sub))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    Section("Appearance") {
                        Picker("Appearance", selection: Binding(
                            get: { PlatonAppearance(rawValue: appearanceRaw) ?? .light },
                            set: { appearanceRaw = $0.rawValue }
                        )) {
                            ForEach(PlatonAppearance.allCases, id: \.self) { appearance in
                                Text(appearance.label).tag(appearance)
                            }
                        }
                        .pickerStyle(.segmented)
                        Text("System follows your phone: light by day, dark at night.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }

                    if let profile {
                        Section("Check-in") {
                            Picker("Check-in day", selection: Binding(
                                get: { profile.checkInWeekday },
                                set: { profile.checkInWeekday = $0; try? modelContext.save() }
                            )) {
                                ForEach(1...7, id: \.self) { weekday in
                                    Text(weekdayName(weekday)).tag(weekday)
                                }
                            }
                        }

                        Section("Preferences") {
                            Picker("Weight units", selection: Binding(
                                get: { profile.unitsWeight },
                                set: { profile.unitsWeight = $0; try? modelContext.save() }
                            )) {
                                Text("Pounds (lb)").tag(UnitPreference.pounds)
                                Text("Kilograms (kg)").tag(UnitPreference.kilograms)
                            }
                            Picker("Length units", selection: Binding(
                                get: { profile.unitsLength },
                                set: { profile.unitsLength = $0; try? modelContext.save() }
                            )) {
                                Text("Inches").tag(UnitPreference.inches)
                                Text("Centimeters").tag(UnitPreference.centimeters)
                            }
                            Picker("Distance units", selection: Binding(
                                get: { profile.unitsDistance },
                                set: { profile.unitsDistance = $0; try? modelContext.save() }
                            )) {
                                Text("Miles").tag(UnitPreference.miles)
                                Text("Kilometers").tag(UnitPreference.kilometers)
                            }
                            Picker("Week starts on", selection: Binding(
                                get: { profile.weekStart },
                                set: { profile.weekStart = $0; try? modelContext.save() }
                            )) {
                                Text("Sunday").tag(WeekStart.sunday)
                                Text("Monday").tag(WeekStart.monday)
                            }
                            HStack {
                                Text("Hydration goal (oz)")
                                Spacer()
                                TextField("128", value: Binding(
                                    get: { profile.hydrationGoalOz },
                                    set: { profile.hydrationGoalOz = $0; try? modelContext.save() }
                                ), format: .number)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                            }
                        }

                        Section("Mesocycle") {
                            Toggle("Mesocycle enabled", isOn: Binding(
                                get: { profile.mesocycleEnabled },
                                set: { profile.mesocycleEnabled = $0; try? modelContext.save() }
                            ))
                            Stepper("Hard weeks: \(profile.mesocycleHardWeeks)", value: Binding(
                                get: { profile.mesocycleHardWeeks },
                                set: { profile.mesocycleHardWeeks = $0; try? modelContext.save() }
                            ), in: 1...12)
                            DatePicker("Start date", selection: Binding(
                                get: { profile.mesocycleStartDate ?? Date() },
                                set: { profile.mesocycleStartDate = $0; try? modelContext.save() }
                            ), displayedComponents: .date)
                            Text("Deload: \(Int(profile.mesocycleDeloadWeightPct * 100))% weight, \(Int(profile.mesocycleDeloadRepsPct * 100))% reps, \(Int(profile.mesocycleDeloadSetsPct * 100))% sets.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }

                        Section("DEXA") {
                            Toggle("DEXA enabled", isOn: Binding(
                                get: { profile.dexaEnabled },
                                set: { profile.dexaEnabled = $0; try? modelContext.save() }
                            ))
                            if profile.dexaEnabled {
                                DatePicker("DEXA date", selection: Binding(
                                    get: { profile.dexaDate ?? Date() },
                                    set: { profile.dexaDate = $0; try? modelContext.save() }
                                ), displayedComponents: .date)
                            }
                        }

                        Section("Apple Health") {
                            Toggle("Health sync", isOn: Binding(
                                get: { profile.healthSyncEnabled },
                                set: {
                                    profile.healthSyncEnabled = $0
                                    try? modelContext.save()
                                    if $0 {
                                        Task {
                                            healthStatus = await HealthKitService().requestAuthorization()
                                            showHealthNote = true
                                        }
                                    }
                                }
                            ))
                            Text("Apple Health is not connected in this build. HealthKit requires a paid Developer account and an entitlement this build does not include. See HealthKitService.swift for the exact upgrade steps.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                            if showHealthNote {
                                switch healthStatus {
                                case .notConnected:
                                    Text("Not connected.")
                                case .unavailable(let reason):
                                    Text(reason)
                                case .connected:
                                    Text("Connected.")
                                }
                            }
                        }

                        // Cycle tracking: only visible when sex == female.
                        if profile.sex == .female {
                            Section("Cycle tracking") {
                                Toggle("Cycle tracking", isOn: Binding(
                                    get: { profile.cycleTrackingEnabled },
                                    set: { profile.cycleTrackingEnabled = $0; try? modelContext.save() }
                                ))
                                if profile.cycleTrackingEnabled {
                                    Toggle("Discreet mode", isOn: Binding(
                                        get: { profile.cycleDiscreetMode },
                                        set: { profile.cycleDiscreetMode = $0; try? modelContext.save() }
                                    ))
                                    Text("Discreet mode hides phase details on the Dashboard.")
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Section("Your data") {
                            Button("Export your data") { showExport = true }
                        }
                    }

                    // Legal section AT THE BOTTOM.
                    Section("Legal") {
                        Button("Privacy Policy") { legalDocument = .privacy }
                        Button("Terms of Service") { legalDocument = .terms }
                        Button("Health Disclaimer") { legalDocument = .health }
                        Text("All three documents are drafts.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }

                    Section {
                        Text("Platón v1.0 (native scaffold)")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .sheet(isPresented: $showProfileSetup) {
                    if let profile { ProfileSetupView(profile: profile) }
                }
                .sheet(isPresented: $showExport) {
                    ExportView()
                }
                .sheet(isPresented: Binding(
                    get: { legalDocument != nil },
                    set: { if !$0 { legalDocument = nil } }
                )) {
                    if let legalDocument {
                        LegalView(document: legalDocument)
                    }
                }
            }
        }
    }

    private func profileSummary(_ profile: Profile) -> String {
        var parts: [String] = []
        if let sex = profile.sex { parts.append(sex == .female ? "Female" : "Male") }
        if let age = profile.ageYears { parts.append("\(age) years") }
        // Display only: stored values stay in inches/pounds.
        if let height = profile.heightInches {
            if profile.unitsLength == .centimeters {
                parts.append("\(inchesToCm(height).cleanNumber) cm")
            } else {
                parts.append("\(height.cleanNumber) in")
            }
        }
        if let weight = profile.weightLbs {
            if profile.unitsWeight == .kilograms {
                parts.append("\(lbsToKg(weight).cleanNumber) kg")
            } else {
                parts.append("\(weight.cleanNumber) lb")
            }
        }
        return parts.joined(separator: " · ")
    }

    private func weekdayName(_ weekday: Int) -> String {
        let symbols = Calendar.current.weekdaySymbols
        guard weekday >= 1, weekday <= symbols.count else { return "Sunday" }
        return symbols[weekday - 1]
    }
}
