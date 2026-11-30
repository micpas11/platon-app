import SwiftUI
import SwiftData
import UIKit

/// Settings is a list of rows. Each row summarizes its current state;
/// tapping it PUSHES its detail page in the single NavigationStack
/// owned by the Dashboard (Settings itself is a pushed page, not a
/// sheet root) — the one pattern (Patch 24): back arrow + inline
/// title, no stacked sheets, no second NavigationStack. Nothing is
/// inline: the controls live in their detail, and gated sections
/// (Mesocycle, DEXA, cycle tracking) hide their detail controls
/// until turned on. Alerts/confirmation dialogs stay dialogs.
///
/// The root list reserves `PlatonLayout.bottomClearance` below the
/// last row (Patch 28): the Dashboard tab bar is a floating overlay,
/// and without that clearance the rows below Apple Health — Export,
/// and the whole Legal section — scroll under it, as the Nov 29
/// screenshot showed. Every other tab root already reserved the
/// same clearance; Settings was the one that did not.
///
/// Detail pages open via destination `NavigationLink`s (Patch 38;
/// value links lagged one tap behind on device).
/// Export and Legal are pushed pages (Worker E converted them in
/// Patch 24, so they carry no own NavigationStack). Profile is
/// pushed with `isPushed: true`, so ProfileSetupView renders its
/// step content directly in this stack instead of nesting its own
/// PlatonSheet + NavigationStack (fixed in Patch 28).
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [Profile]
    @Query private var cycleStates: [CycleState]

    @AppStorage("platonAppearance") private var appearanceRaw: String = PlatonAppearance.light.rawValue

    @State private var healthStatus: HealthSyncStatus = .notConnected
    @State private var showHealthNote = false

    private var profile: Profile? { profiles.first }
    private var appearance: PlatonAppearance { PlatonAppearance(rawValue: appearanceRaw) ?? .light }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                if let profile {
                    settingsRow(
                        icon: "person",
                        title: profile.firstName.isEmpty ? "Profile" : profile.firstName,
                        subtitle: (profile.sex == nil && profile.ageYears == nil)
                            ? "Not set up yet" : profileSummary(profile)
                    , detail: .profile)

                    settingsRow(
                        icon: "paintpalette",
                        title: "Appearance",
                        subtitle: "Liquid Glass \(appearance.label)"
                    , detail: .appearance)

                    settingsRow(
                        icon: "arrow.clockwise",
                        title: "Mesocycle",
                        subtitle: profile.mesocycleEnabled
                            ? "\(profile.mesocycleHardWeeks) hard weeks · Deload \(Int(profile.mesocycleDeloadWeightPct * 100))% / \(Int(profile.mesocycleDeloadRepsPct * 100))% / \(Int(profile.mesocycleDeloadSetsPct * 100))%"
                            : "Off — advanced training blocks",
                        toggle: Binding(
                            get: { profile.mesocycleEnabled },
                            set: {
                                profile.mesocycleEnabled = $0
                                // Patch 31 (SM-1, assistant-decided):
                                // enabling from the row with no start
                                // date stored sets the start to today
                                // (start-of-day), so the Workout tab
                                // no longer reads "On" with no cycle
                                // started. The detail Done remains
                                // the full editor for the date.
                                if $0, profile.mesocycleStartDate == nil {
                                    profile.mesocycleStartDate = Date().dayStart
                                }
                                try? modelContext.save()
                            }
                        )
                    , detail: .mesocycle)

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
                    , detail: .dexa)

                    settingsRow(
                        icon: "calendar.badge.checkmark",
                        title: "Check-in",
                        subtitle: "Weekly check-in · \(weekdayName(profile.checkInWeekday))s"
                    , detail: .checkin)

                    settingsRow(
                        icon: "slider.horizontal.3",
                        title: "Preferences",
                        subtitle: preferencesSummary(profile)
                    , detail: .preferences)

                    settingsRow(
                        icon: "fork.knife",
                        title: "Nutrition targets",
                        subtitle: nutritionSummary(profile)
                    , detail: .nutrition)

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
                    , detail: .health)

                    // Peloton sync is never automatic: turning the
                    // toggle off stops syncing, and turning it on
                    // starts nothing — sync runs only from the
                    // Peloton detail page's Connect / Sync now
                    // actions (see PelotonDetailView). The detail
                    // page is reachable only via this row.
                    settingsRow(
                        icon: "bicycle",
                        title: "Peloton",
                        subtitle: pelotonSubtitle(profile),
                        toggle: Binding(
                            get: { profile.pelotonEnabled },
                            set: { profile.pelotonEnabled = $0; try? modelContext.save() }
                        )
                    , detail: .peloton)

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
                        , detail: .cycle)
                    }

                    settingsRow(
                        icon: "square.and.arrow.down",
                        title: "Export your data",
                        subtitle: "Share your logged data as CSV files"
                    , detail: .export)
                }

                Text("Legal")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                    .padding(.top, 8)
                settingsRow(icon: "doc.text", title: "Privacy Policy", subtitle: "Draft", detail: .legal(.privacy))
                settingsRow(icon: "doc.text", title: "Terms of Service", subtitle: "Draft", detail: .legal(.terms))
                settingsRow(icon: "doc.text", title: "Health Disclaimer", subtitle: "Draft", detail: .legal(.health))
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
            // Bottom clearance for the floating tab bar (see the
            // file header): without it the last rows — Export and
            // Legal — scroll under the tab bar and cannot be fully
            // seen. Same token every other tab root uses.
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Patch 31 (UH-1): the pushed Settings root renders on the
        // glass field, like every other tab root / pushed page.
        .background(PlatonField())
        .platonPageTitle("Settings")
    }

    // MARK: - Rows

    /// One shared card row (see `PlatonCardRow` in Design.swift):
    /// icon tile, title + subtitle, and either a Toggle or a
    /// chevron. The row is a destination `NavigationLink` into
    /// the Dashboard stack, so tapping anywhere except the
    /// toggle pushes the detail page. (Patch 35 made rows
    /// value links; Patch 38 switched them to destination
    /// links — the value form registered its push but the
    /// detail only rendered on the NEXT tap, so rows looked
    /// dead until Back was tapped. Destination links are the
    /// mechanism DashboardView already uses to open Settings
    /// itself, verified working on device.)
    /// Toggle taps toggle (control precedence inside the card
    /// row); that separation is device-only to confirm, as it
    /// was for the old whole-row Button.
    private func settingsRow(
        icon: String,
        title: String,
        subtitle: String,
        toggle: Binding<Bool>? = nil,
        detail: SettingsDetail
    ) -> some View {
        NavigationLink {
            if let profile {
                detailDestination(detail, profile: profile)
            } else {
                PlatonEmptyState(message: "No profile yet.", systemImage: "person")
            }
        } label: {
            PlatonCardRow(
                title: title,
                subtitle: subtitle,
                systemImage: icon,
                showChevron: toggle == nil
            ) {
                if let toggle {
                    Toggle("", isOn: toggle)
                        .labelsHidden()
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail pages (pushes, not sheets)

    @ViewBuilder
    private func detailDestination(_ detail: SettingsDetail, profile: Profile) -> some View {
        switch detail {
        case .profile:
            // Pushed with isPushed: true, so ProfileSetupView
            // renders its step content directly in this stack
            // (no nested NavigationStack, no nested sheet). Its
            // per-step inline titles + opaque toolbar are its own.
            ProfileSetupView(profile: profile, isPushed: true)
        case .export:
            // Owned by Worker E (ExportView): a pushed page, no
            // own NavigationStack (converted in Patch 24).
            ExportView()
        case .legal(let document):
            // Owned by Worker E (LegalView): a pushed page, no own
            // NavigationStack (converted in Patch 24).
            LegalView(document: document)
        case .cycleLog:
            CycleTrackingView()
                .platonPageTitle("Cycle")
        case .mesocycle:
            // MesocycleDetailView owns its own ScrollView + margin
            // + clearance + field background (Patch 31, UM-17), so
            // this branch pushes it bare — the same view the
            // Workout tab pushes. Its Done commits the draft
            // and exits via its own dismiss (Patch 35: the old
            // onDone/onBack closures popped a path array bound to
            // no NavigationStack, so they were dead).
            MesocycleDetailView(profile: profile)
        case .nutrition:
            // Owns its dismiss + unsaved-edits state (Patch 35):
            // the Done button must pop this pushed page, and the
            // dismiss environment read in SettingsView would pop
            // Settings itself.
            NutritionDetailPage(profile: profile, detail: detail)
        case .peloton:
            ScrollView {
                PelotonDetailView(profile: profile)
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            .platonPageTitle(detail.title)
        case .appearance, .dexa, .checkin, .preferences, .health, .cycle:
            // Patch 31 (SM-12): every SettingsDetail case is
            // enumerated explicitly — no `default:` arm. These six
            // save-on-change pages share the generic pushed chrome:
            // ScrollView + margin + clearance + field background.
            ScrollView {
                detailContent(detail, profile: profile)
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            .platonPageTitle(detail.title)
        }
    }

    /// The pushed content for a detail page: card-wrapped controls
    /// only, no sheet, no NavigationStack, no title (the
    /// destination applies `.platonPageTitle`). Save-on-change
    /// pages (all except Mesocycle and Nutrition) keep their
    /// existing immediate-save bindings; the back chevron is
    /// their exit. Gating is unchanged: Mesocycle/DEXA/cycle
    /// controls stay hidden until their toggle is on.
    @ViewBuilder
    private func detailContent(_ detail: SettingsDetail, profile: Profile) -> some View {
        switch detail {
        case .appearance:
            // Patch 41: reference pattern — heading + explainer +
            // one card per option, each with a preview swatch tile
            // and a green checkmark circle on the selected option.
            // The heading duplicates the page title deliberately:
            // the reference shows it in-page. Save behavior is
            // unchanged: tapping a card writes appearanceRaw, the
            // same value the segmented picker wrote.
            // Swatch colors are the PlatonField field-gradient
            // stops verbatim (Design.swift) — that view's
            // fieldStops are private, so the stops are inlined
            // here as fixed colors rather than dynamic
            // PlatonColor tokens, so a Light swatch still reads
            // light while the app is in Dark (and vice versa).
            // No new colors are introduced.
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Appearance")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                Text("Liquid Glass, in two versions. Light and Dark pin one version; System switches with your phone — light by day, dark at night.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                Button {
                    appearanceRaw = PlatonAppearance.light.rawValue
                } label: {
                    PlatonCard {
                        HStack(spacing: PlatonLayout.gap) {
                            LinearGradient(
                                colors: [
                                    Color(red: 0.663, green: 0.804, blue: 0.953),
                                    Color(red: 0.765, green: 0.871, blue: 0.969),
                                    Color(red: 0.847, green: 0.922, blue: 0.988),
                                ],
                                startPoint: UnitPoint(x: 0.5, y: 0),
                                endPoint: UnitPoint(x: 0.65, y: 1)
                            )
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.white.opacity(0.65), lineWidth: 1)
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Light")
                                    .font(.system(size: PlatonType.body, weight: .bold))
                                Text("Liquid Glass Light — always light")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if appearance == .light {
                                ZStack {
                                    Circle()
                                        .fill(PlatonColor.volt)
                                        .frame(width: 24, height: 24)
                                    Image(systemName: "checkmark")
                                        .font(.system(size: PlatonType.sub, weight: .bold))
                                        .foregroundStyle(Color.white)
                                }
                            } else {
                                Circle()
                                    .stroke(Color.secondary, lineWidth: 1.5)
                                    .frame(width: 24, height: 24)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                Button {
                    appearanceRaw = PlatonAppearance.dark.rawValue
                } label: {
                    PlatonCard {
                        HStack(spacing: PlatonLayout.gap) {
                            LinearGradient(
                                colors: [
                                    Color(red: 0.071, green: 0.188, blue: 0.345),
                                    Color(red: 0.039, green: 0.102, blue: 0.184),
                                    Color(red: 0.027, green: 0.078, blue: 0.149),
                                ],
                                startPoint: UnitPoint(x: 0.5, y: 0),
                                endPoint: UnitPoint(x: 0.65, y: 1)
                            )
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.white.opacity(0.65), lineWidth: 1)
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Dark")
                                    .font(.system(size: PlatonType.body, weight: .bold))
                                Text("Liquid Glass Dark — always dark")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if appearance == .dark {
                                ZStack {
                                    Circle()
                                        .fill(PlatonColor.volt)
                                        .frame(width: 24, height: 24)
                                    Image(systemName: "checkmark")
                                        .font(.system(size: PlatonType.sub, weight: .bold))
                                        .foregroundStyle(Color.white)
                                }
                            } else {
                                Circle()
                                    .stroke(Color.secondary, lineWidth: 1.5)
                                    .frame(width: 24, height: 24)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                Button {
                    appearanceRaw = PlatonAppearance.system.rawValue
                } label: {
                    PlatonCard {
                        HStack(spacing: PlatonLayout.gap) {
                            HStack(spacing: 0) {
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.663, green: 0.804, blue: 0.953),
                                        Color(red: 0.765, green: 0.871, blue: 0.969),
                                        Color(red: 0.847, green: 0.922, blue: 0.988),
                                    ],
                                    startPoint: UnitPoint(x: 0.5, y: 0),
                                    endPoint: UnitPoint(x: 0.65, y: 1)
                                )
                                .frame(width: 26, height: 52)
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.071, green: 0.188, blue: 0.345),
                                        Color(red: 0.039, green: 0.102, blue: 0.184),
                                        Color(red: 0.027, green: 0.078, blue: 0.149),
                                    ],
                                    startPoint: UnitPoint(x: 0.5, y: 0),
                                    endPoint: UnitPoint(x: 0.65, y: 1)
                                )
                                .frame(width: 26, height: 52)
                            }
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.white.opacity(0.65), lineWidth: 1)
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text("System (follows your phone)")
                                    .font(.system(size: PlatonType.body, weight: .bold))
                                Text("Switches between Light and Dark with your phone's setting")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if appearance == .system {
                                ZStack {
                                    Circle()
                                        .fill(PlatonColor.volt)
                                        .frame(width: 24, height: 24)
                                    Image(systemName: "checkmark")
                                        .font(.system(size: PlatonType.sub, weight: .bold))
                                        .foregroundStyle(Color.white)
                                }
                            } else {
                                Circle()
                                    .stroke(Color.secondary, lineWidth: 1.5)
                                    .frame(width: 24, height: 24)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        case .dexa:
            // Patch 41: reference pattern — TWO cards. Card 1 is
            // the toggle (renamed to the reference label, same
            // binding/save). Card 2, shown only when enabled, is
            // the date row: an EMPTY white field while nothing is
            // stored (first tap stores today, start of day, and
            // saves exactly as the DatePicker setter does), and
            // the compact DatePicker pill once a date is stored.
            // Today is never displayed while nothing is stored.
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                PlatonCard {
                    Toggle("DEXA countdown on", isOn: Binding(
                        get: { profile.dexaEnabled },
                        set: { profile.dexaEnabled = $0; try? modelContext.save() }
                    ))
                }
                if profile.dexaEnabled {
                    PlatonCard {
                        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                            PlatonLabeledRow(label: "Next Dexa date") {
                                if profile.dexaDate != nil {
                                    DatePicker("", selection: Binding(
                                        get: { profile.dexaDate ?? Date() },
                                        set: { profile.dexaDate = $0; try? modelContext.save() }
                                    ), displayedComponents: .date)
                                    .labelsHidden()
                                    .datePickerStyle(.compact)
                                } else {
                                    Button {
                                        profile.dexaDate = Date().dayStart
                                        try? modelContext.save()
                                    } label: {
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(Color.white)
                                            .frame(width: 148, height: 36)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8)
                                                    .stroke(Color.secondary.opacity(0.35), lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Pick a DEXA date")
                                }
                            }
                            if let dexaDate = profile.dexaDate, daysUntil(from: Date(), to: dexaDate) < 0 {
                                Text("This DEXA date has passed. Set a new date — the Dashboard shows “DEXA date passed” until you do.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(PlatonColor.danger)
                            } else if profile.dexaDate == nil {
                                Text("Pick the date of your next Dexa and the countdown appears on the Dashboard.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                                Text("No date set yet. Pick a date above — the Dashboard countdown appears once a date is set.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !profile.dexaEnabled {
                    Text("Turn the countdown on to set your next DEXA date. It will appear beside your streak on the Dashboard.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
        case .checkin:
            PlatonCard {
                PlatonLabeledRow(label: "Check-in day") {
                    Picker("Check-in day", selection: Binding(
                        get: { profile.checkInWeekday },
                        set: { profile.checkInWeekday = $0; try? modelContext.save() }
                    )) {
                        ForEach(1...7, id: \.self) { weekday in
                            Text(weekdayName(weekday)).tag(weekday)
                        }
                    }
                    .labelsHidden()
                    .tint(PlatonColor.accent)
                }
            }
        case .preferences:
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    PlatonLabeledRow(label: "Weight") {
                        Picker("Weight", selection: Binding(
                            get: { profile.unitsWeight },
                            set: { profile.unitsWeight = $0; try? modelContext.save() }
                        )) {
                            Text("Pounds (lb)").tag(UnitPreference.pounds)
                            Text("Kilograms (kg)").tag(UnitPreference.kilograms)
                        }
                        .labelsHidden()
                        .tint(PlatonColor.accent)
                    }
                    Divider()
                    PlatonLabeledRow(label: "Length") {
                        Picker("Length", selection: Binding(
                            get: { profile.unitsLength },
                            set: { profile.unitsLength = $0; try? modelContext.save() }
                        )) {
                            Text("Inches").tag(UnitPreference.inches)
                            Text("Centimeters").tag(UnitPreference.centimeters)
                        }
                        .labelsHidden()
                        .tint(PlatonColor.accent)
                    }
                    Divider()
                    PlatonLabeledRow(label: "Distance") {
                        Picker("Distance", selection: Binding(
                            get: { profile.unitsDistance },
                            set: { profile.unitsDistance = $0; try? modelContext.save() }
                        )) {
                            Text("Miles").tag(UnitPreference.miles)
                            Text("Kilometers").tag(UnitPreference.kilometers)
                        }
                        .labelsHidden()
                        .tint(PlatonColor.accent)
                    }
                    Divider()
                    PlatonLabeledRow(label: "Week starts on") {
                        Picker("Week starts on", selection: Binding(
                            get: { profile.weekStart },
                            set: { profile.weekStart = $0; try? modelContext.save() }
                        )) {
                            Text("Sunday").tag(WeekStart.sunday)
                            Text("Monday").tag(WeekStart.monday)
                        }
                        .labelsHidden()
                        .tint(PlatonColor.accent)
                    }
                }
            }
        case .health:
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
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
                        // Patch 31 (UN-3c): bare status Texts are
                        // now styled like the surrounding body text.
                        Text("Not connected.")
                            .font(.system(size: PlatonType.body))
                    case .unavailable(let reason):
                        Text(reason)
                            .font(.system(size: PlatonType.body))
                    case .connected:
                        Text("Connected.")
                            .font(.system(size: PlatonType.body))
                    }
                }
            }
        case .cycle:
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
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
                            // Assistant-chosen entry point (unchanged
                            // from the sheet version): when Discreet
                            // is on and periods are already logged,
                            // the Dashboard pill and the first-log
                            // card are both hidden, so without this
                            // button there is no on-screen path to
                            // cycle tracking at all. It now PUSHES
                            // the tracking page instead of opening
                            // a sheet over the detail sheet.
                            if profile.cycleDiscreetMode,
                               let starts = cycleStates.first?.periodStarts, !starts.isEmpty {
                                Divider()
                                NavigationLink {
                                    CycleTrackingView()
                                        .platonPageTitle("Cycle")
                                } label: {
                                    Text("Open cycle tracking")
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                        .foregroundStyle(PlatonColor.accent)
                                }
                                .buttonStyle(.plain)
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
            }
        case .profile, .export, .legal, .cycleLog, .peloton, .mesocycle, .nutrition:
            // Handled by their own detailDestination branches
            // (.mesocycle renders the shared detail view there;
            // this arm only keeps this switch exhaustive).
            EmptyView()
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

    /// Peloton row subtitle: the toggle state first, then the
    /// stored account email when one is set (sign-in stores it,
    /// sign-out clears it, so a stored email means connected in
    /// practice). A stored email with expired tokens would still
    /// read as connected until the next sign-in attempt: the
    /// detail page's status card is the honest connection state.
    private func pelotonSubtitle(_ profile: Profile) -> String {
        guard profile.pelotonEnabled else {
            return "Off — Peloton sync is off"
        }
        if let email = profile.pelotonAccountEmail, !email.isEmpty {
            return "On · \(email)"
        }
        return "On — not connected yet"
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

private enum SettingsDetail: Identifiable, Hashable {
    case profile, appearance, mesocycle, dexa, checkin, preferences, health, peloton, cycle, nutrition, export, cycleLog
    case legal(LegalView.Document)

    var id: Self { self }

    var title: String {
        switch self {
        case .profile: return "Profile"
        case .appearance: return "Appearance"
        case .mesocycle: return "Mesocycle"
        case .dexa: return "DEXA"
        case .checkin: return "Check-in"
        case .preferences: return "Preferences"
        case .health: return "Apple Health"
        case .peloton: return "Peloton"
        case .cycle: return "Cycle tracking"
        case .nutrition: return "Nutrition targets"
        case .export: return "Export your data"
        case .cycleLog: return "Cycle"
        case .legal(let document): return document.title
        }
    }
}

// MARK: - Nutrition Targets detail page (Patch 35)

/// The Nutrition Targets detail page: the only save-on-change
/// exception (hold-to-save), so it alone reports unsaved edits
/// for the Done discard warning. It owns its own `dismiss` and
/// its dirty/alert state here, in the pushed page's own subtree:
/// the `dismiss` environment read in `SettingsView` would pop
/// Settings itself, not this page. Every other detail page saves
/// each control change immediately, so back is safe there with
/// no warning.
private struct NutritionDetailPage: View {
    var profile: Profile
    var detail: SettingsDetail

    @Environment(\.dismiss) private var dismiss
    @State private var dirty = false
    @State private var showDiscardAlert = false

    var body: some View {
        ScrollView {
            NutritionTargetsDetailView(profile: profile, dirty: $dirty)
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
        .platonPageTitle(detail.title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    if dirty {
                        showDiscardAlert = true
                    } else {
                        dismiss()
                    }
                }
            }
        }
        .alert("Discard unsaved changes?", isPresented: $showDiscardAlert) {
            Button("Discard changes", role: .destructive) {
                dirty = false
                dismiss()
            }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("Your nutrition override edits have not been saved.")
        }
        .onDisappear { dirty = false }
    }
}

// MARK: - Shared Mesocycle detail (Settings row + Workout-tab entry)

/// ONE shared Mesocycle detail page, used by both the Settings row
/// and the Workout-tab mesocycle block. Sections follow the web
/// Mesocycle page: Templates, "Mesocycle on" toggle, Cycle rows
/// (hard weeks, deload length, start date), Deload week (weight
/// stepper, reps % chips, sets stepper). Defaults are unchanged
/// (5 hard weeks; deload 100% weight / 60% reps / 67% sets); the
/// deload/peak math lives in Mesocycle.swift and is untouched.
///
/// SEMANTICS (unified, web pattern — one gating/save pattern for
/// both entry points, superseding the two divergent pre-Patch-24
/// sheets):
/// - The page edits a DRAFT (@State copies taken when the page
///   opens). Nothing is written while editing: the profile is
///   touched only by `commit()`.
/// - Done commits the draft and exits (via `onDone`, or the
///   environment dismiss when no callback is given). Back with
///   unsaved draft changes shows a discard confirmation (Patch 31,
///   UM-18); Back with no changes, and the edge swipe-back gesture,
///   discard the draft with no write. There is no Cancel button on
///   a pushed page: the back chevron is Cancel.
/// - The ScrollView + margin + clearance + field background live
///   inside this view (Patch 31, UM-17): callers push it bare.
/// - The toggle gates the Cycle and Deload sections: they show
///   only while the draft is on, with the explainer text when
///   off. The Templates section and the toggle always show.
/// - On Done, disabling writes ONLY the enabled flag (a stored
///   start date and cycle values are kept, so re-enabling
///   resumes the same cycle). Enabling writes the draft values
///   and the draft start date (initialised from the stored start,
///   or today when none), normalised to start-of-day by
///   `mesocycleCommittedStartDate` in Mesocycle.swift.
/// - Templates: see `mesocyclePreset(for:)` — PARTIAL, flagged:
///   every chip currently resets the draft to the standing
///   defaults and the selection is draft-local (not persisted),
///   because no per-template values or Profile field exist.
/// - Deload length is "1 week", informational: the phase math
///   (Mesocycle.swift) is hardWeeks + 1 deload week, and no
///   editable deload-length field exists on Profile.
struct MesocycleDetailView: View {
    var profile: Profile
    /// Called after a successful Done commit. When nil, the
    /// environment dismiss is used (pops a push / dismisses a
    /// sheet). Callers that own a navigation path pass a pop.
    var onDone: (() -> Void)? = nil
    /// Called when Back is tapped with no unsaved draft (or after
    /// discarding). When nil, the environment dismiss is used.
    /// Callers that own a navigation path pass the same pop they
    /// pass for `onDone`. Patch 31 (UM-18): Back needs its own
    /// exit path so the discard guard can run before leaving.
    var onBack: (() -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var enabled: Bool
    @State private var hardWeeks: Int
    @State private var startDate: Date
    @State private var deloadWeightPct: Double
    @State private var deloadRepsPct: Double
    @State private var deloadSetsPct: Double
    @State private var selectedTemplate: MesocycleTemplate?
    @State private var showDiscardAlert = false
    @State private var didSyncLiveEnabled = false

    /// Draft snapshot taken at init, for the discard guard: the
    /// draft is dirty when any draft value differs from what the
    /// page opened with.
    private let initialEnabled: Bool
    private let initialHardWeeks: Int
    private let initialStartDate: Date
    private let initialDeloadWeightPct: Double
    private let initialDeloadRepsPct: Double
    private let initialDeloadSetsPct: Double

    init(profile: Profile, onDone: (() -> Void)? = nil, onBack: (() -> Void)? = nil) {
        self.profile = profile
        self.onDone = onDone
        self.onBack = onBack
        let initialStart = profile.mesocycleStartDate ?? Date()
        initialEnabled = profile.mesocycleEnabled
        initialHardWeeks = profile.mesocycleHardWeeks
        initialStartDate = initialStart
        initialDeloadWeightPct = profile.mesocycleDeloadWeightPct
        initialDeloadRepsPct = profile.mesocycleDeloadRepsPct
        initialDeloadSetsPct = profile.mesocycleDeloadSetsPct
        _enabled = State(initialValue: profile.mesocycleEnabled)
        _hardWeeks = State(initialValue: profile.mesocycleHardWeeks)
        _startDate = State(initialValue: initialStart)
        _deloadWeightPct = State(initialValue: profile.mesocycleDeloadWeightPct)
        _deloadRepsPct = State(initialValue: profile.mesocycleDeloadRepsPct)
        _deloadSetsPct = State(initialValue: profile.mesocycleDeloadSetsPct)
    }

    /// True when the draft differs from the values the page opened
    /// with (the discard guard's trigger).
    private var isDirty: Bool {
        enabled != initialEnabled
            || hardWeeks != initialHardWeeks
            || startDate != initialStartDate
            || deloadWeightPct != initialDeloadWeightPct
            || deloadRepsPct != initialDeloadRepsPct
            || deloadSetsPct != initialDeloadSetsPct
    }

    private func backTapped() {
        if isDirty {
            showDiscardAlert = true
        } else {
            exitWithoutSaving()
        }
    }

    private func exitWithoutSaving() {
        if let onBack {
            onBack()
        } else {
            dismiss()
        }
    }

    /// One equal-width pill row (Patch 40): every pill gets the
    /// same cell, labels stay on one line via the shared style,
    /// so nothing wraps mid-word. Used for all three deload
    /// groups and only there.
    private func deloadChipRow(options: [Double], selection: Binding<Double>) -> some View {
        HStack(spacing: PlatonLayout.gap) {
            ForEach(options, id: \.self) { option in
                Button {
                    selection.wrappedValue = option
                } label: {
                    Text("\(Int(option * 100))%")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PlatonCompactButtonStyle(isPrimary: selection.wrappedValue == option))
                .frame(maxWidth: .infinity)
            }
        }
    }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Templates")
                .font(.system(size: PlatonType.title3, weight: .semibold))
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Patch 40: ONE equal-width row, never a
                    // wrapping grid. The adaptive grid gave the
                    // long "Hypertrophy" label a 104pt cell, so
                    // it wrapped mid-word on device ("Hypertrop
                    // hy"). Equal cells + the style's one-line
                    // rule keep every label whole, as on the web
                    // reference page.
                    HStack(spacing: PlatonLayout.gap) {
                        ForEach(MesocycleTemplate.allCases, id: \.self) { template in
                            Button {
                                let preset = mesocyclePreset(for: template)
                                hardWeeks = preset.hardWeeks
                                deloadWeightPct = preset.deloadWeightPct
                                deloadRepsPct = preset.deloadRepsPct
                                deloadSetsPct = preset.deloadSetsPct
                                selectedTemplate = template
                            } label: {
                                Text(template.label)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(PlatonCompactButtonStyle(isPrimary: selectedTemplate == template))
                            .frame(maxWidth: .infinity)
                        }
                    }
                    Text("Templates set the cycle and deload values below.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }

            PlatonCard {
                Toggle("Mesocycle on", isOn: $enabled)
            }

            if enabled {
                Text("Cycle")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Stepper("Hard training weeks: \(hardWeeks)", value: $hardWeeks, in: 1...12)
                            .font(.system(size: PlatonType.body))
                        Divider()
                        HStack {
                            Text("Deload length")
                                .font(.system(size: PlatonType.body))
                            Spacer()
                            Text("1 week")
                                .font(.system(size: PlatonType.body))
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        DatePicker("Cycle start date", selection: $startDate, displayedComponents: .date)
                            .font(.system(size: PlatonType.body))
                        if let hardEnd = mesocycleHardTrainingEndDate(startDate: startDate, hardWeeks: hardWeeks),
                           let deloadEnd = mesocycleDeloadEndDate(startDate: startDate, hardWeeks: hardWeeks) {
                            Divider()
                            HStack {
                                Text("Hard training ends")
                                    .font(.system(size: PlatonType.body))
                                Spacer()
                                Text(hardEnd.formatted(date: .abbreviated, time: .omitted))
                                    .font(.system(size: PlatonType.body))
                                    .foregroundStyle(.secondary)
                            }
                            Divider()
                            HStack {
                                Text("Deload week ends")
                                    .font(.system(size: PlatonType.body))
                                Spacer()
                                Text(deloadEnd.formatted(date: .abbreviated, time: .omitted))
                                    .font(.system(size: PlatonType.body))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Text("Deload week")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                Text("During the deload week, every exercise in the workout shows its scaled targets — reps, sets and weight.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        // Patch 40: pill groups for all three, as
                        // on the web reference page — the steppers
                        // for weight/sets are gone. Option sets
                        // come from Mesocycle.swift; a stored %
                        // outside a set leaves no pill selected
                        // until the user taps one (same rule the
                        // reps chips already had).
                        Text("Reps — % of usual")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        deloadChipRow(options: mesocycleDeloadRepChipOptions, selection: $deloadRepsPct)
                        Divider()
                        Text("Sets — % of usual")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        deloadChipRow(options: mesocycleDeloadSetsChipOptions, selection: $deloadSetsPct)
                        Divider()
                        Text("Weight — % of usual")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        deloadChipRow(options: mesocycleDeloadWeightChipOptions, selection: $deloadWeightPct)
                    }
                }
            } else {
                Text("Turn Mesocycle on to set up your training blocks, hard weeks, and deload.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Patch 31 (UM-17): the ScrollView + margin + clearance +
        // field background live INSIDE this shared view (single
        // owner), so the Settings push and the Workout-tab push
        // carry identical chrome. Callers push this view bare.
        .background(PlatonField())
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button(action: backTapped) {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("Back")
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    commit()
                    if let onDone {
                        onDone()
                    } else {
                        dismiss()
                    }
                }
            }
        }
        // Patch 31 (UM-18, assistant-chosen): Back with unsaved
        // draft changes asks before discarding. Done stays: it
        // commits the draft, so it is not sheet chrome. The edge
        // swipe-back gesture cannot be intercepted in SwiftUI and
        // still discards without asking — device-only to confirm
        // (D-06); the Back button is the guarded path.
        .alert("Discard unsaved changes?", isPresented: $showDiscardAlert) {
            Button("Discard changes", role: .destructive) {
                exitWithoutSaving()
            }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("Your mesocycle edits have not been saved.")
        }
        .onAppear {
            // Patch 31 (SM-1): the detail reads the LIVE enabled
            // value at presentation, not a stale snapshot — the
            // row toggle may have changed it since this view was
            // last created. Draft edits after this sync are the
            // user's; only the first appear re-syncs.
            if !didSyncLiveEnabled {
                enabled = profile.mesocycleEnabled
                didSyncLiveEnabled = true
            }
        }
        // Owned by this shared view, not by each call site: the
        // Settings push and the Workout-tab push then carry the
        // same inline title + opaque toolbar (one pattern, P-03).
        .platonPageTitle("Mesocycle")
    }

    private func commit() {
        profile.mesocycleEnabled = enabled
        if enabled {
            profile.mesocycleHardWeeks = hardWeeks
            profile.mesocycleDeloadWeightPct = deloadWeightPct
            profile.mesocycleDeloadRepsPct = deloadRepsPct
            profile.mesocycleDeloadSetsPct = deloadSetsPct
            profile.mesocycleStartDate = mesocycleCommittedStartDate(
                enabled: true,
                storedStartDate: profile.mesocycleStartDate,
                draftStartDate: startDate
            )
        }
        try? modelContext.save()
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
    @State private var showSaveConfirmation = false
    /// Patch 49: whether the user typed in each macro field during
    /// this editing session. A field the user has not typed in is
    /// recomputed from the goal split whenever the calorie field
    /// changes; a typed value wins and is never overwritten. The
    /// flags are set only by the macro fields' bindings, never by
    /// programmatic writes (load, save rewrite, split recompute),
    /// which assign the @State directly and bypass the bindings.
    @State private var proteinManuallyEdited = false
    @State private var carbsManuallyEdited = false
    @State private var fatManuallyEdited = false

    /// Patch 31 (SN-5c): the saved message has ONE source — the two
    /// `save()` success sites below both use it.
    private static let savedMessageText = "Saved — your override is now used on the Nutrition tab."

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

    /// Split-computed macros for the calorie value currently in the
    /// calorie field (Patch 49): the goal percentage split applied
    /// to the entered target. Nil when the calorie field holds no
    /// valid number. Drives the macro placeholders and the live
    /// recompute below; the split lives in `GoalMacroSplit`, the
    /// recommendation engine is not involved.
    private var splitComputedMacros: (protein: Int, carbs: Int, fat: Int)? {
        guard let calories = parsed(calorieText) else { return nil }
        return GoalMacroSplit.split(for: profile.goal).macros(calories: Int(calories.rounded()))
    }

    /// Recomputes every macro field the user has not typed in from
    /// the current calorie field, via the goal split. Called only
    /// from the calorie field's binding (a user edit), never from
    /// load/save/clear, which write the @State directly. Writes the
    /// @State directly so the macro bindings' manual flags stay
    /// untouched. No-op when the calorie field holds no valid
    /// number: stale computed text is left alone rather than
    /// wiped, and the placeholders fall back to the recommendation.
    private func applySplitComputedMacros() {
        guard let computed = splitComputedMacros else { return }
        if !proteinManuallyEdited { proteinText = "\(computed.protein)" }
        if !carbsManuallyEdited { carbsText = "\(computed.carbs)" }
        if !fatManuallyEdited { fatText = "\(computed.fat)" }
    }

    /// Calorie field binding: a user edit recomputes the
    /// not-manually-set macro fields live. Programmatic writes
    /// (load, save, clear) assign `calorieText` directly and do not
    /// trigger a recompute.
    private var calorieFieldBinding: Binding<String> {
        Binding(get: { calorieText }, set: { calorieText = $0; applySplitComputedMacros() })
    }

    /// Macro field bindings: typing in a field marks it manually
    /// edited, so later calorie edits never overwrite it. Blank
    /// fields keep showing the split-computed placeholder.
    private var proteinFieldBinding: Binding<String> {
        Binding(get: { proteinText }, set: { proteinText = $0; proteinManuallyEdited = true })
    }

    private var carbsFieldBinding: Binding<String> {
        Binding(get: { carbsText }, set: { carbsText = $0; carbsManuallyEdited = true })
    }

    private var fatFieldBinding: Binding<String> {
        Binding(get: { fatText }, set: { fatText = $0; fatManuallyEdited = true })
    }

    /// Macro ranges derived from the final calorie centre, used to
    /// fill in any macro the user leaves blank. When the calorie
    /// field holds a value, the override path applies (Patch 49):
    /// the goal percentage split at the entered calories, as
    /// degenerate ranges so the existing upper-bound save code
    /// writes the split values; no stored weight is needed. When
    /// the calorie field is blank, the previous behaviour is
    /// unchanged: the TRUE picker-only recommendation centre with
    /// the weight-based engine ranges, so a blank calorie field
    /// never silently re-derives macros from the override. Nil
    /// when there is no calorie centre or (for the engine branch)
    /// no stored weight to derive from.
    private var derivedMacros: (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>)? {
        if let computed = splitComputedMacros {
            return (
                protein: computed.protein...computed.protein,
                fat: computed.fat...computed.fat,
                carbs: computed.carbs...computed.carbs
            )
        }
        guard let center = recommendationCenter,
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
                        text: calorieFieldBinding,
                        placeholder: recommendationCenter.map { "\(Int($0.rounded()))" } ?? "e.g. 1720",
                        unit: "calories"
                    )
                    Divider()
                    overrideField(
                        label: "Protein",
                        text: proteinFieldBinding,
                        placeholder: splitComputedMacros.map { "\($0.protein)" } ?? recommendationMacros.map { "\(Int($0.protein.rounded()))" } ?? "—",
                        unit: "g"
                    )
                    Divider()
                    overrideField(
                        label: "Carbs",
                        text: carbsFieldBinding,
                        placeholder: splitComputedMacros.map { "\($0.carbs)" } ?? recommendationMacros.map { "\(Int($0.carbs.rounded()))" } ?? "—",
                        unit: "g"
                    )
                    Divider()
                    overrideField(
                        label: "Fat",
                        text: fatFieldBinding,
                        placeholder: splitComputedMacros.map { "\($0.fat)" } ?? recommendationMacros.map { "\(Int($0.fat.rounded()))" } ?? "—",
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

            Button(action: {
                // Patch 31 (UM-19, assistant-chosen): the tap
                // alternative to hold-to-save. A single tap does
                // NOT save directly — it shows a confirmation, so
                // an accidental tap still cannot change targets.
                // Press-and-hold still saves directly, as before.
                if canSave {
                    showSaveConfirmation = true
                }
            }) {
                Text(isHolding ? "Keep holding…" : "Save Changes (Hold)")
                    .frame(maxWidth: .infinity)
            }
            .platonPrimary()
            .accessibilityLabel("Save changes")
            .accessibilityHint("Press and hold for 0.8 seconds to save directly, or tap once and confirm in the dialog that follows.")
            .disabled(!canSave)
            .onLongPressGesture(minimumDuration: 0.8, pressing: { pressing in
                isHolding = pressing
            }) {
                save()
            }
            .alert("Save this override?", isPresented: $showSaveConfirmation) {
                Button("Save") { save() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your nutrition targets on the Nutrition tab will use these values.")
            }
            Text("Press and hold to save directly, or tap and confirm, so an accidental tap cannot change your targets.")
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
                    // Patch 31 (UM-19/UM-32): the shared field style,
                    // matching the other fields in the app.
                    .platonField()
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
            savedMessage = Self.savedMessageText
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
        savedMessage = Self.savedMessageText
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
        proteinManuallyEdited = false
        carbsManuallyEdited = false
        fatManuallyEdited = false
        try? modelContext.save()
        savedMessage = "Override cleared — the recommendation is used again."
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
