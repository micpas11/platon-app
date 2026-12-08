import SwiftUI
import SwiftData
import Charts
import PhotosUI
import UIKit

/// Destinations inside the Progress tab's single NavigationStack.
/// The goal, micro-settings, check-in, step-goal, progress
/// entries, and progress entry form pages are defined in this
/// file. Explanatory tile popovers are kept as popovers (see report).
private enum ProgressPage: Hashable {
    case goal
    case progressEntries
    case progressEntryForm(PersistentIdentifier?)
    case microSettings
    case checkIn
    case stepGoal
}

struct ProgressView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]
    @Query(sort: \FoodEntry.date) private var foodEntries: [FoodEntry]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @Query(sort: \ProgressPhotoSet.date, order: .reverse) private var photoSets: [ProgressPhotoSet]
    @Query(sort: \StepEntry.date) private var stepEntries: [StepEntry]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query private var cycleStates: [CycleState]

    @State private var weightExpanded = false
    @State private var nutritionExpanded = false
    @State private var workoutsExpanded = false
    @State private var path: [ProgressPage] = []
    /// The check-in record being edited via its history-row
    /// pencil (Patch 93.4), if any. Nil for a fresh check-in
    /// from the due/missed cards. The pencil must pass the
    /// tapped record: opening a blank page and saving wrote a
    /// NEW current-week record while the old one stayed.
    @State private var editingCheckInRecord: CheckInRecord?
    /// Reports pushed-ness to MainTabView (Patch 93.3): the
    /// floating tab bar hides on any pushed page. Defaults to
    /// always-false so standalone/preview construction is
    /// unaffected.
    var tabBarHidden: Binding<Bool> = .constant(false)
    /// Selected micros, persisted with @AppStorage as a
    /// comma-joined string (micro names contain no commas), so the
    /// choice survives relaunch. Defaults: Fiber, Sodium, Sugar.
    @AppStorage("progress.selectedMicros") private var selectedMicrosRaw: String = "Fiber,Sodium,Sugar"
    @State private var showTDEEPopover = false
    @State private var showStreakPopover = false
    @State private var showAvgCalPopover = false
    @State private var selectedWeightDate: Date?
    /// Weight-chart range (Patch 59, D10): `.pg-range`
    /// labels "14d/30d/6mo/All" (HTML L3555), card default
    /// "14d" (`pgWState`, L40171), filtering days 14/30/183/
    /// null (L40176).
    @State private var weightRange: String = "14d"
    /// Weekly-macros chart metric (D17): `.pg-mtabs`
    /// "Calories, Protein, Carbs, Fat" (HTML L3602), default
    /// Calories (`pgNState`, L40503).
    @State private var macroChartMetric: MacroChartMetric = .calories
    /// Muscle-figure side (Patch 59, D21): front by default; the
    /// flip control toggles front/back. No per-muscle highlight
    /// data exists in this file, so no highlights are rendered.
    @State private var showBackFigure = false
    /// Metric for the volume rows (Patch 59, D21): assistant-chosen
    /// labels — the reference quotes `.pg-metric` geometry only.
    /// All three values derive from the already-queried sessions.
    @State private var muscleMetric: MuscleMetric = .volume
    /// Muscle-coverage week selector (D21, `.pg-weeknav`):
    /// 0 = This Week, 1 = Last Week, clamped — the same two
    /// states the reference renders.
    @State private var muscleWeekOffset: Int = 0
    /// Week offset for the weekly-macros chart (Patch 93.4):
    /// 0 = this week, 1 = last week — the same 0/1 weeknav as
    /// muscle coverage. The chart's chevrons previously did
    /// nothing at all.
    @State private var macroWeekOffset: Int = 0
    /// Recent-workouts "See all" toggle (D20, `.pg-seeall`):
    /// the reference shows 3 rows, the rest hidden until
    /// "See all" (toggling to "Show less").
    @State private var showAllWorkouts: Bool = false

    /// Decoded micro selection; unknown names in the stored string
    /// are dropped rather than shown as empty rows.
    private var selectedMicros: Set<String> {
        let known: Set<String> = ["Fiber", "Sodium", "Sugar", "Calcium", "Iron", "Potassium", "Vitamin C", "Vitamin D"]
        let decoded = Set(selectedMicrosRaw.split(separator: ",").map { String($0) }.filter { !$0.isEmpty })
        return decoded.intersection(known)
    }

    private var selectedMicrosBinding: Binding<Set<String>> {
        Binding(
            get: { selectedMicros },
            set: { selectedMicrosRaw = $0.sorted().joined(separator: ",") }
        )
    }

    private var profile: Profile? { profiles.first }

    /// Period markers show only when cycle tracking is on AND the
    /// profile sex is Female (the same gating as every other cycle
    /// surface). Logged starts only — predictions never mark the chart.
    private var showPeriodMarkers: Bool {
        profile?.cycleTrackingEnabled == true && profile?.sex == .female
    }

    private var periodStarts: [Date] {
        cycleStates.first?.periodStarts ?? []
    }

    /// Days on which the user completed at least one daily
    /// checklist task (Patch 79, D-02 — user decision Dec 1,
    /// 2026): the shared `taskCompletedDayStarts` helper, the
    /// same set the Dashboard streak uses. The 4-week
    /// Consistency metric below keeps the uniform active-day
    /// rule — a different concept.
    /// Patch 100: ANY Workout-tab activity counts (user
    /// decision Dec 6, 2026 — "technically its still a
    /// workout"), so all ActivityLog dates pass via
    /// `activityDates:`, in union with the existing
    /// `.fullWorkout` argument, matching DashboardView.
    private var loggedDays: Set<Date> {
        taskCompletedDayStarts(
            weighInDates: weighIns.map(\.date),
            // Patch 99.11: only sessions with recorded
            // exercises count — an empty session is not a
            // completed workout.
            sessionDates: sessions.filter { !$0.exercises.isEmpty }.map(\.date),
            fullWorkoutActivityDates: activities.filter { $0.kind == .fullWorkout }.map(\.date),
            foodEntries: foodEntries.map { (date: $0.date, calories: $0.calories) },
            activityDates: activities.map(\.date)
        )
    }

    private var streak: Int {
        currentStreak(loggedDays: loggedDays, today: Date())
    }

    private var rollingAverage: Double? {
        Platon.rollingAverage(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date(),
            days: 7
        )
    }

    /// The weight the TDEE and macro math may use: the rolling
    /// average once at least 3 distinct days in the last 7 carry a
    /// weigh-in, else nil. The weight entered once at profile setup
    /// never feeds this math (Dec 6, 2026 decision).
    private var calculationWeight: Double? {
        Platon.tdeeWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date()
        )
    }

    private var averageCalories: Double? {
        let days = Set(foodEntries.map(\.date.dayStart))
        guard !days.isEmpty else { return nil }
        return foodEntries.reduce(0) { $0 + $1.calories } / Double(days.count)
    }

    // MARK: Summary-card display values (Patch 41, layout only)

    /// These reformat EXISTING computed values for the three
    /// summary-card headers only. No new data, scope, or
    /// computation is introduced: the weight value is the
    /// existing rolling 7-day average, the weight pill is the
    /// existing latest weekly change from `datedWeeklyAverages`,
    /// the nutrition value is the existing logged-food day count
    /// (`microLoggedDaysCount`), the nutrition pill is the
    /// existing average calories, the workouts value counts the
    /// already-queried sessions, and the workouts pill counts
    /// the existing personal records. The `.pg-sec-sub` SIDE
    /// sublines label the PILL's scope (Patch 93.4): the
    /// reference's fixed labels ("Last 14 days" / "Remaining
    /// Today" / "This week") described scopes the values do
    /// not have — the weight pill is the latest weekly change,
    /// the nutrition pill is a per-logged-day average, the
    /// workouts pill counts all-time records — so the labels
    /// state the true scopes.
    /// The weight big value keeps its unit at big size: the
    /// reference sets `pg-wt-big` to `fmtWt` text ("143.6
    /// lbs") with no `<small>` — only Nutrition and Workouts
    /// use `<small>` units. (Native "lb" spelling and the
    /// rolling-average value are pre-existing and untouched
    /// by the V-57 header fix; see report.)
    private var weightSummaryValue: String {
        rollingAverage.map { "\($0.cleanNumber) lb" } ?? "—"
    }

    private var weightSummarySubline: String {
        weighIns.isEmpty ? "No weigh-ins yet" : "Rolling 7-day average"
    }

    private var weightChangePillText: String {
        // Patch 93.4: the change spans a gap week when the two
        // most recent weighed weeks are not adjacent — showing
        // it as one week's change would misstate the rate. The
        // check-in sheet already guards this way (hasGapWeek).
        guard datedWeeklyAverages.count >= 2,
              let change = datedWeeklyAverages.last?.changeVsPrior,
              areAdjacentWeeks(
                  datedWeeklyAverages[datedWeeklyAverages.count - 2].weekStart,
                  datedWeeklyAverages[datedWeeklyAverages.count - 1].weekStart
              ) else { return "—" }
        return change >= 0 ? "↑ \(change.cleanNumber)" : "↓ \(abs(change).cleanNumber)"
    }

    /// Number-only big values: the unit renders as
    /// `.pg-sec-big small` (14/600 muted) — "day"/"days" and
    /// "session"/"sessions" with the reference's
    /// singular/plural rule.
    private var nutritionSummaryValue: String {
        "\(microLoggedDaysCount)"
    }

    private var nutritionSummaryUnit: String {
        microLoggedDaysCount == 1 ? "day" : "days"
    }

    private var nutritionPillText: String {
        averageCalories.map { "\($0.macroWholeNumber) cal" } ?? "—"
    }

    private var workoutsSummaryValue: String {
        "\(sessions.count)"
    }

    private var workoutsSummaryUnit: String {
        sessions.count == 1 ? "session" : "sessions"
    }

    private var workoutsPillText: String {
        "\(personalRecords.count)"
    }

    /// Blended TDEE: picker TDEE blended with measured activity from
    /// logged cardio calories only (bike, treadmill, soccer, other
    /// cardio — the same cardio-kind rule Dashboard and Nutrition
    /// use via `groupCardioCaloriesByDay`). Steps: none in this
    /// build, HealthKit is not connected. Falls back to picker-only
    /// when fewer than 7 active days are logged.
    private var cardioCaloriesByDay: [Date: Double] {
        groupCardioCaloriesByDay(activities: activities.map {
            (date: $0.date, kind: $0.kind, calories: $0.calories)
        })
    }

    private var estimatedTDEE: Double? {
        guard let profile else { return nil }
        return PlatonTargets.tdee(profile: profile, weightLbs: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
    }

    /// Breakdown of the TDEE tile, computed from the same public
    /// Logic functions as the tile value, so the two can never drift:
    /// BMR, picker TDEE, measured activity (nil = picker-only
    /// fallback), and whether the blend was used.
    ///
    /// Steps leg (flagged, not wired): `stepsByDay: [:]` is passed
    /// everywhere because HealthKit is unentitled and its step
    /// fetch returns empty. The types also mismatch for any future
    /// wiring — `HealthKitService.fetchSteps` returns
    /// `[Date: Double]`, while `measuredActivityCalories` expects
    /// `stepsByDay: [Date: Int]` — so a future wiring must convert
    /// (e.g. round each day's steps to Int) and must not pass the
    /// fetch result straight through. Do not wire HealthKit here:
    /// no entitlement exists in this build, and the empty-steps
    /// stub is intentional.
    private var tdeeBreakdown: (bmr: Double, pickerTDEE: Double, measured: Double?, blended: Double, usedBlend: Bool)? {
        guard let profile,
              let sex = profile.sex,
              let age = profile.ageYears,
              let height = profile.heightInches,
              let weight = calculationWeight else { return nil }
        let bmr = bmrMifflin(sex: sex, ageYears: age, heightInches: height, weightLbs: weight)
        let factor = activityFactor(profile.activityLevel)
        let measured = measuredActivityCalories(
            cardioCaloriesByDay: cardioCaloriesByDay,
            stepsByDay: [:],
            weightLbs: weight,
            endDate: Date(),
            windowDays: 28
        )
        let blend = blendedTDEE(bmr: bmr, pickerFactor: factor, measured: measured)
        return (bmr: bmr, pickerTDEE: bmr * factor, measured: measured, blended: blend.tdee, usedBlend: blend.usedBlend)
    }

    /// Weekly averages, carrying each week's start date: the
    /// Weight Change table keys its rows by week-start date (which
    /// includes the year), and the check-in sheet uses the dates to
    /// detect a gap week instead of comparing non-adjacent weeks
    /// as if they were consecutive. Oldest week first, only weeks
    /// with weigh-ins, change nil for the earliest week.
    private var datedWeeklyAverages: [(weekStart: Date, weekLabel: String, averageLbs: Double, changeVsPrior: Double?)] {
        guard let profile else { return [] }
        return Platon.datedWeeklyAverages(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            weekStart: profile.weekStart
        )
    }

    /// The weigh-in on the chart-selected day, if any (the latest
    /// reading that day). A selection between weigh-ins reads out
    /// nothing rather than inventing a value.
    private var selectedWeightEntry: WeighIn? {
        guard let selected = selectedWeightDate else { return nil }
        return weighIns.filter { $0.date.isSameDay(as: selected) }.max(by: { $0.date < $1.date })
    }

    private var checkInDue: Bool {
        guard let profile else { return false }
        let weekday = Calendar.current.component(.weekday, from: Date())
        guard weekday == profile.checkInWeekday else { return false }
        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
        return !checkIns.contains { $0.weekStartDate.isSameDay(as: weekStart) }
    }

    /// Same missed-check-in definition as the Dashboard row: the
    /// scheduled weekday has passed this week with no record, so
    /// the check-in can still be entered late. Assistant-chosen,
    /// flagged in the report.
    private var checkInMissed: Bool {
        guard let profile, !checkInDue else { return false }
        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
        guard !checkIns.contains(where: { $0.weekStartDate.isSameDay(as: weekStart) }) else { return false }
        let firstWeekday = profile.weekStart == .sunday ? 1 : 2
        let offset = (profile.checkInWeekday - firstWeekday + 7) % 7
        guard let checkInDate = Calendar.current.date(byAdding: .day, value: offset, to: weekStart) else { return false }
        return checkInDate.dayStart < Date().dayStart
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Tab header (Patch 91.12): the shared
                    // `PlatonTabHeader`. The eyebrow above this
                    // title is removed (user direction — it is
                    // the reference's `.date-line`, L3497;
                    // deliberate deviation), and the inline
                    // `.navigationTitle("Progress")` below
                    // is gone (it rendered "Progress" twice).
                    PlatonTabHeader(title: "Progress")

                    // Goal card (reference structure). The goal
                    // name is huge; the subline is the pace portion
                    // of the exact string this card computed before
                    // ("<goal> · <pace> lb per week"), shown only
                    // for Lose Fat / Lean Bulk — Maintain has no
                    // weekly rate, as before, so it has no pace
                    // subline. No stored goal-start date exists, so
                    // the "starts" line carries no date: it is the
                    // reference's generic wording, not a computed
                    // date. The Change action and destination are
                    // unchanged.
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("CURRENT GOAL")
                                    .font(.system(size: PlatonType.footnote, weight: .bold))
                                    .tracking(0.72)
                                    .foregroundStyle(PlatonColor.accent)
                                Spacer()
                                Button {
                                    path.append(.goal)
                                } label: {
                                    HStack(spacing: 5) {
                                        Text("Change")
                                            .font(.system(size: PlatonType.sub, weight: .semibold))
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: PlatonType.sub, weight: .semibold))
                                    }
                                }
                                // Governing LATER `.pg-change` L2651
                                // (link, gap 5, padding 8/2,
                                // min-height 36) over base L2044
                                // (muted, gap 3, padding 6/0).
                                .foregroundStyle(PlatonColor.accent)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 2)
                                .frame(minHeight: 36)
                            }
                            if let profile {
                                Text(profile.goal.label)
                                    .font(.system(size: PlatonType.title, weight: .bold))
                                    .tracking(-0.57)
                                    .lineSpacing(26 * 0.12)
                                if profile.goal != .maintain {
                                    // Patch 100: tabular numbers (beauty item 8).
                                    Text("\(profile.paceLbsPerWeek.cleanNumber) lb per week")
                                        .font(.system(size: PlatonType.body, weight: .medium))
                                        .monospacedDigit()
                                        .lineSpacing(16 * 0.35)
                                }
                                HStack(spacing: 12) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "calendar")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(PlatonColor.faint)
                                        Text("Starts with your first logged day")
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                    }
                                }
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.top, 4)
                            } else {
                                Text("No goal set yet.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                    }

                    if checkInDue {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Weekly check-in due")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Button("Open check-in") { editingCheckInRecord = nil; path.append(.checkIn) }
                                    .platonPrimary()
                            }
                        }
                    } else if checkInMissed {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Weekly check-in missed")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Text("Your check-in day this week has passed. You can still enter this week's check-in late.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(PlatonColor.muted)
                                Button("Enter check-in late") { editingCheckInRecord = nil; path.append(.checkIn) }
                                    .platonPrimary()
                            }
                        }
                    }

                    // Three summary cards (reference). Each card
                    // expands to the SAME detail content as before;
                    // the expanded content is untouched. Collapsed
                    // by default, as before (see onAppear).
                    summaryCard(
                        eyebrow: "WEIGHT",
                        systemImage: "scalemass",
                        value: weightSummaryValue,
                        subline: weightSummarySubline,
                        sideSubline: "vs prior week",
                        pillText: weightChangePillText,
                        pillSystemImage: nil,
                        pillColor: PlatonColor.accent,
                        pillKind: .delta,
                        isExpanded: $weightExpanded
                    ) {
                        weightSection
                    }
                    summaryCard(
                        eyebrow: "NUTRITION",
                        systemImage: "fork.knife",
                        value: nutritionSummaryValue,
                        unit: nutritionSummaryUnit,
                        subline: "With food logged",
                        sideSubline: "Daily average",
                        pillText: nutritionPillText,
                        pillSystemImage: nil,
                        pillColor: PlatonColor.calories,
                        isExpanded: $nutritionExpanded
                    ) {
                        nutritionSection
                    }
                    summaryCard(
                        eyebrow: "WORKOUTS",
                        systemImage: "dumbbell",
                        value: workoutsSummaryValue,
                        unit: workoutsSummaryUnit,
                        subline: "Finished workouts",
                        sideSubline: "All time",
                        pillText: workoutsPillText,
                        pillSystemImage: "trophy.fill",
                        pillColor: PlatonColor.accent,
                        pillKind: .gold,
                        isExpanded: $workoutsExpanded
                    ) {
                        workoutsSection
                    }

                    // Bonus Tracking: eyebrow header (reference),
                    // then the Steps row and the Progress Photos row.
                    Text("BONUS TRACKING")
                        .font(.system(size: PlatonType.footnote, weight: .bold))
                        .tracking(0.72)
                        .foregroundStyle(PlatonColor.muted)
                    VStack(spacing: PlatonLayout.gap) {
                        stepsRow
                        // Patch 102 (reference Bonus Tracking row):
                        // the photo/tape history lives behind this
                        // row now — the big create button is the
                        // first card of the entries page instead.
                        Button {
                            path.append(.progressEntries)
                        } label: {
                            ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 14, horizontalPadding: 16) {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(PlatonColor.linkSoft)
                                            .frame(width: 40, height: 40)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12)
                                                    .stroke(PlatonColor.glassLine, lineWidth: 1)
                                            )
                                        Image(systemName: "camera")
                                            .font(.system(size: PlatonType.title2))
                                            .foregroundStyle(PlatonColor.accent)
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("Progress Photos")
                                            .font(.system(size: PlatonType.body, weight: .bold))
                                        Text("See the progress the scale doesn't show")
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .foregroundStyle(PlatonColor.muted)
                                    }
                                    .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: PlatonType.sub, weight: .semibold))
                                        .foregroundStyle(PlatonColor.muted)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }

                    // Recovery: only when Health sync is enabled.
                    if profile?.healthSyncEnabled == true {
                        recoverySection
                    }

                    // Check-in history (Patch 102): photo/tape
                    // entries moved behind the Progress Photos
                    // row above, so this list is check-ins only,
                    // newest first.
                    PlatonSectionHeader(title: "Check-ins")
                    if checkIns.isEmpty {
                        ProgressEmptyText(message: "No check-ins yet.", variant: .hist)
                    } else {
                        VStack(spacing: 14) {
                            ForEach(checkIns) { record in
                                    ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 10) {
                                                Text("Check-in · \(record.weekStartDate, style: .date)")
                                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                                    .foregroundStyle(PlatonColor.muted)
                                                Spacer()
                                                Button { editingCheckInRecord = record; path.append(.checkIn) } label: {
                                                    Image(systemName: "pencil")
                                                        .font(.system(size: PlatonType.sub))
                                                        .foregroundStyle(PlatonColor.muted)
                                                        .frame(width: 32, height: 32)
                                                }
                                                .buttonStyle(.plain)
                                                .accessibilityLabel("Open check-in")
                                            }
                                            Text(record.verdict)
                                                .font(.system(size: PlatonType.sub, weight: .medium))
                                                .foregroundStyle(PlatonColor.muted)
                                            if let change = record.appliedCalorieChange {
                                                Text("Suggested calorie change: \(change > 0 ? "+" : "")\(change) cal · not applied automatically")
                                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                                    .foregroundStyle(PlatonColor.muted)
                                            }
                                        }
                                    }
                            }
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            .overlay {
                tileInfoDialogs
            }
            .onAppear {
                // Collapsed-by-default on return (P-05): the three
                // sections start collapsed whenever the tab is
                // opened, and re-collapse when returning to it.
                // Assistant-chosen scope, flagged: onAppear also
                // fires when returning from a pushed page inside
                // this tab, so a section collapses then too.
                weightExpanded = false
                nutritionExpanded = false
                workoutsExpanded = false
            }
            .navigationDestination(for: ProgressPage.self) { page in
                switch page {
                case .goal:
                    if let profile { GoalPickerPage(profile: profile).platonSheetTopChrome(title: "Goal") }
                case .progressEntries:
                    ProgressEntriesListView(onOpenForm: { id in path.append(.progressEntryForm(id)) })
                        .platonSheetTopChrome(title: "Progress Entries")
                case .progressEntryForm(let id):
                    // Look the set up by persistent id: nil means a
                    // fresh entry; a missing set (deleted since the
                    // row was drawn) falls back to a fresh form
                    // rather than a dead page.
                    let editingSet = id.flatMap { wanted in photoSets.first { $0.persistentModelID == wanted } }
                    ProgressEntryFormView(profile: profile, editingSet: editingSet)
                        .platonSheetTopChrome(title: editingSet == nil ? "Add Progress" : "Edit Progress Entry")
                case .microSettings:
                    MicroSettingsPage(selected: selectedMicrosBinding)
                        .platonSheetTopChrome(title: "Micro Consumption")
                case .checkIn:
                    CheckInPage(profile: profile, datedWeeklyAverages: datedWeeklyAverages, weighInDates: weighIns.map(\.date), estimatedTDEE: estimatedTDEE, editingRecord: editingCheckInRecord)
                        .platonSheetTopChrome(title: "Weekly check-in")
                case .stepGoal:
                    StepGoalDetailView(profile: profile)
                        .platonSheetTopChrome(title: "Daily Step Goal")
                }
            }
            // Patch 93.3: hide the floating tab bar on any
            // pushed page — the path signal, reported to
            // MainTabView. Also onAppear, so returning to this
            // tab with a pushed page (or at root) reports the
            // current depth, not a stale one.
            .onChange(of: path) { _, _ in tabBarHidden.wrappedValue = !path.isEmpty }
            .onAppear { tabBarHidden.wrappedValue = !path.isEmpty }
        }
    }

    // MARK: - Sections

    /// One summary section (Patch 59, D5–D9, fixed V-57):
    /// a `<section class="card pg-sec">` — `PlatonCard`
    /// (card bg/border/shadow/blur, radius 28) wrapping the
    /// `.pg-sec-head` borderless button (40pt link-soft icon
    /// tile, 12/700 faint name, 20/700 big value with a
    /// 14/600-muted `<small>` unit, 12/500 subline, right-side
    /// pill + `.pg-sec-sub` side subline, single 17pt
    /// rotating chevron) and, when open, the body with a 16pt
    /// top gap. Inner flat tiles stay flat — only the section
    /// wrapper is a card. Collapsed by default (see onAppear).
    private func summaryCard<Content: View>(
        eyebrow: String,
        systemImage: String,
        value: String,
        unit: String? = nil,
        subline: String,
        sideSubline: String,
        pillText: String,
        pillSystemImage: String?,
        pillColor: Color,
        pillKind: ProgressPillKind = .plain,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    isExpanded.wrappedValue.toggle()
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(PlatonColor.linkSoft)
                                .frame(width: 40, height: 40)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                                )
                            // `.pg-ic` glyphs are 25×25 SVGs
                            // (stroke 1.8/1.9 — no SF Symbol
                            // equivalent; size only).
                            Image(systemName: systemImage)
                                .font(.system(size: 25))
                                .foregroundStyle(PlatonColor.accent)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(eyebrow)
                                .font(.system(size: PlatonType.footnote, weight: .bold))
                                .tracking(0.72)
                                .foregroundStyle(PlatonColor.muted)
                            (Text(value)
                                .font(.system(size: PlatonType.title2, weight: .bold))
                                .tracking(-0.4)
                                + (unit.map {
                                    Text(" \($0)")
                                        .font(.system(size: PlatonType.sub, weight: .semibold))
                                        .foregroundStyle(PlatonColor.muted)
                                } ?? Text("")))
                                .lineSpacing(20 * 0.05)
                                .monospacedDigit()
                                .lineLimit(1)
                            Text(subline)
                                .font(.system(size: PlatonType.footnote, weight: .medium))
                                .lineSpacing(12 * 0.3)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 4) {
                            ProgressPill(
                                text: pillText,
                                systemImage: pillSystemImage,
                                kind: pillKind
                            )
                            Text(sideSubline)
                                .font(.system(size: PlatonType.footnote, weight: .medium))
                                .lineSpacing(12 * 0.3)
                                .foregroundStyle(PlatonColor.muted)
                                .multilineTextAlignment(.trailing)
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                            .rotationEffect(.degrees(isExpanded.wrappedValue ? 180 : 0))
                            .animation(.easeOut(duration: 0.25), value: isExpanded.wrappedValue)
                    }
                }
                .buttonStyle(.plain)
                if isExpanded.wrappedValue {
                    content()
                        .padding(.top, 16)
                }
            }
        }
    }

    /// Weigh-ins in the selected `.pg-range` window (D10).
    /// Days follow `pgRenderWeight` (L40176): 14d → 14,
    /// 30d → 30, 6mo → 183, All → unfiltered.
    private var rangedWeighIns: [WeighIn] {
        guard weightRange != "All" else { return weighIns }
        let days = weightRange == "14d" ? 14 : weightRange == "30d" ? 30 : 183
        guard let start = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Date().dayStart) else { return weighIns }
        return weighIns.filter { $0.date >= start }
    }

    private var weightSection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if weighIns.isEmpty {
                ProgressEmptyText(message: "No weigh-ins yet.", variant: .hist)
            } else {
                ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        ZStack(alignment: .topTrailing) {
                            Chart(rangedWeighIns) { entry in
                                LineMark(
                                    x: .value("Date", entry.date),
                                    y: .value("Weight", entry.weightLbs)
                                )
                                PointMark(
                                    x: .value("Date", entry.date),
                                    y: .value("Weight", entry.weightLbs)
                                )
                                if showPeriodMarkers, isPeriodDay(date: entry.date, starts: periodStarts, averageLength: cycleStates.first?.averageCycleLengthDays) {
                                    PointMark(
                                        x: .value("Date", entry.date),
                                        y: .value("Weight", entry.weightLbs)
                                    )
                                    .symbolSize(90)
                                    .foregroundStyle(PlatonColor.cycle)
                                }
                                if let selectedWeightDate {
                                    RuleMark(x: .value("Selected date", selectedWeightDate))
                                        .foregroundStyle(PlatonColor.muted)
                                }
                            }
                            .frame(height: 168)
                            .chartXSelection(value: $selectedWeightDate)
                            .chartYAxis {
                                AxisMarks(position: .leading) { _ in
                                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                                        .foregroundStyle(PlatonColor.line)
                                    AxisValueLabel()
                                        .font(.system(size: PlatonType.micro, weight: .semibold))
                                        .foregroundStyle(PlatonColor.muted)
                                }
                            }
                            .chartXAxis {
                                AxisMarks { _ in
                                    AxisValueLabel()
                                        .font(.system(size: PlatonType.micro, weight: .semibold))
                                        .foregroundStyle(PlatonColor.muted)
                                }
                            }
                            if let selected = selectedWeightEntry {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(selected.date, style: .date)
                                        .font(.system(size: PlatonType.footnote, weight: .semibold))
                                        .foregroundStyle(PlatonColor.muted)
                                        .padding(.bottom, 4)
                                    HStack(spacing: 7) {
                                        Circle()
                                            .fill(PlatonColor.accent)
                                            .frame(width: 8, height: 8)
                                        Text("Weight")
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .foregroundStyle(PlatonColor.muted)
                                        Spacer()
                                        Text("\(selected.weightLbs.cleanNumber) lb")
                                            .font(.system(size: PlatonType.sub, weight: .bold))
                                            .monospacedDigit()
                                    }
                                }
                                .padding(.vertical, 9)
                                .padding(.horizontal, 12)
                                .frame(minWidth: 182, alignment: .leading)
                                .background(PlatonColor.surfaceSolid)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                                )
                                .shadow(color: .black.opacity(0.3), radius: 28, x: 0, y: 10)
                            }
                        }

                        // `.pg-legend` (L2092, HTML L3550–3553):
                        // the chart draws ONE series — the raw
                        // scale weights — so the legend names
                        // only that series (Patch 93.4). The
                        // reference's "Trend" item named a second
                        // series that is never drawn; the single
                        // rolling-average figure sits below the
                        // chart. Period dots keep the explainer
                        // below.
                        HStack(spacing: 18) {
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(PlatonColor.faint)
                                    .frame(width: 20, height: 3)
                                Text("Scale weight")
                            }
                        }
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 9)

                        ProgressPillGroup(
                            options: ["14d", "30d", "6mo", "All"],
                            selection: $weightRange,
                            horizontalPadding: 0,
                            minHeight: 40
                        )
                        .padding(.top, 14)
                    }
                }

                if showPeriodMarkers, !periodStarts.isEmpty {
                    Text("Pink dots mark logged period days. Values are never changed or dropped.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.muted)
                }

                if let average = rollingAverage {
                    // Patch 100: tabular numbers (beauty item 8).
                    Text("Rolling 7-day average: \(average.cleanNumber) lb")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .monospacedDigit()
                }

                // Weight Change table from Logic-style weekly averages.
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Week")
                        Spacer()
                        Text("Average")
                            .frame(width: 110, alignment: .trailing)
                        Text("Change")
                            .frame(width: 76, alignment: .trailing)
                    }
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.vertical, 8)
                    .padding(.bottom, 4)
                    ForEach(datedWeeklyAverages.indices, id: \.self) { index in
                        let row = datedWeeklyAverages[index]
                        // Patch 93.4: a listed week whose previous
                        // listed week is not adjacent spans a gap
                        // week with no weigh-ins — its difference
                        // is not a one-week change, so no figure
                        // is shown (the "--" of the earliest week).
                        let adjacent = index == 0 || areAdjacentWeeks(
                            datedWeeklyAverages[index - 1].weekStart, row.weekStart
                        )
                        HStack {
                            Text("Week of \(row.weekLabel)")
                            Spacer()
                            Text("Avg \(row.averageLbs.cleanNumber) lb")
                                .frame(width: 110, alignment: .trailing)
                            if let change = row.changeVsPrior, adjacent {
                                Text("\(change >= 0 ? "↑" : "↓") \(abs(change).cleanNumber)")
                                    .font(.system(size: PlatonType.body, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(change >= 0 ? PlatonColor.amber : PlatonColor.volt)
                                    .frame(width: 76, alignment: .trailing)
                            } else {
                                Text("--")
                                    .foregroundStyle(PlatonColor.muted)
                                    .frame(width: 76, alignment: .trailing)
                            }
                        }
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .monospacedDigit()
                        .padding(.vertical, 14)
                        .overlay(alignment: .top) {
                            Rectangle()
                                .fill(PlatonColor.line)
                                .frame(height: 1)
                        }
                    }
                    if datedWeeklyAverages.isEmpty {
                        ProgressEmptyText(message: "No weekly averages yet.", variant: .slot)
                    }
                }
                .padding(.top, 6)

                weightConfidenceCard
                checkInSummaryCard
            }
        }
    }

    /// Weight Confidence (D13): flat surface card, head row,
    /// segmented bars from the Logic `segments` 0–7 scale, and
    /// the provenance explainer. Bar/head color follows the
    /// band: volt (high), amber (medium), effort-max (low).
    private var weightConfidenceCard: some View {
        let result = weightConfidence(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date(),
            windowDays: 30
        )
        let bandColor: Color = {
            switch result.band {
            case .high: return PlatonColor.volt
            case .medium: return PlatonColor.amber
            case .low: return PlatonColor.effortMax
            }
        }()
        let loggedDays = Int((result.coverage * 30).rounded())
        let recency = result.recencyDays == 0 ? "weighed in today" : result.recencyDays == 1 ? "last weighed in 1 day ago" : "last weighed in \(result.recencyDays) days ago"
        return ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("WEIGHT CONFIDENCE")
                        .font(.system(size: PlatonType.sub, weight: .bold))
                        .tracking(0.7)
                    Spacer()
                    Text(result.band.rawValue.uppercased())
                        .font(.system(size: PlatonType.sub, weight: .bold))
                        .foregroundStyle(bandColor)
                }
                HStack(spacing: 5) {
                    ForEach(0..<7, id: \.self) { index in
                        Capsule()
                            .fill(index < result.segments ? bandColor : PlatonColor.surface3)
                            .frame(height: 9)
                    }
                }
                .padding(.top, 13)
                Text("Score \(Int(result.score))/100 · \(loggedDays) of the last 30 days logged · longest gap \(result.longestGapDays) days · \(recency)")
                    .font(.system(size: PlatonType.sub))
                    .lineSpacing(14 * 0.55)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 15)
            }
        }
        .padding(.top, 2)
    }

    /// Weekly check-in summary (D14): the `.pg-wc-card` 3-column
    /// row inside the Weight section. Due/missed alerting above
    /// the sections is unchanged; this card only summarizes the
    /// latest record and the next scheduled day.
    private var checkInSummaryCard: some View {
        let latest = checkIns.first
        let weekdayName = profile.map { Calendar.current.weekdaySymbols[$0.checkInWeekday - 1] } ?? "—"
        return ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 2, horizontalPadding: 16) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Last check-in")
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    Text(latest.map { $0.weekStartDate.formatted(date: .abbreviated, time: .omitted) } ?? "None yet")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Check-in day")
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    Text(weekdayName)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Verdict")
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    Text(latest?.verdict ?? "—")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 13)
        }
        .padding(.top, 2)
    }

    private var nutritionSection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            HStack(spacing: PlatonLayout.gap) {
                tile(title: "Streak", value: "\(streak) days", subline: nil) {
                    showStreakPopover = true
                }
                tile(title: "Avg Calories", value: averageCalories.map { "\($0.macroWholeNumber) cal" } ?? "—", subline: "Per logged day") {
                    showAvgCalPopover = true
                }
                tile(title: "Est. TDEE", value: estimatedTDEE.map { "\($0.macroWholeNumber) cal" } ?? "—", subline: tdeeBreakdown.map { $0.usedBlend ? "Blended" : "Picker-only" }) {
                    showTDEEPopover = true
                }
            }

            weeklyMacroChart

            // Micro Consumption, below Macro Consumption.
            ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Micro Consumption")
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .tracking(-0.24)
                        Spacer()
                        Button { path.append(.microSettings) } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: PlatonType.body))
                                .foregroundStyle(PlatonColor.faint)
                                .frame(minWidth: 36, minHeight: 36)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Micro settings")
                    }
                    if selectedMicros.isEmpty {
                        ProgressEmptyText(message: "No micros selected. Choose up to 4 in Micro settings.", variant: .micro)
                    }
                    ForEach(Array(selectedMicros).sorted(), id: \.self) { micro in
                        microRow(micro)
                    }
                    Text("Amounts only. Values show only what was listed for logged foods, averaged over \(microLoggedDaysCount == 1 ? "1 day" : "\(microLoggedDaysCount) days") with logged foods.")
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, 8)
                }
            }
        }
    }

    /// Target range band `[low, high]` for one macro-chart
    /// metric (`TARGETS` / `CAL_RANGE`, JS L40523–40528 +
    /// L42081–42096 + L42105–42124). Calories: centre ± 50.
    /// With all four custom values set, the highs are the
    /// custom tops and the lows follow the reference override
    /// rule (from body weight when known, else ratios of the
    /// tops). Otherwise the recommendation ranges from the
    /// native Logic (`Platon.macroTargets`) supply protein /
    /// fat / carbs — the native carbs range is derived
    /// differently from the reference's ±15% around the carbs
    /// midpoint, a Logic difference outside this fix. Nil
    /// when no target can be derived: no band renders.
    private func targetBand(for metric: MacroChartMetric) -> (low: Double, high: Double)? {
        guard let profile else { return nil }
        let hasCustoms = profile.customCalorieCenter != nil
            && profile.customProteinTop != nil
            && profile.customCarbsTop != nil
            && profile.customFatTop != nil
        guard let center = PlatonTargets.calorieCenter(profile: profile, weightLbs: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:]) else { return nil }
        switch metric {
        case .calories:
            return (center - 50, center + 50)
        case .protein, .carbs, .fat:
            if hasCustoms,
               let proteinTop = profile.customProteinTop,
               let carbsTop = profile.customCarbsTop,
               let fatTop = profile.customFatTop {
                let top: Double
                let low: Double
                if let weight = calculationWeight {
                    let pLo = (0.7 * weight).rounded()
                    let fLo = (0.3 * weight).rounded()
                    let pMid = (pLo + (1.0 * weight).rounded()) / 2
                    let fMid = (fLo + (0.45 * weight).rounded()) / 2
                    let cMid = max(0, ((center - pMid * 4 - fMid * 9) / 4).rounded())
                    switch metric {
                    case .protein: top = proteinTop; low = pLo
                    case .fat: top = fatTop; low = fLo
                    case .carbs: top = carbsTop; low = max(0, (cMid * 0.85).rounded())
                    case .calories: top = 0; low = 0
                    }
                } else {
                    switch metric {
                    case .protein: top = proteinTop; low = (proteinTop * 0.7).rounded()
                    case .fat: top = fatTop; low = (fatTop * (0.3 / 0.45)).rounded()
                    case .carbs: top = carbsTop; low = (carbsTop * (0.85 / 1.15)).rounded()
                    case .calories: top = 0; low = 0
                    }
                }
                return (low, top)
            }
            guard let weight = calculationWeight else { return nil }
            let ranges = Platon.macroTargets(calorieCenter: cappedInt(center), weightLbs: weight)
            switch metric {
            case .protein: return (Double(ranges.protein.lowerBound), Double(ranges.protein.upperBound))
            case .fat: return (Double(ranges.fat.lowerBound), Double(ranges.fat.upperBound))
            case .carbs: return (Double(ranges.carbs.lowerBound), Double(ranges.carbs.upperBound))
            case .calories: return nil
            }
        }
    }

    /// Thousands-separated integers, as the reference's
    /// `toLocaleString("en-US")` tick labels.
    private func groupedInteger(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en-US")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(cappedInt(value))"
    }

    /// Weekly-macros bar chart (D17): 168pt plot, 30pt y-axis
    /// with 5 ticks, range band spanning the metric's target
    /// range, single-letter x-labels, legend + weeknav, and
    /// the 4-option `.pg-mtabs` group below. No "Weekly
    /// macros" heading — the reference renders none. Bar
    /// geometry (widths, radii, gaps) is unchanged.
    private var weeklyMacroChart: some View {
        // Patch 93.4: the displayed week follows
        // `macroWeekOffset` (0 = this week, 1 = last week), so
        // the weeknav chevrons below actually navigate.
        let baseWeekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile?.weekStart ?? .monday)
        let weekStart = Calendar.current.date(byAdding: .day, value: -macroWeekOffset * 7, to: baseWeekStart) ?? baseWeekStart
        let days = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: weekStart) }
        let values: [Double] = days.map { day in
            foodEntries
                .filter { $0.date.dayStart == day.dayStart }
                .reduce(0) { $0 + macroChartMetric.value(from: $1) }
        }
        let band = targetBand(for: macroChartMetric)
        // Y-axis max (JS L40523–40532): with a band, from the
        // band high (×1.2 rounded to 100 for calories, ×1.25
        // rounded to 10 otherwise); without one, from the
        // values (×1.2, same rounding).
        let maxValue: Double = {
            if let band {
                if macroChartMetric == .calories { return max(1, (band.high * 1.2 / 100).rounded(.up) * 100) }
                return max(1, (band.high * 1.25 / 10).rounded(.up) * 10)
            }
            let raw = max(10, (values.max() ?? 0) * 1.2)
            if macroChartMetric == .calories { return (raw / 100).rounded(.up) * 100 }
            return (raw / 10).rounded(.up) * 10
        }()
        let ticks = [maxValue, (maxValue * 0.75).rounded(), (maxValue * 0.5).rounded(), (maxValue * 0.25).rounded(), 0]
        let symbols = Calendar.current.shortWeekdaySymbols
        let firstWeekday = Calendar.current.component(.weekday, from: weekStart)
        // Single letters "SMTWTFS" (JS L40513).
        let labels = (0..<7).map { String(symbols[(firstWeekday - 1 + $0) % 7].prefix(1)) }
        return ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                if foodEntries.isEmpty {
                    ProgressEmptyText(message: "No logged foods yet.", variant: .slot)
                } else {
                    // `.pg-weeknav` (L2103–2106): working 0/1
                    // weeknav (Patch 93.4) mirroring muscle
                    // coverage — left chevron to the older week,
                    // right chevron back toward this week. The
                    // chevrons previously had empty actions and
                    // the label was hard-coded "This Week".
                    HStack(spacing: 16) {
                        Button { macroWeekOffset = min(1, macroWeekOffset + 1) } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(minWidth: 30, minHeight: 30)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .buttonStyle(.plain)
                        Text(macroWeekOffset == 0 ? "This Week" : "Last Week")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        Button { macroWeekOffset = max(0, macroWeekOffset - 1) } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(minWidth: 30, minHeight: 30)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 4)
                    HStack(alignment: .top, spacing: 7) {
                        VStack(alignment: .trailing, spacing: 0) {
                            ForEach(ticks.indices, id: \.self) { index in
                                Group {
                                    Text(groupedInteger(ticks[index]))
                                    if index < ticks.count - 1 {
                                        Spacer()
                                    }
                                }
                            }
                        }
                        .font(.system(size: PlatonType.caption, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: 30, height: 168)
                        GeometryReader { geometry in
                            let columnWidth = (geometry.size.width - 30) / 7
                            let barWidth = min(columnWidth * 0.72, 42)
                            ZStack(alignment: .bottom) {
                                // `.pg-band` (L2110): range band —
                                // link-soft fill, 2px dashed link
                                // top + bottom, opacity .55 —
                                // spanning [low, high].
                                if let band {
                                    let bandHeight = max(0, 168 * (band.high - band.low) / maxValue)
                                    let bandBottom = 168 * band.low / maxValue
                                    Rectangle()
                                        .fill(PlatonColor.linkSoft)
                                        .frame(height: bandHeight)
                                        .overlay(
                                            VStack(spacing: 0) {
                                                Path { path in
                                                    path.move(to: CGPoint(x: 0, y: 1))
                                                    path.addLine(to: CGPoint(x: geometry.size.width, y: 1))
                                                }
                                                .stroke(PlatonColor.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                                .frame(height: 2)
                                                Spacer()
                                                Path { path in
                                                    path.move(to: CGPoint(x: 0, y: 1))
                                                    path.addLine(to: CGPoint(x: geometry.size.width, y: 1))
                                                }
                                                .stroke(PlatonColor.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                                .frame(height: 2)
                                            }
                                        )
                                        .padding(.bottom, bandBottom)
                                        .opacity(0.55)
                                }
                                HStack(alignment: .bottom, spacing: 5) {
                                    ForEach(values.indices, id: \.self) { index in
                                        let value = values[index]
                                        let height = min(168, maxValue > 0 ? 168 * value / maxValue : 0)
                                        let underTarget = band != nil && value < band!.low
                                        let overTarget = band != nil && value > band!.high
                                        VStack(spacing: 0) {
                                            if overTarget {
                                                UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7)
                                                    .fill(PlatonColor.amber)
                                                    .frame(width: barWidth, height: 5)
                                            }
                                            UnevenRoundedRectangle(
                                                topLeadingRadius: overTarget ? 0 : 7,
                                                bottomLeadingRadius: 3,
                                                bottomTrailingRadius: 3,
                                                topTrailingRadius: overTarget ? 0 : 7
                                            )
                                            .fill(underTarget ? PlatonColor.linkSoft2 : PlatonColor.accent)
                                            .frame(width: barWidth, height: max(height - (overTarget ? 5 : 0), 0))
                                        }
                                        .frame(maxWidth: .infinity)
                                    }
                                }
                            }
                        }
                        .frame(height: 168)
                    }
                    .padding(.top, 8)
                    HStack(spacing: 5) {
                        Spacer()
                            .frame(width: 37)
                        HStack(spacing: 5) {
                            ForEach(labels, id: \.self) { label in
                                Text(label)
                                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                                    .foregroundStyle(PlatonColor.muted)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding(.top, 8)
                    // `.pg-legend` (HTML L3595–3600): centred,
                    // gap 18 — Target Met / Under Target /
                    // Target Range.
                    HStack(spacing: 18) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(PlatonColor.accent)
                                .frame(width: 9, height: 9)
                            Text("Target Met")
                        }
                        HStack(spacing: 6) {
                            Circle()
                                .fill(PlatonColor.linkSoft2)
                                .frame(width: 9, height: 9)
                            Text("Under Target")
                        }
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 3)
                                .stroke(PlatonColor.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                .frame(width: 11, height: 11)
                            Text("Target Range")
                        }
                    }
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9)
                    ProgressPillGroup(
                        options: MacroChartMetric.allCases,
                        selection: $macroChartMetric,
                        title: { $0.label },
                        horizontalPadding: 0,
                        minHeight: 40
                    )
                    .padding(.top, 16)
                }
            }
        }
        .padding(.top, 4)
    }

    /// Days with logged foods: the denominator every micro average
    /// divides by (listed totals divided by ALL days with any food
    /// log, not only days listing that nutrient).
    private var microLoggedDaysCount: Int {
        Set(foodEntries.map(\.date.dayStart)).count
    }

    /// Micro averages from Logic: per logged day, listed values only;
    /// a nutrient no entry lists returns nil ("not listed"), never zero.
    /// FoodEntry carries fiber/sugar/sodium only; the other five keys
    /// are always nil here until richer nutrient profiles exist.
    private var microAverages: [MicroKey: Double?] {
        let loggedDaysCount = Set(foodEntries.map(\.date.dayStart)).count
        return microAverage(
            entries: foodEntries.map { entry in
                (fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
                 calcium: nil as Double?, iron: nil as Double?, potassium: nil as Double?,
                 vitaminC: nil as Double?, vitaminD: nil as Double?)
            },
            loggedDays: loggedDaysCount
        )
    }

    private func microRow(_ micro: String) -> some View {
        let key: MicroKey? = [
            "Fiber": MicroKey.fiber, "Sodium": MicroKey.sodium, "Sugar": MicroKey.sugar,
            "Calcium": MicroKey.calcium, "Iron": MicroKey.iron, "Potassium": MicroKey.potassium,
            "Vitamin C": MicroKey.vitaminC, "Vitamin D": MicroKey.vitaminD,
        ][micro]
        let value = key.flatMap { microAverages[$0] } ?? nil
        // Units per nutrient (the five without food data here always
        // read "not listed", but the unit must still be right).
        let unit: String = {
            switch micro {
            case "Sodium", "Calcium", "Iron", "Potassium", "Vitamin C": return "mg"
            case "Vitamin D": return "mcg"
            default: return "g"
            }
        }()
        let isFirst = micro == Array(selectedMicros).sorted().first
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(micro)
                .font(.system(size: PlatonType.body, weight: .semibold))
            Spacer()
            if let value {
                Text("\(value.cleanNumber) \(unit)/day avg")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            } else {
                Text("not listed")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
            }
        }
        // `.pg-micro-row` (L2248): padding 13px 0 only;
        // first row padding-top 4, no top divider.
        .padding(EdgeInsets(top: isFirst ? 4 : 13, leading: 0, bottom: 13, trailing: 0))
        .overlay(alignment: .top) {
            if !isFirst {
                Rectangle()
                    .fill(PlatonColor.line)
                    .frame(height: 1)
            }
        }
    }

    private var workoutsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if sessions.isEmpty {
                ProgressEmptyText(message: "No finished workouts yet.", variant: .hist)
            } else {
                // Highlight row (D20, `.pg-hl`): the consistency
                // sentence, with the amber icon tile. The rule
                // explainer below stays as muted text.
                HStack(spacing: 13) {
                    ZStack {
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusXS)
                            .fill(PlatonColor.amber.opacity(0.22))
                            .frame(width: 34, height: 34)
                        Image(systemName: "flame.fill")
                            .font(.system(size: PlatonType.body))
                            .foregroundStyle(PlatonColor.amber)
                    }
                    Text(consistencyText)
                        .font(.system(size: PlatonType.body, weight: .medium))
                        .lineSpacing(16 * 0.4)
                }
                .padding(.top, 12)
                Text("Counts active days in the last 28 days under the uniform active-day rule: a day with a weigh-in, logged food, finished workout, or activity of any kind. No planned total is tracked, so this is active days only — not a percentage of a plan.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 8)

                // Muscle figure block (D21).
                muscleFigureBlock

                Text("Recent Workouts")
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .tracking(-0.24)
                    .padding(.top, 20)
                    .padding(.bottom, 10)
                // `.pg-wrow` (L2275–2278): name + date ONLY —
                // no exercises/duration subline. The reference
                // shows 3 rows with the rest hidden behind
                // `.pg-seeall` (L40896/L40900), toggling to
                // "Show less" — the same toggle here, in place
                // (no separate destination exists in this tab).
                let visibleSessions = showAllWorkouts ? Array(sessions) : Array(sessions.prefix(3))
                ForEach(Array(visibleSessions.enumerated()), id: \.offset) { index, session in
                    HStack(spacing: 12) {
                        Text(session.workoutName)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        Spacer()
                        Text(session.date, style: .date)
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .padding(.vertical, 15)
                    .overlay(alignment: .top) {
                        if index > 0 {
                            Rectangle()
                                .fill(PlatonColor.line)
                                .frame(height: 1)
                        }
                    }
                }
                if sessions.count > 3 {
                    Button {
                        showAllWorkouts.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Text(showAllWorkouts ? "Show less" : "See all")
                            Image(systemName: "arrow.right")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                    }
                    // Governing LATER rule L2651 (shared with
                    // `.pg-change`): link, gap 5, padding 8/2,
                    // min-height 36.
                    .foregroundStyle(PlatonColor.accent)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 2)
                    .frame(minHeight: 36)
                }

                HStack(spacing: 8) {
                    Image(systemName: "trophy.fill")
                        .font(.system(size: PlatonType.body))
                        .foregroundStyle(PlatonColor.amber)
                    Text("Personal records")
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(-0.24)
                }
                .padding(.top, 20)
                .padding(.bottom, 10)
                // PR semantics, stated explicitly (SM-3,
                // assistant-chosen wording): Progress PRs are
                // global bests; wrap-up PRs compare only the
                // previous session of the same workout, so the
                // two lists cannot be confused.
                Text("Progress PRs are the best estimated 1RM for each exercise across ALL sessions, whatever workout they were in. Wrap-up PRs are different: they compare only the previous session of the SAME workout.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                let prs = personalRecords
                if prs.isEmpty {
                    ProgressEmptyText(message: "No personal records yet.", variant: .slot)
                } else {
                    // `.pg-pr` template (JS L40941–40942): name +
                    // date (`.ps`) on the left; `W × R` badge +
                    // `.bl` "lbs · best set" on the right. No
                    // `.pg-thumb` — the template never renders
                    // one (CSS L2127 is unused by it).
                    ForEach(Array(prs.enumerated()), id: \.offset) { _, record in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(record.name)
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .lineSpacing(16 * 0.3)
                                Text(record.date, style: .date)
                                    .font(.system(size: PlatonType.footnote, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(PlatonColor.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text("\(record.weight.cleanNumber) × \(record.reps)")
                                    .font(.system(size: PlatonType.footnote, weight: .bold))
                                    .monospacedDigit()
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(PlatonColor.volt.opacity(0.15))
                                    .foregroundStyle(PlatonColor.volt)
                                    .clipShape(Capsule())
                                Text("lbs · best set")
                                    .font(.system(size: PlatonType.footnote, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                        .padding(.vertical, 9)
                        .padding(.horizontal, 16)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .padding(.top, 8)
                    }
                }

                Text("Volume trend")
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .tracking(-0.24)
                    .padding(.top, 20)
                    .padding(.bottom, 10)
                Text("Working volume counts completed working and drop sets only — warmup and deload sets are excluded. Each workout is compared only with its own previous session.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                ForEach(volumeTrend, id: \.workoutName) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(row.workoutName)
                                .font(.system(size: PlatonType.sub, weight: .bold))
                            Spacer()
                            Text("\(row.latestVolume.cleanNumber) lb·reps")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.muted)
                        }
                        // Patch 100: tabular numbers (beauty item 8).
                        Text("Latest · \(row.latestDate, style: .date): \(row.latestVolume.cleanNumber) lb·reps")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.muted)
                        if let previousDate = row.previousDate, let previousVolume = row.previousVolume {
                            let change = row.latestVolume - previousVolume
                            Text("Previous · \(previousDate, style: .date): \(previousVolume.cleanNumber) lb·reps · \(volumeChangeText(change))")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.muted)
                        } else {
                            Text("First logged session for this workout — no previous volume to compare.")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(PlatonColor.line)
                            .frame(height: 1)
                    }
                }
            }
        }
    }

    /// Muscle figure block (D21, `.pg-muscle` grid `1fr /
    /// 118px`): per-muscle set rows + pips on the left, the
    /// reused `HumanSilhouette` figure on the right (stroke 2,
    /// link color; fills from the `--fig-*` tokens). FLAGGED:
    /// the figure art is the existing Workout-tab silhouette,
    /// NOT the reference SVG, and no per-muscle figure
    /// highlights are rendered. Counts are completed
    /// working/drop sets per muscle in the selected week,
    /// mapped from the library entry's `group` to the ten
    /// `PG_MUSCLES` buckets (unmapped groups are skipped, as
    /// the reference skips exercises with no bucket). The
    /// metric selector + per-workout rows below the grid are
    /// a different surface: the reference's `.pg-metric`
    /// (Weight/Volume/1RM) belongs to Exercise Progress in
    /// the analysis sheet, not to this block — kept here
    /// verbatim and flagged, not conflated with the weeknav.
    private var muscleFigureBlock: some View {
        let coverage = muscleCoverage
        return VStack(alignment: .leading, spacing: 0) {
            // `.pg-weeknav` (L2103–2106, sheet form): centred,
            // gap 16, 15px chevrons, 30pt buttons. Direction
            // follows the app's own day pagers (Patch 93.4):
            // the LEFT chevron steps to the OLDER week (Last
            // Week) and the RIGHT chevron steps back toward
            // This Week — the reference's signed stepping ran
            // the other way, against every pager in the app.
            HStack(spacing: 16) {
                Button { muscleWeekOffset = min(1, muscleWeekOffset + 1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(minWidth: 30, minHeight: 30)
                }
                .buttonStyle(.plain)
                Text(muscleWeekOffset == 0 ? "This Week" : "Last Week")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                Button { muscleWeekOffset = max(0, muscleWeekOffset - 1) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(minWidth: 30, minHeight: 30)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)
            // `.pg-complete` (L2300): `<b>pct%</b> complete`
            // — muscle coverage %, link-soft pill, 14/600,
            // 7/13 padding, margin-top 12.
            (Text("\(coverage.pct)%")
                .font(.system(size: PlatonType.sub, weight: .heavy))
                + Text(" complete")
                    .font(.system(size: PlatonType.sub, weight: .semibold)))
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(PlatonColor.linkSoft)
                .foregroundStyle(PlatonColor.linkLight)
                .clipShape(Capsule())
                .padding(.top, 12)
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    if coverage.rows.isEmpty {
                        Text("No sets logged this week — finish workouts and coverage builds from them.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.vertical, 9)
                    } else {
                        ForEach(coverage.rows, id: \.name) { row in
                            VStack(alignment: .leading, spacing: 0) {
                                // `.pg-mrow .mn` (L2294–2296):
                                // `Name | <b>count</b> of 10 sets`.
                                (Text(row.name + " | ")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    + Text("\(row.count)")
                                        .font(.system(size: PlatonType.body, weight: .bold))
                                    + Text(" of 10 sets")
                                        .font(.system(size: PlatonType.sub, weight: .medium))
                                        .foregroundStyle(PlatonColor.muted))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                // `.pg-pips` (L2289–2291): 10 pips,
                                // radius 6, height 21, gap 4;
                                // `on` when `i < min(count, 10)`.
                                HStack(spacing: 4) {
                                    ForEach(0..<10, id: \.self) { index in
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(index < min(row.count, 10) ? PlatonColor.accent : PlatonColor.surface3)
                                            .frame(maxWidth: 15)
                                            .frame(height: 21)
                                    }
                                }
                                .padding(.top, 8)
                            }
                            .padding(.vertical, 9)
                        }
                    }
                }
                ZStack(alignment: .topTrailing) {
                    VStack(spacing: 4) {
                        HumanSilhouette(isBack: showBackFigure)
                            .fill(PlatonColor.figFill)
                            .frame(width: 118, height: 246)
                            .overlay(
                                HumanSilhouette(isBack: showBackFigure)
                                    .stroke(PlatonColor.accent, lineWidth: 2)
                                    .frame(width: 118, height: 246)
                            )
                        Text(showBackFigure ? "BACK" : "FRONT")
                            .font(.system(size: PlatonType.micro, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    Button { showBackFigure.toggle() } label: {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.accent)
                            .frame(width: 38, height: 38)
                            .background(PlatonColor.surfaceSecondary)
                            .clipShape(Circle())
                            .overlay(
                                Circle().stroke(PlatonColor.glassLine, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                    .accessibilityLabel(showBackFigure ? "Show front figure" : "Show back figure")
                }
                .frame(width: 118)
            }
            .padding(.top, 6)
            HStack(spacing: 8) {
                ProgressPillGroup(
                    options: MuscleMetric.allCases,
                    selection: $muscleMetric,
                    title: { $0.label },
                    horizontalPadding: 4,
                    minHeight: 0
                )
            }
            .padding(.top, 12)
            ForEach(workoutMetricRows, id: \.workoutName) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(row.workoutName)
                            .font(.system(size: PlatonType.sub, weight: .bold))
                        Spacer()
                        Text(muscleMetricValue(for: row))
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.muted)
                    }
                    Text("Latest · \(row.latestDate, style: .date)")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
                .padding(.vertical, 12)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(PlatonColor.line)
                        .frame(height: 1)
                }
            }
        }
    }

    /// Muscle coverage for the selected week
    /// (`pgMuscleCompute`, L41081–41105): completed counting
    /// sets per `PG_MUSCLES` bucket in [weekStart, weekStart+7),
    /// rows only for buckets with sets, coverage % = mean of
    /// min(1, count/10) over all ten buckets, rounded.
    private var muscleCoverage: (rows: [(name: String, count: Int)], pct: Int) {
        let muscles = ["Chest", "Back", "Shoulders", "Biceps", "Triceps", "Quadriceps", "Hamstrings", "Glutes", "Calves", "Abs"]
        let groupMap: [String: String] = [
            "CHEST": "Chest", "BACK": "Back", "SHOULDERS": "Shoulders", "BICEPS": "Biceps",
            "TRICEPS": "Triceps", "QUADRICEPS": "Quadriceps", "HAMSTRINGS": "Hamstrings",
            "GLUTES": "Glutes", "CALVES": "Calves", "ABS / CORE": "Abs",
        ]
        var counts: [String: Int] = Dictionary(uniqueKeysWithValues: muscles.map { ($0, 0) })
        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile?.weekStart ?? .monday)
        guard let start = Calendar.current.date(byAdding: .day, value: -muscleWeekOffset * 7, to: weekStart),
              let end = Calendar.current.date(byAdding: .day, value: 7, to: start) else { return ([], 0) }
        let library = Dictionary(uniqueKeysWithValues: ExerciseLibrary.loadAll().map { ($0.id, $0) })
        for session in sessions where session.date >= start && session.date < end {
            for exercise in session.exercises {
                guard let muscle = library[exercise.exerciseId].flatMap({ groupMap[$0.group] }) else { continue }
                let sets = exercise.sets.filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }.count
                counts[muscle, default: 0] += sets
            }
        }
        let rows = muscles.compactMap { name -> (name: String, count: Int)? in
            let count = counts[name] ?? 0
            return count > 0 ? (name, count) : nil
        }
        let covered: Double = muscles.reduce(0.0) { partial, name in
            partial + min(1, Double(counts[name] ?? 0) / 10)
        }
        let pct = Int((covered / Double(muscles.count) * 100).rounded())
        return (rows, pct)
    }

    /// Per-workout metric rows for the `.pg-metric` selector.
    private var workoutMetricRows: [(workoutName: String, latestDate: Date, latestVolume: Double, sessionCount: Int, exerciseCount: Int)] {
        var grouped: [String: [WorkoutSession]] = [:]
        for session in sessions { grouped[session.workoutName, default: []].append(session) }
        return grouped.compactMap { name, group in
            guard let latest = group.max(by: { $0.date < $1.date }) else { return nil }
            return (
                workoutName: name,
                latestDate: latest.date,
                latestVolume: latest.workingVolume,
                sessionCount: group.count,
                exerciseCount: latest.exercises.count
            )
        }.sorted { $0.latestDate > $1.latestDate }
    }

    private func muscleMetricValue(for row: (workoutName: String, latestDate: Date, latestVolume: Double, sessionCount: Int, exerciseCount: Int)) -> String {
        switch muscleMetric {
        case .volume: return "\(row.latestVolume.cleanNumber) lb·reps"
        case .sessions: return "\(row.sessionCount) sessions"
        case .exercises: return "\(row.exerciseCount) exercises"
        }
    }

    /// Consistency as a real rate over a stated window:
    /// distinct ACTIVE days in the last 28 days, as a per-week
    /// average, under the uniform active-day rule (SM-5). No
    /// planned-workout total exists in the data, so no
    /// planned-vs-done percentage is claimed.
    private var consistencyText: String {
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: Date())
        guard let start = calendar.date(byAdding: .day, value: -27, to: end) else {
            // Date arithmetic cannot fail for a 27-day offset on a
            // valid date; if it ever did, say so rather than
            // labelling a lifetime total as a 4-week rate.
            return "Consistency (last 4 weeks): not available."
        }
        let active = uniformActiveDayStarts(
            weighInDates: weighIns.map(\.date),
            foodEntryDates: foodEntries.map(\.date),
            sessionDates: sessions.map(\.date),
            activityDates: activities.map(\.date)
        ).filter { $0 >= start && $0 <= end }
        let perWeek = Double(active.count) / 4
        return "Consistency (last 4 weeks): \(active.count) active days · \(perWeek.cleanNumber) per week on average."
    }

    /// Per-workout working-volume trend (SM-3), rendered from
    /// persisted sessions: latest vs previous session per
    /// workout name, newest workout first. Volumes come from
    /// `WorkoutSession.workingVolume` (see
    /// `workoutVolumeTrend`); nothing new is persisted.
    private var volumeTrend: [(workoutName: String, latestDate: Date, latestVolume: Double, previousDate: Date?, previousVolume: Double?)] {
        workoutVolumeTrend(sessions: sessions.map {
            (date: $0.date, workoutName: $0.workoutName, volume: $0.workingVolume)
        })
    }

    /// Structured PR rows (Patch 59, D20): the same global-best
    /// computation as before, kept structured so the `.pg-pr`
    /// rows can render name, `W × R` badge, "lbs · best set",
    /// and date separately instead of one preformatted string.
    /// The badge carries the best set's weight × reps (the
    /// reference template's `fmtW(w) × r`); the best set is
    /// the max-estimated-1RM counting set, as before — the
    /// reference picks the heaviest set, a computation
    /// difference outside the V-63 rendering fix.
    private var personalRecords: [(name: String, estimate: Double, date: Date, weight: Double, reps: Int)] {
        // Keyed by exerciseId (sessions carry it): same-named
        // exercises from different library entries no longer merge
        // into one record. The displayed name is the name on the
        // entry that set the best, and the date is the session date
        // that set it (sets carry no date of their own).
        var best: [String: (name: String, estimate: Double, date: Date, weight: Double, reps: Int)] = [:]
        for session in sessions {
            for exercise in session.exercises {
                for set in exercise.sets where set.isComplete && (set.type == .working || set.type == .drop) {
                    // PRs count completed working + drop sets only: warmup and
                    // light-deload sets never set records, and neither do
                    // unticked sets (H-9: unticked sets count for nothing).
                    let estimate = estimated1RM(weight: set.weight, reps: set.reps)
                    if estimate > (best[exercise.exerciseId]?.estimate ?? 0) {
                        best[exercise.exerciseId] = (name: exercise.exerciseName, estimate: estimate, date: session.date, weight: set.weight, reps: set.reps)
                    }
                }
            }
        }
        return best.values.sorted { $0.name < $1.name }
    }

    private var stepsRow: some View {
        // Patch 101 (reference Bonus Tracking row): today only —
        // count / goal, percent, chevron, and the shared bar.
        // Manual entries only (`StepEntry`); HealthKit imports
        // nothing in this build, so no entry means dashes,
        // never invented numbers. The row stays tappable with
        // no entry: the detail page is where a day is logged.
        let goal = profile?.dailyStepGoal ?? 9000
        let countText = stepEntries.first { $0.date.isSameDay(as: Date()) }.map { groupedInteger(Double($0.steps)) } ?? "—"
        let percentText = stepEntries.first { $0.date.isSameDay(as: Date()) }.map { "\(Int((Double($0.steps) / Double(max(goal, 1)) * 100).rounded()))%" } ?? "—%"
        let todaySteps = stepEntries.first { $0.date.isSameDay(as: Date()) }?.steps ?? 0
        return Button {
            path.append(.stepGoal)
        } label: {
            ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 14, horizontalPadding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(PlatonColor.linkSoft)
                                .frame(width: 40, height: 40)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                                )
                            Image(systemName: "figure.walk")
                                .font(.system(size: PlatonType.title2))
                                .foregroundStyle(PlatonColor.accent)
                        }
                        (Text(countText)
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .monospacedDigit()
                            + Text(" / \(groupedInteger(Double(goal))) steps today")
                            .font(.system(size: PlatonType.body, weight: .medium))
                            .foregroundStyle(PlatonColor.muted))
                            .lineLimit(1)
                        Spacer()
                        Text(percentText)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .monospacedDigit()
                        Image(systemName: "chevron.right")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    PlatonBar(value: Double(todaySteps), topOfRange: Double(goal), fillColor: PlatonColor.accent, height: 6)
                }
            }
        }
        .buttonStyle(.plain)
    }

    /// Recovery (main tab, `.pg-sec` card + `.pg-tiles.c2`):
    /// the section is a card (head: 25pt heart icon, name,
    /// "From Apple Health, when connected" subline) with a
    /// 2-column grid of `.pg-tile`s below it. The enable
    /// row / switch below the tiles is unchanged (see
    /// below): it writes the same stored flag the Settings
    /// Apple Health row owns. Gating is unchanged: this
    /// section renders only when Health sync is on.
    private var recoverySection: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(PlatonColor.linkSoft)
                            .frame(width: 40, height: 40)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(PlatonColor.glassLine, lineWidth: 1)
                            )
                        Image(systemName: "heart.fill")
                            .font(.system(size: 25))
                            .foregroundStyle(PlatonColor.accent)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("RECOVERY")
                            .font(.system(size: PlatonType.footnote, weight: .bold))
                            .tracking(0.72)
                            .foregroundStyle(PlatonColor.muted)
                        Text("From Apple Health, when connected")
                            .font(.system(size: PlatonType.footnote, weight: .medium))
                            .lineSpacing(12 * 0.3)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                    recoveryTile(title: "Sleep", value: "—")
                    recoveryTile(title: "Resting HR", value: "—")
                    recoveryTile(title: "HRV", value: "—")
                    recoveryTile(title: "Steps", value: "—")
                }
                .padding(.top, 12)
                // Enable row (D24, `.pg-sync`): the switch writes the
                // same stored flag the Settings Apple Health row owns
                // (write + save, no authorization request here — the
                // Settings row owns authorization; this build imports
                // no Health data either way). Gating is unchanged:
                // this section renders only when Health sync is on.
                HStack(spacing: 15) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13)
                            .fill(PlatonColor.surfaceSecondary)
                            .frame(width: 46, height: 46)
                        Image(systemName: "heart.fill")
                            .font(.system(size: PlatonType.title2))
                            .foregroundStyle(PlatonColor.danger)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Apple Health")
                            .font(.system(size: PlatonType.body, weight: .bold))
                        Text("Sleep, resting heart rate, HRV, and steps")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    // Patch 93.4: no toggle here. The section only
                    // renders while sync is ON, so the switch could
                    // only ever turn sync OFF — and flipping it off
                    // unmounted the section (and the switch) with
                    // no way back from this tab. Sync is managed
                    // in Settings, where the control already
                    // exists; this header stays a label.
                    Spacer()
                }
                .padding(.top, 12)
            }
        }
    }

    /// `.pg-tile` (L2078–2082): flat surface-2 tile, label
    /// 12/600 muted, value 20/700 (5pt top margin), subline
    /// 12/500 faint (3pt top margin). The previous 14/600
    /// values matched the analysis-sheet `.pg-mtile`, not
    /// the main-tab tile.
    private func recoveryTile(title: String, value: String) -> some View {
        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                Text(value)
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .monospacedDigit()
                    .padding(.top, 5)
                Text("Health sync is on, but no data has been imported in this build.")
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tile(title: String, value: String, subline: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: PlatonType.footnote, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                    Spacer()
                    Image(systemName: "info.circle")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.faint)
                        .frame(width: 14, height: 14)
                }
                Text(value)
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .tracking(-0.3)
                    .lineSpacing(20 * 0.1)
                    .monospacedDigit()
                    .padding(.top, 5)
                if let subline {
                    Text(subline)
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .lineSpacing(12 * 0.35)
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, 3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .background(PlatonColor.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(ProgressFlatTileButtonStyle())
    }

    /// Tile info dialogs (D16): the shared centered `.pop`
    /// dialog (`.pop-card` geometry, 330 max width, 22pt radius,
    /// 22pt padding, surface-solid) instead of the system
    /// `.popover` sheets. Body text is the `#info-pop .pop-sub`
    /// form: 16pt, line-height 1.55, 8pt top margin. The Done
    /// action uses the shared `.pop-start` button style.
    private var tileInfoDialogs: some View {
        Group {
            if showStreakPopover {
                PlatonPopDialog(title: "Streak", onClose: closeTileDialogs) {
                    VStack(alignment: .leading, spacing: 0) {
                        // Patch 100: wording follows the Dec 6, 2026 rule change — any Workout-tab activity counts.
                        Text("Streak counts consecutive days on which you completed at least one daily task: logging your weight, finishing a workout, logging food, or logging any activity in the Workout tab. It counts through today when today is logged; when today is not logged yet, a streak through yesterday is still alive.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("Done", action: closeTileDialogs)
                            .platonPopStart()
                            .padding(.top, 14)
                    }
                }
            } else if showAvgCalPopover {
                PlatonPopDialog(title: "Avg Calories", onClose: closeTileDialogs) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Average calories per day across days with logged foods only. Days with no logged foods are not counted.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("Done", action: closeTileDialogs)
                            .platonPopStart()
                            .padding(.top, 14)
                    }
                }
            } else if showTDEEPopover {
                PlatonPopDialog(title: "Est. TDEE", onClose: closeTileDialogs) {
                    VStack(alignment: .leading, spacing: 0) {
                        tdeeDialogContent
                            .padding(.top, 8)
                        Button("Done", action: closeTileDialogs)
                            .platonPopStart()
                            .padding(.top, 14)
                    }
                }
            }
        }
    }

    private func closeTileDialogs() {
        showStreakPopover = false
        showAvgCalPopover = false
        showTDEEPopover = false
    }

    private var tdeeDialogContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let breakdown = tdeeBreakdown, let profile {
                Text(breakdown.usedBlend ? "Blended estimate" : "Picker-only estimate")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                breakdownRow("BMR (Mifflin-St Jeor)", "\(breakdown.bmr.macroWholeNumber) cal")
                breakdownRow("Activity picker (\(profile.activityLevel.label))", "\(breakdown.pickerTDEE.macroWholeNumber) cal")
                if let measured = breakdown.measured {
                    breakdownRow("Measured activity — logged cardio only (28 days, recency-weighted, active days only)", "\(measured.macroWholeNumber) cal/day")
                } else {
                    Text("Fewer than 7 active days logged, so the picker value is used on its own.")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(PlatonColor.muted)
                }
                breakdownRow("Estimated TDEE\(breakdown.usedBlend ? " (blended)" : " (picker-only)")", "\(breakdown.blended.macroWholeNumber) cal")
                Text(breakdown.usedBlend
                    ? "Blended estimate: Mifflin-St Jeor BMR × activity picker, blended 50/50 with measured activity — logged cardio calories only, recency-weighted over the last 28 days, active days only — and capped at ±15% of the picker value. No step data in this build."
                    : "Picker-only estimate: Mifflin-St Jeor BMR × activity picker, from what you entered in your profile. No step data in this build. With 7 or more active days of logged cardio in the last 28 days, the live estimate blends in measured activity instead.")
                    .font(.system(size: PlatonType.caption)).foregroundStyle(PlatonColor.muted)
            } else {
                Text("Set up your profile (sex, age, height, weight) to see an estimated TDEE.")
                    .font(.system(size: PlatonType.sub))
            }
        }
    }

    private func breakdownRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: PlatonType.sub))
            Spacer()
            // Patch 100: tabular numbers (beauty item 8) — calorie values.
            Text(value).font(.system(size: PlatonType.sub, weight: .semibold)).monospacedDigit()
        }
    }
}

