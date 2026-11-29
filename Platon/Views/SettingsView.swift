import SwiftUI
import SwiftData
import UIKit

/// Settings is a list of rows. Each row summarizes its current state;
/// tapping it opens that one detail sheet. Nothing is inline: the
/// controls live in their detail, and gated sections (Mesocycle,
/// DEXA, cycle tracking) hide their detail until turned on.
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [Profile]
    @Query private var cycleStates: [CycleState]

    @AppStorage("platonAppearance") private var appearanceRaw: String = PlatonAppearance.light.rawValue

    @State private var showProfileSetup = false
    @State private var showCycle = false
    @State private var showExport = false
    @State private var legalDocument: LegalView.Document?
    @State private var detail: SettingsDetail?
    @State private var healthStatus: HealthSyncStatus = .notConnected
    @State private var showHealthNote = false
    @State private var nutritionOverrideDirty = false
    @State private var showNutritionDiscardAlert = false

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
                                    ? dexaSubtitle(profile)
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
                                icon: "fork.knife",
                                title: "Nutrition targets",
                                subtitle: nutritionSummary(profile)
                            ) { detail = .nutrition }

                            settingsRow(
                                icon: "heart.fill",
                                title: "Apple Health",
                                subtitle: healthSubtitle(profile),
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
                                subtitle: "Share your logged data as CSV files"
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
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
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

    /// The whole row is one Button (icon, text, and card padding
    /// included), so tapping anywhere on the row opens its detail.
    /// A row toggle stays a separate control inside the button: taps
    /// on the switch itself toggle it, taps elsewhere open the
    /// detail. Toggle separation is device-only to confirm.
    private func settingsRow(
        icon: String,
        title: String,
        subtitle: String,
        toggle: Binding<Bool>? = nil,
        open: @escaping () -> Void
    ) -> some View {
        Button(action: open) {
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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
        .buttonStyle(.plain)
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
                            PlatonCard {
                                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                                    // Visible row label, following the
                                    // pickerRow pattern used elsewhere
                                    // in this sheet (label on the left,
                                    // picker on the right); the
                                    // segmented control needs the full
                                    // row width, so it sits below.
                                    Text("Appearance")
                                        .font(.system(size: PlatonType.body))
                                    Picker("Appearance", selection: Binding(
                                        get: { appearance },
                                        set: { appearanceRaw = $0.rawValue }
                                    )) {
                                        ForEach(PlatonAppearance.allCases, id: \.self) { appearance in
                                            Text(appearance.label).tag(appearance)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                    Text("System follows your phone: light by day, dark at night.")
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        case .mesocycle:
                            PlatonCard {
                                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                                    Toggle("Mesocycle enabled", isOn: Binding(
                                        get: { profile.mesocycleEnabled },
                                        set: { profile.mesocycleEnabled = $0; try? modelContext.save() }
                                    ))
                                    if profile.mesocycleEnabled {
                                        Stepper("Hard weeks: \(profile.mesocycleHardWeeks)", value: Binding(
                                            get: { profile.mesocycleHardWeeks },
                                            set: { profile.mesocycleHardWeeks = $0; try? modelContext.save() }
                                        ), in: 1...12)
                                        .font(.system(size: PlatonType.body))
                                        Divider()
                                        DatePicker("Start date", selection: Binding(
                                            get: { profile.mesocycleStartDate ?? Date() },
                                            set: { profile.mesocycleStartDate = $0; try? modelContext.save() }
                                        ), displayedComponents: .date)
                                        .font(.system(size: PlatonType.body))
                                        // Deload controls bound to the SAME
                                        // Profile fields the Workout-tab
                                        // Mesocycle sheet edits, with the
                                        // same ranges and 5% steps, so
                                        // there is one source of truth
                                        // for the values. The sheets
                                        // still diverge in gating and
                                        // save timing (this sheet gates
                                        // controls behind the toggle and
                                        // saves on change; the Workout
                                        // sheet shows all controls and
                                        // saves only on Done) — that
                                        // cross-file divergence is
                                        // flagged for the coordinator;
                                        // this file cannot fix the
                                        // other sheet. Deload weight at
                                        // 100% sits at the range cap
                                        // (0.50...1.00), so SwiftUI
                                        // greys its + button by
                                        // standard Stepper behaviour;
                                        // that is not a bug.
                                        Divider()
                                        Stepper("Deload weight: \(Int(profile.mesocycleDeloadWeightPct * 100))%", value: Binding(
                                            get: { profile.mesocycleDeloadWeightPct },
                                            set: { profile.mesocycleDeloadWeightPct = $0; try? modelContext.save() }
                                        ), in: 0.50...1.00, step: 0.05)
                                        .font(.system(size: PlatonType.body))
                                        Divider()
                                        Stepper("Deload reps: \(Int(profile.mesocycleDeloadRepsPct * 100))%", value: Binding(
                                            get: { profile.mesocycleDeloadRepsPct },
                                            set: { profile.mesocycleDeloadRepsPct = $0; try? modelContext.save() }
                                        ), in: 0.40...1.00, step: 0.05)
                                        .font(.system(size: PlatonType.body))
                                        Divider()
                                        Stepper("Deload sets: \(Int(profile.mesocycleDeloadSetsPct * 100))%", value: Binding(
                                            get: { profile.mesocycleDeloadSetsPct },
                                            set: { profile.mesocycleDeloadSetsPct = $0; try? modelContext.save() }
                                        ), in: 0.30...1.00, step: 0.05)
                                        .font(.system(size: PlatonType.body))
                                    }
                                }
                            }
                            if !profile.mesocycleEnabled {
                                Text("Turn Mesocycle on to set up your training blocks, hard weeks, and deload.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        case .dexa:
                            PlatonCard {
                                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                                    Toggle("DEXA enabled", isOn: Binding(
                                        get: { profile.dexaEnabled },
                                        set: { profile.dexaEnabled = $0; try? modelContext.save() }
                                    ))
                                    if profile.dexaEnabled {
                                        DatePicker("DEXA date", selection: Binding(
                                            get: { profile.dexaDate ?? Date() },
                                            set: { profile.dexaDate = $0; try? modelContext.save() }
                                        ), displayedComponents: .date)
                                        if let dexaDate = profile.dexaDate, daysUntil(from: Date(), to: dexaDate) < 0 {
                                            Text("This DEXA date has passed. Set a new date — the Dashboard shows “DEXA date passed” until you do.")
                                                .font(.system(size: PlatonType.sub))
                                                .foregroundStyle(PlatonColor.danger)
                                        } else if profile.dexaDate == nil {
                                            Text("No date set yet. Pick a date above — the Dashboard countdown appears once a date is set.")
                                                .font(.system(size: PlatonType.sub))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            if !profile.dexaEnabled {
                                Text("Turn the countdown on to set your next Dexa date. It will appear beside your streak on the Dashboard.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        case .checkin:
                            PlatonCard {
                                pickerRow(label: "Check-in day", selection: Binding(
                                    get: { profile.checkInWeekday },
                                    set: { profile.checkInWeekday = $0; try? modelContext.save() }
                                )) {
                                    ForEach(1...7, id: \.self) { weekday in
                                        Text(weekdayName(weekday)).tag(weekday)
                                    }
                                }
                            }
                        case .preferences:
                            PlatonCard {
                                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                                    pickerRow(label: "Weight", selection: Binding(
                                        get: { profile.unitsWeight },
                                        set: { profile.unitsWeight = $0; try? modelContext.save() }
                                    )) {
                                        Text("Pounds (lb)").tag(UnitPreference.pounds)
                                        Text("Kilograms (kg)").tag(UnitPreference.kilograms)
                                    }
                                    Divider()
                                    pickerRow(label: "Length", selection: Binding(
                                        get: { profile.unitsLength },
                                        set: { profile.unitsLength = $0; try? modelContext.save() }
                                    )) {
                                        Text("Inches").tag(UnitPreference.inches)
                                        Text("Centimeters").tag(UnitPreference.centimeters)
                                    }
                                    Divider()
                                    pickerRow(label: "Distance", selection: Binding(
                                        get: { profile.unitsDistance },
                                        set: { profile.unitsDistance = $0; try? modelContext.save() }
                                    )) {
                                        Text("Miles").tag(UnitPreference.miles)
                                        Text("Kilometers").tag(UnitPreference.kilometers)
                                    }
                                    Divider()
                                    pickerRow(label: "Week starts on", selection: Binding(
                                        get: { profile.weekStart },
                                        set: { profile.weekStart = $0; try? modelContext.save() }
                                    )) {
                                        Text("Sunday").tag(WeekStart.sunday)
                                        Text("Monday").tag(WeekStart.monday)
                                    }
                                }
                            }
                        case .health:
                            PlatonCard {
                                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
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
                                }
                            }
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
                            PlatonCard {
                                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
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
                                        // Assistant-chosen entry point:
                                        // when Discreet is on and
                                        // periods are already logged,
                                        // the Dashboard pill and the
                                        // first-log card are both
                                        // hidden, so without this
                                        // button there is no on-screen
                                        // path to the Cycle sheet at
                                        // all. The neutral label shows
                                        // no phase detail, and the
                                        // pill stays hidden.
                                        if profile.cycleDiscreetMode,
                                           let starts = cycleStates.first?.periodStarts, !starts.isEmpty {
                                            Divider()
                                            Button("Open cycle tracking") { showCycle = true }
                                                .font(.system(size: PlatonType.body, weight: .semibold))
                                                .foregroundStyle(PlatonColor.accent)
                                                .accessibilityLabel("Open cycle tracking")
                                        }
                                    }
                                }
                            }
                            if !profile.cycleTrackingEnabled {
                                Text("Turn cycle tracking on to log periods and see phase guidance.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        case .nutrition:
                            // The Nutrition detail is the only detail
                            // sheet whose edits are not saved on
                            // change (hold-to-save), so it alone
                            // reports unsaved edits for the Done
                            // discard warning. Every other detail
                            // sheet saves each control change
                            // immediately (verified per sheet), so
                            // Done is safe there with no warning.
                            NutritionTargetsDetailView(profile: profile, dirty: $nutritionOverrideDirty)
                        }
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle(detail.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            if case .nutrition = detail, nutritionOverrideDirty {
                                showNutritionDiscardAlert = true
                            } else {
                                // The Start date picker displays
                                // today when no start is stored, but
                                // displays are not saves: an enabled
                                // mesocycle with no stored start
                                // would stay "Not started" despite
                                // showing a date. Store the displayed
                                // date (today) on Done, so what was
                                // shown is what is stored.
                                if case .mesocycle = detail,
                                   profile.mesocycleEnabled,
                                   profile.mesocycleStartDate == nil {
                                    profile.mesocycleStartDate = Calendar.current.startOfDay(for: Date())
                                    try? modelContext.save()
                                }
                                self.detail = nil
                            }
                        }
                    }
                }
                .alert("Discard unsaved changes?", isPresented: $showNutritionDiscardAlert) {
                    Button("Discard changes", role: .destructive) {
                        nutritionOverrideDirty = false
                        self.detail = nil
                    }
                    Button("Keep editing", role: .cancel) {}
                } message: {
                    Text("Your nutrition override edits have not been saved.")
                }
                .onDisappear { nutritionOverrideDirty = false }
                // Assistant-chosen: single-card detail sheets may
                // present at medium or large; the long Nutrition
                // override sheet stays large-only. Without a
                // selection binding the system picks the initial
                // detent, so the rendered height on device is
                // unproven here — parity/device check needed.
                .presentationDetents(detailDetents(detail))
                .sheet(isPresented: $showCycle) {
                    CycleViews()
                }
            }
        }
    }

    /// Detents for a Settings detail sheet: every detail except
    /// Nutrition is a single card (plus an explainer line), so it
    /// may sit at medium height; Nutrition is a long form and
    /// stays large-only.
    private func detailDetents(_ detail: SettingsDetail) -> Set<PresentationDetent> {
        switch detail {
        case .nutrition: return [.large]
        default: return [.medium, .large]
        }
    }

    /// One labeled row: the name on the left, the picker's current
    /// value on the right. A bare picker with no label reads as
    /// floating blue text; a row never does.
    private func pickerRow<Selection: Hashable, Content: View>(
        label: String,
        selection: Binding<Selection>,
        @ViewBuilder options: () -> Content
    ) -> some View {
        HStack {
            Text(label)
                .font(.system(size: PlatonType.body))
            Spacer()
            Picker(label, selection: selection, content: options)
                .labelsHidden()
                .tint(PlatonColor.accent)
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

    private func nutritionSummary(_ profile: Profile) -> String {
        if let custom = profile.customCalorieCenter,
           profile.customProteinTop != nil,
           profile.customCarbsTop != nil,
           profile.customFatTop != nil {
            return "Overridden · \(Int(custom.rounded())) cal"
        }
        if PlatonTargets.calorieCenter(profile: profile) != nil {
            return "Recommended from your profile"
        }
        return "Complete your profile for a recommendation"
    }

    /// Apple Health row subtitle from the toggle plus the status
    /// this view actually knows (`healthStatus`, set when the
    /// toggle is turned on or inside the detail sheet). The toggle
    /// state is shown honestly when no authorisation has been
    /// requested this session: "On" does not claim a connection.
    /// Assistant-chosen wording. In this unentitled build the
    /// service always reports unavailable, so "Connected" cannot
    /// appear until HealthKit is entitled.
    private func healthSubtitle(_ profile: Profile) -> String {
        guard profile.healthSyncEnabled else {
            return "Off — Apple Health sync is off"
        }
        switch healthStatus {
        case .connected:
            return "Connected"
        case .unavailable(let reason):
            return "On — \(reason)"
        case .notConnected:
            return "On — connection not checked this session; open the Apple Health detail to check"
        }
    }

    private func dexaDateText(_ profile: Profile) -> String {
        guard let date = profile.dexaDate else { return "No date set" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Settings DEXA row subtitle: no "Countdown to No date set",
    /// and a past date reads as passed (matching the Dashboard
    /// tile), never as a countdown.
    private func dexaSubtitle(_ profile: Profile) -> String {
        guard let date = profile.dexaDate else {
            return "On — no date set yet"
        }
        if daysUntil(from: Date(), to: date) < 0 {
            return "DEXA date passed — set a new date"
        }
        return "Countdown to \(dexaDateText(profile))"
    }

    private func weekdayName(_ weekday: Int) -> String {
        let symbols = Calendar.current.weekdaySymbols
        guard weekday >= 1, weekday <= symbols.count else { return "Sunday" }
        return symbols[weekday - 1]
    }
}

private enum SettingsDetail: Identifiable {
    case appearance, mesocycle, dexa, checkin, preferences, health, cycle, nutrition

    var id: Self { self }

    var title: String {
        switch self {
        case .appearance: return "Appearance"
        case .mesocycle: return "Mesocycle"
        case .dexa: return "DEXA"
        case .checkin: return "Check-in"
        case .preferences: return "Preferences"
        case .health: return "Apple Health"
        case .cycle: return "Cycle tracking"
        case .nutrition: return "Nutrition targets"
        }
    }
}

// MARK: - Nutrition targets override

/// Override Nutrition Targets, in Settings. The recommendation is
/// the TRUE picker-only value from
/// `PlatonTargets.recommendationCalorieCenter` /
/// `recommendationMacroTargets` (a dependency added by another
/// Patch 20 worker in Design.swift — see handoff report): it never
/// echoes the override, even when one is active. The recommendation
/// card stays picker-only by design, matching profile setup, which
/// likewise shows the picker-only recommendation; the blended
/// (logged-cardio) target is used only by the live Dashboard /
/// Nutrition targets, not here. The override writes the SAME four
/// Profile fields the "Pick my own" setup step writes, keeping the
/// all-set-or-nil invariant PlatonTargets relies on: an override
/// only counts when all four are set. Leaving every field blank
/// clears the override back to the recommendation. Save is
/// press-and-hold, so an accidental tap cannot change targets.
struct NutritionTargetsDetailView: View {
    var profile: Profile
    /// True while the field texts differ from the saved override /
    /// cleared state. Reported to Settings so Done can warn before
    /// discarding unsaved edits (this is the only detail sheet that
    /// does not save on change).
    var dirty: Binding<Bool> = .constant(false)

    @Environment(\.modelContext) private var modelContext

    @State private var calorieText = ""
    @State private var proteinText = ""
    @State private var carbsText = ""
    @State private var fatText = ""
    @State private var isHolding = false
    @State private var savedMessage: String?
    @State private var loaded = false

    private var hasOverride: Bool {
        profile.customCalorieCenter != nil
            && profile.customProteinTop != nil
            && profile.customCarbsTop != nil
            && profile.customFatTop != nil
    }

    private var recommendationCenter: Double? {
        PlatonTargets.recommendationCalorieCenter(profile: profile)
    }

    private var recommendationMacros: (protein: Double, carbs: Double, fat: Double)? {
        PlatonTargets.recommendationMacroTargets(profile: profile)
    }

    private func parsed(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite, value > 0 else { return nil }
        return value
    }

    private func isInvalid(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && parsed(text) == nil
    }

    private var hasInvalid: Bool {
        isInvalid(calorieText) || isInvalid(proteinText) || isInvalid(carbsText) || isInvalid(fatText)
    }

    private var allBlank: Bool {
        calorieText.trimmingCharacters(in: .whitespaces).isEmpty
            && proteinText.trimmingCharacters(in: .whitespaces).isEmpty
            && carbsText.trimmingCharacters(in: .whitespaces).isEmpty
            && fatText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Unsaved edits: a field text differs from the saved override
    /// value (or from blank when no override is set). Compared as
    /// text, so a merely reformatted number still prompts; save and
    /// clear rewrite the fields to their canonical form, which
    /// clears this again.
    private var isDirty: Bool {
        calorieText.trimmingCharacters(in: .whitespaces) != (profile.customCalorieCenter.map { $0.cleanNumber } ?? "")
            || proteinText.trimmingCharacters(in: .whitespaces) != (profile.customProteinTop.map { $0.cleanNumber } ?? "")
            || carbsText.trimmingCharacters(in: .whitespaces) != (profile.customCarbsTop.map { $0.cleanNumber } ?? "")
            || fatText.trimmingCharacters(in: .whitespaces) != (profile.customFatTop.map { $0.cleanNumber } ?? "")
    }

    /// Macro ranges derived from the final calorie centre, used to
    /// fill in any macro the user leaves blank. Nil when there is no
    /// calorie centre or no stored weight to derive from. The
    /// fallback centre is the TRUE picker-only recommendation
    /// (`recommendationCenter` above), never the override centre,
    /// so a blank calorie field never silently re-derives macros
    /// from the override.
    private var derivedMacros: (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>)? {
        guard let center = parsed(calorieText) ?? recommendationCenter,
              let weight = profile.weightLbs else { return nil }
        return Platon.macroTargets(calorieCenter: Int(center.rounded()), weightLbs: weight)
    }

    /// All four fields entered with valid numbers: saving uses
    /// those explicit values directly and needs no derivation.
    private var allFourEntered: Bool {
        parsed(calorieText) != nil
            && parsed(proteinText) != nil
            && parsed(carbsText) != nil
            && parsed(fatText) != nil
    }

    private var canSave: Bool {
        if hasInvalid { return false }
        if allBlank { return hasOverride }
        guard parsed(calorieText) ?? recommendationCenter != nil else { return false }
        // Saving can do nothing only when macros cannot be derived
        // and were not all entered: with no stored weight, derived
        // macros are unavailable, so at least one blank macro field
        // leaves Save with nothing complete to write.
        return allFourEntered || derivedMacros != nil
    }

    private var saveHint: String? {
        if hasInvalid { return "Check the values — enter numbers greater than zero, or leave a field blank. Decimals are accepted." }
        if allBlank && !hasOverride {
            return "No override is set. Enter values above to set one, or complete your profile to see a recommendation."
        }
        if !allBlank && derivedMacros == nil && profile.weightLbs == nil && !allFourEntered {
            return "Enter all four values, or add your weight in Profile so the macros can be worked out from your calories."
        }
        if !allBlank && parsed(calorieText) == nil && recommendationCenter == nil {
            return "Complete your profile (sex, age, height, weight, goal) to get a recommendation to override from."
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Assistant-chosen wording, matching the actual data
            // path: live targets can learn from logged cardio
            // activity only. Steps and Apple Health are not used to
            // adjust targets in this build (HealthKit is unentitled
            // and its step fetch returns empty).
            Text("Your calorie targets can improve in accuracy over time from your logged cardio activity. Steps and Apple Health are not used to adjust targets in this build. Override them here only if you have a specific target in mind.")
                .font(.system(size: PlatonType.body))

            PlatonCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recommendation")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    // Picker-only: this recommendation is computed
                    // from the profile and the activity-level picker
                    // alone. Live targets elsewhere blend in logged
                    // cardio activity, so the two numbers can differ
                    // for the same profile — the label says which
                    // one this is.
                    Text("Picker-only estimate — from your profile and activity level, before any logged cardio activity.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    if let center = recommendationCenter, let macros = recommendationMacros {
                        Text("\(Int(center.rounded())) calories · \(Int(macros.protein.rounded()))g protein · \(Int(macros.carbs.rounded()))g carbs · \(Int(macros.fat.rounded()))g fat")
                            .font(.system(size: PlatonType.body))
                    } else {
                        Text("Complete your profile to see a recommendation.")
                            .font(.system(size: PlatonType.body))
                            .foregroundStyle(.secondary)
                    }
                    if hasOverride {
                        Text("An override is currently in use — it replaces the recommendation on the Nutrition tab.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    overrideField(
                        label: "Override Target Calorie Intake",
                        text: $calorieText,
                        placeholder: recommendationCenter.map { "\(Int($0.rounded()))" } ?? "e.g. 1720",
                        unit: "calories"
                    )
                    Divider()
                    overrideField(
                        label: "Protein",
                        text: $proteinText,
                        placeholder: recommendationMacros.map { "\(Int($0.protein.rounded()))" } ?? "—",
                        unit: "g"
                    )
                    Divider()
                    overrideField(
                        label: "Carbs",
                        text: $carbsText,
                        placeholder: recommendationMacros.map { "\(Int($0.carbs.rounded()))" } ?? "—",
                        unit: "g"
                    )
                    Divider()
                    overrideField(
                        label: "Fat",
                        text: $fatText,
                        placeholder: recommendationMacros.map { "\(Int($0.fat.rounded()))" } ?? "—",
                        unit: "g"
                    )
                    Text("Blank fields use the recommendation (or the value worked out from your calories). Leave every field blank to return to the recommendation.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }

            if let hint = saveHint {
                Text(hint)
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }

            Button(action: {}) {
                Text(isHolding ? "Keep holding…" : "Save Changes (Hold)")
                    .frame(maxWidth: .infinity)
            }
            .platonPrimary()
            .accessibilityLabel("Save changes, press and hold")
            .accessibilityHint("Press and hold for 0.8 seconds to save your nutrition override. A single tap does nothing, so an accidental tap cannot change your targets.")
            .disabled(!canSave)
            .onLongPressGesture(minimumDuration: 0.8, pressing: { pressing in
                isHolding = pressing
            }) {
                save()
            }
            Text("Press and hold to save, so an accidental tap cannot change your targets.")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)

            if hasOverride {
                Button("Use the recommendation instead") {
                    clearOverride()
                }
                .platonSecondary()
            }

            if let savedMessage {
                Text(savedMessage)
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.volt)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let value = profile.customCalorieCenter { calorieText = value.cleanNumber }
            if let value = profile.customProteinTop { proteinText = value.cleanNumber }
            if let value = profile.customCarbsTop { carbsText = value.cleanNumber }
            if let value = profile.customFatTop { fatText = value.cleanNumber }
            dirty.wrappedValue = isDirty
        }
        .onChange(of: isDirty) { _, newValue in
            dirty.wrappedValue = newValue
        }
    }

    private func overrideField(label: String, text: Binding<String>, placeholder: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: PlatonType.body, weight: .semibold))
            HStack {
                TextField(placeholder, text: text)
                    .keyboardType(.decimalPad)
                    .font(.system(size: PlatonType.body))
                Text(unit)
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func save() {
        if allBlank {
            clearOverride()
            return
        }
        // All four values entered explicitly: use them directly.
        // No derived macros and no stored weight are needed, so
        // saving succeeds even with no profile/weight.
        if let center = parsed(calorieText),
           let protein = parsed(proteinText),
           let carbs = parsed(carbsText),
           let fat = parsed(fatText) {
            profile.customCalorieCenter = center
            profile.customProteinTop = protein
            profile.customCarbsTop = carbs
            profile.customFatTop = fat
            try? modelContext.save()
            calorieText = center.cleanNumber
            proteinText = protein.cleanNumber
            carbsText = carbs.cleanNumber
            fatText = fat.cleanNumber
            savedMessage = "Saved — your override is now used on the Nutrition tab."
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return
        }
        guard let center = parsed(calorieText) ?? recommendationCenter,
              let derived = derivedMacros else {
            // Never return silently: the button is disabled in this
            // state, but a save attempt must still say why it
            // could not save.
            savedMessage = "Could not save — enter all four values, or add your weight in Profile so the macros can be worked out from your calories."
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        profile.customCalorieCenter = center
        profile.customProteinTop = parsed(proteinText) ?? Double(derived.protein.upperBound)
        profile.customCarbsTop = parsed(carbsText) ?? Double(derived.carbs.upperBound)
        profile.customFatTop = parsed(fatText) ?? Double(derived.fat.upperBound)
        try? modelContext.save()
        calorieText = center.cleanNumber
        proteinText = (profile.customProteinTop ?? 0).cleanNumber
        carbsText = (profile.customCarbsTop ?? 0).cleanNumber
        fatText = (profile.customFatTop ?? 0).cleanNumber
        savedMessage = "Saved — your override is now used on the Nutrition tab."
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func clearOverride() {
        profile.customCalorieCenter = nil
        profile.customProteinTop = nil
        profile.customCarbsTop = nil
        profile.customFatTop = nil
        calorieText = ""
        proteinText = ""
        carbsText = ""
        fatText = ""
        try? modelContext.save()
        savedMessage = "Override cleared — the recommendation is used again."
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
