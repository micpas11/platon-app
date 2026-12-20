import SwiftUI
import SwiftData
import Charts
import UIKit
import CoreLocation
import EventKit
// Patch 327: UTType.pdf for the DEXA report picker.
import UniformTypeIdentifiers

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
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]
    @Query private var programs: [TrainingProgram]

    /// The current weight for DISPLAY (profile row, profile
    /// screen): the rolling 7-day trend (Patch 359), re-anchored
    /// on the most recent past weigh-in when the last 7 days hold
    /// none. The weight entered once at profile setup never shows
    /// as current weight (Dec 6, 2026 decision).
    private var displayTrendWeight: Double? {
        Platon.currentTrendWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date(),
            days: 7
        )
    }

    /// Patch 359: stored profile weight follows the trend, so
    /// exports and fallbacks carry the same current weight the
    /// profile row shows. No trend, no write.
    private func syncStoredWeightToTrend() {
        guard let profile, let trend = displayTrendWeight,
              abs((profile.weightLbs ?? 0) - trend) > 0.001 else { return }
        profile.weightLbs = trend
        modelContext.platonSaveChecked()
    }

    /// The weight the TDEE and macro math may use: the rolling
    /// median once at least 3 distinct days in the last 7 carry a
    /// weigh-in, else nil.
    private var calculationWeight: Double? {
        Platon.tdeeWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date()
        )
    }

    @AppStorage("platonAppearance") private var appearanceRaw: String = PlatonAppearance.light.rawValue

    /// Patch 100 Delta 2: whether sunrise/sunset coordinates
    /// are stored on device (same key `PlatonApp` reads; the
    /// coordinates themselves are written/read only through
    /// `UserDefaults` / `PlatonApp`'s `@AppStorage`, so no view
    /// value is captured by the provider's escaping closure).
    /// Read here only for the Appearance location-status note.
    @AppStorage("platonSolarLocationStored") private var solarLocationStored: Bool = false

    /// Patch 100 Delta 2: the one-shot location provider. Owned
    /// here (not in the Appearance detail) because the detail
    /// is a function, not a view; creating it prompts nothing.
    @StateObject private var solarLocationProvider = PlatonSolarLocationProvider()

    @State private var healthStatus: HealthSyncStatus = .notConnected
    @State private var showHealthNote = false
    /// Patch 206 (W5-23): generation guard so a slow Health
    /// status check cannot resurrect the note after toggle-off.
    @State private var healthCheckGeneration = 0

    /// Patch 206 (F147/W5-23): hoisted typed Health toggle.
    private func healthBinding(_ profile: Profile) -> Binding<Bool> {
        Binding(
            get: { profile.healthSyncEnabled },
            set: { newValue in
                profile.healthSyncEnabled = newValue
                modelContext.platonSaveChecked()
                healthCheckGeneration += 1
                let generation = healthCheckGeneration
                if newValue, HealthKitService.dormantReason == nil {
                    Task {
                        let status = await HealthKitService().requestAuthorization()
                        guard generation == healthCheckGeneration,
                              profile.healthSyncEnabled else { return }
                        healthStatus = status
                        showHealthNote = true
                    }
                } else {
                    showHealthNote = false
                }
            }
        )
    }

    /// Patch 206 (F147): hoisted typed cycle toggles/date.
    private func cycleEnabledBinding(_ profile: Profile) -> Binding<Bool> {
        Binding(
            get: { profile.cycleTrackingEnabled },
            set: { profile.cycleTrackingEnabled = $0; modelContext.platonSaveChecked() }
        )
    }

    private func cycleDiscreetBinding(_ profile: Profile) -> Binding<Bool> {
        Binding(
            get: { profile.cycleDiscreetMode },
            set: { profile.cycleDiscreetMode = $0; modelContext.platonSaveChecked() }
        )
    }

    private func cycleDateBinding(latestStart: Date) -> Binding<Date> {
        Binding(
            get: { latestStart },
            set: { replaceLatestCycleStart(with: $0) }
        )
    }

    private var profile: Profile? { profiles.first }
    private var appearance: PlatonAppearance { PlatonAppearance(rawValue: appearanceRaw) ?? .light }

    var body: some View {
        // Patch 100.8: the row groups below are type-erased with
        // AnyView (see dashboardContent in DashboardView for the
        // full note). Same device crash, same cause: resolving
        // the mangled generic type of this ScrollView's whole
        // content tree overflows the phone's 1MB stack.
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                if let profile {
                    AnyView(Group {
                    // Patch 59 (S-09): the row title is always
                    // "Profile"; the name lives in the subtitle.
                    settingsRow(
                        icon: "person",
                        title: "Profile",
                        subtitle: profileRowSubtitle(profile),
                    detail: .profile)

                    // Patch 371: Your goal is its own section —
                    // it changes, the profile does not. Sits
                    // between Profile and Nutrition targets.
                    settingsRow(
                        icon: "target",
                        title: "Your goal",
                        subtitle: goalSummary(profile),
                    detail: .goal)

                    // Patch 59 (S-01): Nutrition targets is 2nd
                    // (after Profile), Appearance 3rd.
                    settingsRow(
                        icon: "fork.knife",
                        title: "Nutrition targets",
                        subtitle: nutritionSummary(profile),
                    detail: .nutrition)

                    settingsRow(
                        icon: "paintpalette",
                        title: "Appearance",
                        subtitle: "Liquid Glass \(appearance.label)",
                    detail: .appearance)

                    // Patch 67 (V-69): the row carries BOTH the
                    // shared `.meso-switch` toggle AND the chevron
                    // (static HTML L4370–4375). Toggling on with
                    // no stored start date stores today, as the
                    // detail Done commit does; the detail page
                    // still owns the cycle values.
                    settingsRow(
                        icon: "arrow.clockwise",
                        title: "Mesocycle",
                        subtitle: profile.mesocycleEnabled
                            ? "\(profile.mesocycleHardWeeks) hard weeks · Deload \(Int(profile.mesocycleDeloadWeightPct * 100))% / \(Int(profile.mesocycleDeloadRepsPct * 100))% / \(Int(profile.mesocycleDeloadSetsPct * 100))%"
                            : "Off — advanced training blocks",
                        showChevron: true,
                    detail: .mesocycle)

                    // Patch 67 (V-69): the row carries BOTH the
                    // shared `.meso-switch` toggle AND the chevron
                    // (static HTML L4376–4381).
                    settingsRow(
                        icon: "calendar",
                        title: "DEXA",
                        subtitle: profile.dexaEnabled
                            ? dexaSubtitle(profile)
                            : "Off — no countdown on the Dashboard",
                        showChevron: true,
                    detail: .dexa)

                    settingsRow(
                        icon: "calendar.badge.checkmark",
                        title: "Check-in",
                        subtitle: "Weekly check-in · \(weekdayName(profile.checkInWeekday))s",
                    detail: .checkin)

                    settingsRow(
                        icon: "slider.horizontal.3",
                        title: "Preferences",
                        subtitle: preferencesSummary(profile),
                    detail: .preferences)

                    // Patch 285: equipment profile + injury
                    // areas, consumed by swap suggestions.
                    settingsRow(
                        icon: "dumbbell.fill",
                        title: "Equipment & injuries",
                        subtitle: equipmentSummary(profile),
                    detail: .equipment)

                    settingsRow(
                        icon: "heart.fill",
                        title: "Apple Health",
                        subtitle: healthSubtitle(profile),
                    detail: .health)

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
                    detail: .peloton)

                    // Cycle tracking: only visible when sex == female.
                    if profile.sex == .female {
                        // Patch 67 (V-69): the row carries BOTH the
                        // shared `.meso-switch` toggle AND the
                        // chevron (static HTML L4397–4402).
                        settingsRow(
                            icon: "calendar.badge.clock",
                            title: "Cycle tracking",
                            subtitle: profile.cycleTrackingEnabled
                                ? (profile.cycleDiscreetMode ? "On · discreet mode" : "On")
                                : "Off — period tracking",
                            showChevron: true,
                        detail: .cycle)
                    }


                    // Patch 286: workout calendar export.
                    settingsRow(
                        icon: "calendar.badge.plus",
                        title: "Workout calendar",
                        subtitle: calendarSummary,
                    detail: .calendar)

                    settingsRow(
                        icon: "square.and.arrow.down",
                        title: "Import/Export",
                        subtitle: "Share or import your logged data as CSV files",
                    detail: .export)
                    })
                }

                // Patch 370: uniform section spacing — the
                // stack's `PlatonLayout.gap` is the whole
                // frame-to-frame gap above and below the
                // header; no top/bottom padding of its own.
                PlatonSectionHeader(title: "Legal", topPadding: 0)
                // Patch 59 (S-12): three distinct glyphs — shield /
                // document / heart. The reference Health glyph is a
                // heart outline + "!", which the shared row's
                // single-glyph API cannot render; the "!" overlay
                // is not invented here (device-only to confirm).
                AnyView(Group {
                settingsRow(icon: "shield", title: "Privacy Policy", detail: .legal(.privacy))
                settingsRow(icon: "doc.text", title: "Terms of Service", detail: .legal(.terms))
                // Patch 59 (S-11): row renamed; the detail page
                // title (LegalView.Document.title) is unchanged —
                // its wording has no quoted reference value.
                settingsRow(icon: "heart", title: "Health Disclaimer", detail: .legal(.health))
                })

                // Patch 59 (S-13): both footer lines removed —
                // "All three documents are drafts." and the
                // version line. FLAGGED for one-word veto: if the
                // user wants either line back, restore it here.
            }
            // Patch 370: no extra top padding — the first row
            // sits `PlatonLayout.margin` below the chrome,
            // like the detail pages; rows below are separated
            // by the VStack's `PlatonLayout.gap` spacing.
            .padding(PlatonLayout.margin)
            // Bottom clearance for the floating tab bar (see the
            // file header): without it the last rows — Export and
            // Legal — scroll under the tab bar and cannot be fully
            // seen. Same token every other tab root uses.
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Patch 31 (UH-1): the pushed Settings root renders on the
        // glass field, like every other tab root / pushed page —
        // painted by the shared `.sheet-top` chrome (Patch 73,
        // SH-02).
        .platonSheetTopChrome(title: "Settings")
        // Patch 359: current weight updates from the trend
        // whenever Settings opens (covers weigh-in imports too).
        .onAppear { syncStoredWeightToTrend() }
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
    /// Patch 106 (F15): rows carry NO toggle — the switch
    /// inside the NavigationLink label stole taps. On/off
    /// lives inside each detail page. Every row is a plain
    /// chevron row now.
    private func settingsRow(
        icon: String,
        title: String,
        subtitle: String? = nil,
        showChevron: Bool? = nil,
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
                showChevron: showChevron ?? true
            ) {
                // Patch 106 (F15): no toggle here — on/off lives
                // inside the detail page. The trailing slot stays
                // (PlatonCardRow requires it) and renders empty.
                EmptyView()
            }
        }
        // Patch 73 (SH-11): the shared pressed wash (`.set-row:
        // active` surface-2, L1108–1113) — the only feedback
        // these plain NavigationLink rows had was none. The wash
        // replaces `.plain`; activation behaviour is unchanged.
        .buttonStyle(PlatonPressedWashStyle())
    }

    // MARK: - Appearance option rows (Patch 59, A-01–A-04)

    /// One `.theme-opt` row: surface fill + transparent border,
    /// radius 18, padding 14/16, min-height 56; selected rows
    /// take the glass-line border + surface-2 fill. The swatch
    /// and check circle are the caller's / reference values.
    private func themeOption<Swatch: View>(
        title: String,
        subtitle: String,
        isSelected: Bool,
        @ViewBuilder swatch: @escaping () -> Swatch,
        action: @escaping () -> Void
    ) -> some View {
        // Patch 206 (F236): shared picker option row with the
        // swatch as its badge; selected fill is surface-2, as
        // the theme rows rendered. Geometry is the shared
        // row's (padding gap, radiusMD, accent check).
        PlatonPickerOptionRow(
            label: title,
            description: subtitle,
            isSelected: isSelected,
            selectedFill: PlatonColor.surface2,
            action: action
        ) {
            swatch()
        }
        .background(isSelected ? Color.clear : PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
    }

    /// `.theme-swatch`: 46×46, radius 14, glass-line border. The
    /// gradient is a fixed preview (it does not follow the
    /// current theme). The inset top highlight (L1087–1089:
    /// white 0.22) renders as the 1pt top-edge line, as on
    /// `PlatonCard` (Patch 73, SH-10) — the old "no SwiftUI
    /// equivalent" admission is withdrawn.
    private func themeSwatch(_ gradient: LinearGradient) -> some View {
        gradient
            .frame(width: PlatonLayout.tileLarge, height: PlatonLayout.tileLarge)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                    .stroke(PlatonColor.glassLine, lineWidth: 1)
            )
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Color.white.opacity(0.22))
                    .frame(height: 1)
                    .padding(.horizontal, PlatonLayout.pillPadH)
            }
    }

    /// Patch 100 Delta 2: runs the one-time location request
    /// for sunrise/sunset. The provider prompts only while
    /// permission is undecided, never re-prompts a denial, and
    /// fetches one fresh fix when already authorized.
    private func requestSolarLocation() {
        solarLocationProvider.requestLocationOnce()
    }

    /// Patch 206 (F209): revoked location must stop driving
    /// the System theme. When authorization is denied or
    /// restricted, delete the stored coordinates so PlatonApp
    /// falls back to the true 7 AM–7 PM window the note
    /// promises. Runs on appear, on foreground return, and
    /// on authorization change — never prompts.
    private func clearStoredSolarLocationIfRevoked() {
        let status = solarLocationProvider.authorizationStatus
        guard status == .denied || status == .restricted else { return }
        UserDefaults.standard.removeObject(forKey: "platonSolarLatitude")
        UserDefaults.standard.removeObject(forKey: "platonSolarLongitude")
        UserDefaults.standard.set(false, forKey: "platonSolarLocationStored")
    }

    /// Patch 100 Delta 2: opens the app's page in iPhone
    /// Settings, where location can be allowed. Mirrors the
    /// Patch 100 (M38) notification-denied pattern in
    /// `DashboardView` (`openNotificationSettings`).
    private func openLocationSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// One `.theme-opt` check-in day row (Patch 67, V-71): surface
    /// fill + transparent border, radius 18, padding 14/16,
    /// min-height 56 (governing L2637); `.tn` full weekday name
    /// 700/16, −0.01em; `.td` muted 14/500, margin-top 1; the
    /// `.theme-check` volt circle (25×25, 2px surface-3 ring
    /// unselected; volt fill/border + volt-ink 12pt check when
    /// selected). Selected rows take the glass-line border +
    /// surface-2 fill (`.theme-opt.sel`, L1089) — NOT the
    /// `.pg-goal-opt.sel` link fill, which is a different rule.
    private func checkInDayRow(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        // Patch 206 (F236): shared picker option row, badge-less.
        PlatonPickerOptionRow(
            label: title,
            isSelected: isSelected,
            selectedFill: PlatonColor.surface2,
            action: action
        )
        .background(isSelected ? Color.clear : PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
    }

    // MARK: - Detail pages (pushes, not sheets)

    @ViewBuilder
    private func detailDestination(_ detail: SettingsDetail, profile: Profile) -> some View {
        switch detail {
        case .profile:
            // Pushed with isPushed: true, so ProfileSetupView
            // renders directly in this stack (no nested
            // NavigationStack, no nested sheet). Patch 371:
            // locked behind the top-right pencil.
            ProfileSetupView(profile: profile, isPushed: true)
        case .goal:
            // Patch 371: goal + pace + activity, its own section.
            ProfileSetupView(profile: profile, isPushed: true, goalOnly: true)
        case .export:
            // Owned by Worker E (ExportView): a pushed page, no
            // own NavigationStack (converted in Patch 24).
            ExportView()
        case .legal(let document):
            // Owned by Worker E (LegalView): a pushed page, no own
            // NavigationStack (converted in Patch 24).
            LegalView(document: document)
        case .cycleLog:
            // The `.sheet-top` chrome lives inside
            // `CycleTrackingView` (Patch 73, SH-02) — it is also
            // pushed bare from the Dashboard, so the chrome must
            // travel with the view, not the push site.
            CycleTrackingView()
        case .mesocycle:
            // MesocycleDetailView owns its own ScrollView + margin
            // + clearance + field background (Patch 31, UM-17), so
            // this branch pushes it bare. Patch 113: auto-save —
            // every control writes through, so there is no Done
            // and Back is a plain dismiss (Patch 35: the old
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
                    .padding(.bottom, PlatonLayout.margin)
            }
            .platonSheetTopChrome(title: detail.title)
        case .appearance, .dexa, .checkin, .preferences, .health, .cycle, .equipment, .calendar:
            // Patch 31 (SM-12): every SettingsDetail case is
            // enumerated explicitly — no `default:` arm. These six
            // save-on-change pages share the generic pushed chrome:
            // ScrollView + margin + clearance, with the field
            // background painted by `platonSheetTopChrome`.
            ScrollView {
                detailContent(detail, profile: profile)
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.margin)
            }
            .platonSheetTopChrome(title: detail.title)
        }
    }

    /// The pushed content for a detail page: card-wrapped controls
    /// only, no sheet, no NavigationStack, no title (the
    /// destination applies `.platonSheetTopChrome`, or the page
    /// owns its chrome, as Mesocycle/Nutrition/Cycle do).
    /// Save-on-change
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
            // unchanged: tapping a row writes appearanceRaw, the
            // same value the segmented picker wrote.
            // Patch 59 (A-01–A-07): `.theme-opt` rows (surface /
            // selected surface-2 + glass-line), 46×46 swatches
            // with the three reference gradients verbatim
            // (135deg Light/Dark, 90deg hard-stop System — fixed
            // preview colors, not theme-following), 25×25 check
            // circles, 8pt option spacing, `.set-sec` heading,
            // faint explainer. A-06 caveat: no Appearance-specific
            // heading value is quoted in the reference notes, so
            // the shared `.set-sec` rule is applied and flagged.
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                setSectionHeading("Appearance", isFirst: true)
                setNoteText("Liquid Glass, in two versions. Light and Dark pin one version; System follows sunrise and sunset where you live — light by day, dark at night.")
                VStack(spacing: PlatonLayout.gapRow) {
                    themeOption(
                        title: "Light",
                        subtitle: "Liquid Glass Light — always light",
                        isSelected: appearance == .light,
                        swatch: {
                            themeSwatch(LinearGradient(
                                stops: [
                                    .init(color: Color(red: 0.918, green: 0.961, blue: 1.0), location: 0),
                                    .init(color: Color(red: 0.663, green: 0.804, blue: 0.953), location: 0.48),
                                    .init(color: Color(red: 0.290, green: 0.639, blue: 0.910), location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                        }
                    ) {
                        appearanceRaw = PlatonAppearance.light.rawValue
                    }
                    themeOption(
                        title: "Dark",
                        subtitle: "Liquid Glass Dark — always dark",
                        isSelected: appearance == .dark,
                        swatch: {
                            themeSwatch(LinearGradient(
                                stops: [
                                    .init(color: Color(red: 0.290, green: 0.639, blue: 0.910), location: 0),
                                    .init(color: Color(red: 0.071, green: 0.188, blue: 0.345), location: 0.52),
                                    .init(color: Color(red: 0.027, green: 0.078, blue: 0.149), location: 1),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                        }
                    ) {
                        appearanceRaw = PlatonAppearance.dark.rawValue
                    }
                    themeOption(
                        title: "System (sunrise to sunset)",
                        subtitle: "Light from sunrise to sunset, dark at night",
                        isSelected: appearance == .system,
                        swatch: {
                            themeSwatch(LinearGradient(
                                stops: [
                                    .init(color: Color(red: 0.918, green: 0.961, blue: 1.0), location: 0),
                                    .init(color: Color(red: 0.663, green: 0.804, blue: 0.953), location: 0.495),
                                    .init(color: Color(red: 0.071, green: 0.188, blue: 0.345), location: 0.505),
                                    .init(color: Color(red: 0.027, green: 0.078, blue: 0.149), location: 1),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            ))
                        }
                    ) {
                        appearanceRaw = PlatonAppearance.system.rawValue
                        // Patch 100 Delta 2: selecting System is
                        // the one-time location trigger — the
                        // provider prompts only if undecided.
                        requestSolarLocation()
                    }
                }
                // Patch 100 Delta 2: location for sunrise/sunset.
                // Shown only while System is selected, so Light
                // and Dark users are never asked. The Update row
                // re-runs the one-time request (e.g. after a
                // move); a denial is never re-prompted — the
                // note below points to iPhone Settings instead.
                if appearance == .system {
                    VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                        // Patch 206 (F209): no silent no-op Update
                        // row while location is denied.
                        if solarLocationProvider.authorizationStatus != .denied
                            && solarLocationProvider.authorizationStatus != .restricted {
                        prowRow {
                            Button {
                                requestSolarLocation()
                            } label: {
                                HStack(spacing: PlatonLayout.gap) {
                                    Text("Update location for sunrise/sunset")
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                        .foregroundStyle(PlatonColor.text)
                                    Spacer()
                                    Image(systemName: "location.fill")
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                        .foregroundStyle(PlatonColor.accent)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Update location for sunrise and sunset")
                        }
                        }
                        if solarLocationProvider.authorizationStatus == .denied
                            || solarLocationProvider.authorizationStatus == .restricted {
                            setNoteText("Location is turned off for Platón, so System uses 7:00 AM to 7:00 PM. To use sunrise and sunset instead, allow location in iPhone Settings. Your location is only used on this device to work out sunrise and sunset.")
                            Button("Open iPhone Settings") { openLocationSettings() }
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .foregroundStyle(PlatonColor.accent)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .accessibilityLabel("Open iPhone Settings to allow location for Platón")
                        } else if solarLocationStored {
                            setNoteText("Location saved. System follows sunrise and sunset where you live.")
                        } else {
                            setNoteText("System asks for your location once, to work out sunrise and sunset. Your location stays on this device and is never sent anywhere.")
                        }
                    }
                }
            }
            .onAppear {
                // Patch 100 Delta 2: wire the one-shot fix into
                // on-device storage. The closure captures no view
                // value: coordinates go straight to UserDefaults
                // (the keys `PlatonApp`'s `@AppStorage` values
                // observe), and the status is refreshed in case
                // it changed in iPhone Settings.
                solarLocationProvider.onLocation = { coordinate in
                    UserDefaults.standard.set(coordinate.latitude, forKey: "platonSolarLatitude")
                    UserDefaults.standard.set(coordinate.longitude, forKey: "platonSolarLongitude")
                    UserDefaults.standard.set(true, forKey: "platonSolarLocationStored")
                }
                solarLocationProvider.refreshAuthorizationStatus()
                clearStoredSolarLocationIfRevoked()
            }
            .onChange(of: solarLocationProvider.authorizationStatus) { _, _ in
                clearStoredSolarLocationIfRevoked()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                // Patch 100 Delta 2: refresh the authorization
                // state on foreground return, so a change made
                // in iPhone Settings shows without reopening
                // this page. Read-only — never prompts.
                solarLocationProvider.refreshAuthorizationStatus()
                clearStoredSolarLocationIfRevoked()
            }
        case .dexa:
            DexaDetailContent(profile: profile)
        case .checkin:
            // Patch 67 (V-71): `.set-sec` heading + `.set-note`
            // explainer (verbatim, static HTML L4440–4441) +
            // seven `.theme-opt` rows from JS `renderCiDayList`
            // (L39006–39014): full weekday names, `.td` wordings
            // verbatim from the JS ("That's today — the task is
            // on your Dashboard now" for today, "Check-in
            // appears on {name}s" otherwise), `.theme-check`
            // volt circles, 8pt row gaps. The `.mesoPctRow`
            // buttons, day-only labels, and missing explainer
            // are gone. `checkInWeekday` is 1…7 with 1 = Sunday,
            // matching DOW_FULL order; today is the current
            // Calendar weekday (1 = Sunday).
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                setSectionHeading("Check-in day", isFirst: true)
                setNoteText("Once a week, a weekly check-in task appears on the Dashboard. It compares your weight trend with your goal's pace and suggests keeping, raising, or lowering your calories. The suggestion never changes your targets on its own.")
                VStack(spacing: PlatonLayout.gapRow) {
                    ForEach(1...7, id: \.self) { weekday in
                        let name = weekdayName(weekday)
                        checkInDayRow(
                            title: name,
                            isSelected: profile.checkInWeekday == weekday
                        ) {
                            profile.checkInWeekday = weekday
                            modelContext.platonSaveChecked()
                        }
                    }
                }
            }
        case .preferences:
            // Patch 67 (V-72): `.set-sec` "Units" + `.set-note`
            // explainer (verbatim, static HTML L4446–4447),
            // three `.pref-group`s with full option names
            // ("Pounds (lbs)" / "Kilograms (kg)",
            // "Inches (in)" / "Centimeters (cm)",
            // "Miles (mi)" / "Kilometers (km)"), then
            // `.set-sec` "Week" + the Week group. Patch 370:
            // uniform spacing — the outer stack's
            // `PlatonLayout.gap` separates heading, note, and
            // every group frame-to-frame, with no per-group
            // top padding; `.pg-l` labels sit `gapRow` above
            // their buttons (the inner VStack spacing).
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                setSectionHeading("Units", isFirst: true)
                setNoteText("Display only — your recorded numbers stay exactly as logged; only how they're shown changes, everywhere in the app.")
                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    Text("Weight")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                    mesoPctRow(
                        labels: ["Pounds (lbs)", "Kilograms (kg)"],
                        selectedIndex: profile.unitsWeight == .kilograms ? 1 : 0,
                        onSelect: { index in
                            profile.unitsWeight = index == 1 ? .kilograms : .pounds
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
                            profile.unitsLength = index == 1 ? .centimeters : .inches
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
                setSectionHeading("Week")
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
        case .calendar:
            // Patch 286: own struct (picker + export state).
            WorkoutCalendarDetailView(programs: programs)
        case .equipment:
            // Patch 285: own struct (checklist state is all
            // derived from the profile; every tap auto-saves).
            EquipmentProfileDetailView(profile: profile)
        case .health:
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        // Patch 59 (S-14): the shared
                        // `.meso-switch` style only — H-00: this
                        // page has no reference, so nothing else
                        // here is restyled (card, explainer, and
                        // status texts are unchanged).
                        Toggle(isOn: healthBinding(profile)) {
                            HStack {
                                Text("Health sync")
                                Spacer()
                            }
                        }
                        .platonMesoSwitch()
                        // Patch 275: toggle disabled while dormant
                        // — it cannot sync, so it must not look
                        // like a working switch.
                        // Patch 295: dormant blocks turning ON,
                        // never turning OFF — an imported /
                        // previously-on toggle was stuck on.
                        .disabled(HealthKitService.dormantReason != nil
                                  && !profile.healthSyncEnabled)
                        // Patch 265 (P1-18): honest dormant copy,
                        // sourced from the service gate itself so
                        // the words cannot drift from the code.
                        // The toggle records intent; nothing syncs
                        // until the paid-account switch (see
                        // HealthKitService.swift header).
                        Text(HealthKitService.dormantReason ?? "Apple Health sync reads steps, sleep, resting heart rate, and HRV, and can write your weigh-ins. Platón never writes steps back, so your step count cannot double up.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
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
            // Patch 67 (V-75): reference order (cycle panel
            // L4515–4524 + JS `renderCycleSettings` L39630+):
            // toggle row → opt-in note → (when on) editable
            // date row → optional note → Discreet toggle →
            // discreet note → status note. The date row is an
            // EDITABLE `.meso-date` input labeled "Last period
            // started": editing it replaces the most recent
            // logged start (JS change handler L39695–39703),
            // it does not stack a second start. With no start
            // logged the system picker cannot render empty, so
            // the empty state is a `.meso-date`-styled "No date
            // set" button that logs today (the DEXA empty-box
            // pattern) — FLAGGED. The "Open cycle tracking"
            // link has NO reference counterpart but is KEPT:
            // with Discreet on and periods logged, the
            // Dashboard pill and first-log card are both
            // hidden, so without it there is no on-screen path
            // to cycle tracking at all — removal risks
            // behavior. FLAGGED for a parent call.
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                mesoToggleRow(label: "Cycle tracking", isOn: cycleEnabledBinding(profile))
                setNoteText("Opt-in, and separate from everything else in your profile. When it's on, you can log a period start from the daily weigh-in, and your Dashboard shows your current cycle phase with guidance for that phase.")
                if profile.cycleTrackingEnabled {
                    prowRow {
                        PlatonLabeledRow(label: "Last period started") {
                            if let latestStart = cycleStates.first?.periodStarts.max() {
                                // Patch 206 (W5-18): no future
                                // dates, none before the previous
                                // logged start.
                                PlatonDateField(date: cycleDateBinding(latestStart: latestStart), range: cycleDateRange(latestStart: latestStart))
                            } else {
                                Button {
                                    logCycleStartToday()
                                } label: {
                                    mesoDateField("No date set")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Log a period starting today")
                            }
                        }
                    }
                    setNoteText("Optional — the date your most recent period began. You can change it any time, or log a new period from the daily weigh-in instead.")
                    mesoToggleRow(label: "Discreet mode", isOn: cycleDiscreetBinding(profile))
                    setNoteText("Discreet mode hides the cycle phase from your Dashboard. Tracking and logging keep working exactly the same.")
                    if profile.cycleDiscreetMode,
                       let starts = cycleStates.first?.periodStarts, !starts.isEmpty {
                        Divider()
                        NavigationLink {
                            CycleTrackingView()
                        } label: {
                            Text("Open cycle tracking")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .foregroundStyle(PlatonColor.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open cycle tracking")
                    }
                }
                setNoteText(cycleStatusNote(profile))
            }
        case .profile, .goal, .export, .legal, .cycleLog, .peloton, .mesocycle, .nutrition:
            // Handled by their own detailDestination branches
            // (.mesocycle renders the shared detail view there;
            // this arm only keeps this switch exhaustive).
            EmptyView()
        }
    }

    // MARK: - Summaries

    /// Patch 59 (S-09): the Profile row subtitle — the first
    /// name first when set, then the existing summary. No name
    /// and no sex/age stored reads "Not set up yet", as before.
    private func profileRowSubtitle(_ profile: Profile) -> String {
        let summary = profileSummary(profile)
        if profile.firstName.isEmpty {
            return (profile.sex == nil && profile.ageYears == nil) ? "Not set up yet" : summary
        }
        return summary.isEmpty ? profile.firstName : "\(profile.firstName) · \(summary)"
    }

    private func profileSummary(_ profile: Profile) -> String {
        var parts: [String] = []
        if let sex = profile.sex { parts.append(sex == .female ? "Female" : "Male") }
        if let age = profile.effectiveAgeYears { parts.append("\(age) year\(age == 1 ? "" : "s")") }
        // Display only: stored values stay in inches/pounds.
        if let height = profile.heightInches {
            if profile.unitsLength == .centimeters {
                parts.append("\(inchesToCm(height).cleanNumber) cm")
            } else {
                // Patch 342: 6'1", not 73 in.
                parts.append(formatHeightFeetInches(totalInches: height))
            }
        }
        if let weight = displayTrendWeight {
            // Patch 359: one decimal, matching the profile page —
            // the trend moves in tenths.
            if profile.unitsWeight == .kilograms {
                parts.append("\(String(format: "%.1f", lbsToKg(weight))) kg")
            } else {
                parts.append("\(String(format: "%.1f", weight)) lbs")
            }
        }
        return parts.joined(separator: " · ")
    }

    /// Patch 371: Your goal row subtitle — goal, pace when it
    /// has one, and activity level.
    private func goalSummary(_ profile: Profile) -> String {
        var parts = [profile.goal.label]
        if profile.goal != .maintain, profile.paceLbsPerWeek > 0 {
            let pace = profile.unitsWeight == .kilograms
                ? "\(lbsToKg(profile.paceLbsPerWeek).cleanNumber) kg/week"
                : "\(profile.paceLbsPerWeek.cleanNumber) lbs/week"
            parts.append(pace)
        }
        parts.append(profile.activityLevel.label)
        // Patch 374: disclose a live custom target here too.
        if let custom = profile.customCalorieCenter, custom.isFinite,
           (800...8000).contains(custom) {
            parts.append("Custom \(cappedInt(custom)) Cal")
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

    /// Patch 285: Equipment & injuries row subtitle — the
    /// profile state in one line, honest when unset.
    private var calendarSummary: String {
        guard let active = programs.first(where: { $0.isActive }) else {
            return "No active program"
        }
        return "Add \(active.name) to your calendar"
    }

    private func equipmentSummary(_ profile: Profile) -> String {
        let tags = equipmentProfileTags(fromRaw: profile.equipmentProfileTags)
        let injuries = injuryParts(fromRaw: profile.injuryAreasRaw)
        var parts: [String] = []
        if let tags {
            if tags.isEmpty {
                parts.append("Bodyweight only")
            } else if tags.count == 1 {
                parts.append("1 equipment item")
            } else {
                parts.append("\(tags.count) equipment items")
            }
        }
        if !injuries.isEmpty {
            let labels = injuryAreaOptions
                .filter { injuries.contains($0.part) }.map(\.label)
            parts.append(labels.joined(separator: ", "))
        }
        return parts.isEmpty
            ? "Not set up — swaps ignore equipment"
            : parts.joined(separator: " · ")
    }

    private func nutritionSummary(_ profile: Profile) -> String {
        if let custom = profile.customCalorieCenter,
           profile.customProteinTop != nil,
           profile.customCarbsTop != nil,
           profile.customFatTop != nil {
            return "Overridden · \(cappedInt(custom)) Cal"
        }
        if PlatonTargets.calorieCenter(profile: profile, weightLbs: calculationWeight) != nil {
            return "Recommended from your profile"
        }
        // Profile inputs complete but too little weigh-in data for
        // the rolling-median weight: say so, instead of sending
        // the user back to a profile that is already complete.
        if profile.sex != nil, profile.ageYears != nil, profile.heightInches != nil {
            return "Log your weight for a few days for a recommendation"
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
        if HealthKitService.dormantReason != nil {
            return "On, but not connected in this build — open to turn off"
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
        // Patch 206 (W5-20d): honest connection state from the
        // Keychain, not the stored email alone.
        switch PelotonKeychain.tokenPresence {
        case .present:
            if let email = profile.pelotonAccountEmail, !email.isEmpty {
                return "On · \(email)"
            }
            return "On · Connected"
        case .absent:
            return "On — not connected yet"
        case .unreadable:
            return "On — sign-in could not be read"
        }
    }

    /// Cycle panel status note (JS `renderCycleSettings`,
    /// L39651–39654, verbatim): the on-state wording, with the
    /// Discreet suffix when Discreet mode is on; the off-state
    /// wording with its second sentence restored.
    private func cycleStatusNote(_ profile: Profile) -> String {
        guard profile.cycleTrackingEnabled else {
            return "Turn cycle tracking on to log periods and see phase guidance. It stays off unless you choose it."
        }
        return "Log a new period any time from the daily weigh-in. Your phase shows on the Dashboard"
            + (profile.cycleDiscreetMode ? " — hidden right now by Discreet mode." : ".")
    }

    /// Editing the cycle date corrects the most recent logged
    /// start rather than stacking a second one beside it (JS
    /// change handler L39695–39703): the old most-recent day
    /// is removed and the picked day is logged in its place.
    /// Patch 206 (W5-18): picker bounds for editing the
    /// latest start — previous start (or distant past) to today.
    private func cycleDateRange(latestStart: Date) -> ClosedRange<Date> {
        let sorted = (cycleStates.first?.periodStarts ?? []).sorted()
        let previous = sorted.dropLast().last?.dayStart ?? Date.distantPast
        return previous...Date()
    }

    private func replaceLatestCycleStart(with newDate: Date) {
        guard let state = cycleStates.first else { return }
        var starts = state.periodStarts
        guard let latest = starts.max() else { return }
        let day = newDate.dayStart
        // Patch 206 (W5-18): reject future / pre-previous edits
        // even if a picker bound is bypassed.
        let previous = starts.sorted().dropLast().last?.dayStart
        guard day <= Date().dayStart,
              previous.map({ day > $0 }) ?? true else { return }
        starts.removeAll { $0.isSameDay(as: latest) }
        if !starts.contains(where: { $0.isSameDay(as: day) }) {
            starts.append(day)
        }
        state.periodStarts = starts
        if starts.count < 2 { state.averageCycleLengthDays = nil }
        modelContext.platonSaveChecked()
    }

    /// Logs a period starting today, creating the CycleState
    /// when none exists yet (the CycleViews log-sheet pattern).
    /// Used only by the cycle date row's empty state, where no
    /// start is logged and the system picker cannot render
    /// empty.
    private func logCycleStartToday() {
        let state: CycleState
        if let existing = cycleStates.first {
            state = existing
        } else {
            state = CycleState()
            modelContext.insert(state)
        }
        var starts = state.periodStarts
        let today = Date().dayStart
        if !starts.contains(where: { $0.isSameDay(as: today) }) {
            starts.append(today)
        }
        state.periodStarts = starts
        modelContext.platonSaveChecked()
    }

    private func dexaDateText(_ profile: Profile) -> String {
        guard let date = profile.dexaDate else { return "No date set" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Settings DEXA row subtitle: no "Countdown to No date set",
    /// and a past date reads as passed (matching the Dashboard
    /// tile), never as a countdown. Patch 319: today/tomorrow
    /// read as words, matching the Dashboard tile.
    private func dexaSubtitle(_ profile: Profile) -> String {
        guard let date = profile.dexaDate else {
            return "On — no date set yet"
        }
        let days = daysUntil(from: Date(), to: date)
        if days < 0 {
            return "DEXA date passed — set a new date"
        }
        if days == 0 {
            return "DEXA today — \(dexaDateText(profile))"
        }
        if days == 1 {
            return "DEXA tomorrow — \(dexaDateText(profile))"
        }
        return "Countdown to \(dexaDateText(profile))"
    }

    private func weekdayName(_ weekday: Int) -> String {
        let symbols = Calendar.current.weekdaySymbols
        guard weekday >= 1, weekday <= symbols.count else { return "Sunday" }
        return symbols[weekday - 1]
    }
}

// MARK: - Patch 59 shared Settings patterns (file scope)
//
// `.set-sec` / `.set-note` / `.prow` / `.meso-pct` /
// `.meso-toggle-row` from the v.126 reference (§9.2 + §3.1/§3.4).
// These are the reference's per-page patterns, composed here from
// the Phase 1 shared tokens/components — they are NOT duplicates
// of a shared fix: Phase 1 built no `.meso-pct`, `.set-sec`,
// `.set-note`, or `.prow` component. Shared components themselves
// are consumed, never redefined, in this file.

/// `.set-sec` heading: display 16/700, −0.015em (−0.24pt at
/// 16pt), margin 26px above / 4px below (L1081). The margins are
/// stack arithmetic in the 12pt stacks that hold every call
/// site: 14pt top padding (12 + 14 = 26 above) and −8pt bottom
/// padding (12 − 8 = 4 below). First headings — the first
/// element of a pushed page, where the 20pt page margin replaces
/// the 12pt stack gap — pass `isFirst: true` for 26pt top
/// padding (20 + 26 = 46, the sheet-in padding + section
/// margin; Patch 73, SH-04).
/// The Legal heading in the root list is NOT this function:
/// its heading→first-row gap is 16pt (V-91), not 4pt.
/// DEXA detail content (Patch 79, D-22): the exact content the
/// Settings DEXA row opens, extracted verbatim from
/// `detailContent(.dexa)` (Patch 41 reference pattern, Patch 59
/// D-01–D-05, Patch 67 E-3 — no wording, gating, or save behavior
/// changed) so the Dashboard DEXA tile can open the same detail.
/// Uses the file-scope row helpers (`mesoToggleRow`, `prowRow`,
/// `setNoteText`) and its own `modelContext` environment, exactly
/// as the inline arm did.
/// Patch 328: DEXA body-comp trend split into two graphs.
/// Lean (~125 lb) and fat (~15 lb) on one shared axis flattened
/// both series and the area fill drew a phantom curve between
/// them, so each series now gets its own card and its own scale,
/// straight segments between scans (a curve would invent the
/// months between), a dot per scan, and the latest value plus
/// change since the first scan in the header. Renders nothing
/// below two scans; a series with fewer than two points is
/// skipped; nil markers are never plotted as zero.
private struct DexaTrendChartView: View {
    var results: [DEXAResult]
    var isMetric: Bool

    private func display(_ lbs: Double) -> Double {
        isMetric ? lbsToKg(lbs) : lbs
    }
    private var unit: String { isMetric ? "kg" : "lbs" }

    var body: some View {
        // Snapshot once per pass, oldest first for the graphs.
        // (Past results below stay newest first — separate query.)
        let scans = results.sorted { $0.date < $1.date }
        let lean = scans.compactMap { scan in
            scan.leanMassLbs.map { (date: scan.date, value: display($0)) }
        }
        let fat = scans.compactMap { scan in
            scan.fatMassLbs.map { (date: scan.date, value: display($0)) }
        }
        if scans.count >= 2, lean.count >= 2 || fat.count >= 2 {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                if lean.count >= 2 {
                    DexaSeriesChartView(
                        title: "Lean mass",
                        points: lean,
                        color: PlatonColor.voltMuted,
                        unit: unit
                    )
                }
                if fat.count >= 2 {
                    DexaSeriesChartView(
                        title: "Fat mass",
                        points: fat,
                        color: PlatonColor.amber,
                        unit: unit
                    )
                }
            }
        }
    }
}

/// Patch 328: one DEXA series on its own scale. Header carries
/// the latest value and the change since the first scan, so the
/// graph reads at a glance without scrubbing.
private struct DexaSeriesChartView: View {
    var title: String
    var points: [(date: Date, value: Double)]
    var color: Color
    var unit: String

    @State private var selectedDate: Date?

    var body: some View {
        let values = points.map(\.value)
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let pad = max((high - low) * 0.25, 1)
        let domain = max(0, low - pad)...(high + pad)
        let first = points.first
        let latest = points.last
        let scrubPoint = selectedDate.flatMap { date in
            points.min(by: {
                abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
            })
        }
        PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(PlatonType.trackingSection)
                    Spacer()
                    if let latest {
                        Text("\(latest.value.cleanNumber) \(unit)")
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .foregroundStyle(color)
                    }
                }
                if let first, let latest {
                    let change = latest.value - first.value
                    Text("\(change > 0 ? "+" : "")\(change.cleanNumber) \(unit) since \(first.date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
                ZStack(alignment: .topTrailing) {
                    Chart {
                        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                            AreaMark(
                                x: .value("Scan", point.date),
                                yStart: .value("Base", domain.lowerBound),
                                yEnd: .value(title, point.value)
                            )
                            .interpolationMethod(.linear)
                            .foregroundStyle(PlatonChartStyle.areaGradient(color))
                            LineMark(
                                x: .value("Scan", point.date),
                                y: .value(title, point.value)
                            )
                            .interpolationMethod(.linear)
                            .lineStyle(StrokeStyle(lineWidth: PlatonChartStyle.primaryLineWidth))
                            .foregroundStyle(color)
                            PointMark(
                                x: .value("Scan", point.date),
                                y: .value(title, point.value)
                            )
                            .symbolSize(PlatonChartStyle.endpointDotSize)
                            .foregroundStyle(color)
                        }
                        if let scrubPoint {
                            RuleMark(x: .value("Selected scan", scrubPoint.date))
                                .foregroundStyle(PlatonColor.muted)
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [6, 4]))
                        }
                    }
                    .frame(height: 132)
                    .chartYScale(domain: domain)
                    .platonChartYAxis(format: { $0.cleanNumber })
                    .platonChartMonthAxis()
                    .chartXSelection(value: $selectedDate)

                    if let scrubPoint {
                        PlatonChartCallout(
                            title: scrubPoint.date.formatted(date: .abbreviated, time: .omitted),
                            detail: nil,
                            rows: [
                                PlatonChartCalloutRow(
                                    color: color,
                                    label: title,
                                    value: "\(scrubPoint.value.cleanNumber) \(unit)"
                                )
                            ]
                        )
                    }
                }
            }
        }
    }
}

private struct DexaDetailContent: View {
    @Environment(\.modelContext) private var modelContext
    let profile: Profile
    // Patch 100: past DEXA results, newest first. No results are
    // pre-seeded here beyond the one-time seed in
    // `seedDexaResultsIfNeeded()` (guarded by
    // `platon.dexaSeededV1`): an empty store with the flag set
    // stays empty, so deleting every result is permanent.
    @Query(sort: \DEXAResult.date, order: .reverse) private var dexaResults: [DEXAResult]
    @AppStorage("platon.dexaSeededV1") private var dexaSeeded = false
    @State private var showDexaDatePicker = false
    // Patch 100 (calendar Done-stick fix): the picker edits this
    // draft only — nothing writes to the profile until Done.
    // `dexaDatePickerDidPick` stays false until the user taps a
    // calendar date, so opening the picker with no date set and
    // hitting Done cannot silently save today (Patch 93.4).
    @State private var draftDexaDate = Date()
    @State private var dexaDatePickerDidPick = false
    @State private var showDexaResultEntry = false
    // Patch 100.1: ObjectIdentifier, not persistentIdentifier —
    // the compiler rejects direct persistentIdentifier member access
    // on DEXAResult in this file (100 build log), and expansion is
    // transient UI state only, so object identity is enough.
    @State private var expandedResultID: ObjectIdentifier?
    @State private var editTarget: DEXAResult?
    @State private var deleteTarget: DEXAResult?
    @State private var showDeleteConfirm = false
    // Patch 327: DEXA PDF upload. The picker is UIKit (the
    // Patch 304 lesson: SwiftUI's fileImporter on a pushed page
    // unwinds the stack); the coordinator is retained here for
    // the picker's lifetime. A successful read opens the entry
    // form prefilled as a preview — nothing saves until the
    // numbers are checked there and Save is tapped.
    @State private var pdfPickerCoordinator: DexaPDFPickerCoordinator?
    @State private var isReadingDexaPDF = false
    @State private var pdfPrefill: DexaPDFParseResult?
    @State private var pdfErrorText: String?

    /// Patch 206 (F147): hoisted typed bindings.
    private var dexaEnabledBinding: Binding<Bool> {
        Binding(
            get: { profile.dexaEnabled },
            set: { profile.dexaEnabled = $0; modelContext.platonSaveChecked() }
        )
    }

    private var draftDexaDateBinding: Binding<Date> {
        Binding(
            get: { draftDexaDate },
            set: { draftDexaDate = $0; dexaDatePickerDidPick = true }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            mesoToggleRow(label: "DEXA countdown", isOn: dexaEnabledBinding)
            if profile.dexaEnabled {
                prowRow {
                    PlatonLabeledRow(label: "Next DEXA date") {
                        if profile.dexaDate != nil {
                            // Patch 82 (DEXA picker regression,
                            // user report Dec 1, 2026): the Patch
                            // 81 overlay picker stopped receiving
                            // taps, so the date could no longer be
                            // changed. The hide-the-system-label
                            // approach is abandoned: the date is
                            // now a plain Button showing the same
                            // stable abbreviated text, opening a
                            // picker sheet that mirrors the
                            // weigh-in reminder time sheet. No
                            // system label is rendered anywhere,
                            // so there is nothing to flash or
                            // shift. Patch 100 changed the save
                            // to a draft committed by Done — see
                            // `dexaDatePickerSheet`.
                            Button {
                                openDexaDatePicker()
                            } label: {
                                mesoDateField((profile.dexaDate ?? Date()).formatted(date: .abbreviated, time: .omitted))
                            }
                            .buttonStyle(.plain)
                        } else {
                            // Patch 93.4: the empty box opens the
                            // picker WITHOUT committing — the old
                            // tap silently saved today as the DEXA
                            // date, and backing out could not undo
                            // it. The box now reads "Set date" so
                            // the tap target is not a blank mystery;
                            // the picker only writes when a date is
                            // tapped on its calendar (Patch 100:
                            // a draft, committed by Done only if
                            // a date was picked), and opening it
                            // alone never saves.
                            Button {
                                openDexaDatePicker()
                            } label: {
                                // `.meso-date`-styled empty field:
                                // surface-2 fill, line border,
                                // radius 10. The 148×36 footprint
                                // is the old box's, kept so the tap
                                // target and layout do not move; no
                                // date text is invented.
                                RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                                    .fill(PlatonColor.surface2)
                                    .frame(width: 148, height: PlatonLayout.hitTarget)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                                            .stroke(PlatonColor.line, lineWidth: 1)
                                    )
                                    .overlay(
                                        Text("Set date")
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                            .foregroundStyle(PlatonColor.muted)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Pick a DEXA date")
                        }
                    }
                }
                if let dexaDate = profile.dexaDate, daysUntil(from: Date(), to: dexaDate) < 0 {
                    Text("This DEXA date has passed. Set a new date — the Dashboard shows 'DEXA date passed' until you do.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.danger)
                } else if profile.dexaDate == nil {
                    setNoteText("Pick the date of your next DEXA and the countdown appears on the Dashboard.")
                }
            }
            if !profile.dexaEnabled {
                setNoteText("Turn the countdown on to set your next DEXA date. It will appear beside your streak on the Dashboard.")
            }
            // Patch 100: past results live alongside the countdown,
            // not instead of it, and stay visible whether the
            // countdown toggle is on or off — the history is its
            // own series, separate from weigh-ins and tape.
            // No editing affordance: the approved mockup shows
            // none, so editing is an open follow-up (a wrong
            // entry is deleted and re-logged).
            // Patch 262 (charts rec 8): lean/fat mini-trend
            // across scans when at least two exist; a single
            // scan stays a card (no chart).
            DexaTrendChartView(results: dexaResults, isMetric: profile.unitsWeight == .kilograms)
            setSectionHeading("Past results")
            if dexaResults.isEmpty {
                PlatonEmptyState(message: "No past results logged yet.", systemImage: "calendar")
            } else {
                VStack(spacing: PlatonLayout.gapRow) {
                    // Patch 328: most recent scan on top,
                    // descending — explicit here as well as in
                    // the reverse-sorted query above.
                    ForEach(dexaResults.sorted { $0.date > $1.date }) { result in
                        dexaResultRow(result)
                    }
                }
            }
            Button("+ Log a past result") { showDexaResultEntry = true }
                .font(.system(size: PlatonType.body, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(PlatonGradient.primaryButton)
                .foregroundStyle(PlatonColor.buttonInk)
                .clipShape(Capsule())
                .contentShape(Capsule())
                // Patch 106.7 (F45): same content-shape fix as
                // the calendar Done button below — identical
                // structure, same text-only hit-area risk.
            // Patch 327: upload the report PDF instead of
            // typing it. The app reads the numbers on-device
            // and opens the same entry form prefilled, so every
            // value is checked before anything saves.
            Button(isReadingDexaPDF ? "Reading PDF…" : "Upload DEXA PDF") {
                presentDexaPDFPicker()
            }
            .font(.system(size: PlatonType.body, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(PlatonColor.surface2)
            .foregroundStyle(PlatonColor.accent)
            .clipShape(Capsule())
            .contentShape(Capsule())
            .disabled(isReadingDexaPDF)
            .opacity(isReadingDexaPDF ? PlatonOpacity.disabled : 1)
        }
        .sheet(isPresented: $showDexaDatePicker) {
            dexaDatePickerSheet
        }
        .platonInstantTransition(value: showDexaDatePicker) // Patch 324
        .sheet(isPresented: $showDexaResultEntry) {
            DexaResultEntryView()
        }
        .platonInstantTransition(value: showDexaResultEntry) // Patch 324
        .sheet(item: $editTarget) { result in
            DexaResultEntryView(editing: result)
        }
        .platonInstantTransition(value: editTarget?.persistentModelID) // Patch 332: item identity
        // Patch 327: the PDF preview is the entry form itself,
        // prefilled — check, fix, then Save (or Cancel and
        // nothing is stored).
        .sheet(item: $pdfPrefill) { prefill in
            DexaResultEntryView(prefill: prefill)
        }
        .platonInstantTransition(value: pdfPrefill?.id) // Patch 332: item identity
        .overlay {
            if let pdfErrorText {
                PlatonPopDialog(title: "Couldn't read that PDF", onClose: { self.pdfErrorText = nil }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(pdfErrorText)
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(PlatonType.body * 0.55)
                            .padding(.top, 8)
                        Button("OK") { self.pdfErrorText = nil }
                            .platonPopStart()
                            .padding(.top, 11)
                    }
                }
            }
        }
        .confirmationDialog(
            "Delete this DEXA result?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let target = deleteTarget {
                    modelContext.delete(target)
                    modelContext.platonSaveChecked()
                    expandedResultID = nil
                }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("This cannot be undone. Log the scan again to restore it.")
        }
        .onAppear { seedDexaResultsIfNeeded() }
    }

    /// Date picker sheet (Patch 82; title removed in Patch 83 —
    /// the calendar + Done make the purpose obvious, per the user):
    /// picker + full-width Done capsule.
    /// Patch 100 (calendar Done-stick fix, M46): the picker used
    /// to write through to the profile on every calendar tap —
    /// each tap saved, re-rendered the sheet host, and raced the
    /// dismissal, so Done had to be hit several times before the
    /// date stuck. The picker now edits a local draft only, and
    /// ONE tap on Done saves the picked date AND dismisses,
    /// atomically. Done without picking a date saves nothing,
    /// preserving the Patch 93.4 no-silent-today rule.
    /// Patch 326.1 (user, Dec 19, 2026): fraction(0.85)
    /// detent, not `.medium` — the graphical calendar plus
    /// Clear/Cancel/Done is far taller than half the screen,
    /// so at `.medium` the stack overflowed both ends: the
    /// month header clipped under the drag indicator and
    /// the buttons crammed against the bottom edge
    /// ("looks crammed"). Top padding clears the drag
    /// indicator; the trailing Spacer anchors the group to
    /// the top instead of floating it centred in the
    /// taller sheet.
    private var dexaDatePickerSheet: some View {
        VStack(spacing: PlatonLayout.gap) {
            DatePicker("", selection: draftDexaDateBinding, displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            // Patch 206 (W5-22): a set date can be cleared.
            if profile.dexaDate != nil {
                Button("Clear date") {
                    profile.dexaDate = nil
                    modelContext.platonSaveChecked()
                    showDexaDatePicker = false
                }
                .platonSecondary()
            }
            // Patch 264: explicit Cancel — once a date was
            // picked, swipe-dismiss is disabled below, so Done
            // (commit) and Clear were the only exits and a
            // stray tap forced one of them. Cancel discards
            // the draft pick; the stored date is untouched.
            Button("Cancel") {
                dexaDatePickerDidPick = false
                showDexaDatePicker = false
            }
            .platonSecondary()
            Button("Done") { commitDexaDatePicker() }
                .font(.system(size: PlatonType.body, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(PlatonGradient.primaryButton)
                .foregroundStyle(PlatonColor.buttonInk)
                .clipShape(Capsule())
                .contentShape(Capsule())
                // Patch 106.7 (F45): the whole capsule is the hit
                // area — without an explicit content shape only
                // the "Done" text responded to taps.
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PlatonLayout.margin)
        .padding(.top, PlatonLayout.dialogPad)
        .padding(.bottom, PlatonLayout.margin)
        .presentationDetents([.fraction(0.85)])
        .presentationDragIndicator(.visible)
        // Patch 206 (W5-22): a picked-but-uncommitted date is
        // not silently discarded by swipe; Done/Clear commit.
        .interactiveDismissDisabled(dexaDatePickerDidPick)
    }

    /// Patch 100: seed the draft from the stored date (or today
    /// as a display-only starting point, never saved until Done)
    /// and open the picker.
    private func openDexaDatePicker() {
        draftDexaDate = profile.dexaDate ?? Date()
        dexaDatePickerDidPick = false
        showDexaDatePicker = true
    }

    /// Patch 100: one Done tap commits the picked date and
    /// dismisses. When no date was picked and none was set,
    /// nothing is saved.
    private func commitDexaDatePicker() {
        if dexaDatePickerDidPick {
            profile.dexaDate = draftDexaDate
            modelContext.platonSaveChecked()
        }
        showDexaDatePicker = false
    }

    // MARK: - Patch 327: DEXA PDF upload

    /// Presents the PDF picker from UIKit, the Patch 304
    /// pattern: `asCopy: false` hands back the original file
    /// (security-scoped), so an undownloaded iCloud report can
    /// be materialized before reading instead of arriving as
    /// a placeholder. UIKit owns presentation and dismissal;
    /// the delegate waits for the dismissal to finish before
    /// any state work (Patch 304.1).
    @MainActor
    private func presentDexaPDFPicker() {
        guard !isReadingDexaPDF else { return }
        guard let presenter = Self.dexaTopViewController() else {
            pdfErrorText = "The file picker could not be opened. Try again, or log the result by hand."
            return
        }
        let coordinator = DexaPDFPickerCoordinator(
            onPick: { url in
                Task { @MainActor in
                    self.pdfPickerCoordinator = nil
                    await self.readDexaPDF(url)
                }
            },
            onCancel: {
                Task { @MainActor in
                    self.pdfPickerCoordinator = nil
                }
            }
        )
        pdfPickerCoordinator = coordinator
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.pdf], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = coordinator
        presenter.present(picker, animated: true, completion: nil)
    }

    /// Reads the picked PDF (materializing an undownloaded
    /// iCloud file first, Patch 304.6) and parses it
    /// on-device. A read that finds no numbers says so
    /// plainly and stores nothing; a successful read opens
    /// the entry form prefilled as the preview.
    @MainActor
    private func readDexaPDF(_ url: URL) async {
        isReadingDexaPDF = true
        defer { isReadingDexaPDF = false }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = await Self.readPickedPDFData(url)
        guard let data, !data.isEmpty else {
            pdfErrorText = "That file could not be read. If it lives in iCloud, tap its cloud icon in Files to download it first, then choose it again — or log the result by hand."
            return
        }
        let parsed = await DexaPDFParser.parse(
            data: data, sourceName: url.lastPathComponent)
        guard parsed.foundCount > 0 else {
            pdfErrorText = "No DEXA numbers were found in \(url.lastPathComponent). Nothing was saved — check that this is the scan report PDF, or log the result by hand."
            return
        }
        pdfPrefill = parsed
    }

    /// Patch 304.6's materialize-then-read, for one PDF:
    /// start the ubiquitous download, then re-read until the
    /// bytes match the reported size (or the download reports
    /// current), up to ~20 seconds. A local file reads once.
    private static func readPickedPDFData(_ url: URL) async -> Data? {
        let values = try? url.resourceValues(forKeys: [
            .isUbiquitousItemKey, .fileSizeKey,
            .ubiquitousItemDownloadingStatusKey,
        ])
        let isUbiquitous = values?.isUbiquitousItem ?? false
        let expectedBytes = values?.fileSize ?? 0
        if isUbiquitous {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        }
        var best: Data?
        for attempt in 0..<21 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                if isUbiquitous {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                }
            }
            var candidates: [Data] = []
            if let plain = try? Data(contentsOf: url), !plain.isEmpty {
                candidates.append(plain)
            }
            var coordinatedData: Data?
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(
                readingItemAt: url, options: [], error: &coordinationError
            ) { readURL in
                coordinatedData = try? Data(contentsOf: readURL)
            }
            if coordinationError == nil, let coordinatedData,
               !coordinatedData.isEmpty,
               !candidates.contains(coordinatedData) {
                candidates.append(coordinatedData)
            }
            for data in candidates where best == nil || data.count > best!.count {
                best = data
            }
            let status = (try? url.resourceValues(
                forKeys: [.ubiquitousItemDownloadingStatusKey]
            ))?.ubiquitousItemDownloadingStatus
            let isDownloaded = !isUbiquitous
                || status == .current || status == .downloaded
            if let best, isDownloaded,
               (expectedBytes > 0 && best.count >= expectedBytes)
                || (expectedBytes == 0 && attempt >= 1)
                || (isDownloaded && attempt >= 2) {
                return best
            }
            if !isUbiquitous, attempt >= 2 { break }
        }
        return best
    }

    /// The visible view controller to present from (Patch 304
    /// pattern, mirrored from ExportView).
    @MainActor
    private static func dexaTopViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) else { return nil }
        var top = window.rootViewController
        while let current = top {
            if let presented = current.presentedViewController {
                top = presented
            } else if let navigation = current as? UINavigationController,
                      let visible = navigation.visibleViewController {
                top = visible
            } else if let tab = current as? UITabBarController,
                      let selected = tab.selectedViewController {
                top = selected
            } else if let child = current.children.last(where: {
                $0.view.window != nil && !$0.view.isHidden && $0.view.alpha > 0.01
            }) {
                top = child
            } else {
                break
            }
        }
        return top
    }

    // MARK: - Patch 100: past DEXA results

    /// One-time seed of the two scans already on record (June 27
    /// and Sept 26, 2026, transcribed from the DexaFit report in
    /// files/dexa-markers-2026-12-06.md — stored as reported,
    /// never computed). Runs only when the store is empty AND
    /// `platon.dexaSeededV1` is unset; the flag is set only
    /// after a successful save, so if the user later deletes
    /// both scans they never reappear. Sept 26 keeps ONLY its
    /// four recorded values — regional, indices, and bone
    /// values were never recorded for it and stay nil.
    private func seedDexaResultsIfNeeded() {
        // Patch 206 (F161) VETO-FLAG: these are Michael's own
        // scans. Fresh installs must never seed them. The seed
        // now runs ONLY for a store that predates this gate
        // (profile created before Dec 13, 2026 — the personal
        // build's existing install, whose records/flag are
        // untouched either way). Any install created on/after
        // the cutoff starts with an empty DEXA history and
        // logs/imports its own scans. Nothing existing is
        // deleted or orphaned by this gate.
        let seedGateCutoff = Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2026, month: 12, day: 13)) ?? Date()
        guard !dexaSeeded, dexaResults.isEmpty,
              profile.createdAt < seedGateCutoff else { return }
        let june = DEXAResult(date: dexaSeedDate(year: 2026, month: 6, day: 27), weightLbs: 160.5)
        june.bodyFatPct = 20.8
        june.fatMassLbs = 33.3
        june.leanMassLbs = 119.6
        june.visceralFatLbs = 0.68
        june.armsFatPct = 16.9
        june.armsFatLbs = 3.70
        june.armsFatLeftLbs = 1.9
        june.armsFatRightLbs = 1.8
        june.armsLeanPct = 78.5
        june.armsLeanLbs = 17.2
        june.armsLeanLeftLbs = 8.3
        june.armsLeanRightLbs = 8.9
        june.trunkFatPct = 22.6
        june.trunkFatLbs = 16.9
        june.trunkFatLeftLbs = 8.7
        june.trunkFatRightLbs = 8.3
        june.trunkLeanPct = 74.4
        june.trunkLeanLbs = 56.0
        june.trunkLeanLeftLbs = 28.6
        june.trunkLeanRightLbs = 27.1
        june.legsFatPct = 20.3
        june.legsFatLbs = 10.8
        june.legsFatLeftLbs = 5.3
        june.legsFatRightLbs = 5.4
        june.legsLeanPct = 74.1
        june.legsLeanLbs = 39.0
        june.legsLeanLeftLbs = 19.1
        june.legsLeanRightLbs = 20.3
        june.almi = 7.50
        june.ffmi = 16.9
        june.agRatio = 1.06
        june.androidFatPct = 23.8
        june.gynoidFatPct = 22.5
        june.boneMineralLbs = 7.6
        june.tScore = 2.50
        june.zScore = 2.70
        june.totalBMD = 1.448
        june.totalBMDPercentile = 76
        june.trunkBMD = 1.202
        june.trunkBMDPercentile = 71
        june.headBMD = 2.460
        june.headBMDPercentile = 64
        june.armsBMD = 1.174
        june.armsBMDPercentile = 66
        june.legsBMD = 1.537
        june.legsBMDPercentile = 77
        june.ribsBMD = 0.954
        june.ribsBMDPercentile = 55
        june.spineBMD = 1.267
        june.spineBMDPercentile = 50
        june.pelvisBMD = 1.387
        june.pelvisBMDPercentile = 82
        let september = DEXAResult(date: dexaSeedDate(year: 2026, month: 9, day: 26), weightLbs: 149.2)
        september.bodyFatPct = 10.8
        september.leanMassLbs = 125.5
        september.visceralFatLbs = 0.0
        modelContext.insert(june)
        modelContext.insert(september)
        do {
            try modelContext.save()
            dexaSeeded = true
        } catch {
            // Patch 331: roll back the pending inserts, or
            // dexaResults reads non-empty and the seed never
            // retries (a later save would persist them anyway).
            modelContext.rollback()
        }
    }

    /// Noon on the given day (Gregorian), so the stored date
    /// never lands on a timezone edge.
    private func dexaSeedDate(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return Calendar(identifier: .gregorian).date(from: components) ?? Date()
    }

    /// The scan immediately before `result` (`previous`, the
    /// next-older scan in newest-first order) and the earliest
    /// scan (`baseline` / first scan) for delta comparisons.
    private func dexaNeighbors(for result: DEXAResult) -> (previous: DEXAResult?, baseline: DEXAResult?) {
        guard let index = dexaResults.firstIndex(where: { $0 === result }) else {
            return (nil, dexaResults.last)
        }
        let previous = index + 1 < dexaResults.count ? dexaResults[index + 1] : nil
        return (previous, dexaResults.last)
    }

    /// Patch 152 (F78): the unit preference for mass values.
    /// Stored DEXA values stay in lbs; display converts, like
    /// `profileSummary`.
    private var dexaIsMetric: Bool { profile.unitsWeight == .kilograms }
    private var dexaMassUnit: String { dexaIsMetric ? "kg" : "lbs" }

    /// Patch 152 (F78): a stored-lbs mass value as displayed —
    /// converted to kg for metric users, unchanged otherwise.
    /// Non-mass values (% / indices / BMD) never pass through here.
    private func dexaDisplayMass(_ value: Double?) -> Double? {
        guard let value else { return nil }
        return dexaIsMetric ? lbsToKg(value) : value
    }

    /// A stored marker as display text, or "not entered" — never
    /// a zero, never a guess. `%` attaches with no space.
    private func dexaFormattedValue(_ value: Double?, decimals: Int, unit: String) -> String {
        guard let value, value.isFinite else { return "not entered" }
        let number = String(format: "%.\(decimals)f", value)
        if unit == "%" { return "\(number)%" }
        if unit.isEmpty { return number }
        return "\(number) \(unit)"
    }

    /// Signed delta, e.g. "−11.3 lbs", "+0.5 lbs", "−10.0 pts".
    private func dexaSignedDelta(_ delta: Double, decimals: Int, unit: String) -> String {
        let sign = delta < 0 ? "−" : "+"
        let number = String(format: "%.\(decimals)f", abs(delta))
        if unit.isEmpty { return "\(sign)\(number)" }
        return "\(sign)\(number) \(unit)"
    }

    /// Delta line for an expanded core row: change vs the
    /// previous scan and vs the first scan, e.g.
    /// "−11.3 lbs vs. previous · −11.3 lbs vs. first scan".
    /// Nil when the current value is missing (never a delta
    /// for a missing value); "—" for the baseline scan, which
    /// has nothing to compare against; "—" per part when that
    /// comparison value is missing.
    private func dexaDeltaText(current: Double?, previous: Double?, baseline: Double?, decimals: Int, unit: String, isBaseline: Bool) -> String? {
        guard let current else { return nil }
        guard !isBaseline else { return "—" }
        let previousPart: String
        if let previous {
            previousPart = "\(dexaSignedDelta(current - previous, decimals: decimals, unit: unit)) vs. previous"
        } else {
            previousPart = "—"
        }
        let baselinePart: String
        if let baseline {
            baselinePart = "\(dexaSignedDelta(current - baseline, decimals: decimals, unit: unit)) vs. first scan"
        } else {
            baselinePart = "—"
        }
        return "\(previousPart) · \(baselinePart)"
    }

    /// Scan-row subline, exactly the marker file's labeled form:
    /// "160.5 lbs · BF 20.8% · LM 119.6 lbs", with "not entered"
    /// standing in for any missing slot. Patch 152 (F78): the
    /// mass values convert to the unit preference.
    private func dexaScanSummary(_ result: DEXAResult) -> String {
        let weight = dexaFormattedValue(dexaDisplayMass(result.weightLbs), decimals: 1, unit: dexaMassUnit)
        let bodyFatPart = result.bodyFatPct == nil
            ? "not entered"
            : "BF \(dexaFormattedValue(result.bodyFatPct, decimals: 1, unit: "%"))"
        let leanPart = result.leanMassLbs == nil
            ? "not entered"
            : "LM \(dexaFormattedValue(dexaDisplayMass(result.leanMassLbs), decimals: 1, unit: dexaMassUnit))"
        return "\(weight) · \(bodyFatPart) · \(leanPart)"
    }

    /// One past-result row: date + Weight · BF · LM subline;
    /// tapping expands the full detail inline. The whole row is
    /// the 44pt+ tap target; expansion animates on the shared
    /// spring.
    private func dexaResultRow(_ result: DEXAResult) -> some View {
        let isExpanded = expandedResultID == ObjectIdentifier(result)
        return prowRow {
            VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                Button {
                    withAnimation(PlatonMotion.spring) {
                        expandedResultID = isExpanded ? nil : ObjectIdentifier(result)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(result.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .foregroundStyle(PlatonColor.text)
                                .monospacedDigit()
                            Spacer()
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: PlatonLayout.glyphChevron, weight: .semibold))
                                .foregroundStyle(PlatonColor.faint)
                        }
                        Text(dexaScanSummary(result))
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .accessibilityLabel("DEXA result, \(result.date.formatted(date: .abbreviated, time: .omitted))")
                if isExpanded {
                    Divider()
                    dexaResultDetail(result)
                    // Patch 295: edit in place — before, a
                    // wrong entry could only be deleted and
                    // re-logged field by field.
                    Button("Edit this result") { editTarget = result }
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .buttonStyle(.plain)
                    Button("Delete this result", role: .destructive) {
                        deleteTarget = result
                        showDeleteConfirm = true
                    }
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Expanded detail: all entered fields, grouped
    /// Core / Arms / Trunk / Legs / Indices / Android–Gynoid /
    /// Bone, with unentered fields shown as "not entered". Core
    /// rows carry the vs-previous / vs-first-scan deltas. No
    /// trend/chart view: the approved mockup shows none.
    private func dexaResultDetail(_ result: DEXAResult) -> some View {
        let neighbors = dexaNeighbors(for: result)
        let isBaseline = neighbors.previous == nil
        // Patch 275: deltas beyond the core rows.
        func delta(_ current: Double?, _ previous: Double?, _ baseline: Double?, _ decimals: Int, _ unit: String) -> String? {
            dexaDeltaText(current: current, previous: previous, baseline: baseline,
                          decimals: decimals, unit: unit, isBaseline: isBaseline)
        }
        return VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            // Patch 327: the prep note leads the detail — it is
            // the context for every number below it.
            if let notes = result.notes,
               !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                dexaDetailGroup(title: "Notes") {
                    Text(notes)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            dexaDetailGroup(title: "Core") {
                dexaDetailRow(
                    label: "Weight", value: dexaDisplayMass(result.weightLbs), decimals: 1, unit: dexaMassUnit,
                    delta: dexaDeltaText(current: dexaDisplayMass(result.weightLbs), previous: dexaDisplayMass(neighbors.previous?.weightLbs), baseline: dexaDisplayMass(neighbors.baseline?.weightLbs), decimals: 1, unit: dexaMassUnit, isBaseline: isBaseline)
                )
                dexaDetailRow(
                    label: "Body fat", value: result.bodyFatPct, decimals: 1, unit: "%",
                    delta: dexaDeltaText(current: result.bodyFatPct, previous: neighbors.previous?.bodyFatPct, baseline: neighbors.baseline?.bodyFatPct, decimals: 1, unit: "pts", isBaseline: isBaseline)
                )
                dexaDetailRow(
                    label: "Fat mass", value: dexaDisplayMass(result.fatMassLbs), decimals: 1, unit: dexaMassUnit,
                    delta: dexaDeltaText(current: dexaDisplayMass(result.fatMassLbs), previous: dexaDisplayMass(neighbors.previous?.fatMassLbs), baseline: dexaDisplayMass(neighbors.baseline?.fatMassLbs), decimals: 1, unit: dexaMassUnit, isBaseline: isBaseline)
                )
                dexaDetailRow(
                    label: "Lean mass", value: dexaDisplayMass(result.leanMassLbs), decimals: 1, unit: dexaMassUnit,
                    delta: dexaDeltaText(current: dexaDisplayMass(result.leanMassLbs), previous: dexaDisplayMass(neighbors.previous?.leanMassLbs), baseline: dexaDisplayMass(neighbors.baseline?.leanMassLbs), decimals: 1, unit: dexaMassUnit, isBaseline: isBaseline)
                )
                dexaDetailRow(label: "Visceral fat", value: dexaDisplayMass(result.visceralFatLbs), decimals: 2, unit: dexaMassUnit, delta: delta(dexaDisplayMass(result.visceralFatLbs), dexaDisplayMass(neighbors.previous?.visceralFatLbs), dexaDisplayMass(neighbors.baseline?.visceralFatLbs), 2, dexaMassUnit))
            }
            dexaRegionGroup(
                title: "Arms",
                fatPct: result.armsFatPct, fatLbs: result.armsFatLbs,
                fatLeftLbs: result.armsFatLeftLbs, fatRightLbs: result.armsFatRightLbs,
                leanPct: result.armsLeanPct, leanLbs: result.armsLeanLbs,
                leanLeftLbs: result.armsLeanLeftLbs, leanRightLbs: result.armsLeanRightLbs
            )
            dexaRegionGroup(
                title: "Trunk",
                fatPct: result.trunkFatPct, fatLbs: result.trunkFatLbs,
                fatLeftLbs: result.trunkFatLeftLbs, fatRightLbs: result.trunkFatRightLbs,
                leanPct: result.trunkLeanPct, leanLbs: result.trunkLeanLbs,
                leanLeftLbs: result.trunkLeanLeftLbs, leanRightLbs: result.trunkLeanRightLbs
            )
            dexaRegionGroup(
                title: "Legs",
                fatPct: result.legsFatPct, fatLbs: result.legsFatLbs,
                fatLeftLbs: result.legsFatLeftLbs, fatRightLbs: result.legsFatRightLbs,
                leanPct: result.legsLeanPct, leanLbs: result.legsLeanLbs,
                leanLeftLbs: result.legsLeanLeftLbs, leanRightLbs: result.legsLeanRightLbs
            )
            dexaDetailGroup(title: "Indices") {
                dexaDetailRow(label: "ALMI", value: result.almi, decimals: 2, unit: "kg/m²", delta: delta(result.almi, neighbors.previous?.almi, neighbors.baseline?.almi, 2, "kg/m²"))
                dexaDetailRow(label: "FFMI", value: result.ffmi, decimals: 1, unit: "kg/m²", delta: delta(result.ffmi, neighbors.previous?.ffmi, neighbors.baseline?.ffmi, 1, "kg/m²"))
            }
            dexaDetailGroup(title: "Android–Gynoid") {
                dexaDetailRow(label: "A/G ratio", value: result.agRatio, decimals: 2, unit: "", delta: delta(result.agRatio, neighbors.previous?.agRatio, neighbors.baseline?.agRatio, 2, ""))
                dexaDetailRow(label: "Android fat", value: result.androidFatPct, decimals: 1, unit: "%", delta: delta(result.androidFatPct, neighbors.previous?.androidFatPct, neighbors.baseline?.androidFatPct, 1, "pts"))
                dexaDetailRow(label: "Gynoid fat", value: result.gynoidFatPct, decimals: 1, unit: "%", delta: delta(result.gynoidFatPct, neighbors.previous?.gynoidFatPct, neighbors.baseline?.gynoidFatPct, 1, "pts"))
            }
            dexaDetailGroup(title: "Bone") {
                dexaDetailRow(label: "Bone mineral content", value: dexaDisplayMass(result.boneMineralLbs), decimals: 1, unit: dexaMassUnit, delta: delta(dexaDisplayMass(result.boneMineralLbs), dexaDisplayMass(neighbors.previous?.boneMineralLbs), dexaDisplayMass(neighbors.baseline?.boneMineralLbs), 1, dexaMassUnit))
                dexaDetailRow(label: "T-Score", value: result.tScore, decimals: 2, unit: "")
                dexaDetailRow(label: "Z-Score", value: result.zScore, decimals: 2, unit: "")
                dexaDetailRow(label: "Total BMD", value: result.totalBMD, decimals: 3, unit: "g/cm²", delta: delta(result.totalBMD, neighbors.previous?.totalBMD, neighbors.baseline?.totalBMD, 3, "g/cm²"))
                dexaDetailRow(label: "Total BMD percentile", value: result.totalBMDPercentile, decimals: 0, unit: "%")
                dexaDetailRow(label: "Trunk BMD", value: result.trunkBMD, decimals: 3, unit: "g/cm²")
                dexaDetailRow(label: "Trunk BMD percentile", value: result.trunkBMDPercentile, decimals: 0, unit: "%")
                dexaDetailRow(label: "Head BMD", value: result.headBMD, decimals: 3, unit: "g/cm²")
                dexaDetailRow(label: "Head BMD percentile", value: result.headBMDPercentile, decimals: 0, unit: "%")
                dexaDetailRow(label: "Arms BMD", value: result.armsBMD, decimals: 3, unit: "g/cm²")
                dexaDetailRow(label: "Arms BMD percentile", value: result.armsBMDPercentile, decimals: 0, unit: "%")
                dexaDetailRow(label: "Legs BMD", value: result.legsBMD, decimals: 3, unit: "g/cm²")
                dexaDetailRow(label: "Legs BMD percentile", value: result.legsBMDPercentile, decimals: 0, unit: "%")
                dexaDetailRow(label: "Ribs BMD", value: result.ribsBMD, decimals: 3, unit: "g/cm²")
                dexaDetailRow(label: "Ribs BMD percentile", value: result.ribsBMDPercentile, decimals: 0, unit: "%")
                dexaDetailRow(label: "Spine BMD", value: result.spineBMD, decimals: 3, unit: "g/cm²")
                dexaDetailRow(label: "Spine BMD percentile", value: result.spineBMDPercentile, decimals: 0, unit: "%")
                dexaDetailRow(label: "Pelvis BMD", value: result.pelvisBMD, decimals: 3, unit: "g/cm²")
                dexaDetailRow(label: "Pelvis BMD percentile", value: result.pelvisBMDPercentile, decimals: 0, unit: "%")
            }
        }
    }

    private func dexaDetailGroup<Content: View>(title: String, @ViewBuilder rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            Text(title)
                .font(.system(size: PlatonType.body, weight: .bold))
                .tracking(PlatonType.trackingSection)
                .foregroundStyle(PlatonColor.text)
                .padding(.top, 10)
            rows()
        }
    }

    /// One region (arms/trunk/legs): fat + lean, each with
    /// left/right splits.
    private func dexaRegionGroup(title: String, fatPct: Double?, fatLbs: Double?, fatLeftLbs: Double?, fatRightLbs: Double?, leanPct: Double?, leanLbs: Double?, leanLeftLbs: Double?, leanRightLbs: Double?) -> some View {
        // Patch 152 (F78): every mass value converts to the unit
        // preference; % values pass through unchanged.
        dexaDetailGroup(title: title) {
            dexaDetailRow(label: "Fat %", value: fatPct, decimals: 1, unit: "%")
            dexaDetailRow(label: "Fat mass", value: dexaDisplayMass(fatLbs), decimals: 1, unit: dexaMassUnit)
            dexaDetailRow(label: "Fat mass · left", value: dexaDisplayMass(fatLeftLbs), decimals: 1, unit: dexaMassUnit)
            dexaDetailRow(label: "Fat mass · right", value: dexaDisplayMass(fatRightLbs), decimals: 1, unit: dexaMassUnit)
            dexaDetailRow(label: "Lean %", value: leanPct, decimals: 1, unit: "%")
            dexaDetailRow(label: "Lean mass", value: dexaDisplayMass(leanLbs), decimals: 1, unit: dexaMassUnit)
            dexaDetailRow(label: "Lean mass · left", value: dexaDisplayMass(leanLeftLbs), decimals: 1, unit: dexaMassUnit)
            dexaDetailRow(label: "Lean mass · right", value: dexaDisplayMass(leanRightLbs), decimals: 1, unit: dexaMassUnit)
        }
    }

    /// One detail row: label + value, with the delta line under
    /// the value when one applies. Values use tabular digits.
    private func dexaDetailRow(label: String, value: Double?, decimals: Int, unit: String, delta: String? = nil) -> some View {
        HStack(alignment: .top, spacing: PlatonLayout.gap) {
            Text(label)
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.text)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(dexaFormattedValue(value, decimals: decimals, unit: unit))
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(value == nil ? PlatonColor.muted : PlatonColor.text)
                    .monospacedDigit()
                if let delta {
                    Text(delta)
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }
}

/// Patch 327: the DEXA PDF picker's delegate, retained by
/// `DexaDetailContent` state for the picker's lifetime and
/// released in either callback. Mirrors ExportView's
/// `ImportPickerCoordinator` (Patch 304/304.1): callbacks wait
/// for the dismissal transition, UIKit dismisses the picker
/// itself, and nothing here dismisses anything.
private final class DexaPDFPickerCoordinator: NSObject, UIDocumentPickerDelegate {
    private let onPick: (URL) -> Void
    private let onCancel: () -> Void

    init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.onPick = onPick
        self.onCancel = onCancel
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        guard let url = urls.first else {
            documentPickerWasCancelled(controller)
            return
        }
        if let coordinator = controller.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [onPick] _ in
                onPick(url)
            }
        } else {
            DispatchQueue.main.async { [onPick] in onPick(url) }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if let coordinator = controller.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [onCancel] _ in
                onCancel()
            }
        } else {
            DispatchQueue.main.async { [onCancel] in onCancel() }
        }
    }
}

/// Pushed DEXA detail destination (Patch 79, D-22): the exact
/// destination the Settings DEXA row opens — same ScrollView,
/// padding, and sheet-top chrome as `detailDestination(.dexa)`.
/// The Dashboard DEXA tile links here directly (D-22, decided).
struct DexaDetailView: View {
    let profile: Profile

    var body: some View {
        ScrollView {
            DexaDetailContent(profile: profile)
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
        }
        .platonSheetTopChrome(title: SettingsDetail.dexa.title)
    }
}

/// Patch 100: the DEXA entry window — its OWN sheet with ALL
/// fields, opened by "+ Log a past result" (the approved
/// mockup's inline form, moved into a dedicated window per the
/// Dec 6 change). Date + weight are required (Save stays
/// disabled until a weight is entered); every other field is
/// optional, and blank means "not entered". No editing path:
/// the approved mockup shows none, so editing is an open
/// follow-up — a wrong entry is deleted and re-logged.
/// The sheet is plain (like the date-picker sheet in this
/// file), not `platonSheetTopChrome`: that chrome is for
/// pushed pages, and this window is a sheet.
private struct DexaResultEntryView: View {
    /// Patch 295: the result being edited, or nil to log a
    /// new one. Edit prefills every field; blanking a field
    /// clears it back to not entered.
    var editing: DEXAResult? = nil
    /// Patch 327: numbers read from an uploaded report PDF,
    /// previewed in this same form. Nothing is stored until
    /// Save — the form IS the preview, so every read value
    /// can be checked and fixed first.
    var prefill: DexaPDFParseResult? = nil
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    /// Patch 152 (F78): the unit preference, read from the same
    /// store as the detail — imperial when no profile exists.
    @Query private var entryProfiles: [Profile]
    @Query(sort: \DEXAResult.date, order: .reverse) private var existingResults: [DEXAResult]
    private var entryIsMetric: Bool { entryProfiles.first?.unitsWeight == .kilograms }
    private var entryMassUnit: String { entryIsMetric ? "kg" : "lbs" }

    /// Patch 152 (W4-17): the Cancel discard guard, mirroring
    /// the Nutrition targets / step-3 guards in this app.
    @State private var showDexaDiscardAlert = false

    /// Patch 191 (F135): the message for the out-of-range dialog
    /// `saveResult()` shows instead of saving. Nil means no
    /// validation error is showing; the entered text stays
    /// untouched so the user can fix it in place.
    @State private var dexaValidationMessage: String? = nil

    @State private var entryDate = Date()
    @State private var weightText = ""
    @State private var fieldTexts: [String: String] = [:]
    /// Patch 327: the per-scan note (prep, how the day went).
    @State private var notesText = ""
    @State private var didPrefill = false
    @State private var initialSnapshot = ""

    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var dexaKeyboardHeight: CGFloat = 0
    @State private var isDexaKeyboardUp = false

    /// The floating pills' lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.
    private var dexaKeyboardLift: CGFloat {
        dexaKeyboardHeight > 0.5 ? dexaKeyboardHeight : 0
    }

    /// One optional decimal field. `key` is the matching
    /// `DEXAResult` property name, so the save mapping below
    /// stays greppable.
    private struct DexaEntryField: Hashable {
        let key: String
        let label: String
    }

    private var coreFields: [DexaEntryField] {
        [
            DexaEntryField(key: "bodyFatPct", label: "Body fat (%)"),
            DexaEntryField(key: "fatMassLbs", label: "Fat mass (\(entryMassUnit))"),
            DexaEntryField(key: "leanMassLbs", label: "Lean mass (\(entryMassUnit))"),
            DexaEntryField(key: "visceralFatLbs", label: "Visceral fat (\(entryMassUnit))"),
        ]
    }

    private var armsFields: [DexaEntryField] {
        [
            DexaEntryField(key: "armsFatPct", label: "Fat %"),
            DexaEntryField(key: "armsFatLbs", label: "Fat mass (\(entryMassUnit))"),
            DexaEntryField(key: "armsFatLeftLbs", label: "Fat mass · left (\(entryMassUnit))"),
            DexaEntryField(key: "armsFatRightLbs", label: "Fat mass · right (\(entryMassUnit))"),
            DexaEntryField(key: "armsLeanPct", label: "Lean %"),
            DexaEntryField(key: "armsLeanLbs", label: "Lean mass (\(entryMassUnit))"),
            DexaEntryField(key: "armsLeanLeftLbs", label: "Lean mass · left (\(entryMassUnit))"),
            DexaEntryField(key: "armsLeanRightLbs", label: "Lean mass · right (\(entryMassUnit))"),
        ]
    }

    private var trunkFields: [DexaEntryField] {
        [
            DexaEntryField(key: "trunkFatPct", label: "Fat %"),
            DexaEntryField(key: "trunkFatLbs", label: "Fat mass (\(entryMassUnit))"),
            DexaEntryField(key: "trunkFatLeftLbs", label: "Fat mass · left (\(entryMassUnit))"),
            DexaEntryField(key: "trunkFatRightLbs", label: "Fat mass · right (\(entryMassUnit))"),
            DexaEntryField(key: "trunkLeanPct", label: "Lean %"),
            DexaEntryField(key: "trunkLeanLbs", label: "Lean mass (\(entryMassUnit))"),
            DexaEntryField(key: "trunkLeanLeftLbs", label: "Lean mass · left (\(entryMassUnit))"),
            DexaEntryField(key: "trunkLeanRightLbs", label: "Lean mass · right (\(entryMassUnit))"),
        ]
    }

    private var legsFields: [DexaEntryField] {
        [
            DexaEntryField(key: "legsFatPct", label: "Fat %"),
            DexaEntryField(key: "legsFatLbs", label: "Fat mass (\(entryMassUnit))"),
            DexaEntryField(key: "legsFatLeftLbs", label: "Fat mass · left (\(entryMassUnit))"),
            DexaEntryField(key: "legsFatRightLbs", label: "Fat mass · right (\(entryMassUnit))"),
            DexaEntryField(key: "legsLeanPct", label: "Lean %"),
            DexaEntryField(key: "legsLeanLbs", label: "Lean mass (\(entryMassUnit))"),
            DexaEntryField(key: "legsLeanLeftLbs", label: "Lean mass · left (\(entryMassUnit))"),
            DexaEntryField(key: "legsLeanRightLbs", label: "Lean mass · right (\(entryMassUnit))"),
        ]
    }

    private var indicesFields: [DexaEntryField] {
        [
            DexaEntryField(key: "almi", label: "ALMI (kg/m²)"),
            DexaEntryField(key: "ffmi", label: "FFMI (kg/m²)"),
        ]
    }

    private var distributionFields: [DexaEntryField] {
        [
            DexaEntryField(key: "agRatio", label: "A/G ratio"),
            DexaEntryField(key: "androidFatPct", label: "Android fat (%)"),
            DexaEntryField(key: "gynoidFatPct", label: "Gynoid fat (%)"),
        ]
    }

    private var boneFields: [DexaEntryField] {
        [
            DexaEntryField(key: "boneMineralLbs", label: "Bone mineral content (\(entryMassUnit))"),
            DexaEntryField(key: "tScore", label: "T-Score"),
            DexaEntryField(key: "zScore", label: "Z-Score"),
            DexaEntryField(key: "totalBMD", label: "Total BMD (g/cm²)"),
            DexaEntryField(key: "totalBMDPercentile", label: "Total BMD percentile (%)"),
            DexaEntryField(key: "trunkBMD", label: "Trunk BMD (g/cm²)"),
            DexaEntryField(key: "trunkBMDPercentile", label: "Trunk BMD percentile (%)"),
            DexaEntryField(key: "headBMD", label: "Head BMD (g/cm²)"),
            DexaEntryField(key: "headBMDPercentile", label: "Head BMD percentile (%)"),
            DexaEntryField(key: "armsBMD", label: "Arms BMD (g/cm²)"),
            DexaEntryField(key: "armsBMDPercentile", label: "Arms BMD percentile (%)"),
            DexaEntryField(key: "legsBMD", label: "Legs BMD (g/cm²)"),
            DexaEntryField(key: "legsBMDPercentile", label: "Legs BMD percentile (%)"),
            DexaEntryField(key: "ribsBMD", label: "Ribs BMD (g/cm²)"),
            DexaEntryField(key: "ribsBMDPercentile", label: "Ribs BMD percentile (%)"),
            DexaEntryField(key: "spineBMD", label: "Spine BMD (g/cm²)"),
            DexaEntryField(key: "spineBMDPercentile", label: "Spine BMD percentile (%)"),
            DexaEntryField(key: "pelvisBMD", label: "Pelvis BMD (g/cm²)"),
            DexaEntryField(key: "pelvisBMDPercentile", label: "Pelvis BMD percentile (%)"),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                HStack {
                    Text(editing != nil ? "Edit result"
                         : (prefill != nil ? "Check the numbers" : "Log a past result"))
                        .font(.system(size: PlatonType.title3, weight: .bold))
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Button("Cancel") { dexaCancelTapped() }
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                        .frame(minHeight: 44)
                }
                if let prefill {
                    // Patch 327: the preview banner — what was
                    // read, from where, and that nothing saves
                    // until checked. Blank fields were not found
                    // in the report, never guessed.
                    setNoteText("Read \(prefill.foundCount) number\(prefill.foundCount == 1 ? "" : "s") from \(prefill.sourceName) on this phone. Check every value against the report and fix anything misread — nothing is saved until you tap Save result. Blank fields were not found in the PDF.")
                } else {
                    setNoteText("Date and weight are required. Leave any other field blank if it was not recorded — it will show as 'not entered'.")
                }
                PlatonLabeledRow(label: "Scan date") {
                    PlatonDateField(date: $entryDate, range: Date.distantPast...Date())
                }
                entryFieldRow(label: "Weight (\(entryMassUnit))", placeholder: "Required", text: $weightText)
                if !weightText.trimmingCharacters(in: .whitespaces).isEmpty, parsedWeight == nil {
                    Text("Enter a weight between \(entryIsMetric ? lbsToKg(50).cleanNumber : "50") and \(entryIsMetric ? lbsToKg(600).cleanNumber : "600") \(entryMassUnit).")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.danger)
                }
                entrySection(title: "Core", fields: coreFields)
                entrySection(title: "Arms", fields: armsFields)
                entrySection(title: "Trunk", fields: trunkFields)
                entrySection(title: "Legs", fields: legsFields)
                entrySection(title: "Indices", fields: indicesFields)
                entrySection(title: "Android–Gynoid", fields: distributionFields)
                entrySection(title: "Bone", fields: boneFields)
                // Patch 327: per-scan notes — how he prepped,
                // what the day was like. Optional; blank saves
                // as no note.
                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    Text("Notes")
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(PlatonType.trackingSection)
                        .foregroundStyle(PlatonColor.text)
                    TextEditor(text: $notesText)
                        .font(.system(size: PlatonType.body))
                        .foregroundStyle(PlatonColor.text)
                        .scrollContentBackground(.hidden)
                        .padding(PlatonLayout.gapRow)
                        .frame(minHeight: 88)
                        .background(PlatonColor.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                                .stroke(PlatonColor.line, lineWidth: 1)
                        )
                        .accessibilityLabel("Notes for this scan, such as how you prepped")
                    if notesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Optional — for example, how you prepped for this scan.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                Button(editing == nil ? "Save result" : "Save changes") { saveResult() }
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(PlatonGradient.primaryButton)
                    .foregroundStyle(PlatonColor.buttonInk)
                    .clipShape(Capsule())
                    // Patch 105: one combined disabled call (a
                    // second `.disabled` would be shadowed) — the
                    // button stays in the layout, invisible and
                    // untappable, while the keyboard is up, so the
                    // content size never jumps; the floating copy
                    // above the keyboard is the live one.
                    .disabled(parsedWeight == nil || isDexaKeyboardUp)
                    .opacity(isDexaKeyboardUp ? 0 : (parsedWeight == nil ? PlatonOpacity.disabled : 1))
                    .accessibilityHidden(isDexaKeyboardUp)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 105: the keyboard's overlap with this page and
        // whether the keyboard is up at all, reported by
        // `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption. Visibility is driven
        // by keyboard-up (see `isDexaKeyboardUp`): the container
        // shrinks to the keyboard's top edge, so the overlap
        // alone reads zero once the keyboard settles.
        .background(KeyboardOverlapReader(overlap: $dexaKeyboardHeight, isKeyboardUp: $isDexaKeyboardUp))
        // Patch 105: the floating copy of the Save button plus
        // the Done pill, offset to sit directly above the
        // keyboard — the reported overlap plus a 12pt gap —
        // with the page margin on the sides. Both exist only
        // while the keyboard is up; with the keyboard down the
        // in-flow button is the only one. `.offset` (not
        // padding) carries the lift, so only the buttons' own
        // rects are tappable. No toolbar of any kind — the
        // Patch 91.7 ban stands.
        .overlay(alignment: .bottom) {
            if isDexaKeyboardUp {
                HStack(alignment: .bottom, spacing: 10) {
                    floatingSaveButton
                    dexaDonePill
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(dexaKeyboardLift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
                // Patch 252: lift animation scoped to the floating
                // button(s) — container-level animation (Patch 104.3/105)
                // cross-faded scroll content while the keyboard settled,
                // ghosting/duplicating rows and the in-flow button
                // (user videos Dec 15, 2026; same root as Patch 129).
                .animation(PlatonMotion.keyboard, value: dexaKeyboardLift)
            }
        }
        // Patch 206 (F203): swipe-dismiss respects the same
        // discard guard as Cancel — a dirty form cannot be
        // swiped away silently.
        .interactiveDismissDisabled(dexaHasUnsavedEntry)
        .onAppear { prefillFromEditing() }
        // Patch 152 (W4-17): the Cancel discard guard, mirroring
        // the Nutrition targets / step-3 guards — a custom
        // centered dialog, not a system alert (Patch 126).
        .overlay {
            if showDexaDiscardAlert {
                PlatonPopDialog(title: "Discard unsaved changes?", onClose: { showDexaDiscardAlert = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Your DEXA entry has not been saved.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(PlatonType.body * 0.55)
                            .padding(.top, 8)
                        Button("Discard changes") {
                            showDexaDiscardAlert = false
                            dismiss()
                        }
                        .platonPopStart()
                        .padding(.top, 11)
                        Button("Keep editing") { showDexaDiscardAlert = false }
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
        // Patch 191 (F135): the out-of-range dialog — the same
        // custom centered dialog as the discard guard above
        // (Patch 126), not a system alert. It names the first
        // invalid field only; nothing is saved while it shows,
        // and closing it leaves every entered value in place.
        .overlay {
            if let message = dexaValidationMessage {
                PlatonPopDialog(title: "Check this value", onClose: { dexaValidationMessage = nil }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(message)
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(PlatonType.body * 0.55)
                            .padding(.top, 8)
                        Button("OK") { dexaValidationMessage = nil }
                            .platonPopStart()
                            .padding(.top, 11)
                    }
                }
            }
        }
    }

    /// Patch 152 (W4-17): Cancel asks first when any typed
    /// field holds text; an untouched form dismisses at once.
    /// The scan date alone does not count — it is not typed.
    private var dexaHasUnsavedEntry: Bool {
        // Patch 327: a PDF preview is discardable untouched
        // (re-uploading restores it); once anything is edited
        // — numbers or the note — Cancel asks first, exactly
        // like an edit.
        if editing != nil || prefill != nil {
            return didPrefill && currentSnapshot != initialSnapshot
        }
        if !weightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if !notesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return fieldTexts.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var currentSnapshot: String {
        ([entryDate.dayStart.description, weightText, notesText]
            + fieldTexts.keys.sorted().map { "\($0)=\(fieldTexts[$0] ?? "")" })
            .joined(separator: "|")
    }

    /// Patch 295: seed the form from the stored result,
    /// masses converted to the display unit.
    private func prefillFromEditing() {
        guard !didPrefill else { return }
        // Full precision, never cleanNumber (1 decimal would
        // truncate BMD/visceral values on an untouched save).
        func precise(_ value: Double) -> String {
            var text = String(format: "%.10g", value) // Patch 331: %.4f drifted untouched saves
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text
        }
        // Patch 327: PDF preview prefill — same display-unit
        // conversion as an edit, so a metric user sees kg.
        // The scan date comes from the report when read;
        // otherwise today stands and he picks the real date.
        if let prefill {
            didPrefill = true
            if let date = prefill.date { entryDate = date }
            if let weight = prefill.weightLbs {
                weightText = precise(entryIsMetric ? lbsToKg(weight) : weight)
            }
            for (key, value) in prefill.values {
                let shown = (entryIsMetric && Self.dexaMassKeys.contains(key))
                    ? lbsToKg(value) : value
                fieldTexts[key] = precise(shown)
            }
            initialSnapshot = currentSnapshot
            return
        }
        guard let editing else { return }
        didPrefill = true
        entryDate = editing.date
        notesText = editing.notes ?? ""
        weightText = precise(entryIsMetric ? lbsToKg(editing.weightLbs) : editing.weightLbs)
        let values: [String: Double?] = [
            "bodyFatPct": editing.bodyFatPct, "fatMassLbs": editing.fatMassLbs,
            "leanMassLbs": editing.leanMassLbs, "visceralFatLbs": editing.visceralFatLbs,
            "armsFatPct": editing.armsFatPct, "armsFatLbs": editing.armsFatLbs,
            "armsFatLeftLbs": editing.armsFatLeftLbs, "armsFatRightLbs": editing.armsFatRightLbs,
            "armsLeanPct": editing.armsLeanPct, "armsLeanLbs": editing.armsLeanLbs,
            "armsLeanLeftLbs": editing.armsLeanLeftLbs, "armsLeanRightLbs": editing.armsLeanRightLbs,
            "trunkFatPct": editing.trunkFatPct, "trunkFatLbs": editing.trunkFatLbs,
            "trunkFatLeftLbs": editing.trunkFatLeftLbs, "trunkFatRightLbs": editing.trunkFatRightLbs,
            "trunkLeanPct": editing.trunkLeanPct, "trunkLeanLbs": editing.trunkLeanLbs,
            "trunkLeanLeftLbs": editing.trunkLeanLeftLbs, "trunkLeanRightLbs": editing.trunkLeanRightLbs,
            "legsFatPct": editing.legsFatPct, "legsFatLbs": editing.legsFatLbs,
            "legsFatLeftLbs": editing.legsFatLeftLbs, "legsFatRightLbs": editing.legsFatRightLbs,
            "legsLeanPct": editing.legsLeanPct, "legsLeanLbs": editing.legsLeanLbs,
            "legsLeanLeftLbs": editing.legsLeanLeftLbs, "legsLeanRightLbs": editing.legsLeanRightLbs,
            "almi": editing.almi, "ffmi": editing.ffmi, "agRatio": editing.agRatio,
            "androidFatPct": editing.androidFatPct, "gynoidFatPct": editing.gynoidFatPct,
            "boneMineralLbs": editing.boneMineralLbs, "tScore": editing.tScore,
            "zScore": editing.zScore, "totalBMD": editing.totalBMD,
            "totalBMDPercentile": editing.totalBMDPercentile, "trunkBMD": editing.trunkBMD,
            "trunkBMDPercentile": editing.trunkBMDPercentile, "headBMD": editing.headBMD,
            "headBMDPercentile": editing.headBMDPercentile, "armsBMD": editing.armsBMD,
            "armsBMDPercentile": editing.armsBMDPercentile, "legsBMD": editing.legsBMD,
            "legsBMDPercentile": editing.legsBMDPercentile, "ribsBMD": editing.ribsBMD,
            "ribsBMDPercentile": editing.ribsBMDPercentile, "spineBMD": editing.spineBMD,
            "spineBMDPercentile": editing.spineBMDPercentile, "pelvisBMD": editing.pelvisBMD,
            "pelvisBMDPercentile": editing.pelvisBMDPercentile,
        ]
        for (key, value) in values {
            guard let value else { continue }
            let shown = (entryIsMetric && Self.dexaMassKeys.contains(key))
                ? lbsToKg(value) : value
            fieldTexts[key] = precise(shown)
        }
        initialSnapshot = currentSnapshot
    }

    private func dexaCancelTapped() {
        if dexaHasUnsavedEntry {
            showDexaDiscardAlert = true
        } else {
            dismiss()
        }
    }

    /// The floating "Save result" copy (Patch 105): the same
    /// label, action, styling, and weight-required guard as the
    /// in-flow button. It exists only while the keyboard is up.
    private var floatingSaveButton: some View {
        Button(editing == nil ? "Save result" : "Save changes") { saveResult() }
            .font(.system(size: PlatonType.body, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(PlatonGradient.primaryButton)
            .foregroundStyle(PlatonColor.buttonInk)
            .clipShape(Capsule())
            .disabled(parsedWeight == nil)
            .opacity(parsedWeight == nil ? PlatonOpacity.disabled : 1)
    }

    /// The floating Done pill (Patch 105): capsule styling
    /// matching Patch 104.3's pills. The fields are
    /// `PlatonTextInput`s with no focus binding exposed, so the
    /// pill uses the global resign action; it never saves.
    private var dexaDonePill: some View {
        // Patch 206 (F169): the shared Done pill.
        PlatonDonePill {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    private func entrySection(title: String, fields: [DexaEntryField]) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            Text(title)
                .font(.system(size: PlatonType.body, weight: .bold))
                .tracking(PlatonType.trackingSection)
                .foregroundStyle(PlatonColor.text)
            ForEach(fields, id: \.key) { field in
                entryFieldRow(
                    label: field.label,
                    placeholder: "Optional",
                    text: binding(for: field.key),
                    allowNegative: field.key == "tScore" || field.key == "zScore"
                )
            }
        }
    }

    private func entryFieldRow(
        label: String,
        placeholder: String,
        text: Binding<String>,
        allowNegative: Bool = false
    ) -> some View {
        HStack(spacing: PlatonLayout.gap) {
            // Patch 206 (F236): label weight matches
            // PlatonLabeledRow (semibold).
            Text(label)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .tracking(PlatonType.trackingRow)
                .foregroundStyle(PlatonColor.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            // Patch 206 (F204): the decimal pad has no minus
            // key, so signed scores get a ± toggle.
            if allowNegative {
                Button {
                    if text.wrappedValue.hasPrefix("-") {
                        text.wrappedValue = String(text.wrappedValue.dropFirst())
                    } else {
                        text.wrappedValue = "-" + text.wrappedValue
                    }
                } label: {
                    Text("±")
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .foregroundStyle(PlatonColor.accent)
                        .frame(width: PlatonLayout.iconButtonSize, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle negative sign for \(label)")
            }
            // Patch 206 (F227): numbers take PlatonPInput.
            PlatonPInput(placeholder: placeholder, text: text, width: 110)
        }
        .frame(minHeight: 44)
    }

    private func binding(for key: String) -> Binding<String> {
        Binding(
            get: { fieldTexts[key] ?? "" },
            set: { fieldTexts[key] = $0 }
        )
    }

    /// Blank or unparseable text is nil ("not entered"); a comma
    /// decimal separator is accepted. Non-finite input is nil.
    private func dexaParsedDouble(_ text: String) -> Double? {
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    /// Patch 206 (F211): weight is required and must be a
    /// plausible body weight — 50–600 lbs as stored (the
    /// weigh-in range), converted from the entered unit.
    private var parsedWeight: Double? {
        guard let value = dexaParsedDouble(weightText), value > 0 else { return nil }
        let lbs = entryIsMetric ? kgToLbs(value) : value
        guard (50...600).contains(lbs) else { return nil }
        return value
    }

    private func parsedValue(for key: String) -> Double? {
        dexaParsedDouble(fieldTexts[key] ?? "")
    }

    /// Patch 191 (F135): which optional fields carry a range
    /// that the field's own meaning fixes, keyed by the same
    /// `DEXAResult` property names the entry fields use. Every
    /// one of the 52 optional fields is in exactly one set
    /// below, except T-Score and Z-Score, which are in none:
    /// they are signed standard-deviation scores, so a
    /// negative value is a real result and no bound in the
    /// code or the DexaFit report fixes a range for them —
    /// they are checked for a readable number only (see
    /// `dexaValidationError`). No upper bound is fixed for
    /// masses, indices, the A/G ratio, or BMD values: the
    /// code fixes only their lower bound, so none is invented.
    private static let dexaPercentKeys: Set<String> = [
        "bodyFatPct", "armsFatPct", "armsLeanPct",
        "trunkFatPct", "trunkLeanPct", "legsFatPct", "legsLeanPct",
        "androidFatPct", "gynoidFatPct",
    ]
    private static let dexaPercentileKeys: Set<String> = [
        "totalBMDPercentile", "trunkBMDPercentile", "headBMDPercentile",
        "armsBMDPercentile", "legsBMDPercentile", "ribsBMDPercentile",
        "spineBMDPercentile", "pelvisBMDPercentile",
    ]
    private static let dexaMassKeys: Set<String> = [
        "fatMassLbs", "leanMassLbs", "visceralFatLbs",
        "armsFatLbs", "armsFatLeftLbs", "armsFatRightLbs",
        "armsLeanLbs", "armsLeanLeftLbs", "armsLeanRightLbs",
        "trunkFatLbs", "trunkFatLeftLbs", "trunkFatRightLbs",
        "trunkLeanLbs", "trunkLeanLeftLbs", "trunkLeanRightLbs",
        "legsFatLbs", "legsFatLeftLbs", "legsFatRightLbs",
        "legsLeanLbs", "legsLeanLeftLbs", "legsLeanRightLbs",
        "boneMineralLbs",
    ]
    private static let dexaIndexKeys: Set<String> = ["almi", "ffmi"]
    private static let dexaRatioKeys: Set<String> = ["agRatio"]
    private static let dexaBMDKeys: Set<String> = [
        "totalBMD", "trunkBMD", "headBMD", "armsBMD",
        "legsBMD", "ribsBMD", "spineBMD", "pelvisBMD",
    ]

    /// Patch 191 (F135): the first invalid optional field's
    /// message, or nil when every entered field is in range.
    /// Blank fields are skipped ("not entered", as before);
    /// text that is not blank but does not parse as a number
    /// is invalid too — it used to be silently dropped. The
    /// check runs on the ENTERED value, in the entered unit:
    /// a metric user's kg mass is checked before Patch 152's
    /// `kgToLbs` conversion, never after it, so no value is
    /// converted twice. Percentages and percentiles must lie
    /// between 0 and 100 inclusive; masses and the A/G ratio
    /// must be 0 or more; ALMI, FFMI, and BMD values must be
    /// more than 0; T-Score and Z-Score have no range check
    /// (see the key sets above). Nothing is clamped: an
    /// out-of-range value is reported and the save does not
    /// happen, so the number on screen is never rewritten.
    private func dexaValidationError() -> String? {
        let sections: [(title: String, fields: [DexaEntryField])] = [
            (title: "Core", fields: coreFields),
            (title: "Arms", fields: armsFields),
            (title: "Trunk", fields: trunkFields),
            (title: "Legs", fields: legsFields),
            (title: "Indices", fields: indicesFields),
            (title: "Android–Gynoid", fields: distributionFields),
            (title: "Bone", fields: boneFields),
        ]
        for section in sections {
            for field in section.fields {
                let raw = fieldTexts[field.key] ?? ""
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                guard let value = dexaParsedDouble(raw) else {
                    return "\(section.title) · \(field.label): '\(trimmed)' is not a number. Clear the field or enter a number."
                }
                let label = "\(section.title) · \(field.label)"
                if Self.dexaPercentKeys.contains(field.key) || Self.dexaPercentileKeys.contains(field.key) {
                    guard (0...100).contains(value) else {
                        return "\(label) is \(trimmed), but it must be between 0 and 100."
                    }
                } else if Self.dexaMassKeys.contains(field.key) || Self.dexaRatioKeys.contains(field.key) {
                    guard value >= 0 else {
                        return "\(label) is \(trimmed), but it must be 0 or more."
                    }
                } else if Self.dexaIndexKeys.contains(field.key) || Self.dexaBMDKeys.contains(field.key) {
                    guard value > 0 else {
                        return "\(label) is \(trimmed), but it must be more than 0."
                    }
                }
                // T-Score / Z-Score: no range check by design —
                // a negative score is a real result.
            }
        }
        return nil
    }

    /// Patch 152 (F78): an entered mass value as stored lbs —
    /// a metric user's kg input converts via the existing
    /// `kgToLbs` helper; imperial input passes through.
    /// Non-mass values (% / indices / BMD) use `parsedValue`.
    private func parsedMassValue(for key: String) -> Double? {
        guard let value = parsedValue(for: key) else { return nil }
        return entryIsMetric ? kgToLbs(value) : value
    }

    /// Constructed only via `DEXAResult(date:weightLbs:)` plus
    /// direct property assignment, in declaration order. Mass
    /// values are stored in lbs (converted from the preference
    /// unit above); nothing else is computed in-app.
    private func saveResult() {
        guard let weight = parsedWeight else { return }
        // Patch 206 (F211): no future scan dates, no duplicate
        // same-day scans (neighbor order would be undefined).
        if entryDate.dayStart > Date().dayStart {
            dexaValidationMessage = "Scan date is in the future. Pick the date the scan was taken."
            return
        }
        if existingResults.contains(where: {
            $0.date.isSameDay(as: entryDate) && $0 !== editing
        }) {
            dexaValidationMessage = "A DEXA result is already logged for this date. Edit that result instead, or pick another date."
            return
        }
        // Patch 191 (F135): an out-of-range optional field
        // shows the dialog and nothing is saved or changed —
        // the entered text stays so it can be fixed in place.
        // The conversion and assignments below are Patch 152's,
        // unchanged; they run only once validation passes.
        if let message = dexaValidationError() {
            dexaValidationMessage = message
            return
        }
        // Patch 152 (F78): the entered weight is in the
        // preference unit; stored values stay lbs, so a metric
        // user typing 68 stores ~149.9 lbs, never 68 lbs.
        let weightLbs = entryIsMetric ? kgToLbs(weight) : weight
        let result = editing ?? DEXAResult(date: entryDate, weightLbs: weightLbs)
        result.date = entryDate
        result.weightLbs = weightLbs
        result.bodyFatPct = parsedValue(for: "bodyFatPct")
        result.fatMassLbs = parsedMassValue(for: "fatMassLbs")
        result.leanMassLbs = parsedMassValue(for: "leanMassLbs")
        result.visceralFatLbs = parsedMassValue(for: "visceralFatLbs")
        result.armsFatPct = parsedValue(for: "armsFatPct")
        result.armsFatLbs = parsedMassValue(for: "armsFatLbs")
        result.armsFatLeftLbs = parsedMassValue(for: "armsFatLeftLbs")
        result.armsFatRightLbs = parsedMassValue(for: "armsFatRightLbs")
        result.armsLeanPct = parsedValue(for: "armsLeanPct")
        result.armsLeanLbs = parsedMassValue(for: "armsLeanLbs")
        result.armsLeanLeftLbs = parsedMassValue(for: "armsLeanLeftLbs")
        result.armsLeanRightLbs = parsedMassValue(for: "armsLeanRightLbs")
        result.trunkFatPct = parsedValue(for: "trunkFatPct")
        result.trunkFatLbs = parsedMassValue(for: "trunkFatLbs")
        result.trunkFatLeftLbs = parsedMassValue(for: "trunkFatLeftLbs")
        result.trunkFatRightLbs = parsedMassValue(for: "trunkFatRightLbs")
        result.trunkLeanPct = parsedValue(for: "trunkLeanPct")
        result.trunkLeanLbs = parsedMassValue(for: "trunkLeanLbs")
        result.trunkLeanLeftLbs = parsedMassValue(for: "trunkLeanLeftLbs")
        result.trunkLeanRightLbs = parsedMassValue(for: "trunkLeanRightLbs")
        result.legsFatPct = parsedValue(for: "legsFatPct")
        result.legsFatLbs = parsedMassValue(for: "legsFatLbs")
        result.legsFatLeftLbs = parsedMassValue(for: "legsFatLeftLbs")
        result.legsFatRightLbs = parsedMassValue(for: "legsFatRightLbs")
        result.legsLeanPct = parsedValue(for: "legsLeanPct")
        result.legsLeanLbs = parsedMassValue(for: "legsLeanLbs")
        result.legsLeanLeftLbs = parsedMassValue(for: "legsLeanLeftLbs")
        result.legsLeanRightLbs = parsedMassValue(for: "legsLeanRightLbs")
        result.almi = parsedValue(for: "almi")
        result.ffmi = parsedValue(for: "ffmi")
        result.agRatio = parsedValue(for: "agRatio")
        result.androidFatPct = parsedValue(for: "androidFatPct")
        result.gynoidFatPct = parsedValue(for: "gynoidFatPct")
        result.boneMineralLbs = parsedMassValue(for: "boneMineralLbs")
        result.tScore = parsedValue(for: "tScore")
        result.zScore = parsedValue(for: "zScore")
        result.totalBMD = parsedValue(for: "totalBMD")
        result.totalBMDPercentile = parsedValue(for: "totalBMDPercentile")
        result.trunkBMD = parsedValue(for: "trunkBMD")
        result.trunkBMDPercentile = parsedValue(for: "trunkBMDPercentile")
        result.headBMD = parsedValue(for: "headBMD")
        result.headBMDPercentile = parsedValue(for: "headBMDPercentile")
        result.armsBMD = parsedValue(for: "armsBMD")
        result.armsBMDPercentile = parsedValue(for: "armsBMDPercentile")
        result.legsBMD = parsedValue(for: "legsBMD")
        result.legsBMDPercentile = parsedValue(for: "legsBMDPercentile")
        result.ribsBMD = parsedValue(for: "ribsBMD")
        result.ribsBMDPercentile = parsedValue(for: "ribsBMDPercentile")
        result.spineBMD = parsedValue(for: "spineBMD")
        result.spineBMDPercentile = parsedValue(for: "spineBMDPercentile")
        result.pelvisBMD = parsedValue(for: "pelvisBMD")
        result.pelvisBMDPercentile = parsedValue(for: "pelvisBMDPercentile")
        // Patch 327: blank note saves as no note, never "".
        let trimmedNotes = notesText.trimmingCharacters(in: .whitespacesAndNewlines)
        result.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
        if editing == nil { modelContext.insert(result) }
        // Patch 295: stay open on a failed save.
        if modelContext.platonSaveChecked() { dismiss() }
    }
}

/// Patch 370: uniform section spacing — the shared
/// `PlatonSectionHeader` with no padding of its own, so the
/// enclosing stack's `PlatonLayout.gap` is the whole
/// frame-to-frame gap above and below every heading.
/// `isFirst` is retained (call sites unchanged) but no
/// longer affects spacing: first and later headings alike
/// sit one `gap` from their neighbours.
private func setSectionHeading(_ title: String, isFirst: Bool = false) -> some View {
    PlatonSectionHeader(title: title, topPadding: 0)
}

/// `.set-note` explainer: faint 14/500, line-height 1.45
/// (14pt × 1.45 ≈ 20.3pt; the 3pt line spacing is the derived
/// addition over SwiftUI's default leading for 14pt type).
/// Patch 370: no built-in bottom margin — every call site
/// sits in a `gap`/`gapRow` stack, so the stack spacing is
/// the whole frame-to-frame gap after the note.
private func setNoteText(_ text: String) -> some View {
    Text(text)
        .font(.system(size: PlatonType.sub, weight: .medium))
        .foregroundStyle(PlatonColor.muted)
        .lineSpacing(3)
}

/// `.prow` container: surface fill, radius 18, padding 14/16,
/// 16/600. Callers supply the row content (label + control).
private func prowRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    // Patch 206 (F236): shared flat card geometry (surface,
    // radiusS, cardPadV/cardPadH) instead of a local copy.
    PlatonCard(density: .flat, minHeight: PlatonLayout.rowCardHeight) { content() }
}

/// `.meso-toggle-row`: a `.prow` whose control is the shared
/// `.meso-switch` (`.platonMesoSwitch()`, 46×28). The label is an
/// HStack with a Spacer so the switch lands at the trailing edge
/// — the shared style's HStack carries no Spacer of its own.
private func mesoToggleRow(label: String, isOn: Binding<Bool>) -> some View {
    prowRow {
        Toggle(isOn: isOn) {
            HStack {
                Text(label)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                Spacer()
            }
        }
        .platonMesoSwitch()
    }
}

/// `.meso-date` field styling for a date VALUE (not the system
/// picker itself, whose rendering is device-only): surface-2
/// fill, 1px line border, radius 10, 16/600 text, padding 10/12.
private func mesoDateField(_ text: String) -> some View {
    Text(text)
        .font(.system(size: PlatonType.body, weight: .semibold))
        .foregroundStyle(PlatonColor.text)
        .padding(.vertical, 10)
        .padding(.horizontal, PlatonLayout.margin)
        .frame(minHeight: PlatonLayout.hitTarget)
        .background(PlatonColor.surface2)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                .stroke(PlatonColor.line, lineWidth: 1)
        )
}

/// `.meso-pct` button row: equal-width buttons, gap 8; the
/// governing LATER rule L2642 (same specificity, later wins
/// over L1943): min-height 52, padding 14/12, radius 16,
/// 16px. Unselected: surface + muted text + line border;
/// selected: link-soft fill + glass-line border + link-light
/// text. `selectedIndex` is nil when nothing is selected.
/// Labels are the caller's words, unchanged. This one
/// function feeds Preferences, Mesocycle templates, and all
/// three deload groups — fix it once here. (Check-in day
/// rows are `.theme-opt` rows, not this function.)
/// Shared option-button row (Patch 106, F20: `private` lifted so
/// profile setup can use the same row as Settings → Preferences
/// for its units + week-start card — one row builder, not two).
func mesoPctRow(labels: [String], selectedIndex: Int?, onSelect: @escaping (Int) -> Void) -> some View {
    HStack(spacing: PlatonLayout.gapRow) {
        ForEach(labels.indices, id: \.self) { index in
            let isSelected = selectedIndex == index
            Button {
                // Patch 295: re-tapping the selected option
                // must not re-run onSelect — setup unit rows
                // converted the draft again (150 lb -> 330).
                guard !isSelected else { return }
                onSelect(index)
            } label: {
                Text(labels[index])
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(isSelected ? PlatonColor.accent : PlatonColor.muted)
                    .lineLimit(1)
                    // Padding sits INSIDE the 52pt min-height
                    // (content ~20pt + 28pt padding = ~48pt, so
                    // the 52pt floor governs) — padding after the
                    // frame would render taller instead.
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .padding(.horizontal, PlatonLayout.margin)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(isSelected ? PlatonColor.linkSoft2 : PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                            .stroke(isSelected ? PlatonColor.glassLine : PlatonColor.line, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
    }
}

/// Patch 285: Equipment & injuries detail. The profile the
/// program wizard seeds (Patch 275) is editable here, and
/// swap suggestions consume it: work you have the kit for
/// ranks up, work needing kit outside the profile ranks
/// down with a "Needs …" chip, and work loading a recorded
/// injury area sinks to the bottom with a warning chip.
/// Nothing is hidden and nothing swaps by itself. Every tap
/// auto-saves (the Settings rule); changing this does not
/// rebuild an existing program.
private struct EquipmentProfileDetailView: View {
    var profile: Profile
    @Environment(\.modelContext) private var modelContext

    private var tags: Set<String>? {
        equipmentProfileTags(fromRaw: profile.equipmentProfileTags)
    }
    private var injuries: Set<InjuryPart> {
        injuryParts(fromRaw: profile.injuryAreasRaw)
    }

    /// Starting points only — the checklist below is the
    /// truth, and any tick after a preset makes it custom.
    private var presets: [(label: String, tags: Set<String>)] {
        [
            ("Full gym", Set(customEquipmentChecklist.map(\.tag))),
            ("Machines & cables",
             ["dumbbell", "cable", "machine", "smith", "band",
              "bench", "pullup", "plate", "kettlebell"]),
            ("Home gym",
             ["barbell", "dumbbell", "bench", "plate", "band",
              "pullup", "kettlebell", "box"]),
            ("Bodyweight only", []),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            setSectionHeading("Your equipment", isFirst: true)
            setNoteText("Swap suggestions rank work you have the kit for first, and push work needing other equipment down with a \u{201C}Needs\u{201D} note. Bodyweight work always counts as available. Nothing is hidden, and nothing swaps by itself.")
            mesoPctRow(
                labels: [presets[0].label, presets[1].label],
                selectedIndex: presetIndex(in: 0...1),
                onSelect: { applyPreset(presets[$0]) }
            )
            mesoPctRow(
                labels: [presets[2].label, presets[3].label],
                selectedIndex: presetIndex(in: 2...3).map { $0 - 2 },
                onSelect: { applyPreset(presets[$0 + 2]) }
            )
            if tags == nil {
                setNoteText("No equipment profile yet — pick a starting point above, or tick what you have below. Until then, swaps ignore equipment.")
            }
            VStack(spacing: PlatonLayout.gapRow) {
                ForEach(customEquipmentChecklist, id: \.tag) { item in
                    checkRow(label: item.label,
                             isSelected: tags?.contains(item.tag) ?? false) {
                        toggleEquipment(item.tag)
                    }
                }
            }
            if tags != nil {
                Button("Don\u{2019}t use an equipment profile") {
                    profile.equipmentProfileTags = ""
                    modelContext.platonSaveChecked()
                }
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityLabel("Stop using an equipment profile for swap suggestions")
            }
            setSectionHeading("Injuries")
            setNoteText("Swap suggestions push work that loads an injured area to the bottom with a warning note. It stays listed and tappable — the choice is always yours. Changing this does not rebuild your current program.")
            VStack(spacing: PlatonLayout.gapRow) {
                ForEach(injuryAreaOptions, id: \.part) { option in
                    checkRow(label: option.label,
                             isSelected: injuries.contains(option.part)) {
                        toggleInjury(option.part)
                    }
                }
            }
        }
    }

    private func presetIndex(in range: ClosedRange<Int>) -> Int? {
        guard let tags else { return nil }
        return range.first { presets[$0].tags == tags }
    }

    private func applyPreset(_ preset: (label: String, tags: Set<String>)) {
        profile.equipmentProfileTags = equipmentProfileRaw(tags: preset.tags)
        modelContext.platonSaveChecked()
    }

    private func toggleEquipment(_ tag: String) {
        var set = tags ?? []
        if set.contains(tag) { set.remove(tag) } else { set.insert(tag) }
        // Unchecking the last item is a bodyweight-only
        // profile, not "no profile" — the sentinel keeps
        // those apart (see equipmentProfileRaw).
        profile.equipmentProfileTags = equipmentProfileRaw(tags: set)
        modelContext.platonSaveChecked()
    }

    private func toggleInjury(_ part: InjuryPart) {
        var set = injuries
        if set.contains(part) { set.remove(part) } else { set.insert(part) }
        profile.injuryAreasRaw = injuryAreasRaw(parts: set)
        modelContext.platonSaveChecked()
    }

    /// One checklist row: the shared picker row on a surface
    /// card, check circle when ticked (the Check-in day row
    /// pattern).
    private func checkRow(label: String, isSelected: Bool,
                          action: @escaping () -> Void) -> some View {
        PlatonPickerOptionRow(
            label: label,
            isSelected: isSelected,
            selectedFill: PlatonColor.surface2,
            action: action
        )
        .background(isSelected ? Color.clear : PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
    }
}

private enum SettingsDetail: Identifiable, Hashable {
    case profile, goal, appearance, mesocycle, dexa, checkin, preferences, health, peloton, cycle, nutrition, export, cycleLog, equipment, calendar
    case legal(LegalView.Document)

    var id: Self { self }

    var title: String {
        switch self {
        case .profile: return "Profile"
        case .goal: return "Your goal"
        case .appearance: return "Appearance"
        case .mesocycle: return "Mesocycle"
        case .dexa: return "DEXA"
        case .checkin: return "Check-in"
        case .preferences: return "Preferences"
        case .health: return "Apple Health"
        case .peloton: return "Peloton"
        case .cycle: return "Cycle tracking"
        case .nutrition: return "Nutrition targets"
        case .export: return "Import/Export"
        case .cycleLog: return "Cycle"
        case .equipment: return "Equipment & injuries"
        case .calendar: return "Workout calendar"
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
                .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 73 (SH-02): the shared `.sheet-top` chrome.
        // Patch 93.4: the back circle carries the discard guard
        // (it asks before discarding unsaved edits). Patch
        // 106.6 (F43): no trailing Done button — it ran the
        // identical guard-and-dismiss as back, so it was pure
        // duplication; the back circle is the only way out.
        .platonSheetTopChrome(title: detail.title, onBack: {
            if dirty {
                showDiscardAlert = true
            } else {
                dismiss()
            }
        }) {
            EmptyView()
        }
        .overlay {
            if showDiscardAlert {
                PlatonPopDialog(title: "Discard unsaved changes?", onClose: { showDiscardAlert = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Your nutrition override edits have not been saved.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(PlatonType.body * 0.55)
                            .padding(.top, 8)
                        Button("Discard changes") {
                            showDiscardAlert = false
                            dirty = false
                            dismiss()
                        }
                        .platonPopStart()
                        .padding(.top, 11)
                        Button("Keep editing") { showDiscardAlert = false }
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
        .onDisappear { dirty = false }
    }
}

// MARK: - Shared Mesocycle detail (Settings row)

/// ONE shared Mesocycle detail page, used by the Settings row. Sections follow the web
/// Mesocycle page minus Templates (removed in Patch 93.4 — every
/// chip applied the same defaults): "Mesocycle on" toggle, Cycle
/// rows (hard weeks, deload length, start date), Deload week
/// (weight stepper, reps % chips, sets stepper). Defaults are
/// unchanged (5 hard weeks; deload 100% weight / 60% reps /
/// 67% sets); the deload/peak math lives in Mesocycle.swift and
/// is untouched.
///
/// SEMANTICS (Patch 113, auto-save — the standing Dec 8 rule:
/// settings-type changes save as they are made, no second
/// button; Nutrition targets is the only exception):
/// - Every control writes straight through to the profile
///   (`Binding(get:set:)` + `modelContext.save()`, the pattern
///   the Health/Cycle/Preferences pages already use). There is
///   no draft, no Done button, no discard guard: Back just
///   leaves, and the edge swipe-back cannot strand anything
///   because nothing is ever unsaved.
/// - The ScrollView + margin + clearance + field background live
///   inside this view (Patch 31, UM-17): callers push it bare.
/// - The toggle gates the Cycle and Deload sections: they show
///   only while mesocycle is on, with the explainer text when
///   off.
/// - Disabling writes ONLY the enabled flag (a stored
///   start date and cycle values are kept, so re-enabling
///   resumes the same cycle). Enabling also writes the start
///   date (the stored start, or today when none), normalised
///   to start-of-day by `mesocycleCommittedStartDate` in
///   Mesocycle.swift — the same normalization the old
///   `commit()` performed.
/// - Templates were removed in Patch 93.4 (see the body):
///   no per-template values or Profile field exist, so the
///   chips could only reset the draft to the standing
///   defaults. `mesocyclePreset(for:)` remains in
///   Mesocycle.swift, unused, for a future template system
///   with verified values.
/// - Deload length is user-set (Patch 106, F14): a stepper like
///   hard weeks, 1–4 weeks, stored on Profile as
///   `mesocycleDeloadWeeks` and threaded through the phase math
///   (Mesocycle.swift), so dates, dots, and deload scaling all
///   follow it.
struct MesocycleDetailView: View {
    /// Patch 113 (auto-save): no draft, no Done button, no
    /// discard guard. Every control below binds straight
    /// through to this profile and saves on change.
    var profile: Profile

    @Environment(\.modelContext) private var modelContext

    /// Write-through toggle binding: enabling also writes the
    /// start date (the stored start, or today when none),
    /// normalised to start-of-day — the same normalization the
    /// old `commit()` performed. Disabling writes ONLY the flag,
    /// keeping stored values/start so re-enabling resumes the
    /// same cycle.
    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { profile.mesocycleEnabled },
            set: { newValue in
                profile.mesocycleEnabled = newValue
                if newValue {
                    profile.mesocycleStartDate = mesocycleCommittedStartDate(
                        enabled: true,
                        storedStartDate: profile.mesocycleStartDate,
                        draftStartDate: profile.mesocycleStartDate ?? Date()
                    )
                }
                modelContext.platonSaveChecked()
            }
        )
    }

    /// Write-through start-date binding: the picker displays
    /// `stored ?? today` without writing; picking a date writes
    /// it start-of-day-normalised.
    private var startDateBinding: Binding<Date> {
        Binding(
            get: { profile.mesocycleStartDate ?? Date() },
            set: { newValue in
                profile.mesocycleStartDate = mesocycleCommittedStartDate(
                    enabled: true,
                    storedStartDate: profile.mesocycleStartDate,
                    draftStartDate: newValue
                )
                modelContext.platonSaveChecked()
            }
        )
    }

    /// Patch 206 (F147): hoisted typed deload bindings.
    private var deloadRepsBinding: Binding<Double> {
        Binding(get: { profile.mesocycleDeloadRepsPct },
                set: { profile.mesocycleDeloadRepsPct = $0; modelContext.platonSaveChecked() })
    }

    private var deloadSetsBinding: Binding<Double> {
        Binding(get: { profile.mesocycleDeloadSetsPct },
                set: { profile.mesocycleDeloadSetsPct = $0; modelContext.platonSaveChecked() })
    }

    private var deloadWeightBinding: Binding<Double> {
        Binding(get: { profile.mesocycleDeloadWeightPct },
                set: { profile.mesocycleDeloadWeightPct = $0; modelContext.platonSaveChecked() })
    }

    /// Patch 268 ramp bindings: start never passes end and
    /// end never drops below start, so the ramp always
    /// builds upward.
    private var rampEnabledBinding: Binding<Bool> {
        Binding(get: { profile.mesocycleRampEnabled },
                set: { profile.mesocycleRampEnabled = $0; modelContext.platonSaveChecked() })
    }

    private var rampStartBinding: Binding<Double> {
        Binding(get: { profile.mesocycleRampStartRepsPct },
                set: {
                    profile.mesocycleRampStartRepsPct = min($0, profile.mesocycleRampEndRepsPct)
                    modelContext.platonSaveChecked()
                })
    }

    private var rampEndBinding: Binding<Double> {
        Binding(get: { profile.mesocycleRampEndRepsPct },
                set: {
                    profile.mesocycleRampEndRepsPct = max($0, profile.mesocycleRampStartRepsPct)
                    modelContext.platonSaveChecked()
                })
    }

    /// Per-week ramp preview, e.g. "Week 1: 60% · Week 2:
    /// 70% · … · Week 5: 100%".
    private var rampPreviewText: String {
        (1...max(1, profile.mesocycleHardWeeks)).map { week in
            let pct = mesocycleRampRepsPct(
                week: week, hardWeeks: profile.mesocycleHardWeeks,
                startPct: profile.mesocycleRampStartRepsPct,
                endPct: profile.mesocycleRampEndRepsPct)
            return "Week \(week): \(Int((pct * 100).rounded()))%"
        }.joined(separator: " · ")
    }

    /// Deload % groups as `.meso-pct` buttons (M-06): the
    /// file-scope `mesoPctRow` with "%" labels; selection is by
    /// value equality, so a stored % outside the option set
    /// leaves no button selected until the user taps one (the
    /// rule the old chips already had).
    private func deloadPctRow(options: [Double], selection: Binding<Double>) -> some View {
        mesoPctRow(
            labels: options.map { "\(Int($0 * 100))%" },
            selectedIndex: options.firstIndex(of: selection.wrappedValue),
            onSelect: { index in selection.wrappedValue = options[index] }
        )
    }

    /// Position in the repeating mesocycle (Patch 357: the
    /// cycle resets after the deload, so the dots and dates
    /// always describe the CURRENT cycle). Nil before the
    /// start date / with no start date.
    private var mesoPosition: MesocycleCyclePosition? {
        guard let start = profile.mesocycleStartDate else { return nil }
        return mesocycleCyclePosition(
            startDate: start.dayStart, today: Date().dayStart,
            hardWeeks: profile.mesocycleHardWeeks,
            deloadWeeks: profile.mesocycleDeloadWeeks,
            extraDeloadWeeks: max(0, profile.mesocycleDeloadExtensionWeeks ?? 0))
    }

    /// 0-based index of the current week inside the current
    /// cycle for the `.meso-dots` strip: -1 before the start
    /// date (no current week). After a reset the index wraps
    /// back to the new cycle's week, so the dots start over
    /// instead of sitting all-done.
    private var mesoCurrentWeekIndex: Int {
        mesoPosition?.weekIndex ?? -1
    }

    /// Dots in the current cycle: hard weeks + deload weeks,
    /// plus fatigue-extension weeks only while the anchored
    /// first cycle is still running (Patch 357).
    private var mesoDotCount: Int {
        profile.mesocycleHardWeeks + max(1, profile.mesocycleDeloadWeeks)
            + (mesoPosition?.extraDeloadWeeks ?? max(0, profile.mesocycleDeloadExtensionWeeks ?? 0))
    }

    /// `.meso-dots` strip (M-09): 13px circles, gap 7; done
    /// weeks volt, the current week link (aqua when it is the
    /// deload week) with a soft ring, the deload week with a
    /// 4px corner radius. Decorative: the end-date rows above
    /// already state the cycle position in text.
    private var mesoDots: some View {
        // Patch 282 (W65): dots wrap instead of overflowing
        // with many hard/deload/extension weeks.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 20), spacing: 7)], alignment: .leading, spacing: 7) {
            ForEach(0..<mesoDotCount, id: \.self) { index in
                let isDeload = index >= profile.mesocycleHardWeeks
                let isDone = index < mesoCurrentWeekIndex
                let isNow = index == mesoCurrentWeekIndex
                let fill: Color = isDone ? PlatonColor.volt
                    : isNow ? (isDeload ? PlatonColor.aqua : PlatonColor.accent)
                    : PlatonColor.surface3
                let border: Color = isDone ? PlatonColor.volt
                    : isNow ? (isDeload ? PlatonColor.aqua : PlatonColor.accent)
                    : PlatonColor.line
                ZStack {
                    if isNow {
                        Circle()
                            .fill(isDeload ? PlatonColor.aqua.opacity(0.22) : PlatonColor.linkSoft)
                            .frame(width: 19, height: 19)
                    }
                    RoundedRectangle(cornerRadius: isDeload ? 4 : 6.5, style: .continuous)
                        .fill(fill)
                        .frame(width: 13, height: 13)
                        .overlay(
                            RoundedRectangle(cornerRadius: isDeload ? 4 : 6.5, style: .continuous)
                                .stroke(border, lineWidth: 1)
                        )
                }
            }
        }
        .accessibilityHidden(true)
    }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Patch 93.4: the Templates chips are REMOVED. Every
            // chip applied the same standing defaults (no
            // per-template values exist anywhere — see
            // `mesocyclePreset(for:)`), so the three labels
            // promised a choice that did not exist, the
            // selection was never saved, and tapping one
            // silently reset customized cycle/deload values to
            // the defaults. The steppers and chips below edit
            // the values directly and honestly. The first
            // section heading moves to the toggle row.
            // Patch 59 (M-03): `.meso-toggle-row` + shared switch.
            mesoToggleRow(label: "Mesocycle", isOn: enabledBinding)

            if profile.mesocycleEnabled {
                setSectionHeading("Cycle")
                // Patch 59 (M-04) / Patch 67 (V-84): labeled
                // `.prow` + two 40×40 circle steppers + 20/700
                // tabular value. `.meso-step-btn` L1936: 40×40
                // circle, line border, surface-2, 18/700, glyph
                // color var(--text).
                prowRow {
                    HStack {
                        Text("Hard training weeks")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        Spacer()
                        HStack(spacing: 11) {
                            Button {
                                profile.mesocycleHardWeeks = max(1, profile.mesocycleHardWeeks - 1)
                                modelContext.platonSaveChecked()
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: PlatonType.title3, weight: .bold))
                                    .foregroundStyle(PlatonColor.text)
                                    .frame(width: 44, height: 44)
                                    .background(PlatonColor.surface2)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(PlatonColor.line, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(profile.mesocycleHardWeeks <= 1)
                            .accessibilityLabel("One fewer hard week")
                            Text("\(profile.mesocycleHardWeeks)")
                                .font(.system(size: PlatonType.title2, weight: .bold))
                                .monospacedDigit()
                                .frame(minWidth: 30)
                            Button {
                                profile.mesocycleHardWeeks = min(12, profile.mesocycleHardWeeks + 1)
                                modelContext.platonSaveChecked()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: PlatonType.title3, weight: .bold))
                                    .foregroundStyle(PlatonColor.text)
                                    .frame(width: 44, height: 44)
                                    .background(PlatonColor.surface2)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(PlatonColor.line, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(profile.mesocycleHardWeeks >= 12)
                            .accessibilityLabel("One more hard week")
                        }
                    }
                }
                // Patch 106 (F14): deload length stepper, mirroring
                // the hard-weeks stepper above. Range 1–4 weeks is
                // assistant-chosen (the user did not specify a cap);
                // the default is 1, preserving the old fixed length.
                prowRow {
                    HStack {
                        Text("Deload length")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        Spacer()
                        HStack(spacing: 11) {
                            Button {
                                profile.mesocycleDeloadWeeks = max(1, profile.mesocycleDeloadWeeks - 1)
                                modelContext.platonSaveChecked()
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: PlatonType.title3, weight: .bold))
                                    .foregroundStyle(PlatonColor.text)
                                    .frame(width: 44, height: 44)
                                    .background(PlatonColor.surface2)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(PlatonColor.line, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(profile.mesocycleDeloadWeeks <= 1)
                            .accessibilityLabel("One fewer deload week")
                            Text("\(profile.mesocycleDeloadWeeks)")
                                .font(.system(size: PlatonType.title2, weight: .bold))
                                .monospacedDigit()
                                .frame(minWidth: 30)
                            Button {
                                profile.mesocycleDeloadWeeks = min(4, profile.mesocycleDeloadWeeks + 1)
                                modelContext.platonSaveChecked()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: PlatonType.title3, weight: .bold))
                                    .foregroundStyle(PlatonColor.text)
                                    .frame(width: 44, height: 44)
                                    .background(PlatonColor.surface2)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(PlatonColor.line, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(profile.mesocycleDeloadWeeks >= 4)
                            .accessibilityLabel("One more deload week")
                        }
                    }
                }
                // Patch 59 (M-05): `.meso-date` styling. The
                // system compact picker's own rendering is
                // device-only; no surface/border is forced onto
                // it — the row carries the `.prow` geometry.
                prowRow {
                    // Patch 67 (V-85): label "Cycle start"
                    // (mesocycle panel L4496).
                    // Patch 295: a cleared start shows as
                    // unset, not today — the picker binding
                    // fell back to Date() and read as set.
                    PlatonLabeledRow(label: "Cycle start") {
                        if profile.mesocycleStartDate != nil {
                            PlatonDateField(date: startDateBinding)
                        } else {
                            Button("Set start date") {
                                profile.mesocycleStartDate = Date().dayStart
                                modelContext.platonSaveChecked()
                            }
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.accent)
                            .frame(minHeight: 44)
                            .buttonStyle(.plain)
                        }
                    }
                }
                // Patch 206 (W5-22): a set start date can be
                // cleared (toggle-off still keeps values).
                if profile.mesocycleStartDate != nil {
                    Button("Clear start date") {
                        profile.mesocycleStartDate = nil
                        modelContext.platonSaveChecked()
                    }
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .buttonStyle(.plain)
                }
                // Patch 59 (M-07): the two end-date rows are KEPT
                // — the user explicitly requested them Nov 30
                // (Patch 48). Intentional, not a divergence.
                if let cycleStart = profile.mesocycleStartDate,
                   let hardEnd = mesocycleHardTrainingEndDate(startDate: cycleStart, hardWeeks: profile.mesocycleHardWeeks, deloadWeeks: profile.mesocycleDeloadWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0),
                   let deloadEnd = mesocycleDeloadEndDate(startDate: cycleStart, hardWeeks: profile.mesocycleHardWeeks, deloadWeeks: profile.mesocycleDeloadWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) {
                    prowRow {
                        HStack {
                            Text("Hard training ends")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Spacer()
                            Text(hardEnd.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                    prowRow {
                        HStack {
                            Text("Deload ends")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Spacer()
                            Text(deloadEnd.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                }
                // Patch 59 (M-09): `.meso-dots` directly under
                // the Cycle card (the 12pt stack gap is the
                // reference margin-top).
                if profile.mesocycleStartDate != nil {
                    mesoDots
                } else {
                    setNoteText("No cycle start date is set, so no week is current. Set a start date above to begin the cycle.")
                }

                // Patch 268: ramp-up. Off by default; when on,
                // hard weeks scale reps from the start % in
                // week 1 to the end % in the final hard week.
                setSectionHeading("Ramp up")
                mesoToggleRow(label: "Ramp up reps", isOn: rampEnabledBinding)
                if profile.mesocycleRampEnabled {
                    setNoteText("Week 1 starts easier and each hard week builds to the final week before your deload. Exercise targets show the week's single rep number.")
                    prowRow {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Week 1 reps — % of usual")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            deloadPctRow(options: mesocycleRampStartChipOptions, selection: rampStartBinding)
                        }
                    }
                    prowRow {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Final hard week reps — % of usual")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            deloadPctRow(options: mesocycleRampEndChipOptions, selection: rampEndBinding)
                        }
                    }
                    setNoteText(rampPreviewText)
                }

                setSectionHeading("Deload")
                setNoteText("During a deload week, every exercise in the workout shows its scaled targets — reps, sets and weight.")
                // Patch 59 (M-06): deload groups are `.prow`
                // (column, gap 10) + `.meso-pct` buttons. Option
                // sets come from Mesocycle.swift; a stored %
                // outside a set leaves no button selected until
                // the user taps one.
                prowRow {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Reps — % of usual")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        deloadPctRow(options: mesocycleDeloadRepChipOptions, selection: deloadRepsBinding)
                    }
                }
                prowRow {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Sets — % of usual")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        deloadPctRow(options: mesocycleDeloadSetsChipOptions, selection: deloadSetsBinding)
                    }
                }
                prowRow {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Weight — % of usual")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        deloadPctRow(options: mesocycleDeloadWeightChipOptions, selection: deloadWeightBinding)
                    }
                }
            } else {
                setNoteText("Turn Mesocycle on to set up your training blocks, hard weeks, and deload.")
            }
        }
        .padding(PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 31 (UM-17): the ScrollView + margin + clearance
        // live INSIDE this shared view (single owner), so the
        // Settings push carries identical chrome. Callers push
        // this view bare. Patch 73 (SH-02): the custom
        // "Back"+"Done" toolbar pair is replaced by the shared
        // `.sheet-top` chrome. Patch 113 (auto-save): no
        // trailing Done and no guarded back action — every
        // control saves on change, so Back is a plain dismiss
        // and the edge swipe-back has nothing to discard.
        .platonSheetTopChrome(title: "Mesocycle")
        // Owned by this shared view, not by each call site: the
        // chrome lives inside the view (Patch 73, SH-02), so
        // every push carries the same `.sheet-top` bar.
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
    /// Patch 255 (rec 6): called after a successful save (or
    /// override clear) so the weekly check-in flow can record
    /// the check-in on save instead of on opening the editor.
    /// Nil from Settings — behaviour there is unchanged.
    var onSaved: (() -> Void)? = nil

    @Environment(\.modelContext) private var modelContext

    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]

    /// The weight the TDEE and macro math may use: the rolling
    /// median once at least 3 distinct days in the last 7 carry a
    /// weigh-in, else nil. The weight entered once at profile setup
    /// never feeds this math (Dec 6, 2026 decision).
    private var calculationWeight: Double? {
        Platon.tdeeWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date()
        )
    }

    @State private var calorieText = ""
    @State private var proteinText = ""
    @State private var carbsText = ""
    @State private var fatText = ""
    @State private var isHolding = false
    @State private var savedMessage: String?
    @State private var loaded = false
    // Patch 118 (F52): the hold threshold is driven by an explicit
    // timer (see beginHold/completeHold below), not by the
    // long-press gesture's `performing` closure — on the phone,
    // holding past 0.8s did nothing and the alert appeared only
    // on release, via the tap path (Dec 9 device evidence).
    @State private var holdTask: Task<Void, Never>?
    @State private var holdDidSave = false
    @State private var targetsAlert: TargetsSaveAlert?

    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var targetsKeyboardHeight: CGFloat = 0
    @State private var isTargetsKeyboardUp = false

    /// Patch 114.1: the second keyboard signal, from UIKit's
    /// keyboard notifications (see the `.onReceive` pair below).
    /// The layout-guide gate above can stick true after the
    /// keyboard dismisses — Dec 9 screenshot: keyboard down,
    /// floating pills still visible mid-page. `WillHide` fires
    /// on every dismissal, including the Done pill's
    /// resignFirstResponder, even when no layout pass follows.
    @State private var isTargetsKeyboardUpByNotification = false

    /// The floating pills show only while BOTH keyboard signals
    /// agree the keyboard is up. A stuck-true guide alone can
    /// no longer strand them on screen with the keyboard down,
    /// and the in-flow pills/hint below hide on this same
    /// signal, so exactly one copy is ever visible.
    private var isFloatingTargetsPillsVisible: Bool {
        isTargetsKeyboardUp && isTargetsKeyboardUpByNotification
    }

    /// The floating pills' lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.
    private var targetsKeyboardLift: CGFloat {
        targetsKeyboardHeight > 0.5 ? targetsKeyboardHeight : 0
    }

    /// Patch 31 (SN-5c): the saved message has ONE source — the two
    /// `save()` success sites below both use it.
    private static let savedMessageText = "Saved — your override is now used on the Nutrition tab."

    /// Patch 118 (F52): the two save popups share one dialog site
    /// on the outer view — the tap path's Save/Cancel dialog, and
    /// the hold path's confirmation-only popup. The hold never
    /// presents the Save/Cancel dialog: the hold is the
    /// confirmation.
    private enum TargetsSaveAlert {
        case confirmOverride
        case holdSaved
        /// Patch 206 (F201): clearing the override asks first.
        case confirmClear
    }

    /// Patch 118 (F52): the dialog title follows the pending popup
    /// kind — the tap path asks, the hold path confirms.
    private var targetsAlertTitle: String {
        switch targetsAlert {
        case .confirmOverride: return "Save this override?"
        case .holdSaved: return "Confirmed"
        case .confirmClear: return "Use the recommendation instead?"
        case nil: return ""
        }
    }

    /// Patch 118 (F52): the hold-to-save duration — the single
    /// source for the progress-bar animation, the long-press
    /// gesture, and the hold timer, so the bar and the
    /// threshold can never drift apart.
    private static let holdToSaveDuration: TimeInterval = 0.8

    private var hasOverride: Bool {
        // Patch 374: same sane test PlatonTargets applies, so
        // this page never claims an override Nutrition ignores.
        guard let custom = profile.customCalorieCenter, custom.isFinite,
              (800...8000).contains(custom),
              let protein = profile.customProteinTop, protein.isFinite, protein > 0,
              let carbs = profile.customCarbsTop, carbs.isFinite, carbs > 0,
              let fat = profile.customFatTop, fat.isFinite, fat > 0 else { return false }
        return true
    }

    /// Patch 206 (W5-24): some-but-not-all custom fields set
    /// (import/corruption) — clearable from this page too.
    private var hasPartialOverride: Bool {
        !hasOverride && (profile.customCalorieCenter != nil
            || profile.customProteinTop != nil
            || profile.customCarbsTop != nil
            || profile.customFatTop != nil)
    }

    /// Patch 206 (F210) VETO-FLAG: sane calorie bounds.
    /// Outside 800–8,000 cal the field is invalid and Save
    /// stays disabled; nothing is clamped or rewritten.
    private static let calorieRange: ClosedRange<Double> = 800...8000

    private var calorieOutOfRange: Bool {
        guard let value = parsed(calorieText) else { return false }
        return !Self.calorieRange.contains(value)
    }

    private var recommendationCenter: Double? {
        PlatonTargets.recommendationCalorieCenter(profile: profile, weightLbs: calculationWeight)
    }

    private var recommendationMacros: (protein: Double, carbs: Double, fat: Double)? {
        PlatonTargets.recommendationMacroTargets(profile: profile, weightLbs: calculationWeight)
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
            || calorieOutOfRange
    }

    /// Patch 193 (F133): the clear signal is a blank CALORIE field
    /// alone. Since Patch 106 (F18) the macro texts are
    /// display-only and never clearable, so requiring all four
    /// texts empty made the clear path unreachable: clearing
    /// calories left stale macro text behind, and Save froze
    /// the recommendation as a new override instead of
    /// clearing. The macro texts are never read by `save()`
    /// (F18) and never displayed (the locked rows show the
    /// split/recommendation), so only the one editable field
    /// can signal "return to the recommendation" — exactly
    /// what the on-screen hint says. Blank means trimmed-empty
    /// only: an invalid entry ("abc", 0) is not blank and
    /// never clears (see `hasInvalid` / `canSave`).
    private var calorieBlank: Bool {
        calorieText.trimmingCharacters(in: .whitespaces).isEmpty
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
        guard let calories = parsed(calorieText), !calorieOutOfRange else { return nil }
        return GoalMacroSplit.split(for: profile.goal).macros(calories: cappedInt(calories))
    }

    /// Patch 374: macros the locked rows display — stored
    /// values while the calorie field is unchanged, split
    /// preview once calories are edited.
    private var displayedOverrideMacros: (protein: Int, carbs: Int, fat: Int)? {
        if let stored = profile.customCalorieCenter,
           let entered = parsed(calorieText),
           abs(entered - stored) < 0.5,
           let protein = profile.customProteinTop,
           let carbs = profile.customCarbsTop,
           let fat = profile.customFatTop {
            return (cappedInt(protein), cappedInt(carbs), cappedInt(fat))
        }
        return splitComputedMacros
    }

    /// Recomputes every macro field from the current calorie
    /// field, via the goal split (Patch 106, F18: macros are
    /// locked to the split — only calories are editable).
    /// Called only from the calorie field's binding (a user
    /// edit), never from load/save/clear, which write the
    /// @State directly. No-op when the calorie field holds no
    /// valid number: stale computed text is left alone rather
    /// than wiped, and the locked rows fall back to the
    /// recommendation.
    private func applySplitComputedMacros() {
        guard let computed = splitComputedMacros else { return }
        proteinText = "\(computed.protein)"
        carbsText = "\(computed.carbs)"
        fatText = "\(computed.fat)"
    }

    /// Calorie field binding: a user edit recomputes the macro
    /// fields live. Programmatic writes (load, save, clear)
    /// assign `calorieText` directly and do not trigger a
    /// recompute.
    private var calorieFieldBinding: Binding<String> {
        Binding(get: { calorieText }, set: {
            calorieText = $0
            // Patch 206 (W5-17): an edit makes the Saved
            // message stale — clear it.
            savedMessage = nil
            applySplitComputedMacros()
        })
    }

    /// Macro ranges derived from the final calorie centre, used to
    /// fill in any macro the user leaves blank. When the calorie
    /// field holds a value, the override path applies (Patch 49):
    /// the goal percentage split at the entered calories, as
    /// degenerate ranges so the existing upper-bound save code
    /// writes the split values; no weigh-in-derived weight is needed.
    /// When the calorie field is blank, the previous behaviour is
    /// unchanged: the TRUE picker-only recommendation centre with
    /// the weight-based engine ranges, so a blank calorie field
    /// never silently re-derives macros from the override. Nil
    /// when there is no calorie centre or (for the engine branch)
    /// no weigh-in-derived weight to derive from.
    private var derivedMacros: (protein: ClosedRange<Int>, fat: ClosedRange<Int>, carbs: ClosedRange<Int>)? {
        if let computed = splitComputedMacros {
            return (
                protein: computed.protein...computed.protein,
                fat: computed.fat...computed.fat,
                carbs: computed.carbs...computed.carbs
            )
        }
        guard let center = recommendationCenter,
              let weight = calculationWeight else { return nil }
        // Patch 374: coherent point, not range tops.
        let point = recommendedMacroTargets(calorieCenter: cappedInt(center), weightLbs: weight, goal: profile.goal)
        return (
            protein: point.protein...point.protein,
            fat: point.fat...point.fat,
            carbs: point.carbs...point.carbs
        )
    }

    private var canSave: Bool {
        if hasInvalid { return false }
        // Patch 374: no edit, no save — a no-edit hold used to
        // silently rewrite stored check-in macros to split
        // macros under unchanged calories.
        if !isDirty { return false }
        if calorieBlank { return hasOverride || hasPartialOverride }
        guard parsed(calorieText) ?? recommendationCenter != nil else { return false }
        // Saving can do nothing only when macros cannot be derived:
        // with no weigh-in-derived weight and no entered calories,
        // derived macros are unavailable.
        return derivedMacros != nil
    }

    private var saveHint: String? {
        if calorieOutOfRange {
            return "Enter calories between 800 and 8,000, or leave the field blank to use the recommendation."
        }
        if hasInvalid { return "Check the values — enter numbers greater than zero, or leave a field blank. Decimals are accepted." }
        if calorieBlank && !hasOverride && !hasPartialOverride {
            return "No override is set. Enter values above to set one, or complete your profile to see a recommendation."
        }
        if !calorieBlank && derivedMacros == nil && calculationWeight == nil {
            return "Enter calories, or log your weight for a few days so the macros can be worked out from your weight trend."
        }
        if !calorieBlank && parsed(calorieText) == nil && recommendationCenter == nil {
            return "Log your weight for a few days to get a recommendation to override from."
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Patch 265 (P1-20): wording matches the actual data
            // path — logged cardio AND logged steps now inform
            // the measured-activity blend (7+ measured days in
            // the last 28, per-day caps, workout steps never
            // double-counted; below that the activity picker
            // stands). Apple Health still syncs nothing in this
            // build (dormant HealthKit, P1-18).
            // Patch 59 (N-04): `.set-note` — faint 14/500,
            // line-height 1.45.
            setNoteText("Your starting estimate comes from your profile and activity level. Logged cardio and steps can only raise it, never drag it down — unlogged activity is unmeasured, not zero. The weekly check-in does the real calibrating, from what you actually ate and how your weight trend moved over 28 days. Apple Health is not connected in this build, so log steps by hand for them to count. Override targets here only if you have a specific target in mind.")

            // Patch 67 (V-73): JS `renderNutOverridePanel`
            // (L42258–42273) — four `.prow` rows (Calories /
            // Protein / Carbs / Fat, values muted 600; the
            // macro values are the range TOPS, as
            // `recommendationMacroTargets` returns) + the one
            // `.set-note` verbatim. NO selection, checkmark,
            // or tap: the recommendation is display-only here;
            // clearing an override is the "Use the
            // recommendation instead" button below. The two
            // extra set-notes (picker-only, override-in-use)
            // and the combined-summary selectable row are
            // gone. With no recommendation, the JS empty-state
            // set-note is shown instead.
            setSectionHeading("Recommendation")
            if let center = recommendationCenter, let macros = recommendationMacros {
                prowRow {
                    PlatonLabeledRow(label: "Calories") {
                        Text("\(cappedInt(center)) Cal")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                prowRow {
                    PlatonLabeledRow(label: "Protein") {
                        Text("\(cappedInt(macros.protein)) g")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                prowRow {
                    PlatonLabeledRow(label: "Carbs") {
                        Text("\(cappedInt(macros.carbs)) g")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                prowRow {
                    PlatonLabeledRow(label: "Fat") {
                        Text("\(cappedInt(macros.fat)) g")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                setNoteText("The calorie figure is the center of your target range (±50 Cal). Protein, carbs and fat are one set that adds up to that center; the Full Breakdown shows the flexible range around each.")
            } else {
                // No recommendation: profile inputs complete but too
                // little weigh-in data yet, or the profile itself is
                // incomplete — say which, so the note never sends
                // the user to fix something that is already done.
                if profile.sex != nil, profile.ageYears != nil, profile.heightInches != nil {
                    setNoteText("Your recommendation is calculated from your 7-day weight trend. Log your weight for a few days and it'll appear here.")
                } else {
                    setNoteText("Complete your profile to see a recommendation.")
                }
            }

            // Patch 59 (N-02/N-03): `.set-sec` heading + one
            // `.prow` per override field (label left, `.pinput`
            // + `.punit` right). No card wrapper, no Dividers.
            setSectionHeading("Override")
            overrideField(
                label: "Override target calorie intake",
                text: calorieFieldBinding,
                placeholder: recommendationCenter.map { "\(cappedInt($0))" } ?? "e.g. 1720",
                unit: "calories"
            )
            // Patch 106 (F18): protein, carbs, and fat are locked
            // to the goal split at the entered calories — display
            // only, never typed.
            // Patch 374: when the calorie field still holds the
            // stored override, show the STORED macros (which may
            // be check-in macros), not split macros the page
            // would write on save. Editing calories previews
            // the split that save would apply.
            overrideLockedField(
                label: "Protein",
                value: displayedOverrideMacros.map { "\($0.protein)" } ?? "—",
                unit: "g"
            )
            overrideLockedField(
                label: "Carbs",
                value: displayedOverrideMacros.map { "\($0.carbs)" } ?? "—",
                unit: "g"
            )
            overrideLockedField(
                label: "Fat",
                value: displayedOverrideMacros.map { "\($0.fat)" } ?? "—",
                unit: "g"
            )
            // N-05/N-07 EXCLUDED (unavailable): hint-text styling
            // is left exactly as it was — do not restyle.
            Text("Only calories can be changed — protein, carbs and fat follow your goal split automatically. Leave calories blank to return to the recommendation.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)

            if let hint = saveHint {
                Text(hint)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
            }

            saveChangesButton
                // Patch 105: one combined disabled call (a second
                // `.disabled` would be shadowed) — the button
                // stays in the layout, invisible and untappable,
                // while the keyboard is up, so the content size
                // never jumps; the floating copy above the
                // keyboard is the live one. The confirmation
                // dialog lives on the outer view (see the body
                // chain), so it presents from either copy.
                // Patch 114.1: gated on the combined keyboard
                // signal, so a stuck guide cannot hide it.
                .disabled(!canSave || isFloatingTargetsPillsVisible)
                .opacity(isFloatingTargetsPillsVisible ? 0 : 1)
                .accessibilityHidden(isFloatingTargetsPillsVisible)
            Text("Press and hold to save, or tap and then confirm, so an accidental tap cannot change your targets.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                // Patch 114.1: hidden with the pills it sits
                // between while the floating stack is live — the
                // stack is bottom-aligned to this content, so it
                // lands on this text, and the translucent pill
                // let it show through. Stays in layout, no jump.
                .opacity(isFloatingTargetsPillsVisible ? 0 : 1)
                .accessibilityHidden(isFloatingTargetsPillsVisible)

            if hasOverride || hasPartialOverride {
                // Patch 67 (V-83): `.pf-skip` (governing
                // L2609–2615): full width, surface bg, TEXT
                // color (not accent), 700/16, min-height 52,
                // padding 14/20, radius 99. The shared
                // secondary style renders accent text, so this
                // one button uses the local style below; its
                // geometry is identical to the shared button.
                // Patch 206 (F201): confirmation first — this
                // page is exempt from auto-save precisely so one
                // tap cannot change targets.
                Button("Use the recommendation instead") {
                    targetsAlert = .confirmClear
                }
                .buttonStyle(PlatonButtonStyle(isPrimary: false, isGhost: true))
                // Patch 114 (F51): hidden while the keyboard is up,
                // mirroring the in-flow Save button above — the
                // floating copy in the overlay below is the live
                // one, and this copy stays in the layout (no
                // content-size jump) but invisible and
                // untappable, so the floating Save + Done row can
                // never cover it. Patch 114.1: gated on the
                // combined keyboard signal, like the Save button.
                .disabled(isFloatingTargetsPillsVisible)
                .opacity(isFloatingTargetsPillsVisible ? 0 : 1)
                .accessibilityHidden(isFloatingTargetsPillsVisible)
            }

            if let savedMessage {
                Text(savedMessage)
                    .font(.system(size: PlatonType.sub, weight: .medium))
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
        // Patch 206 (W5-23): a hold interrupted by navigation
        // must not complete the save from its timer.
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
            isHolding = false
        }
        // Patch 105: the save confirmation lives here, on the
        // outer view, so it presents whether the tap came from
        // the in-flow button or the floating copy (moved
        // verbatim from the button chain).
        // Patch 118 (F52): one dialog site for BOTH save paths.
        // The tap path shows the Save/Cancel confirmation; the
        // hold path shows a confirmation-only popup ("Confirmed"
        // + the saved message, one OK button) — never a
        // Save/Cancel question, because the hold is the
        // confirmation. A second dialog overlay on this same
        // view would not reliably present, so the kind enum
        // above is the single source of truth.

        // Patch 105: the keyboard's overlap with this page and
        // whether the keyboard is up at all, reported by
        // `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption. Visibility is driven
        // by keyboard-up (see `isFloatingTargetsPillsVisible`,
        // Patch 114.1: the guide signal AND the notification
        // signal must agree): the container shrinks to the
        // keyboard's top edge, so the overlap alone reads zero
        // once the keyboard settles.
        // Host note: this fixed VStack is the scroll content of
        // the parent `NutritionDetailPage`'s ScrollView — the
        // reader and the overlay share this view's frame, so the
        // lift self-corrects for scroll position; below-fold
        // fields still need a scroll to reach, which is a
        // separate layout question (flagged, not redesigned).
        .background(KeyboardOverlapReader(overlap: $targetsKeyboardHeight, isKeyboardUp: $isTargetsKeyboardUp))
        // Patch 114.1 (F51 follow-up): the second keyboard
        // signal for the combined gate above. The shared reader
        // itself is untouched — this view only — so every other
        // Patch 105 surface keeps its existing behavior.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isTargetsKeyboardUpByNotification = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isTargetsKeyboardUpByNotification = false
        }
        // Patch 105: the floating pills, offset to sit directly
        // above the keyboard — the reported overlap plus a 12pt
        // gap — with the page margin on the sides. Patch 118.1
        // (F55): the floating stack is the Done pill only; the
        // floating Save copy was removed, so while typing only
        // Done shows and the in-flow Save returns when Done
        // dismisses the keyboard. The stack exists only while
        // the keyboard is up. `.offset` (not padding) carries
        // the lift, so only the button's own rect is tappable.
        // No toolbar of any kind — the Patch 91.7 ban stands.
        .overlay(alignment: .bottom) {
            if isFloatingTargetsPillsVisible {
                // Patch 118.1 (F55): while typing — the keyboard
                // is up, which is the only time this stack
                // exists — the floating stack shows only the
                // Done pill. The Save copy and the
                // recommendation action stay in-flow: both hide
                // while the keyboard is up (see their modifiers
                // above) and return when Done dismisses it, so
                // no floating pill covers the rows mid-page.
                // The 114/114.1 gate, lift, and shared reader
                // are untouched.
                HStack(alignment: .bottom, spacing: 10) {
                    Spacer()
                    targetsDonePill
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(targetsKeyboardLift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
                // Patch 252: lift animation scoped to the floating
                // button(s) — container-level animation (Patch 104.3/105)
                // cross-faded scroll content while the keyboard settled,
                // ghosting/duplicating rows and the in-flow button
                // (user videos Dec 15, 2026; same root as Patch 129).
                .animation(PlatonMotion.keyboard, value: targetsKeyboardLift)
            }
        }
        // Patch 126 (P10): the save confirmation is a custom
        // centered dialog above the floating pills, not a system
        // alert. One dialog site for both save paths (see the
        // TargetsSaveAlert enum): the tap path asks Save/Cancel,
        // the hold path confirms only.
        .overlay {
            if let kind = targetsAlert {
                // Patch 152 (F108): dismissal by scrim/× runs
                // this same `onClose`, so it resets `holdDidSave`
                // here too — a scrim-dismissed Confirmed dialog
                // no longer leaves a dead-tap Save. The OK
                // button's own reset below stays as the
                // acknowledged-dismissal path.
                PlatonPopDialog(title: targetsAlertTitle, onClose: { holdDidSave = false; targetsAlert = nil }) {
                    VStack(alignment: .leading, spacing: 0) {
                        switch kind {
                        case .confirmOverride:
                            Text("Your nutrition targets on the Nutrition tab will use these values.")
                                .font(.system(size: PlatonType.body))
                                .lineSpacing(PlatonType.body * 0.55)
                                .padding(.top, 8)
                            Button("Save") {
                                save()
                                targetsAlert = nil
                            }
                            .platonPopStart()
                            .padding(.top, 11)
                            Button("Cancel") { targetsAlert = nil }
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.text)
                                .padding(PlatonLayout.dialogButtonPad)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                                .padding(.top, 11)
                        case .confirmClear:
                            Text("Your hand-set override will be cleared and the recommendation used again. Unsaved edits in the field will also be discarded.")
                                .font(.system(size: PlatonType.body))
                                .lineSpacing(PlatonType.body * 0.55)
                                .padding(.top, 8)
                            Button("Use recommendation") {
                                clearOverride()
                                targetsAlert = nil
                            }
                            .platonPopStart()
                            .padding(.top, 11)
                            Button("Cancel") { targetsAlert = nil }
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.text)
                                .padding(PlatonLayout.dialogButtonPad)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                                .padding(.top, 11)
                        case .holdSaved:
                            Text(savedMessage ?? Self.savedMessageText)
                                .font(.system(size: PlatonType.body))
                                .lineSpacing(PlatonType.body * 0.55)
                                .padding(.top, 8)
                            Button("OK") {
                                holdDidSave = false
                                targetsAlert = nil
                            }
                            .platonPopStart()
                            .padding(.top, 11)
                        }
                    }
                }
            }
        }
    }

    /// The "Save changes (hold)" button (Patch 105): the tap
    /// alternative, hold-to-save gesture, styling, and
    /// accessibility wording for the in-flow copy. Patch 118.1
    /// (F55) removed the floating copy — while the keyboard is
    /// up only the Done pill floats. The confirmation dialog
    /// lives on the outer view.
    ///
    /// Patch 118 (F52): two changes. (1) The hold-progress bar
    /// now overlays the whole pill instead of living in the
    /// label's background — the old placement measured the
    /// text frame, so the bar struck through the label. (2)
    /// The threshold is driven by an explicit timer started
    /// on press-down, not by the long-press gesture's
    /// `performing` closure, which does not fire on the phone
    /// in this Button + onLongPressGesture configuration
    /// (Dec 9 device evidence: holding past 0.8s did nothing;
    /// the alert appeared only on release, via the tap path).
    /// The timer and the gesture's `performing` closure both
    /// call `completeHold()`; its guard lets exactly one save
    /// happen per press.
    private var saveChangesButton: some View {
        Button(action: {
            // Patch 31 (UM-19, assistant-chosen): the tap
            // alternative to hold-to-save. A single tap does
            // NOT save directly — it shows a confirmation, so
            // an accidental tap still cannot change targets.
            // Patch 118 (F52): suppressed when this press
            // already saved via the hold, so releasing after
            // a completed hold never raises the Save/Cancel
            // dialog the hold just replaced.
            if canSave, !holdDidSave {
                // Patch 295: blank calories CLEARS the
                // override — the dialog must say so, not
                // "Save this override?".
                targetsAlert = calorieBlank ? .confirmClear : .confirmOverride
            }
        }) {
            Text(isHolding ? "Keep holding…" : "Save changes (hold)")
                .frame(maxWidth: .infinity)
        }
        .platonPrimary()
        // Patch 118 (F52): the hold-progress bar, overlaying
        // the pill itself. The bar measures the pill frame
        // (GeometryReader over the whole button), fills
        // left→right over the hold duration, and sits flush
        // with the pill's bottom edge, clipped to the capsule
        // so its ends follow the pill's curve — clear of the
        // label at every point of the hold. Hit testing stays
        // with the button.
        .overlay {
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.white.opacity(0.35))
                    .frame(width: isHolding ? geo.size.width : 0, height: 3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .animation(.linear(duration: isHolding ? Self.holdToSaveDuration : 0.15), value: isHolding)
            }
            .clipShape(Capsule())
            .allowsHitTesting(false)
        }
        .accessibilityLabel("Save changes")
        .accessibilityHint("Press and hold for 0.8 seconds to save, or tap once and confirm in the dialog that follows.")
        .onLongPressGesture(minimumDuration: Self.holdToSaveDuration, pressing: { pressing in
            // Patch 118 (F52): the `pressing` callback is the
            // half of this gesture that provably fires on the
            // phone (the label and bar already tracked it) —
            // it starts the threshold timer on press-down and
            // cancels it on release. The threshold itself is
            // the timer's job, not the gesture's.
            if pressing {
                beginHold()
            } else {
                cancelHold()
            }
        }) {
            // Patch 118 (F52): kept as the second threshold
            // path — on a device where the gesture does fire,
            // this completes the hold; where it does not, the
            // timer already did. `completeHold()` lets only
            // the first call through.
            completeHold()
        }
    }

    /// Patch 118 (F52): press-lifecycle helpers for
    /// hold-to-save. `beginHold` runs on press-down; it arms
    /// the threshold timer. `cancelHold` runs on release and
    /// stands the timer down. `completeHold` is the single
    /// threshold entry point for both the timer and the
    /// gesture's `performing` closure — the `holdDidSave`
    /// guard lets exactly one of them save per press.
    private func beginHold() {
        holdDidSave = false
        isHolding = true
        holdTask?.cancel()
        holdTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(Self.holdToSaveDuration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { completeHold() }
        }
    }

    private func cancelHold() {
        isHolding = false
        holdTask?.cancel()
        holdTask = nil
        // NOTE: `holdDidSave` is deliberately NOT reset here.
        // The tap action fires after release, and if the reset
        // ran before it, a completed hold would raise the
        // Save/Cancel dialog on release. It resets on the next
        // press-down, when the hold confirmation is
        // acknowledged, and when the dialog is dismissed
        // (Patch 152, F108).
    }

    private func completeHold() {
        guard canSave, !holdDidSave else { return }
        holdDidSave = true
        // Patch 331: "Confirmed" only when it actually saved.
        if save() { targetsAlert = .holdSaved }
    }

    /// The floating Done pill (Patch 105): capsule styling
    /// matching Patch 104.3's pills. The fields are
    /// `PlatonPInput`s with no focus binding exposed, so the
    /// pill uses the global resign action; it never saves.
    private var targetsDonePill: some View {
        // Patch 206 (F169): the shared Done pill.
        PlatonDonePill {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// Patch 59 (N-03): one `.prow` per field — label left
    /// (shared `PlatonLabeledRow`, 16/600), `.pinput` field +
    /// `.punit` label right ("calories"/"g").
    /// Locked macro row (Patch 106, F18): the value is computed
    /// from the calories/split, never typed. Same `.prow` chrome
    /// as `overrideField`, value as text instead of an input.
    private func overrideLockedField(label: String, value: String, unit: String) -> some View {
        prowRow {
            PlatonLabeledRow(label: label) {
                HStack(spacing: 7) {
                    Text(value)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                        .monospacedDigit()
                        .frame(minWidth: 44, alignment: .trailing)
                    // Patch 106.5 (F42): the unit is plain text,
                    // not a unit pill — a pill here reads as an
                    // editable field, and these values cannot
                    // be changed.
                    Text(unit)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                }
            }
        }
    }

    private func overrideField(label: String, text: Binding<String>, placeholder: String, unit: String) -> some View {
        prowRow {
            PlatonLabeledRow(label: label) {
                HStack(spacing: 7) {
                    PlatonPInput(placeholder: placeholder, text: text)
                    PlatonUnitPill(text: unit)
                }
            }
        }
    }

    @discardableResult
    private func save() -> Bool {
        if calorieBlank {
            return clearOverride()
        }
        // Patch 106 (F18): only calories are overridable — the
        // macros always follow the goal split at the entered
        // calories (or the recommendation centre). Typed macro
        // values are never read.
        guard let center = parsed(calorieText) ?? recommendationCenter,
              let derived = derivedMacros else {
            // Never return silently: the button is disabled in this
            // state, but a save attempt must still say why it
            // could not save.
            savedMessage = "Could not save — enter calories, or log your weight for a few days so the macros can be worked out from your weight trend."
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
        // Patch 374: roll back on save failure, like the
        // check-in flow — mutated values must not ride a later
        // unrelated save into storage.
        let prior = (profile.customCalorieCenter, profile.customProteinTop,
                     profile.customCarbsTop, profile.customFatTop)
        profile.customCalorieCenter = center
        profile.customProteinTop = Double(derived.protein.upperBound)
        profile.customCarbsTop = Double(derived.carbs.upperBound)
        profile.customFatTop = Double(derived.fat.upperBound)
        guard modelContext.platonSaveChecked() else {
            profile.customCalorieCenter = prior.0
            profile.customProteinTop = prior.1
            profile.customCarbsTop = prior.2
            profile.customFatTop = prior.3
            savedMessage = "Could not save — your targets were not changed. Try again."
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
        calorieText = center.cleanNumber
        proteinText = (profile.customProteinTop ?? 0).cleanNumber
        carbsText = (profile.customCarbsTop ?? 0).cleanNumber
        fatText = (profile.customFatTop ?? 0).cleanNumber
        savedMessage = Self.savedMessageText
        onSaved?()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        return true
    }

    @discardableResult
    private func clearOverride() -> Bool {
        let prior = (profile.customCalorieCenter, profile.customProteinTop,
                     profile.customCarbsTop, profile.customFatTop)
        profile.customCalorieCenter = nil
        profile.customProteinTop = nil
        profile.customCarbsTop = nil
        profile.customFatTop = nil
        guard modelContext.platonSaveChecked() else {
            profile.customCalorieCenter = prior.0
            profile.customProteinTop = prior.1
            profile.customCarbsTop = prior.2
            profile.customFatTop = prior.3
            savedMessage = "Could not clear — your override was not changed. Try again."
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
        calorieText = ""
        proteinText = ""
        carbsText = ""
        fatText = ""
        savedMessage = "Override cleared — the recommendation is used again."
        onSaved?()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        return true
    }
}

// MARK: - Patch 286: workout calendar export

/// Settings → Workout calendar. Adds the active program's
/// upcoming workouts to iOS Calendar (write-only EventKit,
/// permission asked only on the explicit tap, result always
/// stated plainly) or shares the same events as an .ics file
/// (no permission needed). Nothing is added silently, and
/// re-adding creates duplicates — write-only access cannot
/// read the calendar back to check, and the page says so.
private struct WorkoutCalendarDetailView: View {
    var programs: [TrainingProgram]

    @State private var weeks = 4
    @State private var startTime = Calendar.current.date(
        bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var durationMinutes = 60
    @State private var message: String?
    @State private var confirmAdd = false
    @State private var isAdding = false

    private var activeProgram: TrainingProgram? {
        programs.first(where: { $0.isActive })
    }

    private var events: [CalendarWorkoutEvent] {
        guard let program = activeProgram else { return [] }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: startTime)
        let names = Dictionary(
            ExerciseLibrary.loadAll().map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first })
        return calendarWorkoutEvents(
            days: program.days.map {
                CalendarScheduleDay(
                    weekday: $0.weekday, workoutName: $0.workoutName,
                    isRest: $0.isRest,
                    detailLines: $0.exercises.map {
                        "\(names[$0.exerciseId] ?? $0.exerciseId) — \($0.sets) set\($0.sets == 1 ? "" : "s")"
                    })
            },
            programName: program.name, weeks: weeks,
            hour: parts.hour ?? 17, minute: parts.minute ?? 0,
            durationMinutes: durationMinutes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            setSectionHeading("Workout calendar", isFirst: true)
            if let program = activeProgram {
                setNoteText("Put \(program.name) on your calendar. Pick how far ahead, what time workouts start, and how long they run — then add them to iOS Calendar or share an .ics file. Nothing is added until you tap.")
                Text("How far ahead")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                mesoPctRow(labels: ["4 weeks", "8 weeks", "12 weeks"],
                           selectedIndex: [4, 8, 12].firstIndex(of: weeks),
                           onSelect: { weeks = [4, 8, 12][$0] })
                PlatonLabeledRow(label: "Workout start time") {
                    PlatonDateField(date: $startTime, components: .hourAndMinute)
                }
                Text("Length")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                mesoPctRow(labels: ["45 min", "60 min", "90 min"],
                           selectedIndex: [45, 60, 90].firstIndex(of: durationMinutes),
                           onSelect: { durationMinutes = [45, 60, 90][$0] })
                setNoteText(events.isEmpty
                    ? "No upcoming training days in this range."
                    : "\(events.count) workout\(events.count == 1 ? "" : "s"), first \(events[0].start.formatted(date: .abbreviated, time: .shortened)), last \(events[events.count - 1].start.formatted(date: .abbreviated, time: .shortened)). Rest days are skipped.")
                Button(isAdding ? "Adding…" : "Add to iOS Calendar") {
                    confirmAdd = true
                }
                .platonPrimary()
                .disabled(events.isEmpty || isAdding)
                Button("Share .ics file") { shareICS() }
                    .platonSecondary()
                    .disabled(events.isEmpty)
                setNoteText("Adding asks iOS for write-only calendar permission — Platón can add these workouts but cannot read your calendar. Adding twice creates duplicates; delete the old set in Calendar first if you re-add.")
                if let message {
                    Text(message)
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                }
            } else {
                setNoteText("No active program yet. Pick or build a program on the Workout tab, then come back to put it on your calendar.")
            }
        }
        .confirmationDialog(
            "Add \(events.count) workout\(events.count == 1 ? "" : "s") to iOS Calendar?",
            isPresented: $confirmAdd, titleVisibility: .visible
        ) {
            Button("Add \(events.count) workout\(events.count == 1 ? "" : "s")") { addToCalendar() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Platón will ask for write-only calendar permission. It cannot read your calendar, and adding again later creates duplicates.")
        }
    }

    private func addToCalendar() {
        let toAdd = events
        guard !toAdd.isEmpty else { return }
        isAdding = true
        message = nil
        let store = EKEventStore()
        store.requestWriteOnlyAccessToEvents { granted, error in
            Task { @MainActor in
                isAdding = false
                guard granted else {
                    message = error == nil
                        ? "Calendar permission was not granted, so nothing was added. You can allow it in iOS Settings → Platón → Calendars, or share the .ics file instead."
                        : "Calendar permission failed (\(error!.localizedDescription)), so nothing was added. The .ics file still works."
                    return
                }
                guard let calendar = store.defaultCalendarForNewEvents else {
                    message = "No default calendar is set in iOS Calendar, so nothing was added. The .ics file still works."
                    return
                }
                var added = 0
                do {
                    for item in toAdd {
                        let event = EKEvent(eventStore: store)
                        event.title = item.title
                        event.startDate = item.start
                        event.endDate = item.end
                        event.notes = item.notes
                        event.calendar = calendar
                        try store.save(event, span: .thisEvent, commit: false)
                        added += 1
                    }
                    try store.commit()
                    message = "Added \(added) workout\(added == 1 ? "" : "s") to \(calendar.title)."
                } catch {
                    store.reset()
                    message = "Adding stopped after \(added) of \(toAdd.count) workout\(toAdd.count == 1 ? "" : "s") (\(error.localizedDescription)). Check Calendar before trying again — a retry can duplicate the ones that landed."
                }
            }
        }
    }

    private func shareICS() {
        let text = icsCalendar(events: events)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("platon-workouts.ics")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            message = "Could not write the .ics file (\(error.localizedDescription)). Nothing was shared."
            return
        }
        // UIKit presentation, Patch 122 pattern: no SwiftUI sheet.
        let controller = UIActivityViewController(
            activityItems: [url], applicationActivities: nil)
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow),
              var top = window.rootViewController else {
            message = "Could not open the share sheet. Nothing was shared."
            return
        }
        while let presented = top.presentedViewController { top = presented }
        top.present(controller, animated: true)
    }
}