/// Progress-local flat surface tile (Patch 59, D31): a flat
/// fill, radius 18, padding 14/16 (or the caller's variant) —
/// NO border, NO shadow, NO blur. This is deliberately NOT
/// `PlatonCard` and must not be replaced by it: the reference
/// counterparts (`.pg-conf-card`, `.pg-tile`, `.pg-entry`,
/// `.pg-create`, `.pg-chart`, `.pg-goalrow`) are flat surface
/// fills. Internal (not private) so the same tab's other pushed
/// pages can use the same tile; it is NOT a shared Design.swift
/// component.
struct ProgressFlatTile<Content: View>: View {
    var fill: Color
    var verticalPadding: CGFloat = 14
    var horizontalPadding: CGFloat = 16
    let content: Content

    init(fill: Color, verticalPadding: CGFloat = 14, horizontalPadding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.fill = fill
        self.verticalPadding = verticalPadding
        self.horizontalPadding = horizontalPadding
        self.content = content()
    }

    var body: some View {
        content
            .padding(.vertical, verticalPadding)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

enum ProgressPillKind {
    case plain
    case delta
    /// `.pg-pill.gold` (L2067): amber 15% background, amber
    /// text — the Workouts pill.
    case gold
}

/// `.pg-pill` / `.pg-delta` / `.pg-pill.gold` (D7): 11pt/700,
/// tabular, padding 4/9, radius 99. Plain = surface-2 fill +
/// text color; delta = volt 15% fill + volt text; gold =
/// amber 15% fill + amber text.
struct ProgressPill: View {
    var text: String
    var systemImage: String?
    var kind: ProgressPillKind = .plain

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            Text(text)
        }
        .lineLimit(1)
        .font(.system(size: PlatonType.caption, weight: .bold))
        .monospacedDigit()
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            kind == .delta ? PlatonColor.volt.opacity(0.15)
            : kind == .gold ? PlatonColor.amber.opacity(0.15)
            : PlatonColor.surfaceSecondary
        )
        .foregroundStyle(
            kind == .delta ? PlatonColor.volt
            : kind == .gold ? PlatonColor.amber
            : PlatonColor.text
        )
        .clipShape(Capsule())
    }
}

