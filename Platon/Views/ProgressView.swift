import SwiftUI
import SwiftData
import Charts
import PhotosUI
import UIKit

/// Thousands-separated integers from a Double value (step counts,
/// goals). Patch 107.4: file-scope so every type in this file can
/// use it — 107.3 restored it as a private member of the
/// step-goal detail view, which the step card in `ProgressView`
/// cannot see. Same implementation as `analysisGroupedInteger`.
func groupedInteger(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en-US")
    formatter.numberStyle = .decimal
    formatter.maximumFractionDigits = 0
    return formatter.string(from: NSNumber(value: value)) ?? "\(cappedInt(value))"
}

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
    case checkInFlow
    case stepGoal
    case weightAnalysis
    case nutritionAnalysis
    case workoutsAnalysis
    case exerciseHistory(exerciseId: String, exerciseName: String)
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
    @State private var recoveryExpanded = false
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
    /// Weight-chart range (Patch 59, D10): `.pg-range`
    /// labels "14d/30d/6mo/All" (HTML L3555), card default
    /// "14d" (`pgWState`, L40171), filtering days 14/30/183/
    /// null (L40176).
    @State private var weightRange: String = "14d"
    /// Weekly-macros chart metric (D17): `.pg-mtabs`
    /// "Calories, Protein, Carbs, Fat" (HTML L3602), default
    /// Calories (`pgNState`, L40503).
    @State private var macroChartMetric: MacroChartMetric = .calories
    /// Week offset for the weekly-macros chart (Patch 93.4):
    /// 0 = this week, 1 = last week — the same 0/1 weeknav as
    /// muscle coverage. The chart's chevrons previously did
    /// nothing at all.
    @State private var macroWeekOffset: Int = 0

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

    private var rollingMedian: Double? {
        Platon.rollingMedian(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date(),
            days: 7
        )
    }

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

    private var averageCalories: Double? {
        let days = Set(foodEntries.map(\.date.dayStart))
        guard !days.isEmpty else { return nil }
        return foodEntries.reduce(0) { $0 + $1.calories } / Double(days.count)
    }

    // MARK: Summary-card display values (Patch 41, layout only)

    /// These reformat EXISTING computed values for the three
    /// summary-card headers only. No new data, scope, or
    /// computation is introduced: the weight value is the
    /// existing rolling 7-day median, the weight pill is the
    /// existing latest weekly change from `datedWeeklyMedians`,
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
    /// Patch 112 (F50): the big value is the number only and
    /// the unit renders as the shared `<small>` unit
    /// (sub/semibold muted) like Nutrition and Workouts.
    /// The reference set `pg-wt-big` to `fmtWt` text ("143.6
    /// lbs") with no `<small>` — the one documented
    /// deviation, unified here per the user's "how would
    /// Apple do it" direction (veto-flagged in the
    /// companion). (Native "lb" spelling and the
    /// rolling-median value are pre-existing and untouched
    /// by the V-57 header fix; see report.)
    private var weightSummaryValue: String {
        rollingMedian.map { $0.cleanNumber } ?? "—"
    }

    /// The hero unit, nil when there is no trend value so the
    /// empty state still reads bare "—" with no dangling unit.
    private var weightSummaryUnit: String? {
        rollingMedian == nil ? nil : "lb"
    }

    private var weightSummarySubline: String {
        weighIns.isEmpty ? "No weigh-ins yet" : "Rolling 7-day trend"
    }

    /// F34 (Q1, option c): the pill is the recent-7-days median
    /// minus the prior-7-days median, signed to one decimal
    /// ("%+.1f" — `cleanNumber` would print "-2" and drop the
    /// sign), or "—" when either window has no readings. The
    /// Weekly Trend mini-card on the Weight destination page
    /// shares this computation (`fourteenDayWeightDelta`).
    private var weightChangePillText: String {
        signedWeightText(fourteenDayWeightDelta(weighIns: weighIns))
    }

    /// Number-only big values: the unit renders as
    /// `.pg-sec-big small` (14/600 muted) — "day"/"days" and
    /// "session"/"sessions" with the reference's
    /// singular/plural rule.
    /// Days with logged foods: distinct calendar days in
    /// `foodEntries`. Restored in Patch 107.3 — the definition
    /// moved into `AnalysisMicroTile` with the F37 extraction
    /// and is private there, so the summary card needs its own
    /// copy: same computation, ProgressView's own query.
    private var microLoggedDaysCount: Int {
        Set(foodEntries.map(\.date.dayStart)).count
    }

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

    /// Weekly medians, carrying each week's start date: the
    /// Weight Change table keys its rows by week-start date (which
    /// includes the year), and the check-in sheet uses the dates to
    /// detect a gap week instead of comparing non-adjacent weeks
    /// as if they were consecutive. Oldest week first, only weeks
    /// with weigh-ins, change nil for the earliest week.
    private var datedWeeklyMedians: [(weekStart: Date, weekLabel: String, medianLbs: Double, changeVsPrior: Double?)] {
        guard let profile else { return [] }
        return Platon.datedWeeklyMedians(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            weekStart: profile.weekStart
        )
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
                                Button("Open check-in") { editingCheckInRecord = nil; path.append(.checkInFlow) }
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
                                Button("Enter check-in late") { editingCheckInRecord = nil; path.append(.checkInFlow) }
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
                        unit: weightSummaryUnit,
                        subline: weightSummarySubline,
                        sideSubline: "last 14 days",
                        pillText: weightChangePillText,
                        pillSystemImage: nil,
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
                            // Patch 112.1 (F50): PlatonCard, matching
                            // the summary cards — the flat surface fill
                            // read as a different color. Content verbatim;
                            // PlatonCard pads 14/16 itself.
                            PlatonCard {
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
                                            // Patch 112 (F50): 25pt tile glyph,
                                            // matching the summary-card tiles.
                                            .font(.system(size: 25))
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
                                        // Patch 112.1 (F50): faint
                                        // 17pt/medium, matching the
                                        // summary-card chevrons.
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundStyle(PlatonColor.faint)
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
                                    // Patch 112.1 (F50): PlatonCard,
                                    // matching the summary cards — the flat
                                    // surface fill read as a different
                                    // color. Content verbatim; PlatonCard
                                    // pads 14/16 itself (was 16/16).
                                    PlatonCard {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 10) {
                                                Text("Check-in · \(record.weekStartDate, style: .date)")
                                                    // Patch 112.1 (F50): title in
                                                    // the default text color, bold —
                                                    // like the Progress Photos title.
                                                    // The all-muted title is what made
                                                    // the tile read gray.
                                                    .font(.system(size: PlatonType.body, weight: .bold))
                                                Spacer()
                                                Button { editingCheckInRecord = record; path.append(.checkIn) } label: {
                                                    Image(systemName: "pencil")
                                                        .font(.system(size: PlatonType.sub))
                                                        .foregroundStyle(PlatonColor.muted)
                                                        // Patch 158 (W4-10): 44pt hit
                                                        // target — the glyph is
                                                        // unchanged (was 32pt).
                                                        .frame(width: 44, height: 44)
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
                // Collapsed-by-default on return (P-05): the
                // collapsible sections start collapsed whenever the
                // tab is opened, and re-collapse when returning to it.
                // Assistant-chosen scope, flagged: onAppear also
                // fires when returning from a pushed page inside
                // this tab, so a section collapses then too.
                weightExpanded = false
                nutritionExpanded = false
                workoutsExpanded = false
                recoveryExpanded = false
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
                    CheckInPage(profile: profile, datedWeeklyMedians: datedWeeklyMedians, weighInDates: weighIns.map(\.date), estimatedTDEE: estimatedTDEE, editingRecord: editingCheckInRecord)
                        .platonSheetTopChrome(title: "Weekly check-in")
                case .checkInFlow:
                    // Patch 119 (P1): the rebuilt three-screen
                    // flow for FRESH check-ins. The flow applies
                    // its own per-step chrome (Back returns to
                    // the summary from later steps), so this
                    // branch pushes it bare. Editing a recorded
                    // check-in still uses `.checkIn` above.
                    CheckInFlowView(
                        profile: profile,
                        datedWeeklyMedians: datedWeeklyMedians,
                        weighInDates: weighIns.map(\.date),
                        foodEntries: foodEntries,
                        estimatedTDEE: estimatedTDEE,
                        tdeeUsedBlend: tdeeBreakdown?.usedBlend ?? false,
                        currentCalorieCenter: profile.flatMap { PlatonTargets.calorieCenter(profile: $0, weightLbs: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:]) }
                    )
                case .stepGoal:
                    StepGoalDetailView(profile: profile)
                        .platonSheetTopChrome(title: "Daily Step Goal")
                case .weightAnalysis:
                    WeightAnalysisView()
                        .platonSheetTopChrome(title: "Weight")
                case .nutritionAnalysis:
                    NutritionAnalysisView(selectedMicros: selectedMicrosBinding, onOpenMicroSettings: { path.append(.microSettings) })
                        .platonSheetTopChrome(title: "Nutrition")
                case .workoutsAnalysis:
                    WorkoutsAnalysisView(onOpenExerciseHistory: { id, name in
                        path.append(.exerciseHistory(exerciseId: id, exerciseName: name))
                    })
                        .platonSheetTopChrome(title: "Workouts")
                case .exerciseHistory(let exerciseId, let exerciseName):
                    ExerciseHistoryView(exerciseId: exerciseId, exerciseName: exerciseName)
                        .platonSheetTopChrome(title: exerciseName)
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
    /// F35: the expanded Weight card is the chart tile plus the
    /// "See Full Weight Analysis" button only. The rolling-median
    /// line, weekly table, confidence card, and check-in summary
    /// moved to the Weight destination page. The chart itself is
    /// `WeightChartView` (card mode), shared with the destination.
    private var weightSection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            WeightChartView(
                weighIns: weighIns,
                range: $weightRange,
                showPeriodMarkers: showPeriodMarkers,
                periodStarts: periodStarts,
                averageCycleLengthDays: cycleStates.first?.averageCycleLengthDays,
                height: 168,
                mode: .card
            )
            if showPeriodMarkers, !periodStarts.isEmpty {
                Text("Pink dots mark logged period days. Values are never changed or dropped.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.muted)
            }
            AnalysisLinkButton(title: "See Full Weight Analysis") {
                path.append(.weightAnalysis)
            }
        }
    }

    /// F37: the expanded Nutrition card is the Weekly Intake
    /// chart FIRST, then the three stat tiles (Streak / Avg
    /// Calories / Est. TDEE, popovers unchanged), then the "See
    /// Full Nutrition Analysis" button. Micro Consumption moved
    /// to the destination page. The chart is
    /// `WeeklyMacroChartView`, shared with the destination.
    private var nutritionSection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            WeeklyMacroChartView(
                foodEntries: foodEntries,
                weekStartDay: profile?.weekStart ?? .monday,
                weekOffset: $macroWeekOffset,
                metric: $macroChartMetric,
                profile: profile,
                calculationWeight: calculationWeight,
                cardioCaloriesByDay: cardioCaloriesByDay
            )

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

            AnalysisLinkButton(title: "See Full Nutrition Analysis") {
                path.append(.nutritionAnalysis)
            }
        }
    }

    /// Finished sessions: sessions with recorded exercises (the
    /// Patch 99.11 rule). The expanded Workouts card and the
    /// destination page count finished sessions only; the
    /// collapsed summary value above still uses all sessions.
    private var finishedSessions: [WorkoutSession] {
        sessions.filter { !$0.exercises.isEmpty }
    }

    /// F38: the expanded Workouts card is the consistency header
    /// (weeks-trained % over the last 4 weeks + this week's
    /// finished-session trophy pill), three stat tiles (week
    /// streak + best / all-time workouts / monthly set count),
    /// the Recent PRs list, and the "See Full Workout Analysis"
    /// button. The consistency explainer, muscle figure, Recent
    /// Workouts, full PR list, and volume trend moved to the
    /// Workouts destination page.
    private var workoutsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if finishedSessions.isEmpty {
                ProgressEmptyText(message: "No finished workouts yet.", variant: .hist)
            } else {
                let consistency = analysisConsistency(sessions: sessions, weekStart: profile?.weekStart ?? .monday)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        (Text("\(consistency.percent)%")
                            .font(.system(size: PlatonType.body, weight: .bold))
                            + Text(" consistent")
                                .font(.system(size: PlatonType.body, weight: .medium)))
                        Text("Last 4 weeks")
                            .font(.system(size: PlatonType.footnote, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    Spacer()
                    ProgressPill(text: "\(consistency.sessionsThisWeek)", systemImage: "trophy.fill", kind: .gold)
                }
                .padding(.top, 12)
                HStack(spacing: PlatonLayout.gap) {
                    AnalysisStatTile(
                        title: "Streak",
                        valueText: "\(consistency.streakWeeks) wk",
                        subline: "Best \(consistency.bestWeeks) wk",
                        deltaText: nil
                    )
                    AnalysisStatTile(
                        title: "All Time",
                        valueText: "\(finishedSessions.count)",
                        subline: "Workouts",
                        deltaText: nil
                    )
                    AnalysisStatTile(
                        title: "Monthly Vol.",
                        valueText: "\(analysisMonthlyCountingSets(sessions: sessions))",
                        subline: "sets this month",
                        deltaText: nil
                    )
                }
                .padding(.top, 12)
                Text("Recent PRs")
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .tracking(-0.24)
                    .padding(.top, 20)
                    .padding(.bottom, 10)
                let records = analysisPersonalRecords(sessions: sessions)
                if records.isEmpty {
                    ProgressEmptyText(message: "No personal records yet.", variant: .slot)
                } else {
                    ForEach(records) { record in
                        AnalysisPRRow(record: record)
                    }
                }
                AnalysisLinkButton(title: "See Full Workout Analysis") {
                    path.append(.workoutsAnalysis)
                }
            }
        }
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
            // Patch 112.1 (F50): PlatonCard, matching the summary
            // cards — the flat surface fill read as a different
            // color. Content verbatim; PlatonCard pads 14/16
            // itself, so no double padding.
            PlatonCard {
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
                                // Patch 112 (F50): 25pt tile glyph,
                                // matching the summary-card tiles.
                                .font(.system(size: 25))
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
                            // Patch 112.1 (F50): faint 17pt/medium,
                            // matching the summary-card chevrons.
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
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
    /// Patch 111 (F49): collapsed by default — the header
    /// toggles the grid + Apple Health row, like the
    /// summary cards above and the Drinks log.
    private var recoverySection: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 0) {
                // Patch 111 (F49): the whole header row toggles.
                // No sibling buttons on this header — the only
                // action is the toggle itself.
                Button {
                    recoveryExpanded.toggle()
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
                        Image(systemName: recoveryExpanded ? "chevron.up" : "chevron.down")
                            // Patch 112 (F50): 17pt/medium, matching
                            // the summary-card chevrons.
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                    }
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                if recoveryExpanded {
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
    /// Danger pill (Patch 119, P1): danger 15% background,
    /// danger text — the check-in flow's LOW / OFF PACE pills.
    case danger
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
            : kind == .danger ? PlatonColor.danger.opacity(0.15)
            : PlatonColor.surfaceSecondary
        )
        .foregroundStyle(
            kind == .delta ? PlatonColor.volt
            : kind == .gold ? PlatonColor.amber
            : kind == .danger ? PlatonColor.danger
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
/// change vs previous" at exactly zero. Patch 152 (W4-16):
/// metric users read the change in kg·reps, converted via the
/// existing `lbsToKg` helper; stored volumes stay lbs.
func volumeChangeText(_ change: Double, isMetric: Bool = false) -> String {
    if change == 0 { return "No change vs previous" }
    let displayChange = isMetric ? lbsToKg(change) : change
    let signed = displayChange > 0 ? "+\(displayChange.cleanNumber)" : displayChange.cleanNumber
    return "\(signed) \(isMetric ? "kg" : "lb")·reps vs previous"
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

    /// Thousands-separated integers, mirroring the file-scope
    /// `groupedInteger` (Double version; this Int version lives
    /// here for the step-goal detail view).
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
    var datedWeeklyMedians: [(weekStart: Date, weekLabel: String, medianLbs: Double, changeVsPrior: Double?)]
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
        guard datedWeeklyMedians.count >= 2 else { return false }
        let last = datedWeeklyMedians[datedWeeklyMedians.count - 1]
        let prior = datedWeeklyMedians[datedWeeklyMedians.count - 2]
        return !areAdjacentWeeks(prior.weekStart, last.weekStart)
    }

    private var latestWeek: (weekStart: Date, weekLabel: String, medianLbs: Double, changeVsPrior: Double?)? {
        datedWeeklyMedians.last
    }

    private var priorWeek: (weekStart: Date, weekLabel: String, medianLbs: Double, changeVsPrior: Double?)? {
        guard datedWeeklyMedians.count >= 2 else { return nil }
        return datedWeeklyMedians[datedWeeklyMedians.count - 2]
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
        datedWeeklyMedians.count >= 2 && !isStale && latestWeekLoggedDays < 3
    }

    private var isStaleOrPartial: Bool { isStale || isPartial }

    /// The evidence behind the verdict, shown so the user can audit
    /// it: both compared week ranges with their medians, the
    /// computed weekly rate, and the target rate.
    private var evidenceText: String? {
        guard let last = latestWeek, let prior = priorWeek, let target = targetRate else { return nil }
        let rate = last.medianLbs - prior.medianLbs
        let priorDate = prior.weekStart.formatted(date: .abbreviated, time: .omitted)
        let lastDate = last.weekStart.formatted(date: .abbreviated, time: .omitted)
        return "Compared: week of \(priorDate) (trend \(prior.medianLbs.cleanNumber) lb) → week of \(lastDate) (trend \(last.medianLbs.cleanNumber) lb). Rate \(rate >= 0 ? "+" : "")\(rate.cleanNumber) lb/week; target \(target >= 0 ? "+" : "")\(target.cleanNumber) lb/week."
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
        // Patch 108: the `let profile` binding was unused (the
        // verdict needs only the medians and targetRate).
        guard !hasGapWeek, !isStaleOrPartial, datedWeeklyMedians.count >= 2, let target = targetRate else { return .notEnoughData }
        let last = datedWeeklyMedians[datedWeeklyMedians.count - 1]
        let prior = datedWeeklyMedians[datedWeeklyMedians.count - 2]
        return checkInVerdict(
            lastWeekMedian: last.medianLbs,
            priorWeekMedian: prior.medianLbs,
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
                                    wkcRow(label: "Previous week", value: "\(prior.medianLbs.cleanNumber) lb", isFirst: true)
                                    wkcRow(label: "Latest week", value: "\(last.medianLbs.cleanNumber) lb")
                                    wkcRow(label: "Rate", value: "\(last.medianLbs - prior.medianLbs >= 0 ? "+" : "")\((last.medianLbs - prior.medianLbs).cleanNumber) lb/week")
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
/// (PhotosPicker library pick + camera capture, Patch 124), the entry date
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
    /// Patch 124: the slot's source choice (camera vs library)
    /// and the camera sheet. The dialog only picks the source;
    /// each source keeps its own presentation.
    @State private var showPhotoSourceDialog = false
    @State private var showCamera = false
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
        // Patch 124: field texts are DISPLAY units — the
        // profile's length preference. Stored tape values stay
        // inches, so an inches value converts to centimetres
        // for display; a stored "cm" value (CSV import) is
        // honoured as centimetres and converted to inches
        // first, so the display conversion is never applied
        // twice.
        let metricLength = profile?.unitsLength == .centimeters
        func tapeNumber(_ site: String) -> String {
            guard let tape = editingSet?.tapeMeasurements.first(where: { $0.site == site }) else { return "" }
            let average = (tape.first + tape.second) / 2
            let inches = tape.unit == "cm" ? cmToInches(average) : average
            return (metricLength ? inchesToCm(inches) : inches).cleanNumber
        }
        _waistText = State(initialValue: tapeNumber("Waist"))
        _neckText = State(initialValue: tapeNumber("Neck"))
        _heightText = State(initialValue: {
            let fromTape = tapeNumber("Height")
            if !fromTape.isEmpty { return fromTape }
            if editingSet == nil, let inches = profile?.heightInches {
                return (metricLength ? inchesToCm(inches) : inches).cleanNumber
            }
            return ""
        }())
        _hipText = State(initialValue: tapeNumber("Hip"))
    }

    private var isFemale: Bool { profile?.sex == .female }

    /// Patch 124: the estimator follows the profile's length
    /// preference — centimetres when Units is metric, inches
    /// otherwise. No in-estimator toggle: the global Units
    /// preference drives display everywhere else in the app,
    /// and stored tape values stay inches either way.
    private var useMetricLength: Bool { profile?.unitsLength == .centimeters }

    /// A field's display text parsed back to the inches the
    /// Navy formula and the stored tape values use. Metric
    /// entries convert at this boundary; imperial entries
    /// pass through unchanged.
    private func inchesValue(_ text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)) else { return nil }
        return useMetricLength ? cmToInches(value) : value
    }

    private var navyEstimate: Double? {
        guard let waist = inchesValue(waistText),
              let neck = inchesValue(neckText),
              let height = inchesValue(heightText) else { return nil }
        let hip = isFemale ? inchesValue(hipText) : nil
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
        // Patch 124: the slot's source choice — camera (when the
        // device has one) or the photo library. The dialog only
        // picks the source; each source keeps its own
        // presentation, and the picked image lands in the slot
        // through the same slotImages/slotNewData path.
        .confirmationDialog(
            "Add a photo",
            isPresented: $showPhotoSourceDialog,
            titleVisibility: .visible
        ) {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take Photo") { showCamera = true }
            }
            Button("Choose from Library") { showPicker = true }
            Button("Cancel", role: .cancel) { }
        }
        .sheet(isPresented: $showCamera) {
            ProgressCameraPicker { image in
                slotImages[pickerSlot] = image
                slotNewData[pickerSlot] = image.jpegData(compressionQuality: 0.85)
            }
        }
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
        .overlay {
            if showDeleteConfirm {
                PlatonPopDialog(title: "Delete this entry?", onClose: { showDeleteConfirm = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("The saved photos and measurements will be removed.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("Delete") {
                            showDeleteConfirm = false
                            deleteEntry()
                        }
                        .platonPopStart()
                        .padding(.top, 14)
                        Button("Cancel") { showDeleteConfirm = false }
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .padding(11)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(PlatonColor.line, lineWidth: 1))
                            .padding(.top, 14)
                    }
                }
            }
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
    /// (+ hip for women), in the profile's length unit
    /// (centimetres when Units is metric, inches otherwise),
    /// with the live Navy estimate below — or the honest prompt
    /// when the inputs cannot produce one.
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
            Text(useMetricLength ? "cm" : "in")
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
                showPhotoSourceDialog = true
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
            // Patch 124: field texts are display units — a
            // metric entry converts back to the stored inches
            // here, so the stored unit stays "in" either way.
            if let value = inchesValue(text), value > 0 {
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

/// Patch 124: the camera source for the Progress entry photo
/// slots. A thin `UIImagePickerController` wrapper — no
/// editing, no cropping, photo only — mirroring the library
/// pick: the picked image lands in the slot through the same
/// `slotImages` / `slotNewData` path and the same JPEG
/// re-encode at save time. Dismissal is owned by the sheet
/// binding: the coordinator dismisses through the
/// representable's presentation mode — one dismissal path,
/// never both. The Take Photo choice is offered only when
/// the device has a camera (`isSourceTypeAvailable`), so the
/// Simulator keeps the library-only flow.
private struct ProgressCameraPicker: UIViewControllerRepresentable {
    var onPick: (UIImage) -> Void

    @Environment(\.presentationMode) private var presentationMode

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: ProgressCameraPicker

        init(_ parent: ProgressCameraPicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onPick(image)
            }
            parent.presentationMode.wrappedValue.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.presentationMode.wrappedValue.dismiss()
        }
    }
}
