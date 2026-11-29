import SwiftUI
import SwiftData

/// Settings is a list of rows. Each row summarizes its current state;
/// tapping it opens that one detail sheet. Nothing is inline: the
/// controls live in their detail, and gated sections (Mesocycle,
/// DEXA, cycle tracking) hide their detail until turned on.
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [Profile]

    @AppStorage("platonAppearance") private var appearanceRaw: String = PlatonAppearance.light.rawValue

    @State private var showProfileSetup = false
    @State private var showExport = false
    @State private var legalDocument: LegalView.Document?
    @State private var detail: SettingsDetail?
    @State private var healthStatus: HealthSyncStatus = .notConnected
    @State private var showHealthNote = false

    private var profile: Profile? { profiles.first }
    private var appearance: PlatonAppearance { PlatonAppearance(rawValue: appearanceRaw) ?? .light }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        if let profile {
                            settingsRow(
                                icon: "person",
                                title: profile.firstName.isEmpty ? "Profile" : profile.firstName,
                                subtitle: (profile.sex == nil && profile.ageYears == nil)
                                    ? "Not set up yet" : profileSummary(profile)
                            ) { showProfileSetup = true }

                            settingsRow(
                                icon: "paintpalette",
                                title: "Appearance",
                                subtitle: "Liquid Glass \(appearance.label)"
                            ) { detail = .appearance }

                            settingsRow(
                                icon: "arrow.clockwise",
                                title: "Mesocycle",
                                subtitle: profile.mesocycleEnabled
                                    ? "\(profile.mesocycleHardWeeks) hard weeks · Deload \(Int(profile.mesocycleDeloadWeightPct * 100))% / \(Int(profile.mesocycleDeloadRepsPct * 100))% / \(Int(profile.mesocycleDeloadSetsPct * 100))%"
                                    : "Off — advanced training blocks",
                                toggle: Binding(
                                    get: { profile.mesocycleEnabled },
                                    set: { profile.mesocycleEnabled = $0; try? modelContext.save() }
                                )
                            ) { detail = .mesocycle }

                            settingsRow(
                                icon: "calendar",
                                title: "DEXA",
                                subtitle: profile.dexaEnabled
                                    ? "Countdown to \(dexaDateText(profile))"
                                    : "Off — no countdown on the Dashboard",
                                toggle: Binding(
                                    get: { profile.dexaEnabled },
                                    set: { profile.dexaEnabled = $0; try? modelContext.save() }
                                )
                            ) { detail = .dexa }

                            settingsRow(
                                icon: "calendar.badge.checkmark",
                                title: "Check-in",
                                subtitle: "Weekly check-in · \(weekdayName(profile.checkInWeekday))s"
                            ) { detail = .checkin }

                            settingsRow(
                                icon: "slider.horizontal.3",
                                title: "Preferences",
                                subtitle: preferencesSummary(profile)
                            ) { detail = .preferences }

                            settingsRow(
                                icon: "heart.fill",
                                title: "Apple Health",
                                subtitle: "Not connected — Apple Health sync needs the iPhone app",
                                toggle: Binding(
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
                                )
                            ) { detail = .health }

                            // Cycle tracking: only visible when sex == female.
                            if profile.sex == .female {
                                settingsRow(
                                    icon: "calendar.badge.clock",
                                    title: "Cycle tracking",
                                    subtitle: profile.cycleTrackingEnabled
                                        ? (profile.cycleDiscreetMode ? "On · Discreet" : "On")
                                        : "Off — period tracking",
                                    toggle: Binding(
                                        get: { profile.cycleTrackingEnabled },
                                        set: { profile.cycleTrackingEnabled = $0; try? modelContext.save() }
                                    )
                                ) { detail = .cycle }
                            }

                            settingsRow(
                                icon: "square.and.arrow.down",
                                title: "Export your data",
                                subtitle: "Download your logged data as CSV files"
                            ) { showExport = true }
                        }

                        Text("Legal")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                            .padding(.top, 8)
                        settingsRow(icon: "doc.text", title: "Privacy Policy", subtitle: "Draft") {
                            legalDocument = .privacy
                        }
                        settingsRow(icon: "doc.text", title: "Terms of Service", subtitle: "Draft") {
                            legalDocument = .terms
                        }
                        settingsRow(icon: "doc.text", title: "Health Disclaimer", subtitle: "Draft") {
                            legalDocument = .health
                        }
                        Text("All three documents are drafts.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)

                        Text("Platón v1.0 (native scaffold)")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 8)
                    }
                    .padding(PlatonLayout.margin)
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
                .sheet(item: $detail) { detail in
                    if let profile {
                        detailSheet(detail, profile: profile)
                    }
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

    // MARK: - Rows

    private func settingsRow(
        icon: String,
        title: String,
        subtitle: String,
        toggle: Binding<Bool>? = nil,
        open: @escaping () -> Void
    ) -> some View {
        PlatonCard {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(PlatonColor.accent.opacity(0.12))
                        .frame(width: 44, height: 44)
                    Image(systemName: icon)
                        .font(.system(size: 20))
                        .foregroundStyle(PlatonColor.accent)
                }
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                if let toggle {
                    Toggle("", isOn: toggle)
                        .labelsHidden()
                } else {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Detail sheets (one sheet per row)

    @ViewBuilder
    private func detailSheet(_ detail: SettingsDetail, profile: Profile) -> some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        switch detail {
                        case .appearance:
                            Text("Appearance")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            Picker("Appearance", selection: Binding(
                                get: { appearance },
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
                        case .mesocycle:
                            Text("Mesocycle")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            Toggle("Mesocycle enabled", isOn: Binding(
                                get: { profile.mesocycleEnabled },
                                set: { profile.mesocycleEnabled = $0; try? modelContext.save() }
                            ))
                            if profile.mesocycleEnabled {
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
                            } else {
                                Text("Turn Mesocycle on to set up your training blocks, hard weeks, and deload.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        case .dexa:
                            Text("DEXA")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            Toggle("DEXA enabled", isOn: Binding(
                                get: { profile.dexaEnabled },
                                set: { profile.dexaEnabled = $0; try? modelContext.save() }
                            ))
                            if profile.dexaEnabled {
                                DatePicker("DEXA date", selection: Binding(
                                    get: { profile.dexaDate ?? Date() },
                                    set: { profile.dexaDate = $0; try? modelContext.save() }
                                ), displayedComponents: .date)
                            } else {
                                Text("Turn the countdown on to set your next Dexa date. It will appear beside your streak on the Dashboard.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        case .checkin:
                            Text("Check-in")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            Picker("Check-in day", selection: Binding(
                                get: { profile.checkInWeekday },
                                set: { profile.checkInWeekday = $0; try? modelContext.save() }
                            )) {
                                ForEach(1...7, id: \.self) { weekday in
                                    Text(weekdayName(weekday)).tag(weekday)
                                }
                            }
                        case .preferences:
                            Text("Preferences")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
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
                        case .health:
                            Text("Apple Health")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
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
                        case .cycle:
                            Text("Cycle tracking")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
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
                            } else {
                                Text("Turn cycle tracking on to log periods and see phase guidance.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { self.detail = nil }
                    }
                }
            }
        }
    }

    // MARK: - Summaries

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

    private func preferencesSummary(_ profile: Profile) -> String {
        let weight = profile.unitsWeight == .kilograms ? "kg" : "lbs"
        let length = profile.unitsLength == .centimeters ? "cm" : "in"
        let distance = profile.unitsDistance == .kilometers ? "km" : "mi"
        let week = profile.weekStart == .sunday ? "Sunday" : "Monday"
        return "\(weight) · \(length) · \(distance) · Week starts \(week)"
    }

    private func dexaDateText(_ profile: Profile) -> String {
        guard let date = profile.dexaDate else { return "No date set" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private func weekdayName(_ weekday: Int) -> String {
        let symbols = Calendar.current.weekdaySymbols
        guard weekday >= 1, weekday <= symbols.count else { return "Sunday" }
        return symbols[weekday - 1]
    }
}

private enum SettingsDetail: Identifiable {
    case appearance, mesocycle, dexa, checkin, preferences, health, cycle

    var id: Self { self }
}