enum ProgressEmptyVariant {
    /// `.hist-empty`: faint 16/500, line-height 1.55, padding 30/12/10.
    case hist
    /// `.pg-wc-empty`: muted 14/500, line-height 1.5, padding 14/0.
    case slot
    /// `.pg-micro-empty`: muted 14/500, line-height 1.5, padding 10/0/4.
    case micro
}

/// Progress-local text-only empty states (D26): no icon. The
/// shared `PlatonEmptyState` (icon + 14pt + 20pt padding) is
/// deliberately not used here.
struct ProgressEmptyText: View {
    var message: String
    var variant: ProgressEmptyVariant = .hist

    var body: some View {
        Text(message)
            .font(.system(size: variant == .hist ? PlatonType.body : PlatonType.sub, weight: .medium))
            .lineSpacing(variant == .hist ? 16 * 0.55 : 14 * 0.5)
            .foregroundStyle(variant == .hist ? PlatonColor.muted : PlatonColor.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, variant == .hist ? 12 : 0)
            .padding(.top, variant == .hist ? 30 : variant == .micro ? 10 : 14)
            .padding(.bottom, variant == .hist ? 10 : variant == .micro ? 4 : 0)
    }
}

/// Pressed state for flat tiles (`.pg-tile-btn` active =
/// surface-3): a translucent surface-3 wash over the tile while
/// pressed. Approximation — the tile's own surface-2 fill is
/// inside the label, so the wash reads as the active state
/// without restacking the label.
struct ProgressFlatTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .fill(configuration.isPressed ? PlatonColor.surface3 : .clear)
            )
    }
}

