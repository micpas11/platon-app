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
    /// being dead chevrons. Defaults to Dashboard when constructed
    /// standalone (previews).
    var tabSelection: Binding<Int> = .constant(2)

    @State private var selectedDay: Date = Date()
    @State private var showProfileSetup = false
    @State private var setupOffered = false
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

    private var greeting: String {
        let period = Date().greetingPeriod
        if let name = profile?.firstName, !name.isEmpty {
            return "Good \(period), \(name)"
        }
        return "Good \(period)"
    }

    private var streak: Int {
        let loggedDays = Set(weighIns.map(\.date.dayStart) + foodEntries.map(\.date.dayStart) + sessions.map(\.date.dayStart))
        return currentStreak(loggedDays: loggedDays, today: Date())
    }

    private var weighedInToday: Bool {
        weighIns.contains { $0.date.isSameDay(as: selectedDay) }
    }

    private var workoutDoneSelectedDay: Bool {
        sessions.contains { $0.date.isSameDay(as: selectedDay) }
            || activities.contains { $0.date.isSameDay(as: selectedDay) && ($0.kind == .fullWorkout || $0.kind == .accessory) }
    }

    private var todaysCalories: Double {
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

    private var checkInDue: Bool {
        guard let profile else { return false }
        let weekday = Calendar.current.component(.weekday, from: Date())
        guard weekday == profile.checkInWeekday else { return false }
        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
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
        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
        guard !checkIns.contains(where: { $0.weekStartDate.isSameDay(as: weekStart) }) else { return false }
        let firstWeekday = profile.weekStart == .sunday ? 1 : 2
        let offset = (profile.checkInWeekday - firstWeekday + 7) % 7
        guard let checkInDate = Calendar.current.date(byAdding: .day, value: offset, to: weekStart) else { return false }
        return checkInDate.dayStart < Date().dayStart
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    HStack {
                        Text(greeting)
                            .font(.system(size: PlatonType.title, weight: .bold))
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
                                        .font(.system(size: 20))
                                        .foregroundStyle(PlatonColor.accent)
                                }
                            }
                            .frame(width: 40, height: 40)
                        }
                        .accessibilityLabel("Ask the philosopher")
                        NavigationLink(destination: SettingsView()) {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 20))
                        }
                        .accessibilityLabel("Settings")
                    }

                    // Streak + DEXA countdown, side by side.
                    HStack(spacing: PlatonLayout.gap) {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(streak)")
                                    .font(.system(size: PlatonType.hero, weight: .bold))
                                Text("day streak")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if profile?.dexaEnabled == true, let dexaDate = profile?.dexaDate {
                            // A past DEXA date never renders a
                            // negative countdown: overdue wording
                            // with a tap target to Settings, where
                            // the DEXA date is set. daysUntil itself
                            // returns negatives by design (DEXALogic)
                            // and is not changed here. Gating is
                            // unchanged: tile only when enabled and
                            // a date exists.
                            let days = daysUntil(from: Date(), to: dexaDate)
                            if days < 0 {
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
                            } else {
                                // The non-overdue tile is tappable
                                // too (into Settings, where the date
                                // is set), matching the overdue
                                // branch. "0 days" reads as "Today".
                                NavigationLink(destination: SettingsView()) {
                                    PlatonCard {
                                        VStack(alignment: .leading, spacing: 2) {
                                            if days == 0 {
                                                Text("Today")
                                                    .font(.system(size: PlatonType.hero, weight: .bold))
                                                Text("Dexa is today")
                                                    .font(.system(size: PlatonType.sub))
                                                    .foregroundStyle(.secondary)
                                            } else {
                                                Text("\(days)")
                                                    .font(.system(size: PlatonType.hero, weight: .bold))
                                                Text(days == 1 ? "day to next Dexa" : "days to next Dexa")
                                                    .font(.system(size: PlatonType.sub))
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(days == 0 ? "Dexa is today — open Settings" : "\(days) days to next Dexa — open Settings")
                            }
                        }
                    }

                    // Cycle phase pill: gated, see CyclePhasePill.
                    if let profile, let cycleState {
                        NavigationLink(destination: CycleTrackingView()) {
                            CyclePhasePill(profile: profile, cycleState: cycleState)
                        }
                        .buttonStyle(.plain)
                    }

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
                    if let profile, profile.sex == .female, profile.cycleTrackingEnabled,
                       cycleState?.periodStarts.isEmpty ?? true {
                        NavigationLink(destination: CycleTrackingView()) {
                            PlatonCard {
                                HStack {
                                    Image(systemName: "calendar.badge.clock")
                                        .foregroundStyle(PlatonColor.accent)
                                        .font(.system(size: 20))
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

                    // Week view: 7 day circles, no text under them.
                    PlatonCard {
                        VStack(spacing: 8) {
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
                            }
                        }
                    }

                    // Checklist: exactly Weight, Workout, Nutrition
                    // (+ Weekly check-in when due). No Cardio row.
                    // The check-in row is intended design (Patch 20
                    // verification: Settings has a Check-in row and
                    // Progress has the check-in sheet; the row
                    // appears only on the check-in weekday when no
                    // check-in is recorded that week), not a
                    // checklist-rule violation.
                    PlatonCard {
                        VStack(spacing: PlatonLayout.gap) {
                            ChecklistRow(
                                title: "Weight",
                                subline: weighedInToday
                                    ? "Logged for \(selectedDay.formatted(date: .abbreviated, time: .omitted))"
                                    : "Not logged yet",
                                isDone: weighedInToday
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
                                    "\(todaysCalories.cleanNumber) / \($0.cleanNumber) cal"
                                } ?? "\(todaysCalories.cleanNumber) cal logged",
                                isDone: calorieTarget.map { todaysCalories >= $0 } ?? false
                            ) { tabSelection.wrappedValue = 1 }
                            if checkInDue {
                                Divider()
                                ChecklistRow(
                                    title: "Weekly check-in",
                                    subline: "Due today",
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

                    if weighIns.isEmpty && foodEntries.isEmpty && sessions.isEmpty && activities.isEmpty && hydrationEntries.isEmpty {
                        PlatonEmptyState(message: "No activity logged yet. Start with a weigh-in, a meal, or a workout.", systemImage: "sparkles")
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            .navigationTitle("Dashboard")
            .navigationBarTitleDisplayMode(.inline)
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
                // First run with no profile data: offer setup once.
                if !setupOffered,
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
    }
}

private struct DayCircle: View {
    var day: Date
    var isSelected: Bool
    var isToday: Bool

    var body: some View {
        VStack {
            Text(day, format: .dateTime.weekday(.abbreviated))
                .font(.system(size: PlatonType.caption))
                .foregroundStyle(.secondary)
            ZStack {
                Circle()
                    .fill(isSelected ? PlatonColor.accent : Color.primary.opacity(0.08))
                    .frame(width: 38, height: 38)
                Text(day, format: .dateTime.day())
                    .font(.system(size: PlatonType.body, weight: isToday ? .bold : .regular))
                    // Ink on the blue (accent) selected circle uses
                    // the button-ink token (white in Light, dark
                    // ink in Dark), not a hard-coded literal.
                    // Contrast is device-only to confirm, and the
                    // test-build selected-day styling is a parity
                    // check.
                    .foregroundStyle(isSelected ? PlatonColor.buttonInk : .primary)
            }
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
                    .font(.system(size: 20))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: PlatonType.body, weight: .semibold))
                    Text(subline).font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}
