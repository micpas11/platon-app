import SwiftUI
import SwiftData
import UIKit

struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \WeighIn.date, order: .reverse) private var weighIns: [WeighIn]
    @Query(sort: \FoodEntry.date, order: .reverse) private var foodEntries: [FoodEntry]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query(sort: \HydrationEntry.date, order: .reverse) private var hydrationEntries: [HydrationEntry]
    @Query private var cycleStates: [CycleState]
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    /// Tab selection, owned by MainTabView: the Workout / Nutrition /
    /// check-in checklist rows switch to their tabs instead of
    /// being dead rows. Defaults to Dashboard when constructed
    /// standalone (previews).
    var tabSelection: Binding<Int> = .constant(2)

    @State private var selectedDay: Date = Date()
    @State private var showProfileSetup = false
    @State private var setupOffered = false

    /// TEMPORARY — Patch 44 (Nov 29, 2026): first-run setup is
    /// DISABLED while the parity pass runs. The setup wizard's
    /// step-2 rows are untappable in the simulator walk (Patches
    /// 37/42/43 did not fix it), and the user deferred the setup
    /// fix until the five tabs match the reference. While this
    /// flag is true, a fresh launch goes straight to the tabs
    /// with the blank profile `ensureProfile` inserts — honest
    /// empty states, nothing seeded. The program wizard never
    /// appears either: its flag is only set when setup finishes.
    /// REVERT (when the setup fix lands): delete this flag and
    /// restore the plain `if !setupOffered, ...` condition below.
    /// The no-skip-on-first-launch rule still stands for the
    /// finished app; this bypass exists only to unblock the
    /// parity loop. Settings → Profile editing is unaffected.
    private static let setupTemporarilyDisabled = true
    /// First-run program wizard (Patch 24 contract with Worker A):
    /// Worker A sets `platon.firstRunNeedsProgram` when first-run
    /// macros are confirmed, then dismisses setup. This flag is
    /// the wizard's trigger; the wizard itself clears it on
    /// finishing (see ProgramSetupWizardView.saveProgram).
    @AppStorage("platon.firstRunNeedsProgram") private var firstRunNeedsProgram = false
    @State private var showFirstRunWizard = false
    @State private var showWeighIn = false
    @State private var weighInText = ""

    private var profile: Profile? { profiles.first }
    private var cycleState: CycleState? { cycleStates.first }

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let start = calendar.startOfWeek(for: Date(), weekStart: profile?.weekStart ?? .monday)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var weekRangeLabel: String {
        guard let first = weekDays.first, let last = weekDays.last else { return "" }
        let firstLabel = first.formatted(.dateTime.month(.abbreviated).day())
        if Calendar.current.isDate(first, equalTo: last, toGranularity: .month) {
            return "\(firstLabel) – \(last.formatted(.dateTime.day()))"
        }
        return "\(firstLabel) – \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private var greeting: String {
        let period = Date().greetingPeriod
        if let name = profile?.firstName, !name.isEmpty {
            return "Good \(period), \(name)"
        }
        return "Good \(period)"
    }

    private var dateEyebrow: String {
        // Reference eyebrow ("SUNDAY, NOVEMBER 29"): weekday +
        // full date, uppercase, for today — the same date the
        // greeting is computed from. The week-view selection
        // does not move the header.
        Date().formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased()
    }

    /// Uniform active-day rule (Patch 31, SM-5, assistant-decided
    /// and identical in every worker's brief): a day counts as
    /// active if it has a WeighIn, a FoodEntry, a WorkoutSession,
    /// OR an ActivityLog of any kind. The predicate lives here, at
    /// the day-set construction — Streaks.swift only counts
    /// consecutive days in a set it is given, so it is untouched.
    /// The TDEE blend is unchanged: cardioCaloriesByDay below
    /// still counts cardio kinds only, per the delegated model.
    private var streak: Int {
        let loggedDays = Set(weighIns.map(\.date.dayStart) + foodEntries.map(\.date.dayStart) + sessions.map(\.date.dayStart) + activities.map(\.date.dayStart))
        return currentStreak(loggedDays: loggedDays, today: Date())
    }

    private var weighedInSelectedDay: Bool {
        weighIns.contains { $0.date.isSameDay(as: selectedDay) }
    }

    /// Any ActivityLog satisfies the Workout checklist item — a
    /// .bike Peloton ride included (SM-5 uniform rule). The
    /// subline wording is unchanged ("Completed").
    private var workoutDoneSelectedDay: Bool {
        sessions.contains { $0.date.isSameDay(as: selectedDay) }
            || activities.contains { $0.date.isSameDay(as: selectedDay) }
    }

    private var selectedDayCalories: Double {
        foodEntries.filter { $0.date.isSameDay(as: selectedDay) }.reduce(0) { $0 + $1.calories }
    }

    private var calorieTarget: Double? {
        guard let profile else { return nil }
        return PlatonTargets.calorieCenter(profile: profile, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
    }

    /// Logged cardio calories by day, built locally from the app's
    /// own ActivityLog records (grouped by startOfDay, calories
    /// summed) — the same cardio-kind filter Progress and Nutrition
    /// use. Only cardio kinds
    /// count (bike, treadmill, soccer, other cardio): ActivityLog
    /// has a `kind` field, and full/accessory workout records
    /// carry no calories in the Add Activity UI, so they
    /// contribute nothing either way. Steps are always [:] here:
    /// HealthKit is unentitled in this build and
    /// HealthKitService.fetchSteps returns empty, so steps are
    /// never faked and the service is never called from UI. The
    /// blend therefore reflects logged cardio only, falling back
    /// to picker-only below 7 active days (Logic's rule).
    private var cardioCaloriesByDay: [Date: Double] {
        var byDay: [Date: Double] = [:]
        for activity in activities {
            guard activity.kind == .bike || activity.kind == .treadmill
                    || activity.kind == .soccer || activity.kind == .otherCardio,
                  let calories = activity.calories else { continue }
            byDay[activity.date.dayStart, default: 0] += calories
        }
        return byDay
    }

    /// Check-in rows follow the selected day like everything
    /// else in the checklist card (Patch 31, UN-1i,
    /// assistant-chosen, flagged): due/missed are evaluated for
    /// the selected day's week, not for today. The onAppear reset
    /// (UM-1) makes the selected day today on every tab return,
    /// so the default view is unchanged.
    private var checkInDue: Bool {
        guard let profile else { return false }
        let weekday = Calendar.current.component(.weekday, from: selectedDay)
        guard weekday == profile.checkInWeekday else { return false }
        let weekStart = Calendar.current.startOfWeek(for: selectedDay, weekStart: profile.weekStart)
        return !checkIns.contains { $0.weekStartDate.isSameDay(as: weekStart) }
    }

    /// The scheduled check-in weekday has passed this week and no
    /// check-in is recorded for this week: the check-in can still
    /// be entered late from the Progress tab. Assistant-chosen
    /// definition (flagged): "missed" means the check-in date this
    /// week is strictly before today. Mutually exclusive with
    /// `checkInDue` (today is the check-in weekday).
    private var checkInMissed: Bool {
        guard let profile, !checkInDue else { return false }
        let weekStart = Calendar.current.startOfWeek(for: selectedDay, weekStart: profile.weekStart)
        guard !checkIns.contains(where: { $0.weekStartDate.isSameDay(as: weekStart) }) else { return false }
        let firstWeekday = profile.weekStart == .sunday ? 1 : 2
        let offset = (profile.checkInWeekday - firstWeekday + 7) % 7
        guard let checkInDate = Calendar.current.date(byAdding: .day, value: offset, to: weekStart) else { return false }
        return checkInDate.dayStart < selectedDay.dayStart
    }

    /// Completed count for the checklist card header ("N of M
    /// done"): the three always-rendered rows' existing done
    /// states, using the same expressions the rows use. The
    /// Weekly check-in row only ever renders undone (due or
    /// missed, with no check-in recorded that week), so it
    /// contributes 0. The denominator is the rendered-row
    /// count (`checklistRowCount`), not a hardcoded 4 — see
    /// that property. The rows' existing conditional gating
    /// is preserved.
    private var checklistDoneCount: Int {
        let nutritionDone = calorieTarget.map { selectedDayCalories >= $0 } ?? false
        return [weighedInSelectedDay, workoutDoneSelectedDay, nutritionDone].filter { $0 }.count
    }

    /// Denominator for the checklist card header: the number of
    /// rows actually rendered — the three always-rendered rows
    /// plus 1 only when the Weekly check-in row renders
    /// (`checkInDue` or `checkInMissed`, the same conditions
    /// the rows below use), so the header reads "0 of 3 done"
    /// in the 3-row state. Patch 48: no hardcoded 4.
    private var checklistRowCount: Int {
        3 + ((checkInDue || checkInMissed) ? 1 : 0)
    }

    private var enteredWeightLbs: Double? {
        guard let entered = Double(weighInText) else { return nil }
        let weightLbs = profile?.unitsWeight == .kilograms ? kgToLbs(entered) : entered
        guard (50...600).contains(weightLbs) else { return nil }
        return weightLbs
    }

    /// First-run program wizard gate (Patch 24, wizard-wiring
    /// only): present the wizard while the flag is set and no
    /// program exists; clear the flag without presenting if a
    /// program already exists. Never presents over first-run
    /// setup — when setup is showing, the caller re-checks once
    /// setup dismisses (see the `showProfileSetup` onChange), so
    /// the wizard never stacks on top of the setup sheet.
    private func updateFirstRunWizard() {
        guard firstRunNeedsProgram else {
            showFirstRunWizard = false
            return
        }
        if !programs.isEmpty {
            firstRunNeedsProgram = false
            showFirstRunWizard = false
            return
        }
        guard !showProfileSetup else { return }
        showFirstRunWizard = true
    }

    // Patch 27: the DEXA countdown tile lives in its own
    // @ViewBuilder so the compiler type-checks Dashboard's body
    // in pieces — one giant body expression timed out the
    // type-checker (CI: "unable to type-check in reasonable
    // time"). Wording, gating, and tap targets are unchanged.
    @ViewBuilder
    private var dexaCountdownTile: some View {
        if profile?.dexaEnabled == true, let dexaDate = profile?.dexaDate {
            // A past DEXA date never renders a negative countdown:
            // overdue wording with a tap target to Settings, where
            // the DEXA date is set. daysUntil itself returns
            // negatives by design (DEXALogic) and is not changed
            // here. Gating is unchanged: tile only when enabled
            // and a date exists.
            let days = daysUntil(from: Date(), to: dexaDate)
            if days < 0 {
                dexaOverdueTile
            } else {
                dexaUpcomingTile(days: days)
            }
        }
    }

    private var dexaOverdueTile: some View {
        NavigationLink(destination: SettingsView()) {
            PlatonCard {
                VStack(alignment: .leading, spacing: 2) {
                    Text("DEXA date passed")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Text("Set a new date in Settings")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("DEXA date passed — set a new date in Settings")
    }

    private func dexaUpcomingTile(days: Int) -> some View {
        // The non-overdue tile is tappable too (into Settings,
        // where the date is set), matching the overdue branch.
        // "0 days" reads as "Today".
        NavigationLink(destination: SettingsView()) {
            PlatonCard {
                VStack(alignment: .leading, spacing: 2) {
                    if days == 0 {
                        Text("Today")
                            .font(.system(size: PlatonType.hero, weight: .bold))
                        Text("DEXA is today")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(days)")
                            .font(.system(size: PlatonType.hero, weight: .bold))
                        Text(days == 1 ? "day to next DEXA" : "days to next DEXA")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(days == 0 ? "DEXA is today — open Settings" : "\(days) days to next DEXA — open Settings")
    }

    // Patch 31 (SH-4): body sections extracted into @ViewBuilder
    // helpers exactly as the Patch 27 DEXA extraction was done —
    // wording, gating, and tap targets identical. The DEXA helpers
    // above stay intact and are referenced from streakAndDexaRow.
    @ViewBuilder
    private var headerRow: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(dateEyebrow)
                    .font(.system(size: PlatonType.caption, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(greeting)
                    .font(.system(size: PlatonType.title, weight: .bold))
            }
            Spacer()
            // Pushed (one pattern): PhilosopherStubView is a
            // pushed page (Worker E converted it in Patch 24).
            NavigationLink(destination: PhilosopherStubView()) {
                // The philosopher's FACE, cropped to the face
                // like the test build (zoomed, focus near
                // the top of the portrait) — not a scroll.
                Group {
                    if let uiImage = UIImage(named: "philosopher") ?? UIImage(named: "PlatonAvatar") {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 40, height: 40)
                            .scaleEffect(2.2, anchor: UnitPoint(x: 0.5, y: 0.25))
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "scroll.fill")
                            .font(.system(size: PlatonType.title2))
                            .foregroundStyle(PlatonColor.accent)
                    }
                }
                .frame(width: 40, height: 40)
                .background(Circle().fill(PlatonColor.surfaceSecondary).frame(width: 44, height: 44))
            }
            .accessibilityLabel("Ask the philosopher")
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            NavigationLink(destination: SettingsView()) {
                Image(systemName: "gearshape")
                    .foregroundStyle(.primary)
                    .font(.system(size: PlatonType.title2))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(PlatonColor.surfaceSecondary))
            }
            .accessibilityLabel("Settings")
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    @ViewBuilder
    private var streakAndDexaRow: some View {
        // Patch 48: the streak is a FULL-WIDTH vertical card
        // (reference, DEXA off). The DEXA countdown, when it
        // renders, is a separate full-width card BELOW the
        // streak card, in the same PlatonCard style (see
        // dexaCountdownTile, unchanged). DEXA-below placement
        // is a JUDGMENT CALL, flagged in the Patch 48 report:
        // the v.126 reference has DEXA off, so no stacked or
        // side-by-side reference exists. The outer gate below
        // duplicates dexaCountdownTile's own gate so the
        // VStack holds no EmptyView (and no extra spacing)
        // when DEXA is off; the tile's internal gate remains
        // authoritative for what renders.
        VStack(spacing: PlatonLayout.gap) {
            PlatonCard {
                VStack(alignment: .leading, spacing: 12) {
                    // Flame icon in a circle tile (44pt, accent
                    // tint): accent, not amber — amber is
                    // warnings only.
                    ZStack {
                        Circle()
                            .fill(PlatonColor.accent.opacity(0.12))
                            .frame(width: 44, height: 44)
                        Image(systemName: "flame.fill")
                            .font(.system(size: PlatonType.title2))
                            .foregroundStyle(PlatonColor.accent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(streak)")
                            .font(.system(size: PlatonType.hero, weight: .bold))
                        Text("Day streak")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        // No native subline exists: the reference
                        // subline appears ONLY at streak 0. Above
                        // 0 there is no subline — none is invented.
                        if streak == 0 {
                            Text("Log food daily to build it")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if profile?.dexaEnabled == true, profile?.dexaDate != nil {
                dexaCountdownTile
            }
        }
    }

    @ViewBuilder
    private var cycleSection: some View {
        // Pill and first-log entry are mutually exclusive (UM-3):
        // a CycleState with logged starts shows the pill branch
        // only; an empty or absent state shows the entry branch
        // only. The pill gates itself internally — CyclePhasePill
        // (CycleViews.swift) renders only for Female + tracking
        // enabled + discreet off + a logged start — so this call
        // site adds no second gate (UM-2); the non-empty check
        // here only enforces exclusivity with the entry branch.
        if let profile, let cycleState, !cycleState.periodStarts.isEmpty {
            NavigationLink(destination: CycleTrackingView()) {
                CyclePhasePill(profile: profile, cycleState: cycleState)
            }
            .buttonStyle(.plain)
        } else if let profile, profile.sex == .female, profile.cycleTrackingEnabled,
                  cycleState?.periodStarts.isEmpty ?? true {
            // First-log entry point: cycle tracking is on
            // and sex is Female, but no CycleState exists
            // yet (or it holds no starts). Without this,
            // there is no way to reach the Cycle page
            // from the Dashboard: the only CycleState
            // insert in the app is inside CycleLogSheet,
            // reached only from that page. The push
            // already exists here
            // (pushed CycleTrackingView), so no seam is
            // needed. In discreet mode the entry shows no
            // phase detail — only the neutral "Cycle"
            // label — matching discreet semantics (phase
            // details hidden, tracking itself not hidden).
            NavigationLink(destination: CycleTrackingView()) {
                PlatonCard {
                    HStack {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(PlatonColor.accent)
                            .font(.system(size: PlatonType.title2))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cycle")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Text(profile.cycleDiscreetMode ? "Open cycle tracking" : "No period logged yet — log your first period")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cycle — log a period start")
        }
    }

    @ViewBuilder
    private var weekViewCard: some View {
        PlatonCard {
            VStack(spacing: 8) {
                PlatonSectionHeader(title: "This week", trailing: weekRangeLabel)
                HStack(spacing: 6) {
                    ForEach(weekDays, id: \.self) { day in
                        DayCircle(
                            day: day,
                            isSelected: day.isSameDay(as: selectedDay),
                            isToday: day.isSameDay(as: Date())
                        )
                        .onTapGesture { selectedDay = day }
                    }
                }
                if !selectedDay.isSameDay(as: Date()) {
                    Button("Back to today") { selectedDay = Date() }
                        .font(.system(size: PlatonType.sub))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
        }
    }

    @ViewBuilder
    private var checklistCard: some View {
        // Checklist: exactly Weight, Workout, Nutrition
        // (+ Weekly check-in when due). No Cardio row.
        // The check-in row is intended design (Patch 20
        // verification: Settings has a Check-in row and
        // Progress has the check-in sheet; the row
        // appears only on the check-in weekday when no
        // check-in is recorded that week), not a
        // checklist-rule violation. That conditional
        // gating is PRESERVED by the Patch 41 parity pass:
        // no not-due subline exists to render, so the row
        // is not forced visible on other days — only the
        // card header ("Today" + count) and row visuals
        // change. The header denominator equals the number
        // of rendered rows (Patch 48), so it reads 3 when
        // the check-in row is not rendered.
        PlatonCard {
            VStack(spacing: PlatonLayout.gap) {
                PlatonSectionHeader(title: "Today", trailing: "\(checklistDoneCount) of \(checklistRowCount) done")
                ChecklistRow(
                    title: "Weight",
                    subline: weighedInSelectedDay
                        ? "Logged for \(selectedDay.formatted(date: .abbreviated, time: .omitted))"
                        : "Not logged yet",
                    isDone: weighedInSelectedDay
                ) {
                    // A future week-view day can never
                    // receive a future-dated weigh-in:
                    // snap the selection back to today
                    // before opening the alert (the
                    // insert below also clamps to today
                    // as defence in depth). Assistant-
                    // chosen: snap, not block — the
                    // alert always logs for today.
                    if selectedDay.dayStart > Date().dayStart {
                        selectedDay = Date()
                    }
                    showWeighIn = true
                }
                Divider()
                ChecklistRow(
                    title: "Workout",
                    subline: workoutDoneSelectedDay
                        ? "Completed"
                        : "See the Workout tab",
                    isDone: workoutDoneSelectedDay
                ) { tabSelection.wrappedValue = 3 }
                Divider()
                ChecklistRow(
                    title: "Nutrition",
                    subline: calorieTarget.map {
                        "\(selectedDayCalories.cleanNumber) / \($0.cleanNumber) cal"
                    } ?? "\(selectedDayCalories.cleanNumber) cal logged",
                    isDone: calorieTarget.map { selectedDayCalories >= $0 } ?? false
                ) { tabSelection.wrappedValue = 1 }
                if checkInDue {
                    Divider()
                    ChecklistRow(
                        title: "Weekly check-in",
                        subline: selectedDay.isSameDay(as: Date()) ? "Due today" : "Due \(selectedDay.formatted(date: .abbreviated, time: .omitted))",
                        isDone: false
                    ) { tabSelection.wrappedValue = 4 }
                } else if checkInMissed {
                    Divider()
                    ChecklistRow(
                        title: "Weekly check-in",
                        subline: "Missed this week — enter it late",
                        isDone: false
                    ) { tabSelection.wrappedValue = 4 }
                }
            }
        }
    }

    @ViewBuilder
    private var dashboardContent: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            headerRow
            streakAndDexaRow
            cycleSection
            weekViewCard
            checklistCard
            if weighIns.isEmpty && foodEntries.isEmpty && sessions.isEmpty && activities.isEmpty && hydrationEntries.isEmpty {
                PlatonEmptyState(message: "No activity logged yet. Start with a weigh-in, a meal, or a workout.", systemImage: "sparkles")
            }
        }
    }

    /// Sheet/alert/onAppear/onChange wiring for the Dashboard
    /// root (SH-4): the same modifiers the body used to carry,
    /// applied to the ScrollView content so the body stays a
    /// short expression. Includes the UM-1 reset: selectedDay
    /// returns to today on every onAppear (every tab return),
    /// matching the Progress/Workout/Hydration resets.
    private func dashboardOverlays<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .sheet(isPresented: $showProfileSetup) {
                if let profile { ProfileSetupView(profile: profile, isFirstRun: true) }
            }
            // First-run program wizard: a SINGLE modal (one sheet
            // per flow). First-run mode is non-dismissible inside
            // the wizard itself (no Cancel, interactive-dismiss-
            // disabled); finishing clears the flag there.
            .sheet(isPresented: $showFirstRunWizard) {
                ProgramSetupWizardView(isFirstRun: true) { _ in }
            }
            .alert("Log weight", isPresented: $showWeighIn) {
                // The label follows the units preference, and the
                // value is converted to pounds (the stored unit)
                // before saving. Save stays disabled outside the
                // 50–600 lb range, as in the prototype popup.
                TextField("Weight (\(profile?.unitsWeight == .kilograms ? "kg" : "lb"))", text: $weighInText)
                    .keyboardType(.decimalPad)
                Button("Save") {
                    if let weightLbs = enteredWeightLbs {
                        // Never insert a future-dated weigh-in: clamp
                        // to today if the selected day is in the
                        // future (see the Weight row action above).
                        let weighInDate = selectedDay.dayStart > Date().dayStart ? Date() : selectedDay
                        modelContext.insert(WeighIn(date: weighInDate, weightLbs: weightLbs))
                        try? modelContext.save()
                        weighInText = ""
                    }
                }
                .disabled(enteredWeightLbs == nil)
                Button("Cancel", role: .cancel) { weighInText = "" }
            }
            .onAppear {
                // UM-1: reset the week-view selection to today on
                // every return to the Dashboard tab, so a stale
                // selected day never survives a tab switch.
                selectedDay = Date()
                // First run with no profile data: offer setup once.
                // Patch 44: temporarily disabled (see
                // `setupTemporarilyDisabled` above).
                if !Self.setupTemporarilyDisabled,
                   !setupOffered,
                   let profile, profile.sex == nil, profile.firstName.isEmpty {
                    setupOffered = true
                    showProfileSetup = true
                }
                // First-run program wizard: check on appear, and on
                // change below (flag, setup dismissal, program list).
                updateFirstRunWizard()
            }
            .onChange(of: firstRunNeedsProgram) { _, _ in updateFirstRunWizard() }
            .onChange(of: showProfileSetup) { _, _ in updateFirstRunWizard() }
            .onChange(of: programs.count) { _, _ in updateFirstRunWizard() }
    }

    var body: some View {
        NavigationStack {
            dashboardOverlays {
                ScrollView {
                    dashboardContent
                        .padding(PlatonLayout.margin)
                        .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .background(PlatonField())
                // Tab-root toolbar (UM-5): no opaque toolbar
                // background — the other four tab roots use the
                // same translucent bar; the opaque sheetBg
                // toolbar belongs to pushed pages via
                // platonPageTitle. Do not apply the pushed-page
                // helper here.
                // Patch 48: no navigation title — the v.126
                // reference has none. The NavigationStack stays.
            }
        }
    }
}

private struct DayCircle: View {
    var day: Date
    var isSelected: Bool
    var isToday: Bool

    var body: some View {
        VStack {
            Text(day, format: .dateTime.weekday(.abbreviated))
                .textCase(.uppercase)
                .font(.system(size: PlatonType.caption))
                // Selected-day weekday label adopts selected
                // styling (UN-1h): accent when selected, not
                // .secondary for every day.
                .foregroundStyle(isSelected ? PlatonColor.accent : .secondary)
            // UH-3: the circle is sized from the column width
            // available (flexible frame, max 38pt) instead of a
            // fixed 38pt, so 7 circles + spacing fit at 360pt
            // and at larger Dynamic Type. At 375pt the column
            // is ~38.1pt wide, so the 38pt appearance is kept.
            // Arithmetic: margins 20x2 + card padding 16x2 +
            // spacing 6x6 = 108pt of chrome; at 375pt the 7
            // columns share 267pt (38.1pt each, capped at 38);
            // at 360pt they share 252pt (36pt each, circles
            // shrink to 36pt instead of overflowing by 14pt).
            GeometryReader { geometry in
                let diameter = min(38, geometry.size.width)
                ZStack {
                    // Patch 48: today is a blue RING only —
                    // transparent fill + accent stroke, accent
                    // number. Other days have no circle fill at
                    // all (bare grey numbers). The transparent
                    // fill keeps the number centered in the same
                    // 38pt box; the ring is the only circle drawn,
                    // and only for today.
                    Circle()
                        .fill(Color.clear)
                        .frame(width: diameter, height: diameter)
                    if isToday {
                        Circle()
                            .stroke(PlatonColor.accent, lineWidth: 2)
                            .frame(width: diameter, height: diameter)
                    }
                    Text(day, format: .dateTime.day())
                        .font(.system(size: PlatonType.body, weight: isToday ? .bold : .regular))
                        // Patch 48: today uses accent ink on the
                        // transparent ring; every other day is a
                        // bare grey (.secondary) number with no
                        // fill. No button-ink branch: with no
                        // filled circle there is no filled
                        // background for it to sit on. Which day
                        // is selected is still shown by the
                        // weekday label above (accent when
                        // selected, untouched here), and the tap
                        // target/behavior are unchanged.
                        .foregroundStyle(isToday ? PlatonColor.accent : .secondary)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .frame(height: 38)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ChecklistRow: View {
    var title: String
    var subline: String
    var isDone: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isDone ? PlatonColor.accent : .secondary)
                    .font(.system(size: PlatonType.title2))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: PlatonType.body, weight: .semibold))
                    Text(subline).font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                }
                Spacer()
                // No chevron: the reference rows have none, and
                // the whole row is the Button — removing the
                // chevron removes no tap target or affordance.
            }
        }
        .buttonStyle(.plain)
    }
}