/// Local pill group for the `.pg-range` / `.pg-mtabs` /
/// `.pg-metric` geometries (D10/D17/D21): surface-2 capsule,
/// 4pt padding, 2pt gap; buttons 14/600, 8pt vertical padding,
/// active link-soft-2 + link-light, inactive muted. The shared
/// `PlatonSegmentControl` is the `.seg` geometry (36pt,
/// 7/16 padding) and does NOT match these values, so it is not
/// used here. Labels are the caller's (reference labels for
/// these groups are not quoted).
struct ProgressPillGroup<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var horizontalPadding: CGFloat
    var minHeight: CGFloat

    init(options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String, horizontalPadding: CGFloat, minHeight: CGFloat) {
        self.options = options
        self._selection = selection
        self.title = title
        self.horizontalPadding = horizontalPadding
        self.minHeight = minHeight
    }

    init(options: [String], selection: Binding<String>, horizontalPadding: CGFloat, minHeight: CGFloat) where Value == String {
        self.options = options
        self._selection = selection
        self.title = { $0 }
        self.horizontalPadding = horizontalPadding
        self.minHeight = minHeight
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isActive = selection == option
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .padding(.vertical, 8)
                        .padding(.horizontal, horizontalPadding)
                        .frame(maxWidth: .infinity, minHeight: minHeight)
                        .background(isActive ? PlatonColor.linkSoft2 : .clear)
                        .foregroundStyle(isActive ? PlatonColor.linkLight : PlatonColor.muted)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(Capsule())
    }
}

/// Weekly-macros chart metric (D17): `.pg-mtabs` order
/// "Calories, Protein, Carbs, Fat" (HTML L3602), default
/// Calories.
enum MacroChartMetric: String, CaseIterable, Hashable {
    case calories
    case protein
    case carbs
    case fat

    var label: String {
        switch self {
        case .calories: return "Calories"
        case .protein: return "Protein"
        case .carbs: return "Carbs"
        case .fat: return "Fat"
        }
    }

    func value(from entry: FoodEntry) -> Double {
        switch self {
        case .calories: return entry.calories
        case .protein: return entry.protein
        case .carbs: return entry.carbs
        case .fat: return entry.fat
        }
    }
}

/// Volume-row metric (D21). Labels are assistant-chosen; the
/// reference quotes `.pg-metric` geometry only.
enum MuscleMetric: String, CaseIterable, Hashable {
    case volume
    case sessions
    case exercises

    var label: String {
        switch self {
        case .volume: return "Volume"
        case .sessions: return "Sessions"
        case .exercises: return "Exercises"
        }
    }
}

/// Day-starts with any logged activity under the uniform
/// active-day rule (SM-5, Patch 31, assistant-decided uniform
/// rule, identical in all Patch 31 workers' briefs): a day
/// counts as active if it has a WeighIn, a FoodEntry, a
/// WorkoutSession, OR an ActivityLog of any kind. Drives
/// consistency counting in Progress (the streak now uses
/// `taskCompletedDayStarts` — Patch 79, D-02). TDEE blending
/// is unchanged (the delegated model, untouched).
func uniformActiveDayStarts(
    weighInDates: [Date],
    foodEntryDates: [Date],
    sessionDates: [Date],
    activityDates: [Date]
) -> Set<Date> {
    Set(
        weighInDates.map(\.dayStart)
            + foodEntryDates.map(\.dayStart)
            + sessionDates.map(\.dayStart)
            + activityDates.map(\.dayStart)
    )
}

/// Per-workout working-volume trend from persisted sessions
/// (SM-3, Patch 31): for each workout name, the latest
/// session's volume and the previous session's, newest
/// workout first. Scoping matches `previousSets` in
/// WorkoutView: same workout name only — a session never
/// becomes the "previous" for a different workout. Callers
/// pass volumes already computed by
/// `WorkoutSession.workingVolume` (completed working + drop
/// sets only; warmup/deload excluded); the filter is defined
/// there and is NOT redefined here. Nothing is persisted by
/// this function.
func workoutVolumeTrend(
    sessions: [(date: Date, workoutName: String, volume: Double)]
) -> [(workoutName: String, latestDate: Date, latestVolume: Double, previousDate: Date?, previousVolume: Double?)] {
    var grouped: [String: [(date: Date, volume: Double)]] = [:]
    for session in sessions {
        grouped[session.workoutName, default: []].append((date: session.date, volume: session.volume))
    }
    var result: [(workoutName: String, latestDate: Date, latestVolume: Double, previousDate: Date?, previousVolume: Double?)] = []
    for (name, entries) in grouped {
        let sorted = entries.sorted { $0.date < $1.date }
        guard let latest = sorted.last else { continue }
        let previous = sorted.dropLast().last
        result.append((
            workoutName: name,
            latestDate: latest.date,
            latestVolume: latest.volume,
            previousDate: previous?.date,
            previousVolume: previous?.volume
        ))
    }
    return result.sorted { $0.latestDate > $1.latestDate }
}

/// Signed change wording for one volume comparison: "+123
/// lb·reps vs previous", "-123 lb·reps vs previous", or "No
/// change vs previous" at exactly zero.
func volumeChangeText(_ change: Double) -> String {
    if change == 0 { return "No change vs previous" }
    let signed = change > 0 ? "+\(change.cleanNumber)" : change.cleanNumber
    return "\(signed) lb·reps vs previous"
}

private struct GoalPickerPage: View {
    var profile: Profile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var goal: Goal = .maintain
    @State private var pace = ""

    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var goalKeyboardHeight: CGFloat = 0
    @State private var isGoalKeyboardUp = false

    /// The floating pills' lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.
    private var goalKeyboardLift: CGFloat {
        goalKeyboardHeight > 0.5 ? goalKeyboardHeight : 0
    }

    /// Preset paces per goal. Maintain has no pace at all.
    private var presetPaces: [Double] {
        switch goal {
        case .loseFat: return [0.5, 1.0, 1.5]
        case .leanBulk: return [0.25, 0.5, 0.75]
        case .maintain: return []
        }
    }

    private var paceValue: Double? { Double(pace) }
    private var paceOverCap: Bool { (paceValue ?? 0) > 2.0 }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UM-31)
        // (ScrollView + margin + 96pt clearance over the glass field).
        // No Cancel toolbar item (UM-22): pushed page, the chrome
        // bar's back circle is the exit; Save below is the
        // draft-commit action and stays.
            VStack(spacing: 8) {
                    ForEach([Goal.loseFat, Goal.maintain, Goal.leanBulk], id: \.self) { option in
                        PlatonOptionRow(
                            label: option.label,
                            isSelected: goal == option,
                            action: {
                                goal = option
                                if option == .maintain {
                                    // Clear the in-sheet pace too, so
                                    // switching back does not resurrect it.
                                    pace = ""
                                }
                            },
                            selectedFill: PlatonColor.linkSoft2,
                            selectedBorderColor: PlatonColor.accent,
                            checkmarkColor: PlatonColor.voltInk
                        )
                    }
                    if goal != .maintain {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Pace")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.bottom, 8)
                            VStack(spacing: 8) {
                                ForEach(presetPaces, id: \.self) { preset in
                                    PlatonOptionRow(
                                        label: "\(preset.cleanNumber) lb/week",
                                        isSelected: paceValue == preset,
                                        action: { pace = String(preset) },
                                        selectedFill: PlatonColor.linkSoft2,
                                        selectedBorderColor: PlatonColor.accent,
                                        checkmarkColor: PlatonColor.voltInk
                                    )
                                }
                            }
                            HStack(spacing: 12) {
                                Text("Custom pace")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                Spacer()
                                PlatonPInput(placeholder: "0.5", text: $pace, width: 84)
                                PlatonUnitPill(text: "lb/wk")
                            }
                            .padding(.top, 12)
                        }
                        .padding(.top, 18)
                        if paceOverCap {
                            Text("Pace is capped at 2.0 lb per week.")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }
                    goalSaveButton
                        // Patch 105: one combined disabled call (a
                        // second `.disabled` would be shadowed) —
                        // the button stays in the layout, invisible
                        // and untappable, while the keyboard is up,
                        // so the content size never jumps; the
                        // floating copy above the keyboard is the
                        // live one.
                        .disabled((goal != .maintain && (paceValue ?? 0) <= 0) || isGoalKeyboardUp)
                        .opacity(isGoalKeyboardUp ? 0 : 1)
                        .accessibilityHidden(isGoalKeyboardUp)
                }
            .platonPushedPage()
            // Patch 105: the keyboard's overlap with this page
            // and whether the keyboard is up at all, reported by
            // `KeyboardOverlapReader` (AddFoodView.swift) from
            // UIKit's keyboard layout guide — no frame
            // measurement, no coordinate-space assumption.
            // Visibility is driven by keyboard-up (see
            // `isGoalKeyboardUp`): the container shrinks to the
            // keyboard's top edge, so the overlap alone reads
            // zero once the keyboard settles. These modifiers
            // sit after `.platonPushedPage()` so they attach
            // to the page's ScrollView, not the scroll content.
            .background(KeyboardOverlapReader(overlap: $goalKeyboardHeight, isKeyboardUp: $isGoalKeyboardUp))
            // Patch 105: the floating copy of the Save button
            // plus the Done pill, offset to sit directly above
            // the keyboard — the reported overlap plus a 12pt
            // gap — with the page margin on the sides. Both
            // exist only while the keyboard is up; with the
            // keyboard down the in-flow button is the only one.
            // `.offset` (not padding) carries the lift, so only
            // the buttons' own rects are tappable. No toolbar
            // of any kind — the Patch 91.7 ban stands.
            .overlay(alignment: .bottom) {
                if isGoalKeyboardUp {
                    HStack(alignment: .bottom, spacing: 10) {
                        goalSaveButton
                            .disabled(goal != .maintain && (paceValue ?? 0) <= 0)
                        goalDonePill
                    }
                    .padding(.horizontal, PlatonLayout.margin)
                    .offset(y: -(goalKeyboardLift + 12))
                    .transition(.opacity)
                }
            }
            // Patch 105: the lift animates with a fixed 0.25s
            // ease-out, matching Patch 104.3.
            .animation(.easeOut(duration: 0.25), value: goalKeyboardLift)
            .onAppear {
                    goal = profile.goal
                    // A stored pace of 0 means Maintain cleared it:
                    // start blank instead of resurrecting it.
                    pace = profile.paceLbsPerWeek == 0 ? "" : String(profile.paceLbsPerWeek)
                }
    }

    /// The "Save" button (Patch 105): the draft-commit action,
    /// shared verbatim between the in-flow copy and the
    /// floating copy. The disabled state is applied per copy
    /// (the in-flow copy also hides while the keyboard is up).
    private var goalSaveButton: some View {
        Button("Save") {
            profile.goal = goal
            if goal == .maintain {
                // Clear the stored pace: switching to
                // Maintain leaves no stale pace to
                // resurrect when switching back.
                profile.paceLbsPerWeek = 0
            } else if let paceValue, paceValue > 0 {
                profile.paceLbsPerWeek = min(paceValue, 2.0)
            }
            try? modelContext.save()
            dismiss()
        }
        .platonPrimary()
    }

    /// The floating Done pill (Patch 105): capsule styling
    /// matching Patch 104.3's pills. The pace field is a
    /// `PlatonPInput` with no focus binding exposed, so the
    /// pill uses the global resign action; it never saves.
    private var goalDonePill: some View {
        Button("Done") {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .font(.system(size: PlatonType.body, weight: .semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(PlatonColor.surfaceSolid)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
        .buttonStyle(.plain)
    }
}

/// Daily Step Goal detail page (Patch 101): the reference's
/// pushed page behind the Progress tab's Steps row. Manual
/// entries only — the count and goal pencils open typeable
/// edit sheets that upsert `StepEntry` rows / write
/// `profile.dailyStepGoal`. The 14-day trend, averages, and
/// goal counts derive from the stored rows; nothing is
/// imported (HealthKit is unentitled — the sync toggle below
/// mirrors Settings exactly and stays honest about that).
/// A separate struct, never inline in the destination switch:
/// view-type depth (Patch 100.8) — each section stays its own
/// piece.
private struct StepGoalDetailView: View {
    var profile: Profile?

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \StepEntry.date) private var stepEntries: [StepEntry]
    /// Day offset from today (0 = today, negative = past).
    /// The right chevron caps at today: no future days.
    @State private var dayOffset: Int = 0
    @State private var showCountSheet = false
    @State private var showGoalSheet = false
    /// Health sync status-note state, mirroring the Settings
    /// health row exactly: false until the toggle is flipped
    /// on, cleared again on flip-off.
    @State private var healthStatus: HealthSyncStatus = .notConnected
    @State private var showHealthNote = false

    /// The profile's goal, or the reference default when no
    /// profile exists yet.
    private var goal: Int { profile?.dailyStepGoal ?? 9000 }

    private var selectedDay: Date {
        Calendar.current.date(byAdding: .day, value: dayOffset, to: Date().dayStart) ?? Date().dayStart
    }

    private var dayLabel: String {
        switch dayOffset {
        case 0: return "TODAY"
        case -1: return "YESTERDAY"
        default: return selectedDay.formatted(.dateTime.month(.abbreviated).day().year()).uppercased()
        }
    }

    /// Logged steps for a day, if any.
    private func steps(for day: Date) -> Int? {
        stepEntries.first { $0.date.isSameDay(as: day) }?.steps
    }

    private var selectedSteps: Int? { steps(for: selectedDay) }

    private var selectedPercentText: String {
        guard let selectedSteps else { return "—%" }
        return "\(Int((Double(selectedSteps) / Double(max(goal, 1)) * 100).rounded()))%"
    }

    private var goalLineText: String {
        guard let selectedSteps else { return "No steps logged for this day yet." }
        let remaining = goal - selectedSteps
        return remaining > 0 ? "\(grouped(remaining)) steps to your goal" : "Goal reached"
    }

    /// Thousands-separated integers, mirroring ProgressView's
    /// `groupedInteger` (private there, so repeated here).
    private func grouped(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en-US")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    /// The 14 calendar days ending today, oldest first.
    private var trendDays: [Date] {
        (0..<14).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date().dayStart) }.reversed()
    }

    /// The 14 days before the trend window, oldest first.
    private var priorDays: [Date] {
        (14..<28).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date().dayStart) }.reversed()
    }

    private var trendValues: [StepTrendDay] {
        trendDays.map { StepTrendDay(date: $0, steps: steps(for: $0) ?? 0) }
    }

    private var trendHasEntries: Bool { trendDays.contains { steps(for: $0) != nil } }
    private var priorHasEntries: Bool { priorDays.contains { steps(for: $0) != nil } }

    /// Mean over days WITH entries; nil when none logged.
    private func average(over days: [Date]) -> Double? {
        let logged = days.compactMap { steps(for: $0) }
        guard !logged.isEmpty else { return nil }
        return Double(logged.reduce(0, +)) / Double(logged.count)
    }

    private func goalDays(over days: [Date]) -> Int {
        days.compactMap { steps(for: $0) }.filter { $0 >= goal }.count
    }

    private var trendMax: Double {
        max(Double(goal), Double(trendValues.map(\.steps).max() ?? 0), 1)
    }

    /// (isDown, magnitude) vs the prior window, nil when the
    /// prior window has no logged days (no honest baseline)
    /// or the windows tie.
    private var averageDelta: (down: Bool, magnitude: Int)? {
        guard let current = average(over: trendDays), let prior = average(over: priorDays) else { return nil }
        let diff = Int((current - prior).rounded())
        guard diff != 0 else { return nil }
        return (diff < 0, abs(diff))
    }

    private var goalDelta: (down: Bool, magnitude: Int)? {
        guard priorHasEntries else { return nil }
        let diff = goalDays(over: trendDays) - goalDays(over: priorDays)
        guard diff != 0 else { return nil }
        return (diff < 0, abs(diff))
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()`, the
        // same as the sibling pages; the chrome bar comes from
        // `platonSheetTopChrome` at the destination.
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            dayPager
            heroSection
            goalCard
            trendSection
            statCards
            if let profile {
                syncSection(profile: profile)
            }
        }
        .platonPushedPage()
        .sheet(isPresented: $showCountSheet) {
            StepCountEditSheet(day: selectedDay, existing: stepEntries.first { $0.date.isSameDay(as: selectedDay) })
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showGoalSheet) {
            if let profile {
                StepGoalEditSheet(profile: profile)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private var dayPager: some View {
        HStack {
            Button { dayOffset -= 1 } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous day")
            Spacer()
            Text(dayLabel)
                .font(.system(size: PlatonType.footnote, weight: .semibold))
                .tracking(0.72)
                .foregroundStyle(PlatonColor.muted)
            Spacer()
            Button { dayOffset += 1 } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next day")
            .disabled(dayOffset >= 0)
            .opacity(dayOffset >= 0 ? 0.35 : 1)
        }
    }

    private var heroSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(selectedSteps.map { grouped($0) } ?? "—")
                    .font(.system(size: PlatonType.hero, weight: .bold))
                    .tracking(-0.68)
                    .monospacedDigit()
                Text("steps")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                Button { showCountSheet = true } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit steps")
                Spacer()
                Text(selectedPercentText)
                    .font(.system(size: PlatonType.title, weight: .bold))
                    .foregroundStyle(PlatonColor.accent)
                    .monospacedDigit()
            }
            PlatonBar(value: Double(selectedSteps ?? 0), topOfRange: Double(goal), fillColor: PlatonColor.accent, height: 8)
            Text(goalLineText)
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        }
    }

    private var goalCard: some View {
        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily Goal")
                        .font(.system(size: PlatonType.body, weight: .bold))
                    Text("Applies to today and going forward")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                Text(grouped(goal))
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .monospacedDigit()
                if profile != nil {
                    Button { showGoalSheet = true } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.muted)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit daily step goal")
                }
            }
        }
    }

    private var trendSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("STEP TREND")
                .font(.system(size: PlatonType.footnote, weight: .bold))
                .tracking(0.72)
                .foregroundStyle(PlatonColor.muted)
            Text("Last 14 Days")
                .font(.system(size: PlatonType.title3, weight: .semibold))
            if trendHasEntries {
                Chart {
                    ForEach(trendValues) { day in
                        BarMark(
                            x: .value("Day", day.date, unit: .day),
                            y: .value("Steps", Double(day.steps))
                        )
                        .foregroundStyle(PlatonColor.accent)
                    }
                    RuleMark(y: .value("Goal", Double(goal)))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(PlatonColor.accent)
                }
                .chartYScale(domain: 0...trendMax)
                .chartYAxis(.hidden)
                .chartXAxis(.hidden)
                .frame(height: 180)
                HStack {
                    Text(trendDays.first?.formatted(.dateTime.month(.abbreviated).day()) ?? "")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    Spacer()
                    Text("Today")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
            } else {
                Text("No steps logged in the last 14 days.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
            }
        }
    }

    private var statCards: some View {
        HStack(spacing: PlatonLayout.gap) {
            statTile(
                label: "Average",
                value: average(over: trendDays).map { grouped(Int($0.rounded())) } ?? "—",
                unit: "steps",
                delta: averageDelta
            )
            statTile(
                label: "Goal Achieved",
                value: "\(goalDays(over: trendDays))",
                unit: goalDays(over: trendDays) == 1 ? "day" : "days",
                delta: goalDelta
            )
        }
    }

    private func statTile(label: String, value: String, unit: String, delta: (down: Bool, magnitude: Int)?) -> some View {
        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value)
                        .font(.system(size: PlatonType.title2, weight: .bold))
                        .monospacedDigit()
                    Text(unit)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    if let delta {
                        Spacer()
                        HStack(spacing: 2) {
                            Image(systemName: delta.down ? "arrow.down" : "arrow.up")
                            Text(grouped(delta.magnitude))
                        }
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(delta.down ? PlatonColor.amber : PlatonColor.volt)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Sync row: the toggle is bound EXACTLY like the Settings
    /// health row (flip the stored flag, save, request
    /// authorization on ON and show the status note, clear
    /// the note on OFF). The row's label is the Toggle's
    /// label, as in Settings; the status note below follows
    /// the returned status verbatim. No footnote when OFF.
    private func syncSection(profile: Profile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { profile.healthSyncEnabled },
                set: {
                    profile.healthSyncEnabled = $0
                    try? modelContext.save()
                    if $0 {
                        Task {
                            healthStatus = await HealthKitService().requestAuthorization()
                            showHealthNote = true
                        }
                    } else {
                        showHealthNote = false
                    }
                }
            )) {
                HStack(spacing: 15) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13)
                            .fill(PlatonColor.surfaceSecondary)
                            .frame(width: 46, height: 46)
                        Image(systemName: "heart.fill")
                            .font(.system(size: PlatonType.title2))
                            .foregroundStyle(PlatonColor.danger)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Sync with Apple Health")
                            .font(.system(size: PlatonType.body, weight: .bold))
                        Text("Auto-import your daily step count")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
            }
            .platonMesoSwitch()
            if showHealthNote {
                switch healthStatus {
                case .notConnected:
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
    }
}

/// One trend-chart day: a named type (not a tuple) so the
/// chart's `ForEach` needs no tuple key path.
private struct StepTrendDay: Identifiable {
    var date: Date
    var steps: Int
    var id: Date { date }
}

/// Typeable step-count editor (Patch 101). Upserts the day's
/// `StepEntry` (matched by start-of-day) or removes it.
/// Sheet chrome follows the Dashboard weigh-in sheet: medium
/// detent + drag indicator (applied by the presenter).
private struct StepCountEditSheet: View {
    let day: Date
    var existing: StepEntry?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @FocusState private var fieldFocused: Bool

    /// Parsed value within the 0–200,000 guard, nil otherwise.
    private var parsedValue: Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), (0...200000).contains(value) else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Steps for \(day.formatted(.dateTime.month(.abbreviated).day().year()))")
                .font(.system(size: PlatonType.title3, weight: .semibold))
            TextField("Steps", text: $text)
                .keyboardType(.numberPad)
                .focused($fieldFocused)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .monospacedDigit()
                .padding(12)
                .background(PlatonColor.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Button("Save") {
                guard let parsedValue else { return }
                if let existing {
                    existing.steps = parsedValue
                } else {
                    modelContext.insert(StepEntry(date: day, steps: parsedValue))
                }
                try? modelContext.save()
                dismiss()
            }
            .platonPrimary()
            .disabled(parsedValue == nil)
            if existing != nil {
                Button("Remove entry", role: .destructive) {
                    if let existing { modelContext.delete(existing) }
                    try? modelContext.save()
                    dismiss()
                }
                .frame(maxWidth: .infinity)
            }
            Button("Cancel") { dismiss() }
                .buttonStyle(.plain)
                .foregroundStyle(PlatonColor.accent)
                .frame(maxWidth: .infinity)
        }
        .padding(PlatonLayout.margin)
        .onAppear {
            text = existing.map { "\($0.steps)" } ?? ""
            fieldFocused = true
        }
    }
}

/// Typeable daily-goal editor (Patch 101). Writes
/// `profile.dailyStepGoal` (1,000–50,000 guard). Same sheet
/// chrome as the step-count editor.
private struct StepGoalEditSheet: View {
    var profile: Profile

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @FocusState private var fieldFocused: Bool

    private var parsedValue: Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), (1000...50000).contains(value) else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Daily step goal")
                .font(.system(size: PlatonType.title3, weight: .semibold))
            Text("Applies to today and going forward")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            TextField("Steps per day", text: $text)
                .keyboardType(.numberPad)
                .focused($fieldFocused)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .monospacedDigit()
                .padding(12)
                .background(PlatonColor.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Button("Save") {
                guard let parsedValue else { return }
                profile.dailyStepGoal = parsedValue
                try? modelContext.save()
                dismiss()
            }
            .platonPrimary()
            .disabled(parsedValue == nil)
            Button("Cancel") { dismiss() }
                .buttonStyle(.plain)
                .foregroundStyle(PlatonColor.accent)
                .frame(maxWidth: .infinity)
        }
        .padding(PlatonLayout.margin)
        .onAppear {
            text = "\(profile.dailyStepGoal)"
            fieldFocused = true
        }
    }
}

/// Micro settings: 8 micros, pick up to 4. Amounts only.
/// The selection is persisted by the caller (see ProgressView's
/// @AppStorage-backed binding).
private struct MicroSettingsPage: View {
    @Binding var selected: Set<String>
    @State private var capMessageShown = false

    private let allMicros = ["Fiber", "Sodium", "Sugar", "Calcium", "Iron", "Potassium", "Vitamin C", "Vitamin D"]

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UM-31)
        // (ScrollView + margin + 96pt clearance over the glass field).
        // No Done toolbar item (UM-22): pushed page whose
        // toggles save on change; back chevron is the exit.
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Pick up to 4")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.muted)
                    if capMessageShown {
                        Text("Pick up to 4 — turn one off first.")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                    }
                    Text("Only Fiber, Sodium, and Sugar have data from logged foods in this build. The others will read “not listed”.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.muted)
                    ForEach(allMicros, id: \.self) { micro in
                        Toggle(micro, isOn: Binding(
                            get: { selected.contains(micro) },
                            set: { isOn in
                                if isOn {
                                    if selected.contains(micro) {
                                        capMessageShown = false
                                    } else if selected.count < 4 {
                                        selected.insert(micro)
                                        capMessageShown = false
                                    } else {
                                        // A 5th toggle-on is refused
                                        // with feedback, never
                                        // silently ignored.
                                        capMessageShown = true
                                    }
                                } else {
                                    selected.remove(micro)
                                    capMessageShown = false
                                }
                            }
                        ))
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .platonPgSwitch()
                    }
                }
            .platonPushedPage()
    }
}

private struct CheckInPage: View {
    var profile: Profile?
    var datedWeeklyAverages: [(weekStart: Date, weekLabel: String, averageLbs: Double, changeVsPrior: Double?)]
    var weighInDates: [Date] = []
    /// Estimated TDEE from the Progress tab (Patch 59, D28):
    /// nil when the profile is incomplete — the total block is
    /// then omitted rather than invented.
    var estimatedTDEE: Double? = nil
    /// The record being edited via its history-row pencil
    /// (Patch 93.4). Nil for a fresh check-in: the page
    /// computes the verdict from current data and upserts the
    /// current week. When set, the page shows the STORED
    /// verdict (recomputing from current data would mislabel
    /// an old week) and saving updates this record's week.
    var editingRecord: CheckInRecord? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    /// Stored check-ins, for the upsert (Patch 93.4): saving
    /// must update the week's existing record, never insert a
    /// second one for the same week.
    @Query private var storedCheckIns: [CheckInRecord]
    /// The typed suggestion, as text. The stored field keeps its
    /// historical name (`appliedCalorieChange`); the UI never
    /// calls the suggestion "applied" — recording one changes
    /// nothing automatically, and no override/target wiring is
    /// done here (that would need the full four-field override
    /// save path; the verdict is advisory only).
    @State private var suggestedChangeText = ""

    /// True when the two most recent weighed weeks are not
    /// consecutive: a week with no weigh-ins sits between them, so
    /// their difference is not a one-week rate and no verdict is
    /// computed from it.
    private var hasGapWeek: Bool {
        guard datedWeeklyAverages.count >= 2 else { return false }
        let last = datedWeeklyAverages[datedWeeklyAverages.count - 1]
        let prior = datedWeeklyAverages[datedWeeklyAverages.count - 2]
        return !areAdjacentWeeks(prior.weekStart, last.weekStart)
    }

    private var latestWeek: (weekStart: Date, weekLabel: String, averageLbs: Double, changeVsPrior: Double?)? {
        datedWeeklyAverages.last
    }

    private var priorWeek: (weekStart: Date, weekLabel: String, averageLbs: Double, changeVsPrior: Double?)? {
        guard datedWeeklyAverages.count >= 2 else { return nil }
        return datedWeeklyAverages[datedWeeklyAverages.count - 2]
    }

    private var targetRate: Double? {
        guard let profile else { return nil }
        switch profile.goal {
        case .loseFat: return -profile.paceLbsPerWeek
        case .leanBulk: return profile.paceLbsPerWeek
        case .maintain: return 0
        }
    }

    /// Recency + completeness guard (assistant-chosen thresholds,
    /// flagged): no verdict when the most recent weighed week is
    /// stale — older than last week — or when it holds fewer than
    /// 3 days with weigh-ins. A verdict from ancient weeks, or
    /// from a 1-day partial week against a full prior week, would
    /// steer the calorie decision on evidence the user cannot see.
    private var isStale: Bool {
        guard let profile, let latest = latestWeek else { return false }
        let currentWeekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
        guard let priorWeekStart = Calendar.current.date(byAdding: .day, value: -7, to: currentWeekStart) else { return false }
        return latest.weekStart.dayStart < priorWeekStart.dayStart
    }

    private var latestWeekLoggedDays: Int {
        guard let latest = latestWeek else { return 0 }
        let calendar = Calendar.current
        guard let weekEnd = calendar.date(byAdding: .day, value: 7, to: latest.weekStart.dayStart) else { return 0 }
        return Set(weighInDates.filter { $0 >= latest.weekStart.dayStart && $0 < weekEnd }.map(\.dayStart)).count
    }

    private var isPartial: Bool {
        datedWeeklyAverages.count >= 2 && !isStale && latestWeekLoggedDays < 3
    }

    private var isStaleOrPartial: Bool { isStale || isPartial }

    /// The evidence behind the verdict, shown so the user can audit
    /// it: both compared week ranges with their averages, the
    /// computed weekly rate, and the target rate.
    private var evidenceText: String? {
        guard let last = latestWeek, let prior = priorWeek, let target = targetRate else { return nil }
        let rate = last.averageLbs - prior.averageLbs
        let priorDate = prior.weekStart.formatted(date: .abbreviated, time: .omitted)
        let lastDate = last.weekStart.formatted(date: .abbreviated, time: .omitted)
        return "Compared: week of \(priorDate) (avg \(prior.averageLbs.cleanNumber) lb) → week of \(lastDate) (avg \(last.averageLbs.cleanNumber) lb). Rate \(rate >= 0 ? "+" : "")\(rate.cleanNumber) lb/week; target \(target >= 0 ? "+" : "")\(target.cleanNumber) lb/week."
    }

    /// The typed suggestion is valid when blank (deliberately no
    /// suggestion) or a whole number after trimming. Decimals,
    /// units, or other text used to parse to nil and be stored
    /// silently as "no suggestion" while the check-in still saved.
    private var isSuggestionValid: Bool {
        let trimmed = suggestedChangeText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || Int(trimmed) != nil
    }

    /// One `.wkc-row` (D28): 13pt vertical padding, top divider
    /// (first row: 2pt top padding, no divider), muted 14/600
    /// label, 14/600 tabular right value, line-height 1.45.
    private func wkcRow(label: String, value: String, isFirst: Bool = false) -> some View {
        HStack(spacing: 16) {
            Text(label)
                .font(.system(size: PlatonType.sub, weight: .semibold))
                .foregroundStyle(PlatonColor.muted)
            Spacer()
            Text(value)
                .font(.system(size: PlatonType.sub, weight: .semibold))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .padding(.top, isFirst ? 2 : 13)
        .padding(.bottom, 13)
        .overlay(alignment: .top) {
            if !isFirst {
                Rectangle()
                    .fill(PlatonColor.line)
                    .frame(height: 1)
            }
        }
    }

    private var verdict: CheckInVerdict {
        guard !hasGapWeek, !isStaleOrPartial, datedWeeklyAverages.count >= 2, let profile, let target = targetRate else { return .notEnoughData }
        let last = datedWeeklyAverages[datedWeeklyAverages.count - 1]
        let prior = datedWeeklyAverages[datedWeeklyAverages.count - 2]
        return checkInVerdict(
            lastWeekAvg: last.averageLbs,
            priorWeekAvg: prior.averageLbs,
            targetRateLbsPerWeek: target
        )
    }

    private var verdictText: String? {
        switch verdict {
        case .keep: return "Keep calories as they are."
        case .increaseCalories: return "Increase calories by 150 cal/day."
        case .decreaseCalories: return "Decrease calories by 150 cal/day."
        case .notEnoughData: return nil
        }
    }

    /// The verdict the page shows and saves (Patch 93.4): the
    /// stored verdict when editing a recorded check-in, the
    /// freshly computed one otherwise.
    private var displayVerdictText: String? {
        editingRecord?.verdict ?? verdictText
    }

    var body: some View {
        // Pushed-page chrome (UH-1/UM-31): ScrollView + glass
        // field background + margin + 96pt bottom clearance, so
        // tall content (evidence text) scrolls at large Dynamic
        // Type. No Cancel toolbar item (UM-22): pushed page,
        // back chevron is the exit; Save check-in below is the
        // action (draft-commit, kept).
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Patch 93.4: the no-verdict guards are for
                    // fresh check-ins only — an edit shows the
                    // stored verdict, not a verdict about the
                    // current week's data.
                    if editingRecord == nil, hasGapWeek {
                        Text("No weigh-ins last week — rate cannot be computed.")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("The two most recent weighed weeks are not next to each other, so comparing them would not be a one-week rate. Log weigh-ins for the missing week, then check in again.")
                            .font(.system(size: PlatonType.body))
                    } else if editingRecord == nil, isStale {
                        Text("Weigh-ins are too old for a check-in verdict.")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("The most recent weighed week is older than last week. Log weigh-ins for a recent week, then check in again.")
                            .font(.system(size: PlatonType.body))
                    } else if editingRecord == nil, isPartial {
                        Text("Not enough weigh-ins in the most recent week for a verdict.")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("Only \(latestWeekLoggedDays) day\(latestWeekLoggedDays == 1 ? "" : "s") with weigh-ins in the most recent week. Log weigh-ins on at least 3 days that week, then check in again.")
                            .font(.system(size: PlatonType.body))
                    } else if let displayVerdict = displayVerdictText {
                        // Recommendation card (D28, `.wkc-rec`):
                        // surface fill + glass-line border, radius
                        // 18, padding 14/16; kicker link 11/800
                        // 0.06em; verdict display 22/700; evidence
                        // muted 14/500. Kicker wording
                        // "RECOMMENDATION" is assistant-chosen —
                        // the reference quotes `.rk` geometry only.
                        VStack(alignment: .leading, spacing: 0) {
                            Text("RECOMMENDATION")
                                .font(.system(size: PlatonType.caption, weight: .black))
                                .tracking(0.66)
                                .foregroundStyle(PlatonColor.accent)
                            Text(displayVerdict)
                                .font(.system(size: PlatonType.value, weight: .bold))
                                .tracking(-0.44)
                                .lineSpacing(22 * 0.2)
                                .padding(.top, 4)
                            if editingRecord == nil, let evidenceText {
                                Text(evidenceText)
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .lineSpacing(14 * 0.55)
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.top, 8)
                            }
                        }
                        .padding(.vertical, 14)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(PlatonColor.glassLine, lineWidth: 1)
                        )
                        .padding(.top, 18)
                        // Evidence rows (D28, `.wkc-rows`) — fresh
                        // check-ins only: they describe the current
                        // weeks, not the week an edited record
                        // belongs to.
                        if editingRecord == nil {
                            VStack(spacing: 0) {
                                if let prior = priorWeek, let last = latestWeek, let target = targetRate {
                                    wkcRow(label: "Previous week", value: "avg \(prior.averageLbs.cleanNumber) lb", isFirst: true)
                                    wkcRow(label: "Latest week", value: "avg \(last.averageLbs.cleanNumber) lb")
                                    wkcRow(label: "Rate", value: "\(last.averageLbs - prior.averageLbs >= 0 ? "+" : "")\((last.averageLbs - prior.averageLbs).cleanNumber) lb/week")
                                    wkcRow(label: "Target rate", value: "\(target >= 0 ? "+" : "")\(target.cleanNumber) lb/week")
                                }
                            }
                            .padding(.top, 18)
                        }
                        if let estimatedTDEE {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("Estimated TDEE")
                                    .font(.system(size: PlatonType.sub, weight: .semibold))
                                    .foregroundStyle(PlatonColor.muted)
                                HStack(alignment: .firstTextBaseline, spacing: 0) {
                                    Text("\(estimatedTDEE.macroWholeNumber)")
                                        .font(.system(size: PlatonType.hero, weight: .bold))
                                        .tracking(-0.68)
                                        .monospacedDigit()
                                        // Patch 100 Delta 3 (beauty
                                        // #2): glides on the shared
                                        // spring when the estimate
                                        // changes with the profile.
                                        .contentTransition(.numericText())
                                        .animation(PlatonMotion.spring, value: estimatedTDEE)
                                    Text(" cal/day")
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                        .foregroundStyle(PlatonColor.muted)
                                }
                                .padding(.top, 6)
                            }
                            .padding(.top, 12)
                        }
                        // Confidence note (D28, `.wkc-conf`).
                        Text("Rates within ±0.2 lb/week of your target count as on track. Advisory only — nothing changes automatically.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .lineSpacing(14 * 0.5)
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.top, 10)
                            .overlay(alignment: .top) {
                                Rectangle()
                                    .fill(PlatonColor.line)
                                    .frame(height: 1)
                            }
                    } else {
                        Text("Two weeks of weigh-ins are needed for a check-in verdict.")
                            .font(.system(size: PlatonType.body))
                    }
                    // No-verdict check-ins CAN be recorded (UM-20):
                    // when no verdict is computable the guard text
                    // above is the evidence, and saving stores
                    // the existing "No verdict yet" fallback
                    // instead of dead-ending "enter late". Fresh
                    // check-ins only — an edit always has the
                    // stored verdict.
                    if editingRecord == nil, verdictText == nil {
                        Text("No verdict can be computed from the evidence above. Saving records this check-in as “No verdict yet” — advisory only, nothing changes automatically.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    PlatonTextInput(placeholder: "Suggested calorie change (optional)", text: $suggestedChangeText, keyboardType: .numbersAndPunctuation)
                    if !isSuggestionValid {
                        Text("Enter a whole number (for example 150 or -150), or leave it blank. Decimals and units are not accepted.")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.danger)
                    }
                    Text("Recording a suggestion does not change your calorie target.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                    Button("Save check-in") {
                        guard let profile else { return }
                        let trimmed = suggestedChangeText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let change = trimmed.isEmpty ? nil : Int(trimmed)
                        if let record = editingRecord {
                            // Edit (Patch 93.4): update the tapped
                            // record itself — its week and its
                            // stored verdict stand; only the
                            // suggestion is amended. Never a new
                            // current-week record.
                            record.appliedCalorieChange = change
                        } else {
                            // Upsert (Patch 93.4): one record per
                            // week — re-saving the current week
                            // updates its record instead of
                            // inserting a duplicate.
                            let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
                            if let existing = storedCheckIns.first(where: { $0.weekStartDate.isSameDay(as: weekStart) }) {
                                existing.verdict = verdictText ?? "No verdict yet"
                                existing.appliedCalorieChange = change
                            } else {
                                modelContext.insert(CheckInRecord(
                                    weekStartDate: weekStart,
                                    verdict: verdictText ?? "No verdict yet",
                                    appliedCalorieChange: change
                                ))
                            }
                        }
                        try? modelContext.save()
                        dismiss()
                    }
                    .platonPrimary()
                    // Save stays enabled with no verdict (UM-20):
                    // only an invalid suggestion or a missing
                    // profile disables it. The stored verdict is
                    // "No verdict yet" when none is computable.
                    .disabled(!isSuggestionValid || profile == nil)
                }
            .platonPushedPage()
            .onAppear {
                // Prefill the stored suggestion when editing
                // (Patch 93.4); fresh check-ins start blank.
                if suggestedChangeText.isEmpty, let change = editingRecord?.appliedCalorieChange {
                    suggestedChangeText = "\(change)"
                }
            }
    }
}

// MARK: - Progress entries (Patch 102)

/// On-device photo storage for progress entries (Patch 102):
/// JPEGs in Documents/ProgressPhotos, named by UUID. The model
/// stores filenames only; nothing leaves the device, no
/// iCloud, no server. A missing file loads as nil and renders
/// as a placeholder — never a crash.
private enum ProgressPhotoStore {
    static let folderName = "ProgressPhotos"

    static var directory: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static func url(for filename: String) -> URL? {
        directory?.appendingPathComponent(filename)
    }

    static func loadImage(filename: String) -> UIImage? {
        guard let url = url(for: filename),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    /// Writes JPEG data, returning the stored filename, or nil
    /// when the write fails. The caller keeps the filename.
    static func saveJPEG(_ data: Data) -> String? {
        guard let dir = directory else { return nil }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let filename = UUID().uuidString + ".jpg"
            try data.write(to: dir.appendingPathComponent(filename), options: [.atomic])
            return filename
        } catch {
            return nil
        }
    }

    static func delete(filename: String) {
        guard let url = url(for: filename) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// U.S. Navy body-fat estimate (Patch 102), all inputs in
/// inches. Men: 86.010*log10(waist-neck) - 70.041*log10(height)
/// + 36.76. Women: 163.205*log10(waist+hip-neck)
/// - 97.684*log10(height) - 78.387. Returns nil for missing,
/// non-positive, or anatomically impossible inputs (waist <=
/// neck, waist+hip <= neck). The result is rounded to a whole
/// percent and clamped to 2...40: Navy estimates carry roughly
/// ±3–4 points of error, so decimals would be false
/// precision. Private helper in this file only — TDEE.swift
/// formulas are verified-correct and off-limits.
private func navyBodyFatPercent(waist: Double, neck: Double, height: Double, hip: Double?, isFemale: Bool) -> Double? {
    guard waist > 0, neck > 0, height > 0 else { return nil }
    let value: Double
    if isFemale {
        guard let hip, hip > 0, waist + hip > neck else { return nil }
        value = 163.205 * log10(waist + hip - neck) - 97.684 * log10(height) - 78.387
    } else {
        guard waist > neck else { return nil }
        value = 86.010 * log10(waist - neck) - 70.041 * log10(height) + 36.76
    }
    guard value.isFinite else { return nil }
    return min(40, max(2, value.rounded()))
}

/// Body-fat comparison stops (Patch 102): the generated male
/// physique set, one `bodyfat-XX` asset per stop. The slider
/// spans 5–40%; the image shown is the nearest stop.
private let bodyFatComparisonStops = [8, 10, 12, 15, 18, 20, 25, 30]

private func bodyFatComparisonAssetName(for percent: Double) -> String {
    let nearest = bodyFatComparisonStops.min(by: { abs(Double($0) - percent) < abs(Double($1) - percent) }) ?? 8
    return "bodyfat-\(String(format: "%02d", nearest))"
}

/// Body-fat estimation method in the progress entry form
/// (Patch 102): the reference's Visual / Measurements
/// segmented control. Both write the same stored percent.
private enum BodyFatMethod: Hashable {
    case visual
    case measurements
}

/// "Progress Entries" pushed page (Patch 102): the photo/tape
/// history behind the Progress tab's Progress Photos row.
/// Photo sets newest-first; the create button stays on top
/// even when the list is empty. Check-in records stay on the
/// tab itself. A separate struct, never inline in the
/// destination switch: view-type depth (Patch 100.8).
private struct ProgressEntriesListView: View {
    var onOpenForm: (PersistentIdentifier?) -> Void

    @Query(sort: \ProgressPhotoSet.date, order: .reverse) private var photoSets: [ProgressPhotoSet]

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Create button card (reference): the old tab-level
            // create button moved here, with its styling.
            Button { onOpenForm(nil) } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.accent)
                            .frame(width: 26, height: 26)
                        Image(systemName: "plus")
                            .font(.system(size: PlatonType.sub, weight: .bold))
                            .foregroundStyle(PlatonColor.buttonInk)
                    }
                    Text("Create New Progress Entry")
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .foregroundStyle(PlatonColor.linkLight)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            if photoSets.isEmpty {
                ProgressEmptyText(message: "No progress entries yet.", variant: .hist)
                    .padding(.top, 8)
            } else {
                ForEach(photoSets) { set in
                    ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 10) {
                                Text("\(set.date.formatted(date: .abbreviated, time: .omitted)) Progress Entry")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .foregroundStyle(PlatonColor.muted)
                                Spacer()
                                Button { onOpenForm(set.persistentModelID) } label: {
                                    Image(systemName: "square.and.pencil")
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(PlatonColor.muted)
                                        .frame(width: 32, height: 32)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Edit progress entry")
                            }
                            if !set.photoFilenames.isEmpty {
                                HStack(spacing: 8) {
                                    ForEach(set.photoFilenames, id: \.self) { filename in
                                        ProgressEntryPhotoView(filename: filename)
                                            .frame(maxWidth: .infinity)
                                    }
                                    // Pad a short strip so 1–2 photos
                                    // keep the reference's 3-across
                                    // rhythm instead of stretching.
                                    ForEach(0..<(3 - min(set.photoFilenames.count, 3)), id: \.self) { _ in
                                        Spacer()
                                    }
                                }
                                .padding(.top, 15)
                            }
                            if let bodyFatPct = set.bodyFatPct {
                                measurementRow(label: "Body Fat", value: "\(bodyFatPct.cleanNumber)%")
                            }
                            if let waist = tapeAverageText(set, site: "Waist") {
                                measurementRow(label: "Waist Measurement", value: waist)
                            }
                            if let neck = tapeAverageText(set, site: "Neck") {
                                measurementRow(label: "Neck Measurement", value: neck)
                            }
                            if let height = tapeAverageText(set, site: "Height") {
                                measurementRow(label: "Height Measurement", value: height)
                            }
                        }
                    }
                }
            }
        }
        .platonPushedPage()
    }

    /// One measurement row (reference): accent label left,
    /// value right — the same row shape the tab's old tape
    /// rows used.
    private func measurementRow(label: String, value: String) -> some View {
        HStack(spacing: 14) {
            Text(label)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.accent)
            Spacer()
            Text(value)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .monospacedDigit()
        }
        .padding(.top, 15)
    }

    /// Average of a site's two readings, or nil when the set
    /// has no such site.
    private func tapeAverageText(_ set: ProgressPhotoSet, site: String) -> String? {
        guard let tape = set.tapeMeasurements.first(where: { $0.site == site }) else { return nil }
        return "\(((tape.first + tape.second) / 2).cleanNumber) \(tape.unit)"
    }
}

/// One stored photo in an entry card (Patch 102): the file
/// loads on appear; a missing file renders the camera
/// placeholder instead of crashing or going blank.
private struct ProgressEntryPhotoView: View {
    var filename: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9)
                .fill(PlatonColor.surfaceSecondary)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "camera")
                    Text("Photo")
                        .font(.system(size: PlatonType.caption, weight: .semibold))
                        .tracking(0.33)
                }
                .foregroundStyle(PlatonColor.muted)
            }
        }
        .aspectRatio(3 / 3.3, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .onAppear { image = ProgressPhotoStore.loadImage(filename: filename) }
    }
}

/// Add / edit progress entry form (Patch 102): the reference's
/// "Add Progress" page. Photos come from the photo library
/// (PhotosPicker — no camera capture in v1), the entry date
/// caps at today, and body fat comes from the Visual slider
/// (generated comparison images) or the Measurements estimator
/// (U.S. Navy formula). Editing reuses the same form; Delete
/// removes the record and its photo files. A separate struct,
/// never inline in the destination switch: view-type depth
/// (Patch 100.8).
private struct ProgressEntryFormView: View {
    var profile: Profile?
    var editingSet: ProgressPhotoSet?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var entryDate: Date
    /// Per-slot state, index 0 = Front, 1 = Side, 2 = Back.
    /// Slot labels are form-only guidance and are not stored:
    /// filenames save in slot order, skipping empty slots.
    @State private var slotFilenames: [String?]
    @State private var slotImages: [UIImage?]
    @State private var slotNewData: [Data?]
    /// Filenames the set had when the form opened: anything in
    /// this list that is not kept at save time is deleted then
    /// — never before, so abandoning the form costs nothing.
    private let originalFilenames: [String]
    @State private var method: BodyFatMethod
    @State private var sliderPercent: Double
    @State private var waistText: String
    @State private var neckText: String
    @State private var heightText: String
    @State private var hipText: String
    @State private var showPicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickerSlot = 0
    @State private var showDeleteConfirm = false

    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var progressFormKeyboardHeight: CGFloat = 0
    @State private var isProgressFormKeyboardUp = false

    /// The floating pills' lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.
    private var progressFormKeyboardLift: CGFloat {
        progressFormKeyboardHeight > 0.5 ? progressFormKeyboardHeight : 0
    }

    init(profile: Profile?, editingSet: ProgressPhotoSet?) {
        self.profile = profile
        self.editingSet = editingSet
        let names = editingSet?.photoFilenames ?? []
        self.originalFilenames = names
        _entryDate = State(initialValue: editingSet?.date ?? Date())
        _slotFilenames = State(initialValue: (0..<3).map { names.indices.contains($0) ? names[$0] : nil })
        _slotImages = State(initialValue: (0..<3).map { idx in
            names.indices.contains(idx) ? ProgressPhotoStore.loadImage(filename: names[idx]) : nil
        })
        _slotNewData = State(initialValue: [nil, nil, nil])
        let isFemale = profile?.sex == .female
        _method = State(initialValue: {
            if let set = editingSet { return set.bodyFatPct != nil ? .visual : .measurements }
            return isFemale ? .measurements : .visual
        }())
        _sliderPercent = State(initialValue: editingSet?.bodyFatPct ?? 25)
        func tapeNumber(_ site: String) -> String {
            guard let tape = editingSet?.tapeMeasurements.first(where: { $0.site == site }) else { return "" }
            return ((tape.first + tape.second) / 2).cleanNumber
        }
        _waistText = State(initialValue: tapeNumber("Waist"))
        _neckText = State(initialValue: tapeNumber("Neck"))
        _heightText = State(initialValue: {
            let fromTape = tapeNumber("Height")
            if !fromTape.isEmpty { return fromTape }
            if editingSet == nil, let inches = profile?.heightInches { return inches.cleanNumber }
            return ""
        }())
        _hipText = State(initialValue: tapeNumber("Hip"))
    }

    private var isFemale: Bool { profile?.sex == .female }

    private var navyEstimate: Double? {
        guard let waist = Double(waistText.trimmingCharacters(in: .whitespaces)),
              let neck = Double(neckText.trimmingCharacters(in: .whitespaces)),
              let height = Double(heightText.trimmingCharacters(in: .whitespaces)) else { return nil }
        let hip = isFemale ? Double(hipText.trimmingCharacters(in: .whitespaces)) : nil
        return navyBodyFatPercent(waist: waist, neck: neck, height: height, hip: hip, isFemale: isFemale)
    }

    /// The percent stored on the entry: the slider value in
    /// Visual mode, the Navy estimate in Measurements mode, nil
    /// when Measurements has no valid estimate.
    private var savedBodyFatPct: Double? {
        method == .visual ? sliderPercent : navyEstimate
    }

    /// A save needs something real: a photo or a measurement —
    /// the same rule the old tape form enforced.
    private var canSave: Bool {
        let hasPhoto = slotImages.contains { $0 != nil }
        let texts = [waistText, neckText, heightText, hipText]
        let hasText = texts.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return hasPhoto || hasText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Progress Pictures")
                .font(.system(size: PlatonType.title2, weight: .bold))
            Text("It is recommended to take at least one progress picture every month to log your journey.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            HStack {
                Text("Entry date")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                Spacer()
                DatePicker("", selection: $entryDate, in: ...Date(), displayedComponents: .date)
                    .labelsHidden()
            }
            HStack(spacing: 8) {
                photoSlotTile(index: 0, label: "Front")
                photoSlotTile(index: 1, label: "Side")
                photoSlotTile(index: 2, label: "Back")
            }
            Text("Photos come from your photo library — camera capture isn't in this build yet.")
                .font(.system(size: PlatonType.footnote, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            Text("Body Fat Estimation Methods")
                .font(.system(size: PlatonType.title2, weight: .bold))
                .padding(.top, 6)
            Text("Adjust the slider to match your body with the comparison images")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            Picker("Body fat method", selection: $method) {
                Text("Visual").tag(BodyFatMethod.visual)
                Text("Measurements").tag(BodyFatMethod.measurements)
            }
            .pickerStyle(.segmented)
            if isFemale {
                Text("Comparison images show a male physique — a women's set is coming.")
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
            }
            if method == .visual {
                visualSection
            } else {
                measurementsSection
            }
            Button(editingSet == nil ? "Save New Progress Entry" : "Save Changes") { save() }
                .platonPrimary()
                // Patch 105: one combined disabled call (a second
                // `.disabled` would be shadowed) — the button
                // stays in the layout, invisible and untappable,
                // while the keyboard is up, so the content size
                // never jumps; the floating copy above the
                // keyboard is the live one.
                .disabled(!canSave || isProgressFormKeyboardUp)
                .opacity(isProgressFormKeyboardUp ? 0 : 1)
                .accessibilityHidden(isProgressFormKeyboardUp)
            if editingSet != nil {
                Button("Delete this entry") { showDeleteConfirm = true }
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .foregroundStyle(PlatonColor.danger)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(PlatonColor.surface)
                    .clipShape(Capsule())
            }
        }
        .platonPushedPage()
        // Patch 105: the keyboard's overlap with this page and
        // whether the keyboard is up at all, reported by
        // `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption. Visibility is driven
        // by keyboard-up (see `isProgressFormKeyboardUp`): the
        // container shrinks to the keyboard's top edge, so the
        // overlap alone reads zero once the keyboard settles.
        // These modifiers sit after `.platonPushedPage()` so
        // they attach to the page's ScrollView, not the scroll
        // content.
        .background(KeyboardOverlapReader(overlap: $progressFormKeyboardHeight, isKeyboardUp: $isProgressFormKeyboardUp))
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
            if isProgressFormKeyboardUp {
                HStack(alignment: .bottom, spacing: 10) {
                    floatingProgressFormButton
                    progressFormDonePill
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(progressFormKeyboardLift + 12))
                .transition(.opacity)
            }
        }
        // Patch 105: the lift animates with a fixed 0.25s
        // ease-out, matching Patch 104.3.
        .animation(.easeOut(duration: 0.25), value: progressFormKeyboardLift)
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images, photoLibrary: .shared())
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            let slot = pickerSlot
            pickerItem = nil
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                if let data, let image = UIImage(data: data) {
                    await MainActor.run {
                        slotImages[slot] = image
                        slotNewData[slot] = data
                    }
                }
            }
        }
        .alert("Delete this entry?", isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) { deleteEntry() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("The saved photos and measurements will be removed.")
        }
    }

    /// The floating Save copy (Patch 105): the same label,
    /// action, styling, and save guard as the in-flow button
    /// (add vs edit wording included). It exists only while
    /// the keyboard is up.
    private var floatingProgressFormButton: some View {
        Button(editingSet == nil ? "Save New Progress Entry" : "Save Changes") { save() }
            .platonPrimary()
            .disabled(!canSave)
    }

    /// The floating Done pill (Patch 105): capsule styling
    /// matching Patch 104.3's pills. The measurement fields
    /// expose no focus binding, so the pill uses the global
    /// resign action; it never saves.
    private var progressFormDonePill: some View {
        Button("Done") {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .font(.system(size: PlatonType.body, weight: .semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(PlatonColor.surfaceSolid)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
        .buttonStyle(.plain)
    }

    /// Visual estimator: the nearest comparison image, the big
    /// percent, and the 5–40% slider. The stored percent is the
    /// slider value; the image is the nearest stop.
    private var visualSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 20)
                    .fill(PlatonColor.surfaceSecondary)
                if let uiImage = UIImage(named: bodyFatComparisonAssetName(for: sliderPercent)) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                } else {
                    Text("Comparison image missing")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 420)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            Text("\(Int(sliderPercent))%")
                .font(.system(size: PlatonType.hero, weight: .bold))
                .foregroundStyle(PlatonColor.accent)
            Slider(value: $sliderPercent, in: 5...40, step: 1)
                .tint(PlatonColor.accent)
        }
    }

    /// Measurements estimator: typeable waist / neck / height
    /// (+ hip for women), all inches, with the live Navy
    /// estimate below — or the honest prompt when the inputs
    /// cannot produce one.
    private var measurementsSection: some View {
        VStack(spacing: 12) {
            measurementField(label: "Waist", text: $waistText)
            measurementField(label: "Neck", text: $neckText)
            measurementField(label: "Height", text: $heightText)
            if isFemale {
                measurementField(label: "Hip", text: $hipText)
            }
            if let estimate = navyEstimate {
                Text("Estimated body fat: \(Int(estimate))%")
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Enter measurements to estimate")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func measurementField(label: String, text: Binding<String>) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .frame(width: 64, alignment: .leading)
            PlatonTextInput(placeholder: "—", text: text, keyboardType: .decimalPad)
            Text("in")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        }
    }

    /// One photo slot: the stored/picked image, or the plus +
    /// label tile that opens the library picker. The × clears
    /// the slot; the file itself is removed at save time, via
    /// the kept-filenames diff.
    private func photoSlotTile(index: Int, label: String) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                pickerSlot = index
                showPicker = true
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(PlatonColor.surfaceSecondary)
                    if let image = slotImages[index] {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        VStack(spacing: 5) {
                            ZStack {
                                Circle()
                                    .fill(PlatonColor.accent)
                                    .frame(width: 26, height: 26)
                                Image(systemName: "plus")
                                    .font(.system(size: PlatonType.sub, weight: .bold))
                                    .foregroundStyle(PlatonColor.buttonInk)
                            }
                            Text(label)
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .foregroundStyle(PlatonColor.accent)
                        }
                    }
                }
                .aspectRatio(3 / 3.1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            if slotImages[index] != nil {
                Button { clearSlot(index) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: PlatonType.title3))
                        .foregroundStyle(PlatonColor.text)
                        .background(Circle().fill(PlatonColor.surface))
                }
                .buttonStyle(.plain)
                .padding(6)
                .accessibilityLabel("Remove \(label) photo")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func clearSlot(_ index: Int) {
        slotImages[index] = nil
        slotNewData[index] = nil
        slotFilenames[index] = nil
    }

    private func save() {
        var filenames: [String] = []
        for index in 0..<3 {
            if let data = slotNewData[index] {
                let jpeg = (UIImage(data: data)?.jpegData(compressionQuality: 0.85)) ?? data
                if let name = ProgressPhotoStore.saveJPEG(jpeg) {
                    filenames.append(name)
                }
            } else if let existing = slotFilenames[index] {
                filenames.append(existing)
            }
        }
        let kept = Set(filenames)
        for old in originalFilenames where !kept.contains(old) {
            ProgressPhotoStore.delete(filename: old)
        }
        // Managed sites are rewritten from the fields; every
        // other stored site (legacy tape entries) is kept.
        var tapes = editingSet?.tapeMeasurements ?? []
        tapes.removeAll { ["Waist", "Neck", "Height", "Hip"].contains($0.site) }
        let fields: [(String, String)] = [("Waist", waistText), ("Neck", neckText), ("Height", heightText)]
            + (isFemale ? [("Hip", hipText)] : [])
        for (site, text) in fields {
            if let value = Double(text.trimmingCharacters(in: .whitespaces)), value > 0 {
                // One entered reading: first == second, so the
                // average is exactly the entered value. No
                // second reading is invented.
                tapes.append(TapeMeasurement(site: site, first: value, second: value, unit: "in"))
            }
        }
        // Patch 102.1 (reissue): notes removed entirely — no
        // note is stored on entries.
        if let set = editingSet {
            set.date = entryDate.dayStart
            set.photoFilenames = filenames
            set.tapeMeasurements = tapes
            set.bodyFatPct = savedBodyFatPct
        } else {
            let set = ProgressPhotoSet(
                date: entryDate.dayStart,
                photoFilenames: filenames,
                tapeMeasurements: tapes,
                bodyFatPct: savedBodyFatPct
            )
            modelContext.insert(set)
        }
        try? modelContext.save()
        dismiss()
    }

    private func deleteEntry() {
        guard let set = editingSet else { return }
        for filename in set.photoFilenames {
            ProgressPhotoStore.delete(filename: filename)
        }
        modelContext.delete(set)
        try? modelContext.save()
        dismiss()
    }
}
