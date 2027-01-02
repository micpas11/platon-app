import SwiftUI
import SwiftData
import Charts
import PhotosUI
import UIKit
import AVFoundation
import ImageIO

/// Thousands-separated integers from a Double value (step counts,
/// goals). Patch 107.4: file-scope so every type in this file can
/// use it — 107.3 restored it as a private member of the
/// step-goal detail view, which the step card in `ProgressView`
/// cannot see. Same implementation as `analysisGroupedInteger`.
/// Patch 261: one shared formatter (was allocated per call;
/// NumberFormatter creation is notoriously expensive and
/// this runs per tile/row render). Main-actor UI use only,
/// like every call site.
private let groupedIntegerFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en-US")
    formatter.numberStyle = .decimal
    formatter.maximumFractionDigits = 0
    return formatter
}()

func groupedInteger(_ value: Double) -> String {
    groupedIntegerFormatter.string(from: NSNumber(value: value)) ?? "\(cappedInt(value))"
}

/// Destinations inside the Progress tab's single NavigationStack.
/// The goal, micro-settings, check-in, step-goal, progress
/// entries, and progress entry form pages are defined in this
/// file. Explanatory tile popovers are kept as popovers (see report).
private enum ProgressPage: Hashable {
    case goal
    case progressEntries
    case bodyMeasurements
    case measurementHistory
    case progressEntryForm(PersistentIdentifier?)
    case microSettings
    case checkIns
    case checkIn
    case stepGoal
    case weightAnalysis
    case checkInHistory
    case nutritionAnalysis
    case workoutsAnalysis
    case exerciseHistory(exerciseId: String, exerciseName: String)
}

struct ProgressView: View {
    @Environment(\.modelContext) private var modelContext
    // Patch 265: fetchLimit 1 — only `profiles.first` /
    // `cycleStates.first` (the singletons) are read here.
    // The history queries below stay unbounded: the charts,
    // streak, and check-in derivations read all-time data,
    // and narrowing them would change displayed values.
    @Query(ProgressView.profileProbeDescriptor) private var profiles: [Profile]

    private static var profileProbeDescriptor: FetchDescriptor<Profile> {
        var descriptor = FetchDescriptor<Profile>()
        descriptor.fetchLimit = 1
        return descriptor
    }
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]
    @Query(sort: \FoodEntry.date) private var foodEntries: [FoodEntry]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @Query(sort: \ProgressPhotoSet.date, order: .reverse) private var photoSets: [ProgressPhotoSet]

    @Query(sort: \StepEntry.date) private var stepEntries: [StepEntry]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query(ProgressView.cycleProbeDescriptor) private var cycleStates: [CycleState]

    private static var cycleProbeDescriptor: FetchDescriptor<CycleState> {
        var descriptor = FetchDescriptor<CycleState>()
        descriptor.fetchLimit = 1
        return descriptor
    }

    @State private var weightExpanded = false
    @State private var nutritionExpanded = false
    @State private var workoutsExpanded = false
    // Patch 486 (user, Dec 23, 2026): Daily check-ins and
    // weekly Check-ins are one "Check-ins" Bonus tracking
    // pill that pushes its own page (mockup A) — no expand
    // state on the tab root any more.
    @State private var path: [ProgressPage] = []
    /// Patch 206 (W4-27): marks a pushed page so root `onAppear`
    /// can tell a pop (keep section state) from a tab return
    /// (collapse + reset chart state).
    @State private var returningFromPush = false
    /// The check-in record being edited via its history-row
    /// pencil (Patch 93.4), if any. (Patch 254: fresh
    /// check-ins start from the Dashboard row, which pushes
    /// the flow there — Progress keeps only history editing.)
    /// The pencil must pass the tapped record: opening a blank
    /// page and saving wrote a NEW current-week record while
    /// the old one stayed.
    @State private var editingCheckInRecord: CheckInRecord?
    /// Patch 301: check-in history rows are collapsed summary
    /// rows (date + verdict) — the evidence snapshot only shows
    /// on the tapped row. Patch 487 (user, Dec 23, 2026): the
    /// Check-ins page lists every prior weekly check-in,
    /// newest first (superseding Patch 391's most-recent-only
    /// display). Resets on tab return (onAppear).
    @State private var expandedCheckInIDs: Set<PersistentIdentifier> = []
    /// Reports pushed-ness to MainTabView (Patch 570 #10):
    /// the bar persists on pushed pages; this drives the
    /// bottom clearance reserved under them. Defaults to
    /// always-false so standalone/preview construction is
    /// unaffected.
    var pushedPage: Binding<Bool> = .constant(false)
    /// Selected micros, persisted with @AppStorage as a
    /// comma-joined string (micro names contain no commas), so the
    /// choice survives relaunch. Defaults: Fiber, Sodium, Sugar.
    @AppStorage("progress.selectedMicros") private var selectedMicrosRaw: String = "Fiber,Sodium,Sugar"
    /// Patch 253: completed daily mesocycle check-in days,
    /// shared with the Dashboard checklist row so both
    /// streaks count a check-in day identically.
    @AppStorage(mesocycleCheckInDaysStorageKey) private var mesocycleCheckInDaysRaw = ""
    /// Patch 275: daily check-in history for the trend card.
    @AppStorage(dailyCheckInHistoryStorageKey) private var dailyCheckInHistoryRaw = ""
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
        let known: Set<String> = ["Fiber", "Sodium", "Sugar", "Calcium", "Iron", "Potassium", "Vitamin C", "Vitamin D", "Cholesterol", "Magnesium", "Zinc", "Vitamin B12"]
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
    /// profile sex is female (the same gating as every other cycle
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
            activityDates: activities.map(\.date),
            mesocycleCheckInDates: mesocycleCheckInDates(from: mesocycleCheckInDaysRaw)
        )
    }

    private var streak: Int {
        currentStreak(loggedDays: loggedDays, today: Date())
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

    /// Patch 206 (F157): the weight-unit preference, honoured on
    /// every Progress weight surface (hero, pill, pace, check-in
    /// evidence). Stored values stay lbs; display converts.
    private var isMetricWeight: Bool { profile?.unitsWeight == .kilograms }
    private var weightUnit: String { isMetricWeight ? "kg" : "lbs" }

    /// Patch 609 (Michael, Dec 28, 2026): average calories =
    /// the last 7 COMPLETE logged days — today is excluded
    /// (a half-logged day would drag it down), future entries
    /// excluded, and a day whose entries total 0 cal is not a
    /// logged day (the streak rule). Fewer than 7 logged days
    /// averages what is there and the subline says how many.
    /// The all-time average read 1,716 across his whole cut —
    /// useless for "right now"; 7 days matches the weekly
    /// check-in. TDEE keeps its own 28-day window.
    private struct AverageCalories {
        var value: Double?
        var days: Int = 0
        var subline: String {
            switch days {
            case 0: return "No logged days yet"
            case 1: return "Last 1 day"
            default: return "Last \(days) days"
            }
        }
    }

    private var averageCalories: AverageCalories {
        // Patch 647: shared selection (lastCompleteLoggedDays
        // in TDEE.swift) — tile, pill, and philosopher status
        // report all read the same complete logged days.
        var totalsByDay: [Date: Double] = [:]
        for entry in foodEntries {
            totalsByDay[entry.date.dayStart, default: 0] += entry.calories
        }
        let selection = lastCompleteLoggedDays(
            dayTotals: totalsByDay, today: Date(), count: 7)
        return AverageCalories(
            value: selection.averageCalories, days: selection.days)
    }

    // MARK: Summary-card display values (Patch 41, layout only)

    /// Patch 316: weight header = latest scale reading +
    /// "Last logged …", pill = shared 14-day overall change
    /// ("Last 14 days"). Nutrition/workouts headers unchanged
    /// (Patch 41/112/261: computed once per body pass, one
    /// food-history pass for logged-days + average).
    private struct RootSummary {
        var weightValue: String = "—"
        var weightUnit: String?
        var weightSubline: String = ""
        var weightPill: String = "—"
        var nutritionValue: String = "0"
        var nutritionUnit: String = "days"
        var nutritionPill: String = "—"
        var nutritionSideSubline: String = "Daily avg · last 7 days"
        var workoutsValue: String = "0"
        var workoutsUnit: String = "sessions"
        var workoutsPill: String = "0"
    }

    private var rootSummary: RootSummary {
        var summary = RootSummary()
        // Patch 316 (reference layout): the header is the
        // LATEST SCALE reading ("144.0 lbs / Last logged
        // today"), not the rolling trend — the trend lives
        // in the chart and the Overall/Weekly boxes. The
        // pill is the shared 14-day overall change, the
        // same number the Overall Change box shows at the
        // default range (was a median delta that read
        // +0.2 lbs beside a −0.3 lb chart header).
        let latest = weighIns.last(where: { $0.date.dayStart <= Date().dayStart })
        summary.weightValue = latest.map { String(format: "%.1f", displayWeight($0.weightLbs, isMetric: isMetricWeight)) } ?? "—"
        summary.weightUnit = latest == nil ? nil : (isMetricWeight ? "kg" : "lbs")
        summary.weightSubline = latest.map { entry in
            let days = Calendar.current.dateComponents(
                [.day], from: entry.date.dayStart, to: Date().dayStart).day ?? 0
            switch days {
            case 0: return "Last logged today"
            case 1: return "Last logged yesterday"
            default: return "Last logged \(entry.date.formatted(.dateTime.month(.abbreviated).day()))"
            }
        } ?? "No weigh-ins yet"
        summary.weightPill = signedWeightText(
            weightOverallChange(weighIns: weighIns, range: "14d"), isMetric: isMetricWeight)
        // One pass: past-day calorie totals (Patch 206
        // F156/W4-22 — future entries excluded, a 0-cal day is
        // not a logged day) for the all-time logged-day count.
        // Patch 609: the pill is the same last-7-complete-
        // logged-days average as the expanded tile (today
        // excluded), so collapsed and expanded never disagree.
        let todayStart = Date().dayStart
        var totalsByDay: [Date: Double] = [:]
        for entry in foodEntries where entry.date.dayStart <= todayStart {
            totalsByDay[entry.date.dayStart, default: 0] += entry.calories
        }
        let loggedDays = totalsByDay.values.filter { $0 > 0 }.count
        summary.nutritionValue = "\(loggedDays)"
        summary.nutritionUnit = loggedDays == 1 ? "day" : "days"
        // Patch 647: same shared selection as the tile.
        let selection = lastCompleteLoggedDays(
            dayTotals: totalsByDay, today: todayStart, count: 7)
        if let average = selection.averageCalories {
            summary.nutritionPill = "\(average.macroWholeNumber) Cal"
            summary.nutritionSideSubline = selection.days == 1
                ? "Daily avg · last 1 day"
                : "Daily avg · last \(selection.days) days"
        } else {
            summary.nutritionPill = "—"
            summary.nutritionSideSubline = "Daily avg · last 7 days"
        }
        let finishedCount = finishedSessions.count
        summary.workoutsValue = "\(finishedCount)"
        summary.workoutsUnit = finishedCount == 1 ? "session" : "sessions"
        summary.workoutsPill = "\(personalRecordCount)"
        return summary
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
              let age = profile.effectiveAgeYears,
              let height = profile.heightInches,
              let weight = calculationWeight else { return nil }
        let bmr = bmrMifflin(sex: sex, ageYears: age, heightInches: height, weightLbs: weight)
        let factor = activityFactor(profile.activityLevel)
        // Patch 265: same logged-steps inputs PlatonTargets
        // blends, so the breakdown matches the tile value.
        let fetched = PlatonTargets.fetchedMeasuredInputs(profile: profile)
        let measured = measuredActivityCalories(
            cardioCaloriesByDay: cardioCaloriesByDay,
            stepsByDay: fetched?.steps ?? [:],
            weightLbs: weight,
            endDate: Date(),
            windowDays: 28,
            stepOverlapCaloriesByDay: fetched?.overlap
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
    private var datedWeeklyMedians: [WeeklyMedian] {
        guard let profile else { return [] }
        return Platon.datedWeeklyMedians(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            weekStart: profile.weekStart
        )
    }

    var body: some View {
        // Patch 261: summary headers once per pass.
        let summary = rootSummary
        NavigationStack(path: $path) {
            ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Tab header (Patch 91.12): the shared
                    // `PlatonTabHeader`. The eyebrow above this
                    // title is removed (user direction — it is
                    // the reference's `.date-line`, L3497;
                    // deliberate deviation), and the inline
                    // `.navigationTitle("Progress")` below
                    // is gone (it rendered "Progress" twice).
                    // Patch 573: large title in the
                    // content, small title + blur in the
                    // pinned bar on scroll (below).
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
                        VStack(alignment: .leading, spacing: PlatonLayout.space6) {
                            // Patch 492 (mockup A): compact
                            // card. The Change button used to
                            // sit in this header row, and its
                            // 44pt hit target made the row
                            // 44pt tall — so with no pace or
                            // Since line (Maintain), the goal
                            // name sat low in a tall empty
                            // card. Change now overlays the
                            // top-trailing corner (below), so
                            // the card shrinks to its content
                            // and the goal name sits right
                            // under the label. The button
                            // keeps its full 44pt tap target;
                            // it just no longer sizes the card.
                            Text("CURRENT GOAL")
                                .platonEyebrow()
                            if let profile {
                                Text(profile.goal.label)
                                    .platonFont(PlatonType.title, weight: .bold)
                                    .tracking(PlatonType.trackingPageTitle)
                                    .lineSpacing(26 * 0.12)
                                if profile.goal != .maintain {
                                    // Patch 100: tabular numbers (beauty item 8).
                                    Text("\(displayWeight(profile.paceLbsPerWeek, isMetric: isMetricWeight).cleanNumber) \(weightUnit) per week")
                                        .platonFont(PlatonType.body, weight: .medium)
                                        .monospacedDigit()
                                        .lineSpacing(16 * 0.35)
                                }
                                // Patch 481 (mockup 10A): plain
                                // copy — the real goal-change
                                // date when known, nothing when
                                // it is not. No placeholder line.
                                if let changedAt = profile.goalChangedAt {
                                    HStack(spacing: PlatonLayout.space6) {
                                        Image(systemName: "calendar")
                                            .platonFont(PlatonType.sub, weight: .medium)
                                            .foregroundStyle(PlatonColor.faint)
                                        Text("Since \(changedAt.formatted(.dateTime.month(.abbreviated).day().year()))")
                                            .platonFont(PlatonType.sub, weight: .medium)
                                    }
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.top, PlatonLayout.space4)
                                }
                            } else {
                                PlatonEmptyState(message: "No goal set yet.", compact: true, showsIcon: false)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Patch 492: Change overlays the
                        // top-trailing corner, level with
                        // CURRENT GOAL. Its 44pt frame is
                        // top-aligned so the label stays on
                        // the eyebrow line while the tap
                        // target extends down the empty
                        // right side of the card.
                        .overlay(alignment: .topTrailing) {
                            Button {
                                path.append(.goal)
                            } label: {
                                HStack(spacing: PlatonLayout.space5) {
                                    Text("Change")
                                        .platonFont(PlatonType.sub, weight: .semibold)
                                    Image(systemName: "chevron.right")
                                        .platonFont(PlatonType.sub, weight: .semibold)
                                }
                            }
                            .foregroundStyle(PlatonColor.accent)
                            .padding(.horizontal, PlatonLayout.space2)
                            .frame(minHeight: PlatonLayout.hitTarget, alignment: .top)
                            .contentShape(Rectangle())
                        }
                    }

                    // Three summary cards (reference). Each card
                    // expands to the SAME detail content as before;
                    // the expanded content is untouched. Collapsed
                    // by default, as before (see onAppear).
                    summaryCard(
                        eyebrow: "WEIGHT",
                        systemImage: "scalemass",
                        value: summary.weightValue,
                        unit: summary.weightUnit,
                        subline: summary.weightSubline,
                        sideSubline: "Last 14 days",
                        pillText: summary.weightPill,
                        pillSystemImage: nil,
                        isExpanded: $weightExpanded
                    ) {
                        // Patch 265: AnyView erasure at the
                        // section boundary (Patch 100.8
                        // view-depth lesson) — the expanded
                        // section's deep generic type stops
                        // here instead of joining the whole
                        // tab body's type.
                        AnyView(weightSection)
                    }
                    summaryCard(
                        eyebrow: "NUTRITION",
                        systemImage: "fork.knife",
                        value: summary.nutritionValue,
                        unit: summary.nutritionUnit,
                        subline: "With food logged · all time",
                        sideSubline: summary.nutritionSideSubline,
                        pillText: summary.nutritionPill,
                        pillSystemImage: nil,
                        isExpanded: $nutritionExpanded
                    ) {
                        // Patch 265: AnyView erasure at the
                        // section boundary (Patch 100.8
                        // view-depth lesson) — the expanded
                        // section's deep generic type stops
                        // here instead of joining the whole
                        // tab body's type.
                        AnyView(nutritionSection)
                    }
                    summaryCard(
                        eyebrow: "WORKOUTS",
                        systemImage: "dumbbell",
                        value: summary.workoutsValue,
                        unit: summary.workoutsUnit,
                        subline: "Finished workouts",
                        sideSubline: "All time",
                        pillText: summary.workoutsPill,
                        pillSystemImage: "trophy.fill",
                        isExpanded: $workoutsExpanded
                    ) {
                        // Patch 265: AnyView erasure at the
                        // section boundary (Patch 100.8
                        // view-depth lesson) — the expanded
                        // section's deep generic type stops
                        // here instead of joining the whole
                        // tab body's type.
                        AnyView(workoutsSection)
                    }

                    // Bonus Tracking: eyebrow header (reference),
                    // then Steps, Progress photos, Body
                    // measurements, and Check-ins rows
                    // (Patches 392, 475, 486).
                    Text("BONUS TRACKING")
                        .platonEyebrow()
                    VStack(spacing: PlatonLayout.gap) {
                        // Patch 481 (mockup 7A): no dead
                        // "— / 9,000 · —%" row. Steps show
                        // once a day is logged (Health is
                        // not connected in this build).
                        if stepEntries.contains(where: { $0.date.isSameDay(as: Date()) }) {
                            stepsRow
                        }
                        // Patch 102 (reference Bonus Tracking row):
                        // the photo/tape history lives behind this
                        // row now — the big create button is the
                        // first card of the entries page instead.
                        // Patch 475 (user, Dec 23, 2026): Body
                        // measurements is the same pill row,
                        // right below Progress photos — the big
                        // always-open section (Patch 471) made
                        // Bonus tracking a screenful tall. Both
                        // pills push their page; the measurements
                        // page carries the cards, character,
                        // ratio and ruler sheet unchanged.
                        bonusLinkRow(
                            title: "Progress photos",
                            subtitle: "See the progress the scale doesn't show",
                            systemImage: "camera") {
                            path.append(.progressEntries)
                        }
                        bonusLinkRow(
                            title: "Body measurements",
                            subtitle: "See how your measurements change over time",
                            systemImage: "ruler") {
                            path.append(.bodyMeasurements)
                        }
                        // Patch 486 (user, Dec 23, 2026, mockup
                        // A): Daily check-ins + weekly
                        // Check-ins combine into one
                        // "Check-ins" pill, same as Progress
                        // photos / Body measurements — it
                        // opens its own window, it does not
                        // expand here. Inside: daily
                        // soreness/sleep chart on top, weekly
                        // verdict below.
                        bonusLinkRow(
                            title: "Check-ins",
                            subtitle: "Daily soreness & sleep · weekly calories",
                            systemImage: "checkmark.circle") {
                            path.append(.checkIns)
                        }
                    }
                }
                .padding(.horizontal, PlatonLayout.margin)
                // Patch 573: large title rests under the
                // pinned bar (see `tabRootTopInset`).
                .padding(.top, PlatonLayout.tabRootTopInset)
                .padding(.bottom, PlatonLayout.margin)
                // Patch 211 (user video, Dec 13, 2026): full
                // bottom clearance, like Workout (Patch 209).
                // Patch 206 (F170) cut every tab root to the
                // page margin on the theory that the tab bar's
                // safe-area inset reserves its height; on
                // device it does not reach the scroll content,
                // so the last card on every tab was trapped
                // behind the floating tab bar.
                // Patch 733: margin only here — the
                // shell owns the 106pt clearance
                // (MainTabView, total 118pt).
                // Patch 562: re-tap scroll-to-top anchor.
                .id(PlatonTabRetap.topAnchorID)
            }
            // Patch 573: pinned large-title bar, no
            // trailing controls on this tab.
            .platonLargeTitleBar()
            // Patch 562 (Apple-feel #7): re-tapping the
            // Progress tab pops this stack to the root, or
            // scrolls the root to the top. Scrolling does
            // not re-fire the root onAppear below, so the
            // expanded section/chart state is kept.
            .platonTabRetap(tag: 4) { reduceMotion in
                if path.isEmpty {
                    PlatonTabRetap.scrollToTop(scrollProxy, reduceMotion: reduceMotion)
                } else if !PlatonInteractivePopGuard.Center.isActive {
                    // Patch 570 (#10): never pop a guarded
                    // page by re-tap — its Back asks first.
                    withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                        path = []
                    }
                }
            }
            }
            .background(PlatonField())
            .overlay {
                tileInfoDialogs
            }
            .onAppear {
                // Collapsed-by-default on TAB return (P-05 +
                // Patch 206 W4-27): popping back from a pushed
                // analysis page keeps the expanded section and
                // chart state; only a tab return collapses and
                // resets the chart range/metric/week offset.
                if returningFromPush, path.isEmpty {
                    returningFromPush = false
                } else if path.isEmpty {
                    weightExpanded = false
                    nutritionExpanded = false
                    workoutsExpanded = false
                    // Patch 301: check-in rows collapse too.
                    // Patch 486: the combined Check-ins page
                    // is pushed, so no root expand state.
                    expandedCheckInIDs = []
                    weightRange = "14d"
                    macroChartMetric = .calories
                    macroWeekOffset = 0
                }
            }
            .navigationDestination(for: ProgressPage.self) { page in
                switch page {
                case .goal:
                    // Patch 295: no profile used to push a
                    // blank dead page. Say so and offer the
                    // one tap that creates the singleton
                    // profile (as MainTabView does at
                    // launch); the destination then swaps
                    // to the goal picker on its own.
                    if let profile {
                        GoalPickerPage(profile: profile).platonSheetTopChrome(title: "Change goal")
                    } else {
                        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                            PlatonEmptyState(message: "No profile yet, so there is no goal to change.", compact: true, showsIcon: false)
                            Button("Create profile") {
                                _ = ensureProfile(in: modelContext, existing: profiles)
                            }
                            .platonPrimary()
                        }
                        .padding(PlatonLayout.margin)
                        .platonSheetTopChrome(title: "Goal")
                    }
                case .progressEntries:
                    ProgressEntriesListView(onOpenForm: { id in path.append(.progressEntryForm(id)) })
                        .platonSheetTopChrome(title: "Progress photos")
                case .bodyMeasurements:
                    // Patch 475: the measurements page —
                    // Patch 471's section behind its Bonus
                    // tracking pill, same as Progress photos.
                    // AnyView boundary keeps the destination
                    // switch shallow (Patch 100.8).
                    AnyView(BodyMeasurementsSection(
                        photoSets: photoSets, profile: profile,
                        onOpenHistory: { path.append(.measurementHistory) }))
                        .platonPushedPage()
                        .platonSheetTopChrome(title: "Body measurements")
                case .measurementHistory:
                    // Patch 596 (user pick B, Dec 28, 2026):
                    // History pill on Body measurements opens
                    // the dated measurement entries that
                    // already exist — newest first, change
                    // vs the entry before, tap Edit for the
                    // existing progress-entry form.
                    AnyView(MeasurementHistoryView(
                        photoSets: photoSets, profile: profile,
                        onOpenForm: { id in path.append(.progressEntryForm(id)) }))
                        .platonPushedPage()
                        .platonSheetTopChrome(title: "Measurement history")
                case .progressEntryForm(let id):
                    // Look the set up by persistent id: nil means a
                    // fresh entry; a missing set (deleted since the
                    // row was drawn) falls back to a fresh form
                    // rather than a dead page.
                    let editingSet = id.flatMap { wanted in photoSets.first { $0.persistentModelID == wanted } }
                    // Patch 601: identity follows the entry
                    // being edited, so the form's seeded
                    // state can never be reused from a
                    // different entry's form.
                    ProgressEntryFormView(profile: profile, editingSet: editingSet,
                                         photoSets: photoSets)
                        .id(id)
                        .platonSheetTopChrome(title: editingSet == nil ? "Add progress" : "Edit progress entry")
                case .microSettings:
                    MicroSettingsPage(selected: selectedMicrosBinding)
                        .platonSheetTopChrome(title: "Micro consumption")
                case .checkIns:
                    // Patch 486: combined Check-ins page —
                    // daily chart on top, weekly check-in
                    // list below (mockup A), in its own window.
                    // AnyView boundary keeps the destination
                    // switch shallow (Patch 100.8).
                    AnyView(combinedCheckInsPage)
                        .platonPushedPage()
                        .platonSheetTopChrome(title: "Check-ins")
                case .checkIn:
                    CheckInPage(profile: profile, weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) }, weighInDates: weighIns.map(\.date), estimatedTDEE: estimatedTDEE, editingRecord: editingCheckInRecord)
                        .platonSheetTopChrome(title: "Weekly check-in")
                case .stepGoal:
                    StepGoalDetailView(profile: profile)
                        .platonSheetTopChrome(title: "Daily step goal")
                case .weightAnalysis:
                    WeightAnalysisView(onOpenCheckInHistory: { path.append(.checkInHistory) })
                        .platonSheetTopChrome(title: "Weight")
                case .checkInHistory:
                    // Patch 329: opened from the Weight page's
                    // check-in summary card. Patch 329.1: the
                    // page shows the latest check-in only.
                    WeeklyCheckInHistoryView()
                        .platonSheetTopChrome(title: "Latest check-in")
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
            .onChange(of: path) { _, newPath in
                if !newPath.isEmpty { returningFromPush = true }
                pushedPage.wrappedValue = !path.isEmpty
            }
            .onAppear { pushedPage.wrappedValue = !path.isEmpty }
            // Patch 284: the weekly check-in's visual prompt
            // lands here (MainTabView selects this tab first).
            .onReceive(NotificationCenter.default.publisher(for: .platonOpenProgressPhotos)) { _ in
                if path.last != .progressEntries { path.append(.progressEntries) }
            }
        }
        .platonInstantTransition(value: path) // Patch 332: full path, same-count swaps cut too
    }

    /// Patch 486 (user, Dec 23, 2026, mockup A): the
    /// combined Check-ins page. Daily soreness/sleep chart
    /// on top, the running list of weekly check-ins below
    /// under its eyebrow (Patch 487) — the same cards the
    /// two Bonus tracking
    /// rows used to expand in place, now in their own
    /// window behind one "Check-ins" pill. Patch 558: the
    /// weekly row's trash deletes immediately and offers
    /// Undo (this is a pushed page, so the pill floats over
    /// it). Edit (pencil) pushes the
    /// weekly check-in flow on top of this page, so back
    /// returns here.
    private var combinedCheckInsPage: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            AnyView(DailyCheckInTrendCard(
                entries: dailyCheckInHistory(from: dailyCheckInHistoryRaw)))
            Text("WEEKLY CHECK-INS")
                .platonEyebrow()
            if checkIns.isEmpty {
                // Patch 535: proper empty state.
                PlatonEmptyState(
                    icon: "checkmark.circle",
                    title: "No check-ins yet",
                    message: "Weekly check-ins start from the Dashboard row when one is due.",
                    compact: true
                )
            } else {
                // Patch 487 (user, Dec 23, 2026): now that
                // check-ins have their own window, keep a
                // running list of prior weekly check-ins —
                // every record, newest first (the @Query
                // already sorts weekStartDate reverse),
                // superseding Patch 391's most-recent-only
                // display. Each row keeps its own expand /
                // evidence / pencil / trash.
                ForEach(checkIns, id: \.persistentModelID) { record in
                    checkInHistoryRow(record)
                }
            }
        }
    }

    /// Patch 301: one check-in history row as a visual
    /// summary, collapsed by default — direction icon tile,
    /// date + verdict, and the calorie step as the big number
    /// on the right. Tapping expands metric tiles parsed from
    /// the frozen evidence snapshot (Patch 255: trend, rate vs
    /// target, intake, TDEE, logging days) instead of the old
    /// paragraph wall; an unparseable snapshot (old/imported
    /// records) falls back to its text. Edit/delete (Patch
    /// 295) live in the expanded area.
    @ViewBuilder
    private func checkInHistoryRow(_ record: CheckInRecord) -> some View {
        let expanded = expandedCheckInIDs.contains(record.persistentModelID)
        let delta = checkInDelta(record)
        PlatonCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: PlatonLayout.space4) {
                Button {
                    // Patch 569 (#12): shared disclosure —
                    // this row sprang but never ticked.
                    PlatonDisclosure.toggle {
                        if expanded {
                            expandedCheckInIDs.remove(record.persistentModelID)
                        } else {
                            expandedCheckInIDs.insert(record.persistentModelID)
                        }
                    }
                } label: {
                    HStack(spacing: PlatonLayout.gap) {
                        ZStack {
                            Circle().fill(checkInDirectionColor(delta).opacity(0.16))
                            Image(systemName: checkInDirectionIcon(delta))
                                .platonFont(PlatonType.body, weight: .bold)
                                .foregroundStyle(checkInDirectionColor(delta))
                        }
                        .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                            Text(record.weekStartDate.formatted(.dateTime.month(.wide).day().year()))
                                .lineLimit(1)
                                .platonFont(PlatonType.body, weight: .bold)
                                .foregroundStyle(PlatonColor.text)
                            Text(record.verdict)
                                .lineLimit(expanded ? nil : 1)
                                .multilineTextAlignment(.leading)
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        Spacer(minLength: 8)
                        if let delta, delta != 0 {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text("\(delta > 0 ? "+" : "−")\(abs(delta))")
                                    .platonFont(PlatonType.value, weight: .bold)
                                    .monospacedDigit()
                                    .foregroundStyle(checkInDirectionColor(delta))
                                Text("Cal/day")
                                    .platonFont(PlatonType.caption, weight: .semibold)
                                    .foregroundStyle(PlatonColor.faint)
                            }
                        }
                        Image(systemName: "chevron.down")
                            .platonDisclosureChevron(expanded: expanded) // Patch 569 (#12)
                            .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.faint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Check-in, \(record.weekStartDate.formatted(date: .abbreviated, time: .omitted)), \(record.verdict)")
                .accessibilityHint(expanded ? "Tap to collapse" : "Tap for details")
                // Patch 685: Edit/Delete in press-and-hold
                // on the header + kebab; tap still expands.
                .contextMenu { checkInMenuItems(record) }
                .accessibilityActions {
                    Button("Edit check-in") {
                        editingCheckInRecord = record
                        path.append(.checkIn)
                    }
                    Button("Delete check-in", role: .destructive) {
                        deleteCheckIn(record)
                    }
                }
                Menu { checkInMenuItems(record) } label: { PlatonKebabGlyph() }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Check-in options")
                }
                if expanded {
                    Divider()
                        .padding(.vertical, PlatonLayout.gap)
                    checkInEvidence(record)
                    if checkInOutcomeLabel(record) != nil {
                    HStack(spacing: PlatonLayout.space8) {
                        // Patch 513: the label names the actual
                        // outcome. An accepted record whose
                        // stored change no longer matches the
                        // verdict amount was edited after the
                        // fact — say so instead of still
                        // claiming the edited number was
                        // applied. Kept/manual outcomes show
                        // even at a zero change.
                        if let outcome = checkInOutcomeLabel(record) {
                            Label(outcome.text, systemImage: outcome.icon)
                                .platonFont(PlatonType.footnote, weight: .semibold)
                                .foregroundStyle(outcome.applied ? PlatonColor.volt : PlatonColor.muted)
                        }
                    }
                    }
                }
            }
        }
    }

    /// Patch 685: one builder for kebab + press-and-hold.
    @ViewBuilder
    private func checkInMenuItems(_ record: CheckInRecord) -> some View {
        Button {
            editingCheckInRecord = record
            path.append(.checkIn)
        } label: { Label("Edit", systemImage: "pencil") }
        Button(role: .destructive) {
            deleteCheckIn(record)
        } label: { Label("Delete", systemImage: "trash") }
        .tint(PlatonColor.danger)
    }

    /// Patch 558 (Apple-feel #3): deletes one weekly
    /// check-in immediately — no confirmation — and offers
    /// Undo on the shared pill for five seconds. The
    /// snapshot is every stored field, captured BEFORE the
    /// delete; Undo re-inserts those exact values, so the
    /// row returns to its week slot with its verdict,
    /// applied change and frozen evidence intact. The
    /// calorie target never moves on either path (deleting
    /// the record never moved it). A failed delete save
    /// rolls back, the shared alert shows, and no pill is
    /// offered — there is nothing to undo.
    private func deleteCheckIn(_ record: CheckInRecord) {
        let context = modelContext
        let weekStartDate = record.weekStartDate
        let verdict = record.verdict
        let appliedCalorieChange = record.appliedCalorieChange
        let evidenceSnapshot = record.evidenceSnapshot
        var saved = false
        withAnimation(PlatonMotion.spring) {
            modelContext.delete(record)
            saved = modelContext.platonSaveChecked()
        }
        guard saved else { return }
        let label = weekStartDate.formatted(date: .abbreviated, time: .omitted)
        PlatonUndoCenter.shared.show(message: "Deleted \(label) check-in") {
            context.insert(CheckInRecord(
                weekStartDate: weekStartDate,
                verdict: verdict,
                appliedCalorieChange: appliedCalorieChange,
                evidenceSnapshot: evidenceSnapshot
            ))
            return context.platonSaveChecked()
        }
    }

    /// The signed amount inside the verdict text
    /// ("Decrease calories by 300 cal/day."), nil when the
    /// verdict names no step.
    private func checkInVerdictAmount(_ record: CheckInRecord) -> Int? {
        let digits = record.verdict.filter { $0.isNumber }
        guard let amount = Int(digits), amount > 0 else { return nil }
        if record.verdict.hasPrefix("Decrease") { return -amount }
        if record.verdict.hasPrefix("Increase") { return amount }
        return nil
    }

    /// Patch 513: true when the verdict carries a recorded
    /// outcome (accepted / kept / manual / not changed), so
    /// the recommendation amount must never stand in for
    /// what actually happened.
    private func checkInHasOutcome(_ record: CheckInRecord) -> Bool {
        record.verdict.contains("Accepted — target updated")
            || record.verdict.contains("Kept current target")
            || record.verdict.contains("Manual target saved")
            || record.verdict.contains("Target not changed")
    }

    /// The calorie step for the row's big number: the stored
    /// actual change when present. Patch 513: a record with
    /// a recorded outcome but no stored change shows NO
    /// number — the old fallback re-read the recommendation
    /// out of the verdict, so a kept +10 or a manual +300
    /// after a +100 recommendation displayed the
    /// recommendation as if it were the outcome. Only a
    /// suggestion-only record (no outcome) falls back to
    /// the verdict amount, labelled suggested below.
    private func checkInDelta(_ record: CheckInRecord) -> Int? {
        if let change = record.appliedCalorieChange { return change }
        guard !checkInHasOutcome(record) else { return nil }
        return checkInVerdictAmount(record)
    }

    /// Patch 513: the expanded row's outcome label, naming
    /// what actually happened to the target.
    private func checkInOutcomeLabel(
        _ record: CheckInRecord
    ) -> (text: String, icon: String, applied: Bool)? {
        let change = record.appliedCalorieChange
        if record.verdict.contains("Accepted — target updated") {
            if let change, let amount = checkInVerdictAmount(record),
               change != amount {
                let sign = amount > 0 ? "+" : "−"
                return ("Edited after applying — originally \(sign)\(abs(amount).formatted()) Cal/day",
                        "pencil.circle", false)
            }
            return ("Applied to target", "checkmark.circle.fill", true)
        }
        if record.verdict.contains("Manual target saved") {
            return ("Manual target saved", "slider.horizontal.3", true)
        }
        if record.verdict.contains("Kept current target") {
            if let change, change != 0 {
                return ("Applied to target", "checkmark.circle.fill", true)
            }
            return ("Kept current target", "equal.circle.fill", false)
        }
        if record.verdict.contains("Target not changed") {
            return ("Target not changed", "equal.circle.fill", false)
        }
        if let change, change != 0 {
            return ("Suggested, not applied", "lightbulb", false)
        }
        return nil
    }

    private func checkInDirectionIcon(_ delta: Int?) -> String {
        guard let delta, delta != 0 else { return "equal" }
        return delta < 0 ? "arrow.down" : "arrow.up"
    }

    private func checkInDirectionColor(_ delta: Int?) -> Color {
        guard let delta, delta != 0 else { return PlatonColor.volt }
        return delta < 0 ? PlatonColor.amber : PlatonColor.accent
    }

    /// Expanded evidence as metric tiles (Patch 301). Parses
    /// the frozen snapshot's known format (CheckInFlowView
    /// `evidenceSnapshotText`); anything unparseable keeps
    /// the original text so no record loses its evidence.
    @ViewBuilder
    private func checkInEvidence(_ record: CheckInRecord) -> some View {
        let tiles = checkInEvidenceTiles(record.evidenceSnapshot)
        if tiles.isEmpty {
            if let snapshot = record.evidenceSnapshot {
                Text(snapshot)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
        } else {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: PlatonLayout.space8), GridItem(.flexible(), spacing: PlatonLayout.space8)],
                spacing: PlatonLayout.space8
            ) {
                ForEach(tiles) { tile in
                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                        Label(tile.label, systemImage: tile.icon)
                            .platonFont(PlatonType.caption, weight: .bold)
                            .foregroundStyle(PlatonColor.faint)
                            .lineLimit(1)
                        Text(tile.value)
                            .platonFont(PlatonType.body, weight: .bold)
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if let detail = tile.detail {
                            Text(detail)
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PlatonLayout.space10)
                    .padding(.vertical, PlatonLayout.space8)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                }
            }
        }
    }

    private struct CheckInEvidenceTile: Identifiable {
        var label: String
        var icon: String
        var value: String
        var detail: String? = nil
        var id: String { label }
    }

    private func checkInEvidenceTiles(_ snapshot: String?) -> [CheckInEvidenceTile] {
        guard let snapshot else { return [] }
        func groups(_ pattern: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(
                    in: snapshot, range: NSRange(snapshot.startIndex..., in: snapshot))
            else { return nil }
            return (1..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: snapshot).map { String(snapshot[$0]) } ?? ""
            }
        }
        var tiles: [CheckInEvidenceTile] = []
        if let trend = groups(#"Trend: prior 7 days \(([^)]*)\) ([\d.]+) (lbs?|kg) → last 7 days \(([^)]*)\) ([\d.]+) (?:lb|kg)"#) {
            tiles.append(CheckInEvidenceTile(
                label: "TREND", icon: "chart.line.uptrend.xyaxis",
                value: "\(trend[1]) → \(trend[4]) \(trend[2])",
                detail: "\(trend[0]) → \(trend[3])"))
        }
        if let rate = groups(#"Rate ([+-]?[\d.]+) (lbs?|kg)/week; target ([+-]?[\d.]+)"#) {
            tiles.append(CheckInEvidenceTile(
                label: "RATE", icon: "speedometer",
                value: "\(rate[0]) \(rate[1])/wk",
                detail: "target \(rate[2]) \(rate[1])/wk"))
        }
        if let intake = groups(#"Average intake ([\d,]+) (?:kcal|Cal)/day"#) {
            tiles.append(CheckInEvidenceTile(
                label: "AVG INTAKE", icon: "fork.knife",
                value: "\(intake[0]) Cal", detail: "per day"))
        }
        if let tdee = groups(#"Estimated TDEE ~([\d,]+) (?:kcal|Cal)"#) {
            // Patch 607: this number is frozen in the record's
            // snapshot from when that check-in was made, not
            // the live estimate (Progress Nutrition, from logs).
            // Label it historical; never rewrite the snapshot.
            tiles.append(CheckInEvidenceTile(
                label: "EST. TDEE", icon: "flame",
                value: "~\(tdee[0]) Cal", detail: "at that check-in"))
        }
        if let days = groups(#"(\d+) weigh-in days, (\d+) food-log days"#) {
            tiles.append(CheckInEvidenceTile(
                label: "WEIGH-INS", icon: "scalemass",
                value: "\(days[0]) of 7 days"))
            tiles.append(CheckInEvidenceTile(
                label: "FOOD LOG", icon: "list.bullet.clipboard",
                value: "\(days[1]) of 7 days"))
        }
        return tiles
    }

    // MARK: - Sections

    /// One summary section (Patch 59, D5–D9, fixed V-57):
    /// a `<section class="card pg-sec">` — `PlatonCard`
    /// (card bg/border/shadow/blur, radius 28) wrapping the
    /// `.pg-sec-head` borderless button (40pt link-soft icon
    /// tile, 12/700 faint name, 20/700 big value with a
    /// 14/600-muted `<small>` unit, 12/500 subline, right-side
    /// pill + `.pg-sec-sub` side subline, single 17pt
    /// rotating chevron) and, when open, the body with the
    /// uniform `gap` top spacing (Patch 370). Inner flat
    /// tiles stay flat — only the section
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
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    // Patch 569 (#12): the shared disclosure
                    // (was the same tick + spring inline).
                    PlatonDisclosure.toggle { isExpanded.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: PlatonLayout.gapRow) {
                        ZStack {
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                .fill(PlatonColor.linkSoft)
                                .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                                .overlay(
                                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                                )
                            // `.pg-ic` glyphs are 25×25 SVGs
                            // (stroke 1.8/1.9 — no SF Symbol
                            // equivalent; size only).
                            Image(systemName: systemImage)
                                .platonFont(PlatonLayout.tileStandardGlyph, maxScale: 1.3)
                                .foregroundStyle(PlatonColor.accent)
                        }
                        VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                            Text(eyebrow)
                                .platonEyebrow()
                            // Patch 560.1: value + unit on one
                            // baseline. The old `Text + Text`
                            // concatenation cannot carry
                            // `platonFont` (it returns a View,
                            // not a Text); the baseline stack
                            // renders identically.
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text(value)
                                    .platonFont(PlatonType.title2, weight: .bold)
                                    .tracking(PlatonType.trackingValue)
                                if let unit {
                                    Text(" \(unit)")
                                        .platonFont(PlatonType.sub, weight: .semibold)
                                        .foregroundStyle(PlatonColor.muted)
                                }
                            }
                            .lineSpacing(20 * 0.05)
                            .monospacedDigit()
                            .lineLimit(1)
                            Text(subline)
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .lineSpacing(12 * 0.3)
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: PlatonLayout.space4) {
                            PlatonChip(
                                text: pillText,
                                systemImage: pillSystemImage,
                                kind: .plain
                            )
                            Text(sideSubline)
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .lineSpacing(12 * 0.3)
                                .foregroundStyle(PlatonColor.muted)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(2)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        Image(systemName: "chevron.down")
                            .platonDisclosureChevron(expanded: isExpanded.wrappedValue) // Patch 569 (#12)
                            .platonFont(PlatonLayout.glyphChevron, weight: .medium, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.faint)
                    }
                    // Patch 646: the whole header rectangle is
                    // the tap target. Without a content shape
                    // only the drawn glyphs (icon, text, pill,
                    // chevron) received taps — the empty centre
                    // and gaps fell through, so the Weight card
                    // only opened from its chevron. Shared
                    // header, so Nutrition and Workouts get
                    // the same fix. Look at rest unchanged.
                    .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                // Patch 206 (W4-25): expansion state announced.
                .accessibilityValue(isExpanded.wrappedValue ? "Expanded" : "Collapsed")
                if isExpanded.wrappedValue {
                    content()
                        .padding(.top, PlatonLayout.gap)
                        .transition(.identity)
                }
            }
        }
    }

    /// Weigh-ins in the selected `.pg-range` window (D10).
    /// Days follow `pgRenderWeight` (L40176): 14d → 14,
    /// F35/Patch 316: the expanded Weight card is the
    /// Overall/Weekly boxes, the chart tile, and the
    /// "See full weight analysis" button. The rolling-median
    /// line, weekly table, confidence card, and check-in summary
    /// moved to the Weight destination page. The chart itself is
    /// `WeightChartView` (card mode), shared with the destination.
    private var weightSection: some View {
        // Patch 513: overall computed once per pass; the
        // weekly box derives from it (it used to recompute
        // the whole overall change inside itself).
        let overall = weightOverallChange(weighIns: weighIns, range: weightRange)
        return VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Patch 316: Overall/Weekly change boxes above
            // the chart, old simple style, following the
            // selected range — same shared numbers as the
            // header pill (14d) and the destination page.
            WeightMiniCardsView(
                overallChange: overall,
                weeklyDelta: weightWeeklyChange(
                    overall: overall,
                    weighIns: weighIns, range: weightRange),
                rangeTitle: analysisRangeTitle(weightRange),
                isMetric: isMetricWeight
            )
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
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            AnalysisLinkButton(title: "See full weight analysis") {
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

            // Patch 608 (mockup B, Michael's pick): full tile
            // labels on two lines — "Average / calories" and
            // "Estimated / TDEE" truncated to "Average c…" /
            // "Estimated…" beside the info icon on one line.
            // Streak reserves a blank second line so all three
            // tiles stay exactly the same height.
            HStack(spacing: PlatonLayout.gap) {
                tile(title: "Streak\n ", value: "\(streak) \(streak == 1 ? "day" : "days")", subline: nil) {
                    showStreakPopover = true
                }
                tile(title: "Average\ncalories", value: averageCalories.value.map { "\($0.macroWholeNumber) Cal" } ?? "—", subline: averageCalories.subline) {
                    showAvgCalPopover = true
                }
                tile(title: "Estimated\nTDEE", value: estimatedTDEE.map { "\($0.macroWholeNumber) Cal" } ?? "—", subline: profile.flatMap { PlatonTargets.loggedTDEE(profile: $0) } != nil ? "From your logs" : "Starting estimate") {
                    showTDEEPopover = true
                }
            }

            AnalysisLinkButton(title: "See full nutrition analysis") {
                path.append(.nutritionAnalysis)
            }
        }
    }

    /// Finished sessions: sessions with recorded exercises (the
    /// Patch 99.11 rule). The expanded Workouts card and the
    /// destination page count finished sessions only; the
    /// collapsed summary value above still uses all sessions.
    private var finishedSessions: [WorkoutSession] {
        // Patch 206 (F156): future-dated sessions are not finished
        // workouts yet, wherever this list feeds.
        sessions.filter { !$0.exercises.isEmpty && $0.date.dayStart <= Date().dayStart }
    }

    /// Patch 306: the expanded Workouts card is one calm
    /// summary (`WorkoutProgressSummaryView` — consistency
    /// percent + bar, three tiles, Recent PRs capped at the
    /// newest five with Show all, then the full-analysis
    /// link). It used to render every PR ever set, so the
    /// card grew into a wall. AnyView boundary keeps the
    /// root body shallow (stack-depth rule).
    private var workoutsSection: some View {
        // Patch 399: hoist — `finishedSessions` re-filtered
        // all history (with a Calendar call per session) on
        // each of its five accesses here.
        let finished = finishedSessions
        return Group {
            if finished.isEmpty {
                // Patch 535: proper empty state.
                PlatonEmptyState(
                    icon: "dumbbell",
                    title: "No finished workouts yet",
                    message: "Finish a workout and it will show up here with your personal records.",
                    compact: true
                )
            } else {
                AnyView(WorkoutProgressSummaryView(
                    consistency: analysisConsistency(sessions: finished, weekStart: profile?.weekStart ?? .monday),
                    finishedCount: finished.count,
                    monthlySets: analysisMonthlyCountingSets(sessions: finished),
                    records: analysisPersonalRecords(sessions: finished)
                ) {
                    path.append(.workoutsAnalysis)
                })
            }
        }
    }

    /// Patch 521: the Workouts pill counts the same Recent
    /// PRs records the expanded card lists
    /// (`analysisPersonalRecords`, the one both-count PR
    /// engine), so the pill and the list can never disagree
    /// — the old duplicate global-best scan here counted a
    /// different definition and excluded bodyweight lifts.
    /// Patch 206 (W4-26): memo box — the PR scan over every
    /// set ran on every render for the pill count.
    /// Signature-keyed like Dashboard's task-days memo.
    private final class PRMemo {
        var signature = ""
        var count = 0
    }
    @State private var prMemo = PRMemo()

    private var personalRecordCount: Int {
        // Patch 261: O(1) signature (count + latest; sessions
        // are reverse-sorted). The old signature reduced over
        // every exercise/set on every access, defeating the
        // memo. Same flagged caveat as Dashboard's memo.
        // Patch 399: fold in total stored exercise bytes +
        // date sum, so editing/deleting sets in an OLDER
        // session (Review) busts the memo — count+latest
        // alone served stale PRs after such edits. Scalar
        // folds over sessions, still far cheaper than the
        // set scan they guard.
        // Patch 513: today is in the signature — a session
        // dated tomorrow becomes a record at midnight, and
        // the memo must not serve yesterday's PRs past it.
        let signature = "\(Date().dayStart.timeIntervalSince1970)|\(sessions.count)|\(sessions.first?.date.timeIntervalSince1970 ?? 0)|\(sessions.reduce(0) { $0 + $1.exercisesData.count })|\(sessions.reduce(0.0) { $0 + $1.date.timeIntervalSince1970 })"
        if prMemo.signature == signature { return prMemo.count }
        let count = analysisPersonalRecords(sessions: sessions).count
        prMemo.signature = signature
        prMemo.count = count
        return count
    }

    /// Patch 392 (user, Dec 20, 2026): the shared Bonus
    /// tracking row label — PlatonCard, linkSoft icon tile,
    /// body-bold title in text ink, sub-medium muted
    /// subline, faint chevron — so every Bonus tracking
    /// pill (Steps aside, which carries its bar) matches
    /// in font and color instead of reading as a big
    /// section header. Patch 475: Progress photos and
    /// Body measurements build their pill from this same
    /// label, so they are identical by construction, not
    /// by copy. Link rows point the chevron right, like
    /// every pushed page. (Patch 486 removed the last
    /// toggle rows — Check-ins pushes its page too.)
    private func bonusRowLabel(
        title: String,
        subtitle: String,
        systemImage: String,
        chevronSystemImage: String,
        chevronRotation: Double = 0
    ) -> some View {
        PlatonCard {
            HStack(spacing: PlatonLayout.gap) {
                ZStack {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                        .fill(PlatonColor.linkSoft)
                        .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                .stroke(PlatonColor.glassLine, lineWidth: 1)
                        )
                    Image(systemName: systemImage)
                        .platonFont(PlatonLayout.tileStandardGlyph, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.accent)
                }
                VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                    Text(title)
                        .platonFont(PlatonType.body, weight: .bold)
                        .foregroundStyle(PlatonColor.text)
                    Text(subtitle)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                .lineLimit(1)
                Spacer()
                Image(systemName: chevronSystemImage)
                    .platonFont(PlatonLayout.glyphChevron, weight: .medium, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.faint)
                    .rotationEffect(.degrees(chevronRotation))
                    .animation(PlatonMotion.spring, value: chevronRotation)
            }
        }
    }

    /// Patch 475 (user, Dec 23, 2026): a Bonus tracking
    /// pill that pushes its page — Progress photos, Body
    /// measurements, and (Patch 486) Check-ins. Chevron
    /// right because it navigates.
    private func bonusLinkRow(
        title: String,
        subtitle: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            bonusRowLabel(
                title: title,
                subtitle: subtitle,
                systemImage: systemImage,
                chevronSystemImage: "chevron.right")
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    private var stepsRow: some View {
        // Patch 101 (reference Bonus Tracking row): today only —
        // count / goal, percent, chevron, and the shared bar.
        // Manual entries only (`StepEntry`); HealthKit imports
        // nothing in this build, so no entry means dashes,
        // never invented numbers. The row stays tappable with
        // no entry: the detail page is where a day is logged.
        let goal = profile?.dailyStepGoal ?? 9000
        // Patch 206 (W4-23): duplicate same-day rows summed.
        let todayEntries = stepEntries.filter { $0.date.isSameDay(as: Date()) }
        // Patch 331: whole-day totals take the max (TDEE rule),
        // never the sum of duplicates.
        let todaySteps = todayEntries.map(\.steps).max() ?? 0
        let countText = todayEntries.isEmpty ? "—" : groupedInteger(Double(todaySteps))
        let percentText = todayEntries.isEmpty ? "—%" : "\(Int((Double(todaySteps) / Double(max(goal, 1)) * 100).rounded()))%"
        return Button {
            path.append(.stepGoal)
        } label: {
            // Patch 112.1 (F50): PlatonCard, matching the summary
            // cards — the flat surface fill read as a different
            // color. Content verbatim; PlatonCard pads 14/16
            // itself, so no double padding.
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.space10) {
                    HStack(spacing: PlatonLayout.gap) {
                        ZStack {
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                .fill(PlatonColor.linkSoft)
                                .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                                .overlay(
                                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                                )
                            Image(systemName: "figure.walk")
                                // Patch 112 (F50): 25pt tile glyph,
                                // matching the summary-card tiles.
                                .platonFont(PlatonLayout.tileStandardGlyph, maxScale: 1.3)
                                .foregroundStyle(PlatonColor.accent)
                        }
                        // Patch 560: baseline HStack.
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(countText)
                                .platonFont(PlatonType.body, weight: .bold)
                                .monospacedDigit()
                            Text(" / \(groupedInteger(Double(goal))) steps today")
                                .platonFont(PlatonType.body, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                        }
                            .lineLimit(1)
                        Spacer()
                        Text(percentText)
                            .platonFont(PlatonType.body, weight: .semibold)
                            .monospacedDigit()
                        Image(systemName: "chevron.right")
                            // Patch 112.1 (F50): faint 17pt/medium,
                            // matching the summary-card chevrons.
                            .platonFont(PlatonLayout.glyphChevron, weight: .medium, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.faint)
                    }
                    PlatonBar(value: Double(todaySteps), topOfRange: Double(goal), fillColor: PlatonColor.accent, height: 6)
                }
            }
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    private func tile(title: String, value: String, subline: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Patch 206 (F165): the shared flat card, not a
            // hand-rolled fill/clip pair.
            PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary) {
            VStack(alignment: .leading, spacing: 0) {
                // Patch 608: title is two lines (mockup B);
                // the info icon stays top-aligned with the
                // first line, as in the mockup.
                HStack(alignment: .top, spacing: PlatonLayout.space6) {
                    Text(title)
                        .platonFont(PlatonType.footnote, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "info.circle")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.faint)
                        .frame(width: 14, height: 14)
                }
                // Patch 295: tiles wrapped value/subline at
                // the 293 scale — one line, slight shrink.
                Text(value)
                    .platonFont(PlatonType.title2, weight: .bold)
                    .tracking(PlatonType.trackingValue)
                    .lineSpacing(20 * 0.1)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, PlatonLayout.space5)
                // Patch 308: always reserve the subline row.
                // The Streak tile passes nil while Avg Calories
                // and Est. TDEE pass text, which made the
                // streak box one line shorter than the other
                // two. A blank placeholder keeps all three
                // tiles exactly the same height (and covers
                // Est. TDEE when its breakdown is nil too).
                Text(subline ?? " ")
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .lineSpacing(12 * 0.35)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, PlatonLayout.space3)
                    .accessibilityHidden(subline == nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(FlatTilePressedButtonStyle())
    }

    /// Tile info dialogs (D16). Patch 568: Streak and
    /// Average calories are native info alerts (Done);
    /// Estimated TDEE carries a rich breakdown of rows, so
    /// it is a detent sheet with the same content and Done.
    private var tileInfoDialogs: some View {
        Group {
            Color.clear.platonDialogHost()
                .platonNativeInfo(
                    isPresented: $showStreakPopover,
                    title: "Streak",
                    // Patch 100: wording follows the Dec 6, 2026 rule change — any Workout-tab activity counts.
                    message: "Your streak is how many days in a row you've done at least one daily task: log your weight, finish a workout, log food, or log any activity in the Workout tab. If you haven't done one yet today, your streak through yesterday is still going.",
                    buttonLabel: "Done",
                    clear: closeTileDialogs)
            Color.clear.platonDialogHost()
                .platonNativeInfo(
                    isPresented: $showAvgCalPopover,
                    title: "Average calories",
                    message: averageCalories.days == 0
                        ? "Once you have a complete day of logged food, this shows your average calories per day over your last 7 complete logged days. Today is not counted until the day is over."
                        : "Your average calories per day over your last \(averageCalories.days == 1 ? "1 complete logged day" : "\(averageCalories.days) complete logged days"). Today is not counted until the day is over, and days with no logged foods are skipped.",
                    buttonLabel: "Done",
                    clear: closeTileDialogs)
            Color.clear.platonDialogHost()
                .platonPickerSheet(
                    isPresented: $showTDEEPopover,
                    // Patch 735: plain words first, term second.
                    title: "Calories you burn a day (TDEE)",
                    onClose: closeTileDialogs) {
                    // Patch 728: no content Done — the
                    // scaffold ✕ (and swipe) already
                    // closes; one blue exit per sheet.
                    tdeeDialogContent
                }
        }
    }

    private func closeTileDialogs() {
        showStreakPopover = false
        showAvgCalPopover = false
        showTDEEPopover = false
    }

    private var tdeeDialogContent: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space6) {
            // Patch 682: say what TDEE means before the rows.
            Text("This is roughly how many calories you burn in a day (your TDEE). Eat near it and your weight holds; eat under it to lose, over it to gain.")
                .platonFont(PlatonType.sub, weight: .semibold).foregroundStyle(PlatonColor.muted)
            if let breakdown = tdeeBreakdown, let profile {
                if let logged = PlatonTargets.loggedTDEE(profile: profile) {
                    Text("From your logs")
                        .platonFont(PlatonType.body, weight: .semibold)
                    breakdownRow("Average intake (28 days)", "\(logged.averageIntake.macroWholeNumber) Cal")
                    breakdownRow("Weight trend", "\(logged.ratePerWeek >= 0 ? "+" : "")\(String(format: "%.1f", logged.ratePerWeek)) lbs/week")
                    breakdownRow("Calories you burn a day (from logs)", "\(logged.tdee.macroWholeNumber) Cal")
                    Text("Intake minus 500 x your trend rate, from \(logged.eligibleDays) complete food-log days. The formula below is only a starting estimate and no longer sets this number.")
                        .platonFont(PlatonType.sub, weight: .medium).foregroundStyle(PlatonColor.muted)
                }
                Text(breakdown.usedBlend ? "Starting estimate (blended)" : "Starting estimate (picker-only)")
                    .platonFont(PlatonType.body, weight: .semibold)
                breakdownRow("BMR (Mifflin-St Jeor)", "\(breakdown.bmr.macroWholeNumber) Cal")
                breakdownRow("Activity picker (\(profile.activityLevel.label))", "\(breakdown.pickerTDEE.macroWholeNumber) Cal")
                if let measured = breakdown.measured {
                    breakdownRow("Measured activity — logged cardio and steps (28 days, recency-weighted)", "\(measured.macroWholeNumber) Cal/day")
                } else {
                    Text("Fewer than 7 active days logged, so the picker value is used on its own.")
                        .platonFont(PlatonType.sub, weight: .medium).foregroundStyle(PlatonColor.muted)
                }
                breakdownRow("Starting estimate\(breakdown.usedBlend ? " (blended)" : " (picker-only)")", "\(breakdown.blended.macroWholeNumber) Cal")
                Text(breakdown.usedBlend
                    ? "This is a starting estimate from your profile and activity level. Logged cardio and steps can raise it, but they never lower it — if you didn't log activity, we don't assume you did none. The weekly check-in gives a better number based on what you ate and how your weight changed."
                    : "This estimate comes only from your profile and activity level. If you log activity on 7 or more days in the last 28 days, that can raise it. The weekly check-in adjusts it based on what you ate and how your weight changed.")
                    .platonFont(PlatonType.sub, weight: .medium).foregroundStyle(PlatonColor.muted)
            } else {
                Text("Set up your profile (sex, age, height, weight) to see how many calories you burn a day (your TDEE).")
                    .platonFont(PlatonType.sub, weight: .medium)
            }
        }
    }

    private func breakdownRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).platonFont(PlatonType.sub, weight: .medium)
            Spacer()
            // Patch 100: tabular numbers (beauty item 8) — calorie values.
            Text(value).platonFont(PlatonType.sub, weight: .semibold).monospacedDigit()
        }
    }
}

/// Pressed state for flat tiles: a translucent surface-3 wash
/// over the tile while pressed. (Patch 206: the Progress-local
/// flat tile / pill / empty-text / pill-group clones that used
/// to live here are deleted — `PlatonCard(density: .flat)`,
/// `PlatonChip`, `PlatonEmptyState`, and `PlatonSegmentControl`
/// in Design.swift are the one implementation each.)
struct FlatTilePressedButtonStyle: ButtonStyle {
    // Patch 565: disabled dims, no press wash.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                    .fill(configuration.isPressed && isEnabled ? PlatonColor.surface3 : .clear)
            )
            .opacity(isEnabled ? 1 : PlatonOpacity.disabled)
            .animation(PlatonMotion.press, value: configuration.isPressed)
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

/// Patch 461 (user, Dec 22, 2026): guided goal-change flow,
/// mockup A — "what matters most" (using the DEXA already on
/// file instead of re-asking body fat) → suggestion with the
/// reason, including the honest lean warning → pace cards →
/// new-targets preview → Accept. Logic/flow only from the
/// reference video; Platón style, Platón pace presets, and
/// Platón's own target engine throughout. Nothing writes to
/// the profile until Accept, and Accept keeps the old page's
/// contract: goal/pace/activity together, custom target
/// preserved and disclosed, checked save, stay on failure.
private struct GoalPickerPage: View {
    var profile: Profile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query(sort: \DEXAResult.date, order: .reverse) private var dexaResults: [DEXAResult]

    /// 0 priority, 1 suggestion, 2 pace, 3 targets preview.
    /// Maintain skips the pace step (it has no pace).
    @State private var step = 0
    @State private var priority: Goal?
    @State private var goal: Goal = .maintain
    @State private var pace = ""
    // Patch 393: activity moved here with goal/pace when the
    // duplicate Settings → Your goal row was removed. Patch
    // 461 keeps it editable on the preview step instead of
    // asking up front (mockup A: only ask if missing, and it
    // never is — the profile always carries a level).
    @State private var activityLevel: ActivityLevel = .moderate
    @State private var showActivityEditor = false
    @State private var seeded = false
    /// Which goal the current pace draft was prepared for,
    /// so stepping back and forth keeps a custom pace.
    @State private var paceGoal: Goal?

    /// Patch 105: keyboard lift state for the custom-pace
    /// field, mirroring the old one-page picker.
    @State private var goalKeyboardHeight: CGFloat = 0
    @State private var isGoalKeyboardUp = false

    private var goalKeyboardLift: CGFloat {
        goalKeyboardHeight > 0.5 ? goalKeyboardHeight : 0
    }

    // MARK: Draft pace (unchanged rules from the old page)

    /// Preset paces per goal. Maintain has no pace at all.
    private var presetPaces: [Double] {
        switch goal {
        case .loseFat: return [0.5, 1.0, 1.5]
        case .leanBulk: return [0.25, 0.5, 0.75]
        case .maintain: return []
        }
    }

    /// The middle preset is the balanced pick (mockup A).
    private var recommendedPace: Double? {
        presetPaces.count == 3 ? presetPaces[1] : presetPaces.first
    }

    private func paceSubtitle(for preset: Double) -> String {
        let base: String
        switch (goal, preset) {
        case (.loseFat, 0.5): base = "Steady"
        case (.loseFat, 1.0): base = "Balanced"
        case (.loseFat, _): base = "Fast — harder to stick to"
        case (.leanBulk, 0.25): base = "Slowest gain, least fat"
        case (.leanBulk, 0.5): base = "Balanced"
        case (.leanBulk, _): base = "Faster gain, more fat"
        case (.maintain, _): base = ""
        }
        return preset == recommendedPace ? "\(base) · Recommended" : base
    }

    /// Patch 206 (F157): pace is typed/shown in the profile's
    /// weight unit; storage stays lbs/week.
    private var isMetricWeight: Bool { profile.unitsWeight == .kilograms }
    private var paceUnit: String { isMetricWeight ? "kg" : "lbs" }
    private func displayPace(_ lbsPerWeek: Double) -> Double {
        isMetricWeight ? lbsToKg(lbsPerWeek) : lbsPerWeek
    }
    private var paceValue: Double? { Double(pace) }
    private var paceLbsValue: Double? {
        paceValue.map { isMetricWeight ? kgToLbs($0) : $0 }
    }
    private var paceCap: Double { paceCeilingLbsPerWeek(for: goal) }
    private var paceOverCap: Bool { (paceLbsValue ?? 0) > paceCap }
    private var paceTooSmall: Bool {
        guard let paceLbsValue else { return false }
        return paceLbsValue > 0 && paceLbsValue < 0.1
    }
    private var paceInvalid: Bool {
        goal != .maintain && ((paceLbsValue ?? 0) <= 0 || paceOverCap || paceTooSmall)
    }

    /// Patch 393: the same activity descriptions/factors the
    /// removed Settings goal page showed.
    private func activityOptionSubtitle(for option: ActivityLevel) -> String {
        switch option {
        case .sedentary: return "Desk job, little or no exercise · ×1.20"
        case .light: return "Light exercise 1–3 days a week · ×1.375"
        case .moderate: return "Exercise 3–5 days a week · ×1.55"
        case .active: return "Hard exercise 6–7 days a week · ×1.725"
        case .veryActive: return "Twice-daily training or a physical job · ×1.90"
        }
    }

    // MARK: On-file evidence + suggestion

    /// The weight the target math may use (rolling median,
    /// 3+ weigh-in days in the last 7) — same source as the
    /// Progress root, never the setup weight.
    private var calculationWeight: Double? {
        Platon.tdeeWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date()
        )
    }

    /// Latest past DEXA carrying a body-fat reading. A
    /// future-dated scan is a booking, not evidence.
    private var latestDexa: DEXAResult? {
        dexaResults.first { result in
            result.date <= Date()
                && (result.bodyFatPct.map { $0.isFinite && (1...70).contains($0) } ?? false)
        }
    }

    private var bodyFatPct: Double? { latestDexa?.bodyFatPct }

    /// Sex-aware body-fat bands for the suggestion only.
    /// Lean: at/below 12% (male) / 20% (female) a further
    /// deficit mostly costs hunger, energy, and training
    /// quality. High: at/above 25% / 35% losing first
    /// usually beats bulking into it. Unknown sex makes no
    /// body-composition claim at all.
    private var isLean: Bool {
        guard let bodyFatPct else { return false }
        switch profile.sex {
        case .male: return bodyFatPct <= 12
        case .female: return bodyFatPct <= 20
        case nil: return false
        }
    }

    private var isHighBodyFat: Bool {
        guard let bodyFatPct else { return false }
        switch profile.sex {
        case .male: return bodyFatPct >= 25
        case .female: return bodyFatPct >= 35
        case nil: return false
        }
    }

    private var priorityGoal: Goal { priority ?? profile.goal }

    private enum GoalWarning {
        case leanLoseFat
        case highBuildMuscle
    }

    private var warning: GoalWarning? {
        if priorityGoal == .loseFat, isLean { return .leanLoseFat }
        if priorityGoal == .leanBulk, isHighBodyFat { return .highBuildMuscle }
        return nil
    }

    /// The goal the suggestion screen leads with. Without a
    /// warning it is the priority the user just picked —
    /// the app explains the fit, it does not overrule.
    private var suggestedGoal: Goal {
        switch warning {
        case .leanLoseFat: return .maintain
        case .highBuildMuscle: return .loseFat
        case nil: return priorityGoal
        }
    }

    private func goalDisplayName(_ value: Goal) -> String {
        switch value {
        case .loseFat: return "Lose fat"
        case .maintain: return "Maintain"
        case .leanBulk: return "Build muscle"
        }
    }

    private func goalSubtitle(_ value: Goal) -> String {
        let base: String
        switch value {
        case .leanBulk: base = "Eat a little more to gain slowly"
        case .loseFat: base = "Eat a little less to lose slowly"
        case .maintain: base = "Keep your weight about the same"
        }
        return value == profile.goal ? "\(base) · Current goal" : base
    }

    private var bodyFatText: String? {
        bodyFatPct.map { String(format: "%.1f%%", $0) }
    }

    private var suggestionTitle: String {
        switch warning {
        case .leanLoseFat: return "You're already lean"
        case .highBuildMuscle: return "Lose fat first"
        case nil:
            switch suggestedGoal {
            case .leanBulk: return "Building muscle looks right for you"
            case .loseFat: return "Losing fat looks right for you"
            case .maintain: return "Maintaining looks right for you"
            }
        }
    }

    private var suggestionWhy: String {
        switch warning {
        case .leanLoseFat:
            let base = "Your last DEXA showed \(bodyFatText ?? "low") body fat. You're already lean, so cutting more will likely mean more hunger, less energy, and harder workouts, with little visible change. Maintaining lets you keep training hard and hold onto the muscle you've built. You can still choose to lose fat."
            // Patch 462: maintaining after a cut reverses up
            // gradually; say so before the preview.
            if let transitionExplainer { return "\(base) \(transitionExplainer)" }
            return base
        case .highBuildMuscle:
            return "Your last DEXA showed \(bodyFatText ?? "high") body fat. Eating more now would likely add fat faster than muscle. Losing some fat first usually works better, then you can build from there. You can still choose to build now."
        case nil:
            switch suggestedGoal {
            case .leanBulk:
                if let bodyFatText {
                    return "At \(bodyFatText) body fat on your last DEXA, eating a little more should help you gain muscle without much fat. This takes months, not weeks. Next, you'll pick how fast to gain."
                }
                return "Eating a little more should help you gain muscle without much fat. This takes months, not weeks. Next, you'll pick how fast to gain."
            case .loseFat:
                if let bodyFatText {
                    return "At \(bodyFatText) body fat on your last DEXA, you have room to lose fat at a steady pace. Next, you'll pick how fast. Each week, the check-in adjusts your calories based on your weight trend."
                }
                return "Eating a little less lets you lose fat at a steady pace. Next, you'll pick how fast. Each week, the check-in adjusts your calories based on your weight trend."
            case .maintain:
                // Patch 462: name where they are coming from.
                if let transitionExplainer { return transitionExplainer }
                return "You eat about as many calories as you burn, so your weight stays about the same while you keep training. Each week, the check-in looks at your weight trend and tells you if your calories need to change."
            }
        }
    }

    // MARK: Targets preview (Platón's own engine, draft inputs)

    /// Draft TDEE: the same blended model the live tabs use
    /// (Mifflin-St Jeor × activity, raised by measured
    /// steps/cardio), priced with the DRAFT activity level
    /// so the preview never mutates the profile to compute.
    private var draftTDEE: Double? {
        // Patch 482: preview prices off the logged TDEE
        // when logs support it; changing the draft activity
        // picker cannot resurrect the formula number.
        if let logged = PlatonTargets.loggedTDEE(profile: profile) {
            return logged.tdee
        }
        guard let sex = profile.sex,
              let age = profile.effectiveAgeYears, (1...120).contains(age),
              let height = profile.heightInches, height.isFinite, (24...96).contains(height),
              let weight = calculationWeight, weight.isFinite, (50...600).contains(weight)
        else { return nil }
        let bmr = bmrMifflin(sex: sex, ageYears: age, heightInches: height, weightLbs: weight)
        let fetched = PlatonTargets.fetchedMeasuredInputs(profile: profile)
        let cardio = groupCardioCaloriesByDay(activities: activities.map {
            (date: $0.date, kind: $0.kind, calories: $0.calories)
        })
        let measured = measuredActivityCalories(
            cardioCaloriesByDay: cardio,
            stepsByDay: fetched?.steps ?? [:],
            weightLbs: weight,
            endDate: Date(),
            windowDays: 28,
            stepOverlapCaloriesByDay: fetched?.overlap
        )
        return blendedTDEE(bmr: bmr, pickerFactor: activityFactor(activityLevel), measured: measured).tdee
    }

    /// Recommended centre for the draft goal/pace — the
    /// same `calorieTargetCenter` the live recommendation
    /// uses, floor and pace ceiling included.
    private var draftCenter: Double? {
        guard let draftTDEE else { return nil }
        return Double(calorieTargetCenter(
            tdee: draftTDEE,
            goal: goal,
            paceLbsPerWeek: goal == .maintain ? 0 : (paceLbsValue ?? 0),
            weightLbs: calculationWeight,
            sex: profile.sex
        ))
    }

    private var draftMacros: (protein: Int, carbs: Int, fat: Int)? {
        guard let previewCenter, let weight = calculationWeight else { return nil }
        return recommendedMacroTargets(
            calorieCenter: cappedInt(previewCenter),
            weightLbs: weight,
            goal: goal
        )
    }

    private var currentCenter: Double? {
        PlatonTargets.calorieCenter(profile: profile, weightLbs: calculationWeight)
    }

    // MARK: Phase transition (Patch 462)
    //
    // Where the user is coming from: an established cut ending
    // in maintenance reverses up 100 Cal/week; an established
    // bulk ending in maintenance steps down 100 Cal/week. The
    // preview prices the FIRST step, not the full jump, and
    // Accept stores the plan so each weekly check-in proposes
    // the next step (trend-guarded in Logic).

    /// How long the current phase has run. Patch 462 stamps
    /// `goalChangedAt` on every accepted change, so from now
    /// on this is the phase's real age. Profiles predating the
    /// stamp fall back to app history (profile age / weigh-in
    /// span) — "been using the app for a while" is the best
    /// evidence those stores carry, and a gradual step is the
    /// low-harm read either way.
    private var originHistoryDays: Int {
        let calendar = Calendar(identifier: .gregorian)
        if let changedAt = profile.goalChangedAt {
            return max(0, calendar.dateComponents([.day], from: changedAt, to: Date()).day ?? 0)
        }
        let profileDays = max(0, calendar.dateComponents([.day], from: profile.createdAt, to: Date()).day ?? 0)
        var weighInDays = 0
        if let first = weighIns.first, let last = weighIns.last {
            weighInDays = max(0, calendar.dateComponents([.day], from: first.date, to: last.date).day ?? 0)
        }
        return max(profileDays, weighInDays)
    }

    /// Estimated maintenance centre from the draft inputs,
    /// independent of the draft goal — the destination the
    /// transition steps move toward.
    private var maintenanceCenter: Double? {
        guard let draftTDEE else { return nil }
        return Double(calorieTargetCenter(
            tdee: draftTDEE,
            goal: .maintain,
            paceLbsPerWeek: 0,
            weightLbs: calculationWeight,
            sex: profile.sex
        ))
    }

    /// Which phase this change is coming FROM. Normally the
    /// stored goal. Patch 462 legacy case: a user who already
    /// switched to Maintain before transitions existed (the
    /// reverse they are running by hand) has no stored origin,
    /// so re-accepting Maintain may infer it from the trend —
    /// 2+ lbs lost/gained against the trend 28 days ago, with
    /// the centre on the matching side of estimated
    /// maintenance. Inference only ever feeds the preview;
    /// nothing starts without Accept.
    private var transitionOriginGoal: Goal {
        guard profile.goal == .maintain else { return profile.goal }
        guard let currentCenter, let maintenanceCenter,
              let nowWeight = calculationWeight,
              let pastDate = Calendar(identifier: .gregorian)
                  .date(byAdding: .day, value: -28, to: Date()),
              let pastWeight = Platon.tdeeWeight(
                  weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
                  endDate: pastDate
              )
        else { return .maintain }
        if maintenanceCenter > currentCenter + 100, pastWeight - nowWeight >= 2 {
            return .loseFat
        }
        if maintenanceCenter < currentCenter - 100, nowWeight - pastWeight >= 2 {
            return .leanBulk
        }
        return .maintain
    }

    /// The transition this change would start, if any. Before
    /// the preview step the destination is the suggested goal
    /// (so the suggestion can explain the reverse); on the
    /// preview it is the chosen goal. An already-active
    /// transition never restarts here — re-accepting Maintain
    /// mid-reverse must not skip a weekly step.
    private var transitionPlan: GoalTransitionPlan? {
        guard profile.transitionOriginGoalRaw == nil else { return nil }
        return goalTransitionPlan(
            origin: transitionOriginGoal,
            destination: step == 3 ? goal : suggestedGoal,
            currentCentre: currentCenter,
            destinationCentre: maintenanceCenter,
            historyDays: originHistoryDays
        )
    }

    /// Centre the preview actually prices: the first
    /// transition step when a transition starts, else the
    /// draft centre as before.
    private var previewCenter: Double? {
        if let transitionPlan { return Double(transitionPlan.firstCentre) }
        return draftCenter
    }

    private var transitionExplainer: String? {
        guard let plan = transitionPlan else { return nil }
        let destination = rangeText(Double(plan.destinationCentre))
        // Patch 465: plain copy, and "1 weeks" never shows.
        let weeksText = plan.estimatedWeeks == 1
            ? "1 week" : "\(plan.estimatedWeeks) weeks"
        switch plan.origin {
        case .loseFat:
            return "You're coming out of a cut, so we'll bring your calories back up slowly: +100 Cal this week, then +100 more at each weekly check-in until you reach about \(destination). That's about \(weeksText). If your weight is already going up, the check-in will keep your calories where they are that week."
        case .leanBulk:
            return "You're coming out of a bulk, so we'll bring your calories back down slowly: -100 Cal this week, then -100 more at each weekly check-in until you reach about \(destination). That's about \(weeksText). If your weight is already going down, the check-in will keep your calories where they are that week."
        case .maintain:
            return nil
        }
    }

    private func rangeText(_ center: Double) -> String {
        "\(cappedInt(center - 50).formatted())–\(cappedInt(center + 50).formatted()) Cal"
    }

    private var customTarget: Double? {
        guard let custom = profile.customCalorieCenter, custom.isFinite,
              (800...8000).contains(custom) else { return nil }
        return custom
    }

    // MARK: Flow actions

    private func chooseGoal(_ chosen: Goal) {
        goal = chosen
        if chosen == .maintain {
            pace = ""
            step = 3
        } else {
            preparePace(for: chosen)
            step = 2
        }
    }

    /// Same goal as stored keeps its pace; a new goal starts
    /// at the balanced preset instead of inheriting a pace
    /// priced for the other direction.
    private func preparePace(for chosen: Goal) {
        if paceGoal == chosen, let paceLbsValue,
           paceLbsValue >= 0.1,
           paceLbsValue <= paceCeilingLbsPerWeek(for: chosen) {
            return
        }
        paceGoal = chosen
        if chosen == profile.goal,
           profile.paceLbsPerWeek >= 0.1,
           profile.paceLbsPerWeek <= paceCeilingLbsPerWeek(for: chosen) {
            pace = String(displayPace(profile.paceLbsPerWeek))
        } else if let recommended = recommendedPace {
            pace = String(displayPace(recommended))
        }
    }

    private func acceptGoal() {
        // Patch 374: goal/pace changes preserve a custom /
        // check-in target (disclosed on the preview step);
        // deleting it here silently jumped the target.
        // Patch 462 exception, disclosed on the preview: a
        // phase transition replaces the centre with its first
        // 100-Cal step and stores the plan for check-ins.
        let origin = profile.goal
        let plan = transitionPlan
        profile.goal = goal
        profile.activityLevel = activityLevel
        if goal == .maintain {
            profile.paceLbsPerWeek = 0
        } else if let paceLbsValue, paceLbsValue > 0, !paceOverCap, !paceTooSmall {
            profile.paceLbsPerWeek = paceLbsValue
        }
        if goal != origin {
            // Patch 462: stamp the phase start so the next
            // change knows how long this phase ran, and cancel
            // any transition the old phase was carrying.
            profile.goalChangedAt = Date()
            profile.transitionOriginGoalRaw = nil
            profile.transitionStartedAt = nil
            profile.transitionDestinationCentre = nil
        }
        if let plan {
            // Patch 513: the plan is stored even when no
            // calculation weight exists to price the first
            // step's macros (logged TDEE can qualify while
            // the 3-day trend gate does not). Before, Accept
            // changed the goal and cleared the old
            // transition but stored no plan — the promised
            // ±100/week reverse silently never started.
            // Centre + macros write only with a weight; the
            // weekly check-in proposes the first step from
            // the stored plan either way.
            if let weight = calculationWeight {
                let macros = recommendedMacroTargets(
                    calorieCenter: plan.firstCentre,
                    weightLbs: weight,
                    goal: .maintain
                )
                profile.customCalorieCenter = Double(plan.firstCentre)
                profile.customProteinTop = Double(macros.protein)
                profile.customCarbsTop = Double(macros.carbs)
                profile.customFatTop = Double(macros.fat)
                // Patch 644: provenance — app-derived split,
                // current macro rule.
                profile.customTargetsSourceRaw = CustomTargetsSource.goalTransition.rawValue
                profile.customMacroEngineVersion = customMacroEngineVersionCurrent
                profile.customTargetsRefreshDismissedKey = nil
            }
            profile.transitionOriginGoalRaw = plan.origin.rawValue
            profile.transitionStartedAt = Date()
            profile.transitionDestinationCentre = Double(plan.destinationCentre)
        }
        // Patch 295: stay on the page when the save fails
        // (draft intact, alert visible).
        guard modelContext.platonSaveChecked() else { return }
        dismiss()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            progressSegments
            switch step {
            case 0: priorityStep
            case 1: suggestionStep
            case 2: paceStep
            default: targetsStep
            }
        }
        .platonPushedPage()
        .background(KeyboardOverlapReader(overlap: $goalKeyboardHeight, isKeyboardUp: $isGoalKeyboardUp))
        .overlay(alignment: .bottom) {
            if isGoalKeyboardUp, step == 2 {
                HStack(alignment: .bottom, spacing: PlatonLayout.space10) {
                    paceNextButton
                        .disabled(paceInvalid)
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(goalKeyboardLift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
            }
        }
        .onAppear {
            guard !seeded else { return }
            seeded = true
            priority = profile.goal
            goal = profile.goal
            activityLevel = profile.activityLevel
            paceGoal = profile.goal
            pace = profile.paceLbsPerWeek == 0 ? "" : String(displayPace(profile.paceLbsPerWeek))
        }
    }

    /// Four segments, filled up to the current step. The
    /// maintain path fills the pace segment as it skips it,
    /// so the bar never reads as unfinished.
    private var progressSegments: some View {
        HStack(spacing: PlatonLayout.space6) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(index <= step ? PlatonColor.accent : PlatonColor.surface3)
                    .frame(height: 4)
            }
        }
        .accessibilityHidden(true)
    }

    private func stepHeading(_ title: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space4) {
            Text(title)
                .platonFont(PlatonType.title, weight: .bold)
                .tracking(PlatonType.trackingPageTitle)
            if let subtitle {
                Text(subtitle)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
        }
        .padding(.top, PlatonLayout.space6)
    }

    private func backButton(to target: Int) -> some View {
        Button {
            step = target
        } label: {
            Text("Back")
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.accent)
                .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget)
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    // MARK: Step 1 — what matters most

    private var priorityStep: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            stepHeading("What matters most right now?")
            onFileCard
            ForEach([Goal.leanBulk, Goal.loseFat, Goal.maintain], id: \.self) { option in
                PlatonOptionRow(
                    label: goalDisplayName(option),
                    subtitle: goalSubtitle(option),
                    isSelected: priorityGoal == option,
                    action: { priority = option },
                    selectedFill: PlatonColor.linkSoft2,
                    selectedBorderColor: PlatonColor.accent,
                    checkmarkColor: PlatonColor.voltInk
                )
            }
            Button("Next") { step = 1 }
                .platonPrimary()
                .padding(.top, PlatonLayout.space6)
        }
    }

    /// What the app already knows, so body fat is never
    /// re-asked (mockup A). No scan on file says so plainly
    /// instead of inventing a number.
    private var onFileCard: some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.linkSoft2, verticalPadding: 12, horizontalPadding: 14) {
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                if let latestDexa, let bodyFatText {
                    Text("Last DEXA: \(bodyFatText) body fat")
                        .platonFont(PlatonType.body, weight: .bold)
                        .foregroundStyle(PlatonColor.accent)
                    Text("Scanned \(latestDexa.date.formatted(.dateTime.month(.abbreviated).day().year()))\(trendSuffix)")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                } else {
                    Text("No DEXA on file")
                        .platonFont(PlatonType.body, weight: .bold)
                        .foregroundStyle(PlatonColor.accent)
                    Text("We'll go by your choice\(trendSuffix.isEmpty ? "" : " and your weight trend"). We won't guess your body fat.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
        }
    }

    private var trendSuffix: String {
        guard let calculationWeight else { return "" }
        let shown = displayWeight(calculationWeight, isMetric: isMetricWeight)
        return " · trend \(String(format: "%.1f", shown)) \(paceUnit)"
    }

    // MARK: Step 2 — suggestion / warning

    private var suggestionStep: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            HStack(spacing: PlatonLayout.space10) {
                if let uiImage = UIImage(named: "philosopher") {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(Circle())
                }
                Text(warning == nil ? "Our suggestion" : "Worth knowing first")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
            }
            .padding(.top, PlatonLayout.space6)
            stepHeading(suggestionTitle)
            Text(suggestionWhy)
                .platonFont(PlatonType.body, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            Button(suggestionPrimaryLabel) { chooseGoal(suggestedGoal) }
                .platonPrimary()
                .padding(.top, PlatonLayout.space6)
            if warning != nil {
                Button("\(goalDisplayName(priorityGoal)) anyway") { chooseGoal(priorityGoal) }
                    .platonSecondary()
            }
            Button {
                step = 0
            } label: {
                Text("Choose another goal")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget)
            }
            .buttonStyle(PlatonPressOpacityStyle())
        }
    }

    private var suggestionPrimaryLabel: String {
        switch warning {
        case .leanLoseFat: return "Maintain instead"
        case .highBuildMuscle: return "Lose fat first"
        case nil:
            switch suggestedGoal {
            case .leanBulk: return "Yes, build muscle"
            case .loseFat: return "Yes, lose fat"
            case .maintain: return "Yes, maintain"
            }
        }
    }

    // MARK: Step 3 — pace

    private var paceStep: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            stepHeading(
                "Choose your pace",
                subtitle: goal == .leanBulk
                    ? "How fast do you want the scale to go up? Slower usually means less fat gain."
                    : "How fast do you want the scale to go down? Slower is usually easier to stick to."
            )
            ForEach(presetPaces, id: \.self) { preset in
                PlatonOptionRow(
                    label: "\(displayPace(preset).cleanNumber) \(paceUnit)/week",
                    subtitle: paceSubtitle(for: preset),
                    isSelected: paceLbsValue == preset,
                    action: { pace = String(displayPace(preset)) },
                    selectedFill: PlatonColor.linkSoft2,
                    selectedBorderColor: PlatonColor.accent,
                    checkmarkColor: PlatonColor.voltInk
                )
            }
            HStack(spacing: PlatonLayout.gap) {
                Text("Custom pace")
                    .platonFont(PlatonType.body, weight: .semibold)
                Spacer()
                PlatonPInput(placeholder: "0.5", text: $pace, width: 84, accessibilityName: "Weekly pace in pounds")
                PlatonUnitPill(text: "\(paceUnit)/wk")
            }
            .padding(.top, PlatonLayout.space6)
            if paceOverCap {
                // Patch 206 (W4-24): over-cap pace is REJECTED
                // (Next disables), never silently clamped.
                Text("Pace can't be over \(displayPace(paceCap).cleanNumber) \(paceUnit) per week for this goal — lower it to continue.")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.danger)
            } else if paceTooSmall {
                Text("Pace needs to be at least \(displayPace(0.1).cleanNumber) \(paceUnit) per week.")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.danger)
            } else if paceInvalid {
                Text("Enter a pace between \(displayPace(0.1).cleanNumber) and \(displayPace(paceCap).cleanNumber) \(paceUnit) per week, or pick one above.")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.danger)
            }
            paceNextButton
                .disabled(paceInvalid || isGoalKeyboardUp)
                .opacity(isGoalKeyboardUp ? 0 : 1)
                .accessibilityHidden(isGoalKeyboardUp)
                .padding(.top, PlatonLayout.space6)
            backButton(to: 1)
        }
    }

    private var paceNextButton: some View {
        // Disabled state applied per copy (in-flow also
        // hides while the keyboard is up) — one combined
        // `.disabled` per copy, never two stacked.
        Button("Next") { step = 3 }
            .platonPrimary()
    }

    // MARK: Step 4 — new targets preview

    private var targetsStep: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            stepHeading(
                "Your new targets",
                subtitle: "Nothing changes until you accept."
            )
            targetsCard
            activityRow
            if showActivityEditor {
                ForEach(ActivityLevel.allCases, id: \.self) { option in
                    PlatonOptionRow(
                        label: option.label,
                        subtitle: activityOptionSubtitle(for: option),
                        isSelected: activityLevel == option,
                        action: { activityLevel = option },
                        selectedFill: PlatonColor.linkSoft2,
                        selectedBorderColor: PlatonColor.accent,
                        checkmarkColor: PlatonColor.voltInk,
                        checkmarkSize: 15
                    )
                }
                Text("Pick what a normal week looks like, workouts included. This gives us a starting estimate of how many calories you burn. Your logged steps and cardio can raise it, and the weekly check-in adjusts it based on your weight trend.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            if let transitionExplainer {
                // Patch 462: the transition is the headline of
                // this preview — first step now, weekly steps
                // after, trend-guarded.
                Text(transitionExplainer)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
            }
            if transitionPlan != nil, calculationWeight == nil {
                // Patch 513: name the missing input — the
                // first step cannot be priced yet, so
                // accepting saves the plan and the step is
                // suggested at the weekly check-in instead
                // of moving the target today.
                Text("We need weigh-ins on at least 3 days in the last week to price the first step. Accepting saves the plan, and your first step will be suggested at the weekly check-in once we can price it — your target does not move today.")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.amber)
            }
            if let customTarget {
                // Patch 393 disclosure, kept verbatim in
                // meaning: the custom target survives — except
                // a Patch 462 transition, which replaces it
                // with the first step (said plainly here).
                Text(transitionPlan == nil
                    ? "You have a custom target of \(cappedInt(customTarget).formatted()) Cal. Accepting updates our recommendation, but your custom target stays until you change it in Nutrition targets or accept a check-in change."
                    : "You have a custom target of \(cappedInt(customTarget).formatted()) Cal. Accepting starts from there — your target moves to the first step above, then changes by 100 Cal at each weekly check-in.")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.amber)
            }
            Text(transitionPlan == nil
                ? "Your workouts don't change. From here, the weekly check-in follows your new goal."
                : "Your workouts don't change. At each weekly check-in, we'll suggest the next 100-Cal step. Nothing changes unless you accept.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            Button("Accept new goal") { acceptGoal() }
                .platonPrimary()
                .padding(.top, PlatonLayout.space6)
            backButton(to: goal == .maintain ? 1 : 2)
        }
    }

    private var targetsCard: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: PlatonLayout.space10) {
                previewRow(
                    label: "Goal",
                    value: goal == .maintain
                        ? goalDisplayName(goal)
                        : "\(goalDisplayName(goal)) · \(displayPace(paceLbsValue ?? 0).cleanNumber) \(paceUnit)/week"
                )
                if let previewCenter {
                    previewRow(
                        label: "Calories",
                        value: currentCenter.map { "\(rangeText($0)) → \(rangeText(previewCenter))\(customTarget == nil || transitionPlan != nil ? "" : " (recommended)")" }
                            ?? rangeText(previewCenter)
                    )
                    if let plan = transitionPlan {
                        previewRow(
                            label: "Transition",
                            value: plan.origin == .loseFat
                                ? "Reverse · +100 Cal/week"
                                : "Step down · -100 Cal/week"
                        )
                        previewRow(
                            label: "Toward",
                            value: "\(rangeText(Double(plan.destinationCentre))) · ~\(plan.estimatedWeeks) weeks"
                        )
                    }
                    if let draftMacros {
                        previewRow(label: "Protein", value: "\(draftMacros.protein)g")
                        previewRow(label: "Carbs · Fat", value: "\(draftMacros.carbs)g · \(draftMacros.fat)g")
                    }
                } else {
                    Text("We need a few more weigh-ins to preview your targets — at least 3 days in the last week — plus your basic profile info. You can still accept the goal now. Your targets will show up once we have enough weigh-ins.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
        }
    }

    private func previewRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.gap) {
            Text(label.uppercased())
                .platonFont(PlatonType.caption, weight: .bold)
                .foregroundStyle(PlatonColor.muted)
                .frame(width: 84, alignment: .leading)
            Text(value)
                .platonFont(PlatonType.body, weight: .bold)
                .monospacedDigit()
            Spacer()
        }
    }

    private var activityRow: some View {
        HStack(spacing: PlatonLayout.gap) {
            VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                Text("Activity level")
                    .platonFont(PlatonType.body, weight: .semibold)
                Text(activityLevel.label)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            Spacer()
            Button {
                // Patch 569 (#12): shared disclosure — the
                // editor cut in and out in silence.
                PlatonDisclosure.toggle { showActivityEditor.toggle() }
            } label: {
                Text(showActivityEditor ? "Done" : "Change")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(minWidth: PlatonLayout.hitTarget, minHeight: PlatonLayout.hitTarget)
            }
            .buttonStyle(PlatonPressOpacityStyle())
        }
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
    /// Patch 262: trend-chart scrub selection.
    @State private var selectedTrendDate: Date?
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
        // Patch 206 (W4-23): duplicate same-day entries (import)
        // are summed, not shadowed — the first match used to hide
        // every later row from display and editing alike.
        let matches = stepEntries.filter { $0.date.isSameDay(as: day) }
        guard !matches.isEmpty else { return nil }
        return matches.map(\.steps).max() ?? 0 // Patch 331: max, not sum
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
        // Patch 261: shared static formatter (see groupedInteger).
        groupedInteger(Double(value))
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

    /// Patch 735: plain takeaway — average over logged days
    /// only, goal days in words, drag hint.
    private var stepsTakeaway: String {
        let logged = trendDays.compactMap { steps(for: $0) }
        guard !logged.isEmpty else { return "Drag to see any day." }
        let avg = Int((Double(logged.reduce(0, +)) / Double(logged.count)).rounded())
        let goalCount = logged.filter { $0 >= goal }.count
        return "Averaged \(grouped(avg)) steps on logged days · goal reached on \(goalCount) of \(logged.count) logged day\(logged.count == 1 ? "" : "s"). Drag to see any day."
    }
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
        // Patch 569 (Apple handling #6): the step-goal day
        // pager pages by swipe, not chevrons only — the
        // whole page tracks on the shared gesture, resisting
        // toward tomorrow (the right chevron's cap). A scrub
        // starting on the trend chart still belongs to the
        // chart (it stands the pager down).
        .platonDaySwipe(
            canMove: { direction in direction < 0 || dayOffset < 0 },
            onMove: { stepDay(by: $0) }
        )
        .platonPushedPage()
        .sheet(isPresented: $showCountSheet) {
            StepCountEditSheet(
                day: selectedDay,
                existing: stepEntries.first { $0.date.isSameDay(as: selectedDay) },
                duplicates: stepEntries.filter { $0.date.isSameDay(as: selectedDay) }
            )
                // Patch 733: sheet over the tab pill.
                .platonPresentedBottomClearanceReset()
                .presentationDetents([.medium, .large]) // Patch 567 (#8): can grow to full height; opens at medium as before
                .presentationDragIndicator(.visible)
        }
        .platonInstantTransition(value: showCountSheet) // Patch 324
        .sheet(isPresented: $showGoalSheet) {
            if let profile {
                StepGoalEditSheet(profile: profile)
                    // Patch 733: sheet over the tab pill.
                    .platonPresentedBottomClearanceReset()
                    .presentationDetents([.medium, .large]) // Patch 567 (#8): can grow to full height; opens at medium as before
                    .presentationDragIndicator(.visible)
            }
        }
        .platonInstantTransition(value: showGoalSheet) // Patch 324
    }

    private var dayPager: some View {
        HStack {
            Button { stepDay(by: -1) } label: {
                Image(systemName: "chevron.left")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Previous day")
            Spacer()
            Text(dayLabel)
                .platonEyebrow()
            Spacer()
            Button { stepDay(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Next day")
            .disabled(dayOffset >= 0)
        }
    }

    /// Patch 569 (#6): one day step for chevron and swipe
    /// alike, capped at today; one tick when the day
    /// actually changes.
    private func stepDay(by direction: Int) {
        let next = min(0, dayOffset + direction)
        guard next != dayOffset else { return }
        PlatonHaptics.selection()
        dayOffset = next
    }

    private var heroSection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space10) {
            HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space6) {
                Text(selectedSteps.map { grouped($0) } ?? "—")
                    .platonFont(PlatonType.hero, weight: .bold)
                    .tracking(PlatonType.trackingHero)
                    .monospacedDigit()
                    .platonRollingNumber(value: Double(selectedSteps ?? 0))
                Text("steps")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                Button { showCountSheet = true } label: {
                    Image(systemName: "pencil")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Edit steps")
                Spacer()
                Text(selectedPercentText)
                    .platonFont(PlatonType.title, weight: .bold)
                    .foregroundStyle(PlatonColor.accent)
                    .monospacedDigit()
                    .platonRollingNumber(value: Double(selectedSteps ?? 0))
            }
            PlatonBar(value: Double(selectedSteps ?? 0), topOfRange: Double(goal), fillColor: PlatonColor.accent, height: 8)
            Text(goalLineText)
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
        }
    }

    private var goalCard: some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            HStack(spacing: PlatonLayout.gap) {
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text("Daily goal")
                        .platonFont(PlatonType.body, weight: .bold)
                    Text("Applies to today and going forward")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                Text(grouped(goal))
                    .platonFont(PlatonType.body, weight: .semibold)
                    .monospacedDigit()
                if profile != nil {
                    Button { showGoalSheet = true } label: {
                        Image(systemName: "pencil")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Edit daily step goal")
                }
            }
        }
    }

    private var trendSection: some View {
        // Patch 262: snapshot once; weekday-initial X labels,
        // shared Y axis, goal value annotated on the rule,
        // scrub callout with the exact count (was: both axes
        // hidden, first-date/"Today" labels only, no scrub).
        let values = trendValues
        let days = trendDays
        let maxSteps = max(Double(goal), Double(values.map(\.steps).max() ?? 0), 1) * 1.08
        let scrubIndex: Int? = selectedTrendDate.flatMap { date in
            days.indices.min(by: {
                abs(days[$0].timeIntervalSince(date)) < abs(days[$1].timeIntervalSince(date))
            })
        }
        return VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            Text("STEP TREND")
                .platonEyebrow()
            // Patch 735: title says unit + range; the goal
            // line is already labelled on its rule, and a
            // plain takeaway sits under the chart.
            Text("Steps · last 14 days")
                .platonFont(PlatonType.title3, weight: .bold)
            if trendHasEntries {
                ZStack(alignment: (scrubIndex ?? 0) < 7 ? .topTrailing : .topLeading) {
                    Chart {
                        ForEach(Array(values.enumerated()), id: \.offset) { index, day in
                            BarMark(
                                x: .value("Day", day.date, unit: .day),
                                y: .value("Steps", Double(day.steps)),
                                width: .ratio(0.55)
                            )
                            .cornerRadius(PlatonLayout.radius4)
                            .foregroundStyle(
                                day.steps >= goal ? PlatonColor.volt : PlatonColor.accent
                            )
                            .opacity(scrubIndex == nil || scrubIndex == index ? 1 : 0.45)
                        }
                        RuleMark(y: .value("Goal", Double(goal)))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                            .foregroundStyle(PlatonColor.accent.opacity(0.7))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("Goal \(grouped(goal))")
                                    .platonFont(PlatonType.footnote, weight: .semibold)
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        if let scrubIndex {
                            RuleMark(x: .value("Selected day", days[scrubIndex]))
                                .foregroundStyle(PlatonColor.muted)
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [6, 4]))
                        }
                    }
                    .chartYScale(domain: 0...maxSteps)
                    .platonChartYAxis(format: { groupedInteger($0) })
                    .platonChartWeekdayAxis()
                    // Patch 532: shared Stocks-style scrub
                    // (release snaps back, tick per day).
                    .platonChartScrub(
                        selection: $selectedTrendDate,
                        tick: scrubIndex.map { days[$0] }
                    )
                    .platonChartAccessibility(
                        title: "Step trend, last 14 days",
                        summary: "Daily goal \(grouped(goal)) steps. Latest day \(grouped(values.last?.steps ?? 0)) steps.",
                        yAxisTitle: "Steps",
                        series: [PlatonChartDescriptor.Series(
                            name: "Steps",
                            points: values.map {
                                (label: $0.date.formatted(.dateTime.month(.abbreviated).day()),
                                 value: Double($0.steps))
                            })])
                    .frame(height: 180)

                    if let scrubIndex {
                        let day = values[scrubIndex]
                        PlatonChartCallout(
                            title: day.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()),
                            detail: day.steps >= goal
                                ? "Goal reached"
                                : "\(grouped(max(0, goal - day.steps))) steps to goal",
                            rows: [
                                PlatonChartCalloutRow(
                                    color: day.steps >= goal ? PlatonColor.volt : PlatonColor.accent,
                                    label: "Steps",
                                    value: grouped(day.steps)
                                )
                            ]
                        )
                    }
                }
                Text(stepsTakeaway)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
            } else {
                // Patch 566 (#16): the shared empty state,
                // not a hand-rolled line.
                PlatonEmptyState(message: "No steps logged in the last 14 days.", compact: true, showsIcon: false)
            }
        }
    }

    private var statCards: some View {
        HStack(spacing: PlatonLayout.gap) {
            statTile(
                // Patch 206 (W4-23): the average is per logged day,
                // and goal days are judged at TODAY's goal — both
                // now say so instead of implying otherwise.
                label: "Average (per logged day)",
                value: average(over: trendDays).map { grouped(Int($0.rounded())) } ?? "—",
                unit: "steps",
                delta: averageDelta
            )
            statTile(
                label: "Goal achieved (at today's goal)",
                value: "\(goalDays(over: trendDays))",
                unit: goalDays(over: trendDays) == 1 ? "day" : "days",
                delta: goalDelta
            )
        }
    }

    private func statTile(label: String, value: String, unit: String, delta: (down: Bool, magnitude: Int)?) -> some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                Text(label)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(2, reservesSpace: true)
                HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space6) {
                    Text(value)
                        .platonFont(PlatonType.title2, weight: .bold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(unit)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if let delta {
                        Spacer()
                        HStack(spacing: PlatonLayout.space2) {
                            Image(systemName: delta.down ? "arrow.down" : "arrow.up")
                            // Patch 735: arrow plus word.
                            Text("\(delta.down ? "down" : "up") \(grouped(delta.magnitude))")
                        }
                        .platonFont(PlatonType.sub, weight: .semibold)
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
    /// Patch 206 (F147): typed binding property, not an inline
    /// `Binding(get:set:)` at the call site.
    private func healthSyncBinding(profile: Profile) -> Binding<Bool> {
        Binding(
            get: { profile.healthSyncEnabled },
            set: {
                profile.healthSyncEnabled = $0
                // Patch 295: a failed save rolls the flag
                // back — don't request authorization or
                // show a status note for a change that
                // didn't stick.
                guard modelContext.platonSaveChecked() else { return }
                if $0 {
                    Task {
                        healthStatus = await HealthKitService().requestAuthorization()
                        showHealthNote = true
                    }
                } else {
                    showHealthNote = false
                }
            }
        )
    }

    private func syncSection(profile: Profile) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            Toggle(isOn: healthSyncBinding(profile: profile)) {
                HStack(spacing: PlatonLayout.space12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                            .fill(PlatonColor.surfaceSecondary)
                            .frame(width: PlatonLayout.tileLarge, height: PlatonLayout.tileLarge)
                        Image(systemName: "heart.fill")
                            .platonFont(PlatonType.title2)
                            .foregroundStyle(PlatonColor.danger)
                    }
                    VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                        Text("Sync with Apple Health")
                            .platonFont(PlatonType.body, weight: .bold)
                        Text("Auto-import your daily step count")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    // Patch 375: shared switch has no Spacer;
                    // without this it jammed against the text.
                    Spacer()
                }
            }
            .platonMesoSwitch()
            // Patch 275: honest while dormant (matches Settings).
            .disabled(HealthKitService.dormantReason != nil)
            if let dormant = HealthKitService.dormantReason {
                Text(dormant)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            if showHealthNote {
                switch healthStatus {
                case .notConnected:
                    Text("Not connected.")
                        .platonFont(PlatonType.body)
                case .unavailable(let reason):
                    Text(reason)
                        .platonFont(PlatonType.body)
                case .connected:
                    Text("Connected.")
                        .platonFont(PlatonType.body)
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
    /// Other same-day rows (import duplicates), folded in on save.
    var duplicates: [StepEntry] = []

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @FocusState private var fieldFocused: Bool
    /// Patch 295 (save-failure class): local alert — the
    /// MainTabView alert sits behind this sheet.
    @State private var showSaveFailed = false

    /// Parsed value within the 0–200,000 guard, nil otherwise.
    private var parsedValue: Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), (0...200000).contains(value) else { return nil }
        return value
    }

    var body: some View {
        // Patch 295: buttons ride a bottom safe-area inset
        // so the number pad (focused on open) never covers
        // Save / Remove / Cancel; the field scrolls above.
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Steps for \(day.formatted(.dateTime.month(.abbreviated).day().year()))")
                    .platonFont(PlatonType.title3, weight: .bold)
                PlatonTextInput(placeholder: "Steps", text: $text, keyboardType: .numberPad)
                    .focused($fieldFocused)
                if parsedValue == nil {
                    // Patch 295: say why Save is disabled.
                    Text("Enter a whole number of steps, from 0 to 200,000.")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                }
            }
            .padding(.horizontal, PlatonLayout.margin)
            // Patch 538: left-aligned sheet title clears
            // the sheet corner (was 12 on top).
            .padding(.top, PlatonLayout.sheetHeaderTop)
            .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 731: bare sheet (no PlatonSheet) — swipe
        // the number pad down interactively, Apple way.
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: PlatonLayout.gapRow) {
                Button("Save") {
                    guard let parsedValue else { return }
                    if let existing {
                        existing.steps = parsedValue
                    } else {
                        modelContext.insert(StepEntry(date: day, steps: parsedValue))
                    }
                    // Patch 206 (W4-23): saving the day's total folds
                    // duplicate same-day rows into the kept row, so
                    // the summed display and the stored rows agree.
                    // (User-initiated save only; nothing is merged
                    // silently on read.)
                    if let existing {
                        for duplicate in duplicates where duplicate !== existing {
                            modelContext.delete(duplicate)
                        }
                    }
                    guard modelContext.platonSave() else {
                        showSaveFailed = true
                        return
                    }
                    dismiss()
                }
                .platonPrimary()
                .disabled(parsedValue == nil)
                if existing != nil || !duplicates.isEmpty {
                    Button("Remove entry", role: .destructive) {
                        // Patch 295 (P1): remove EVERY same-day
                        // row — deleting only `existing` left
                        // duplicate rows behind, so the day
                        // still showed steps after removal.
                        for row in duplicates { modelContext.delete(row) }
                        if let existing, !duplicates.contains(where: { $0 === existing }) {
                            modelContext.delete(existing)
                        }
                        guard modelContext.platonSave() else {
                            showSaveFailed = true
                            return
                        }
                        dismiss()
                    }
                    .tint(PlatonColor.danger) // Patch 728: icon/ink red, not global volt
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                Button("Cancel") { dismiss() }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.vertical, PlatonLayout.gapRow)
            .background(PlatonColor.sheetBg)
        }
        // Patch 565: non-modal banner inside the sheet.
        .overlay(alignment: .top) {
            if showSaveFailed {
                PlatonFeedbackBanner(
                    message: "Couldn't save — your change was undone. Please try again."
                ) { showSaveFailed = false }
                .padding(.top, PlatonLayout.gap)
            }
        }
        .onAppear {
            text = duplicates.isEmpty
                ? (existing.map { "\($0.steps)" } ?? "")
                : "\(duplicates.map(\.steps).max() ?? 0)" // Patch 331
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
    /// Patch 295 (save-failure class): local alert — the
    /// MainTabView alert sits behind this sheet.
    @State private var showSaveFailed = false

    private var parsedValue: Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), (1000...50000).contains(value) else { return nil }
        return value
    }

    var body: some View {
        // Patch 295: bottom safe-area inset buttons, like
        // the step-count sheet — keyboard never covers them.
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Daily step goal")
                    .platonFont(PlatonType.title3, weight: .bold)
                Text("Applies to today and going forward")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                PlatonTextInput(placeholder: "Steps per day", text: $text, keyboardType: .numberPad)
                    .focused($fieldFocused)
                if parsedValue == nil {
                    Text("Enter a goal from 1,000 to 50,000 steps per day.")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                }
            }
            .padding(.horizontal, PlatonLayout.margin)
            // Patch 538: left-aligned sheet title clears
            // the sheet corner (was 12 on top).
            .padding(.top, PlatonLayout.sheetHeaderTop)
            .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 731: bare sheet (no PlatonSheet) — swipe
        // the number pad down interactively, Apple way.
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: PlatonLayout.gapRow) {
                Button("Save") {
                    guard let parsedValue else { return }
                    profile.dailyStepGoal = parsedValue
                    guard modelContext.platonSave() else {
                        showSaveFailed = true
                        return
                    }
                    dismiss()
                }
                .platonPrimary()
                .disabled(parsedValue == nil)
                Button("Cancel") { dismiss() }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.vertical, PlatonLayout.gapRow)
            .background(PlatonColor.sheetBg)
        }
        // Patch 565: non-modal banner inside the sheet.
        .overlay(alignment: .top) {
            if showSaveFailed {
                PlatonFeedbackBanner(
                    message: "Couldn't save — your change was undone. Please try again."
                ) { showSaveFailed = false }
                .padding(.top, PlatonLayout.gap)
            }
        }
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

    private let allMicros = ["Fiber", "Sodium", "Sugar", "Calcium", "Iron", "Potassium", "Vitamin C", "Vitamin D", "Cholesterol", "Magnesium", "Zinc", "Vitamin B12"]

    /// Patch 206 (F147): typed binding factory, not an inline
    /// `Binding(get:set:)` at the call site.
    private func microBinding(_ micro: String) -> Binding<Bool> {
        Binding(
            get: { selected.contains(micro) },
            set: { isOn in
                if isOn {
                    if selected.contains(micro) {
                        capMessageShown = false
                    } else if selected.count < 4 {
                        selected.insert(micro)
                        capMessageShown = false
                    } else {
                        // A 5th toggle-on is refused with
                        // feedback, never silently ignored.
                        capMessageShown = true
                    }
                } else {
                    selected.remove(micro)
                    capMessageShown = false
                }
            }
        )
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UM-31)
        // (ScrollView + margin + 96pt clearance over the glass field).
        // No Done toolbar item (UM-22): pushed page whose
        // toggles save on change; back chevron is the exit.
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Pick up to 4")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                    if capMessageShown {
                        Text("Pick up to 4 — turn one off first.")
                            .platonFont(PlatonType.sub, weight: .semibold)
                    }
                    Text("Values show only what was listed for logged foods. A nutrient no logged food listed reads 'not listed'.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                    ForEach(allMicros, id: \.self) { micro in
                        // Patch 375: label + Spacer so every
                        // switch lands in one trailing column
                        // instead of jamming after its name.
                        Toggle(isOn: microBinding(micro)) {
                            HStack {
                                Text(micro)
                                    .platonFont(PlatonType.body, weight: .semibold)
                                Spacer()
                            }
                        }
                        .platonMesoSwitch()
                    }
                }
            .platonPushedPage()
    }
}

private struct CheckInPage: View {
    var profile: Profile?
    /// Raw weigh-ins (Patch 255.1): trailing 7-day windows
    /// ending today, same engine as the flow.
    var weighIns: [(date: Date, weightLbs: Double)] = []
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

    /// Patch 255.1: trailing 7-day windows ending today,
    /// same evaluation as the check-in flow (calendar weeks
    /// starved early-week check-ins).
    private var windows: (current: CheckInWindow, prior: CheckInWindow) {
        checkInTrailingWindows(weighIns: weighIns, endingOn: Date())
    }

    private var evaluation: CheckInEvaluation {
        evaluateTrailingCheckIn(current: windows.current, prior: windows.prior, targetRateLbsPerWeek: targetRate)
    }

    private var hasGapWeek: Bool { evaluation.block == .gapWeek }
    private var isStale: Bool { evaluation.block == .stale }
    private var isPartial: Bool {
        if case .latestPartial = evaluation.block { return true }
        if case .priorPartial = evaluation.block { return true }
        return false
    }
    private var partialDays: Int {
        switch evaluation.block {
        case .latestPartial(let days), .priorPartial(let days): return days
        default: return 0
        }
    }
    private var partialIsPriorWeek: Bool {
        if case .priorPartial = evaluation.block { return true }
        return false
    }

    private var targetRate: Double? {
        guard let profile else { return nil }
        // Patch 374: ceiling-capped pace, same as the flow.
        let pace = min(max(profile.paceLbsPerWeek, 0), paceCeilingLbsPerWeek(for: profile.goal))
        switch profile.goal {
        case .loseFat: return -pace
        case .leanBulk: return pace
        case .maintain: return 0
        }
    }

    /// Patch 206 (F157): evidence in the profile's weight unit.
    private var isMetricWeight: Bool { profile?.unitsWeight == .kilograms }
    private var weightUnit: String { isMetricWeight ? "kg" : "lbs" }

    /// The evidence behind the verdict, shown so the user can audit
    /// it: both compared week ranges with their medians, the
    /// centre-scaled weekly rate, and the target rate.
    private var evidenceText: String? {
        guard let priorMedian = windows.prior.medianLbs,
              let currentMedian = windows.current.medianLbs,
              let target = targetRate else { return nil }
        let rate = evaluation.ratePerWeek ?? (currentMedian - priorMedian)
        func range(_ window: CheckInWindow) -> String {
            "\(window.start.formatted(.dateTime.month(.abbreviated).day()))–\(window.end.formatted(.dateTime.month(.abbreviated).day()))"
        }
        let displayRate = displayWeight(rate, isMetric: isMetricWeight)
        let displayTarget = displayWeight(target, isMetric: isMetricWeight)
        return "Compared: prior 7 days \(range(windows.prior)) (trend \(displayWeight(priorMedian, isMetric: isMetricWeight).cleanNumber) \(weightUnit)) → last 7 days \(range(windows.current)) (trend \(displayWeight(currentMedian, isMetric: isMetricWeight).cleanNumber) \(weightUnit)). Rate \(displayRate >= 0 ? "+" : "")\(displayRate.cleanNumber) \(weightUnit)/week; target \(displayTarget >= 0 ? "+" : "")\(displayTarget.cleanNumber) \(weightUnit)/week."
    }

    /// Patch 678: the snapshot frozen into the record —
    /// evidence plus the Estimated TDEE line in the flow's
    /// format, so a check-in recorded here carries the
    /// same frozen TDEE history reads back. (Editing a
    /// recorded check-in never rewrites its snapshot at
    /// all; only the suggestion amends.)
    private var evidenceSnapshotText: String? {
        var parts: [String] = []
        if let evidenceText { parts.append(evidenceText) }
        if let estimatedTDEE {
            parts.append("Estimated TDEE ~\(estimatedTDEE.macroWholeNumber) Cal.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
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
        HStack(spacing: PlatonLayout.space11) {
            Text(label)
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
            Spacer()
            Text(value)
                .platonFont(PlatonType.sub, weight: .semibold)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .padding(.top, isFirst ? 2 : 13)
        .padding(.bottom, PlatonLayout.space13)
        .overlay(alignment: .top) {
            if !isFirst {
                Rectangle()
                    .fill(PlatonColor.line)
                    .frame(height: 1)
            }
        }
    }

    private var verdict: CheckInVerdict { evaluation.verdict }

    private var verdictText: String? {
        // Patch 255 (rec 4): computed step, same engine as
        // the flow — no fixed 150 anywhere.
        let step: Int = {
            guard let rate = evaluation.ratePerWeek, let target = targetRate else { return 0 }
            return abs(checkInComputedStepKcal(ratePerWeek: rate, targetRateLbsPerWeek: target))
        }()
        switch verdict {
        case .keep: return "Keep calories as they are."
        case .increaseCalories: return "Increase calories by \(step) Cal/day."
        case .decreaseCalories: return "Decrease calories by \(step) Cal/day."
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
                        Text("Not enough weigh-ins in the last 14 days — rate cannot be computed.")
                            .platonFont(PlatonType.title3, weight: .bold)
                        Text("Log weigh-ins on at least 3 days in each 7-day window, then check in again.")
                            .platonFont(PlatonType.body)
                    } else if editingRecord == nil, isStale {
                        Text("Recent weigh-ins are missing for a check-in verdict.")
                            .platonFont(PlatonType.title3, weight: .bold)
                        Text("Log weigh-ins over the next few days, then check in again.")
                            .platonFont(PlatonType.body)
                    } else if editingRecord == nil, isPartial {
                        Text("Not enough weigh-ins in the last 7 days for a verdict.")
                            .platonFont(PlatonType.title3, weight: .bold)
                        Text("Only \(partialDays) day\(partialDays == 1 ? "" : "s") with weigh-ins in the \(partialIsPriorWeek ? "prior 7 days" : "last 7 days"). Log weigh-ins on at least 3 days in each 7-day window, then check in again.")
                            .platonFont(PlatonType.body)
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
                                .platonEyebrow()
                            Text(displayVerdict)
                                .platonFont(PlatonType.value, weight: .bold)
                                .tracking(PlatonType.trackingValue)
                                .lineSpacing(22 * 0.2)
                                .padding(.top, PlatonLayout.space4)
                            if let snapshot = editingRecord?.evidenceSnapshot {
                                // Patch 255 (rec 6): the frozen
                                // snapshot, not recomputed
                                // evidence, for a recorded week.
                                Text(snapshot)
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .lineSpacing(14 * 0.55)
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.top, PlatonLayout.space8)
                            } else if editingRecord == nil, let evidenceText {
                                Text(evidenceText)
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .lineSpacing(14 * 0.55)
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.top, PlatonLayout.space8)
                            }
                        }
                        .padding(.vertical, PlatonLayout.cardPadV)
                        .padding(.horizontal, PlatonLayout.cardPadH)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                                .stroke(PlatonColor.glassLine, lineWidth: 1)
                        )
                        .padding(.top, PlatonLayout.space15)
                        // Evidence rows (D28, `.wkc-rows`) — fresh
                        // check-ins only: they describe the current
                        // weeks, not the week an edited record
                        // belongs to.
                        if editingRecord == nil {
                            VStack(spacing: 0) {
                                if let priorMedian = windows.prior.medianLbs, let currentMedian = windows.current.medianLbs, let target = targetRate {
                                    wkcRow(label: "Prior 7 days", value: "\(displayWeight(priorMedian, isMetric: isMetricWeight).cleanNumber) \(weightUnit)", isFirst: true)
                                    wkcRow(label: "Last 7 days", value: "\(displayWeight(currentMedian, isMetric: isMetricWeight).cleanNumber) \(weightUnit)")
                                    let rate = displayWeight(evaluation.ratePerWeek ?? (currentMedian - priorMedian), isMetric: isMetricWeight)
                                    wkcRow(label: "Rate", value: "\(rate >= 0 ? "+" : "")\(rate.cleanNumber) \(weightUnit)/week")
                                    wkcRow(label: "Target rate", value: "\(displayWeight(target, isMetric: isMetricWeight) >= 0 ? "+" : "")\(displayWeight(target, isMetric: isMetricWeight).cleanNumber) \(weightUnit)/week")
                                }
                            }
                            .padding(.top, PlatonLayout.space15)
                        }
                        if let estimatedTDEE {
                            VStack(alignment: .leading, spacing: 0) {
                                // Patch 735: plain words first.
                                Text("Calories you burn a day (estimated TDEE)")
                                    .platonFont(PlatonType.sub, weight: .semibold)
                                    .foregroundStyle(PlatonColor.muted)
                                HStack(alignment: .firstTextBaseline, spacing: 0) {
                                    Text("\(estimatedTDEE.macroWholeNumber)")
                                        .platonFont(PlatonType.hero, weight: .bold)
                                        .tracking(PlatonType.trackingHero)
                                        .monospacedDigit()
                                        // Patch 100 Delta 3 (beauty
                                        // #2): glides on the shared
                                        // spring when the estimate
                                        // changes with the profile.
                                        .platonRollingNumber(value: estimatedTDEE)
                                    Text(" Cal/day")
                                        .platonFont(PlatonType.body, weight: .semibold)
                                        .foregroundStyle(PlatonColor.muted)
                                }
                                .padding(.top, PlatonLayout.space6)
                            }
                            .padding(.top, PlatonLayout.space12)
                        }
                        // Confidence note (D28, `.wkc-conf`).
                        Text("Rates within ±\(displayWeight(0.2, isMetric: isMetricWeight).cleanNumber) \(weightUnit)/week of your target count as on track. Advisory only — nothing changes automatically.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .lineSpacing(14 * 0.5)
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.top, PlatonLayout.space10)
                            .overlay(alignment: .top) {
                                Rectangle()
                                    .fill(PlatonColor.line)
                                    .frame(height: 1)
                            }
                    } else {
                        Text("Two weeks of weigh-ins are needed for a check-in verdict.")
                            .platonFont(PlatonType.body)
                    }
                    // No-verdict check-ins CAN be recorded (UM-20):
                    // when no verdict is computable the guard text
                    // above is the evidence, and saving stores
                    // the existing "No verdict yet" fallback
                    // instead of dead-ending "enter late". Fresh
                    // check-ins only — an edit always has the
                    // stored verdict.
                    if editingRecord == nil, verdictText == nil {
                        Text("No verdict can be computed from the evidence above. Saving records this check-in as 'No verdict yet' — advisory only, nothing changes automatically.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    PlatonTextInput(placeholder: "Suggested calorie change (optional)", text: $suggestedChangeText, keyboardType: .numbersAndPunctuation)
                    if !isSuggestionValid {
                        Text("Enter a whole number (for example 150 or -150), or leave it blank. Decimals and units are not accepted.")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.danger)
                    }
                    if profile == nil {
                        // Patch 295: say why Save is disabled.
                        Text("No profile yet, so this check-in can't be recorded.")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.danger)
                    }
                    if let editingRecord,
                       editingRecord.verdict.contains("Accepted — target updated")
                        || editingRecord.verdict.contains("Kept current target")
                        || editingRecord.verdict.contains("Manual target saved")
                        || editingRecord.verdict.contains("Target not changed") {
                        // Patch 513: say why the number above
                        // will not change on save.
                        Text("This check-in already has a recorded outcome, so its calorie change is locked — editing here cannot rewrite what was applied.")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.amber)
                    }
                    Text("Recording a suggestion does not change your calorie target.")
                        .platonFont(PlatonType.sub, weight: .medium)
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
                            // Patch 513: a record with a recorded
                            // outcome (accepted / kept / manual)
                            // keeps its actual change — editing
                            // an accepted +100 to -500 used to
                            // rewrite history while the verdict
                            // still claimed it was applied, and
                            // clearing the field made history
                            // re-read the original amount.
                            let outcomeLocked = record.verdict.contains("Accepted — target updated")
                                || record.verdict.contains("Kept current target")
                                || record.verdict.contains("Manual target saved")
                                || record.verdict.contains("Target not changed")
                            if !outcomeLocked {
                                record.appliedCalorieChange = change
                            }
                        } else {
                            // Upsert (Patch 93.4): one record per
                            // week — re-saving the current week
                            // updates its record instead of
                            // inserting a duplicate.
                            let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
                            if let existing = storedCheckIns.first(where: { $0.weekStartDate.isSameDay(as: weekStart) }) {
                                // Patch 516: a fresh save must
                                // not overwrite a recorded
                                // outcome for this week (the
                                // Patch 513 edit lock, on the
                                // upsert path): accepted/kept/
                                // manual history stands.
                                let outcomeLocked = existing.verdict.contains("Accepted — target updated")
                                    || existing.verdict.contains("Kept current target")
                                    || existing.verdict.contains("Manual target saved")
                                    || existing.verdict.contains("Target not changed")
                                if !outcomeLocked {
                                    existing.verdict = verdictText ?? "No verdict yet"
                                    existing.appliedCalorieChange = change
                                    // Patch 678: never drop the
                                    // frozen TDEE line on re-save.
                                    existing.evidenceSnapshot =
                                        checkInEvidenceSnapshotPreservingFrozenTDEE(
                                            existing: existing.evidenceSnapshot,
                                            new: evidenceSnapshotText)
                                }
                            } else {
                                modelContext.insert(CheckInRecord(
                                    weekStartDate: weekStart,
                                    verdict: verdictText ?? "No verdict yet",
                                    appliedCalorieChange: change,
                                    evidenceSnapshot: evidenceSnapshotText
                                ))
                            }
                        }
                        // Patch 295: stay when the save fails.
                        guard modelContext.platonSaveChecked() else { return }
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

    /// Patch 264: entry-card thumbnails, downsampled and
    /// cached. The list used to decode every full-size JPEG on
    /// the main thread in `onAppear` — a year of entries meant
    /// dozens of multi-megapixel decodes before first scroll.
    /// Thumbnails cap at 600px (cards render ~110pt wide, so
    /// this stays sharp at 3x), decode via ImageIO without
    /// materializing the full image, and cache by filename.
    /// The edit form still loads full-size via `loadImage` —
    /// it re-saves what it loaded, so it must not downsample.
    /// Patch 377: cost-bounded like the exercise cache
    /// (was unbounded; NSCache still evicts under pressure).
    private static let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    static func loadThumbnail(filename: String) -> UIImage? {
        if let cached = thumbnailCache.object(forKey: filename as NSString) {
            return cached
        }
        guard let url = url(for: filename),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 600,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let image = UIImage(cgImage: cgImage)
        thumbnailCache.setObject(image, forKey: filename as NSString, cost: cgImage.width * cgImage.height * 4)
        return image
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
/// neck, waist+hip <= neck). Patch 624 (user, Dec 29,
/// 2026): no whole-percent rounding — the raw value is
/// clamped to 2...40 and displays show one decimal
/// (his 28.4/13.4/73 read 7%, actually 7.4%). Internal
/// since Patch 679 so tests can pin that exact case —
/// TDEE.swift
/// formulas are verified-correct and off-limits.
func navyBodyFatPercent(waist: Double, neck: Double, height: Double, hip: Double?, isFemale: Bool) -> Double? {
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
    return min(40, max(2, value))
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

/// "Progress photos" pushed page (Patch 102; Patch 621,
/// user Dec 29, 2026): photos only. Only entries carrying
/// photos show here, newest-first, with no measurement
/// rows — measurements live in Body measurements and its
/// History, which read the same stored entries, so no
/// data moves or is deleted. The create button stays on
/// top even when the list is empty. A separate struct,
/// never inline in the destination switch: view-type
/// depth (Patch 100.8).
private struct ProgressEntriesListView: View {
    var onOpenForm: (PersistentIdentifier?) -> Void

    @Query(sort: \ProgressPhotoSet.date, order: .reverse) private var photoSets: [ProgressPhotoSet]

    /// Patch 621: this page is photos only — a
    /// measurements-only entry (his Dec 23, 2026 entry)
    /// belongs in Body measurements History, not here.
    private var photoEntries: [ProgressPhotoSet] {
        photoSets.filter { !$0.photoFilenames.isEmpty }
    }

    var body: some View {
        // Patch 364 (ghost sweep): plain VStack — lazy
        // recycling overlapped rows while scrolling (the
        // Patch 344/363 lesson); entry count is small.
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Create button card (reference): the old tab-level
            // create button moved here, with its styling.
            Button { onOpenForm(nil) } label: {
                HStack(spacing: PlatonLayout.space10) {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.accent)
                            .frame(width: 26, height: 26)
                        Image(systemName: "plus")
                            .platonFont(PlatonType.sub, weight: .bold)
                            .foregroundStyle(PlatonColor.buttonInk)
                    }
                    Text("Add progress photos")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.linkLight)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, PlatonLayout.cardPadV)
                .padding(.horizontal, PlatonLayout.cardPadH)
                .frame(minHeight: 44)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                )
            }
            .buttonStyle(PlatonPressOpacityStyle())

            // Patch 284: weekly visual check-in prompt +
            // Front/Side/Back compare (separate structs,
            // Patch 100.8 view-depth).
            AnyView(VisualCheckInPromptCard(
                photoSets: photoSets, onCreate: { onOpenForm(nil) }))
            if photoEntries.count >= 2 {
                AnyView(ProgressPhotoCompareCard(photoSets: photoSets))
            }

            if photoEntries.isEmpty {
                // Patch 535: proper empty state.
                PlatonEmptyState(
                    icon: "camera",
                    title: "No progress photos yet",
                    message: "Your progress photos will show up here once you add some. Measurements live in Body measurements."
                )
                .padding(.top, PlatonLayout.space8)
            } else {
                ForEach(photoEntries) { set in
                    PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
                        VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                            HStack(spacing: PlatonLayout.space10) {
                                Text(set.date.formatted(date: .abbreviated, time: .omitted))
                                    .platonFont(PlatonType.body, weight: .semibold)
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Button { onOpenForm(set.persistentModelID) } label: {
                                    Image(systemName: "square.and.pencil")
                                        .platonFont(PlatonType.sub, weight: .medium)
                                        .foregroundStyle(PlatonColor.muted)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(PlatonPressOpacityStyle())
                                .accessibilityLabel("Edit progress photos")
                            }
                            if !set.photoFilenames.isEmpty {
                                HStack(spacing: PlatonLayout.gapRow) {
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
                                .padding(.top, PlatonLayout.space15)
                            }
                        }
                    }
                }
            }
        }
        .platonPushedPage()
    }
}

/// One stored photo in an entry card (Patch 102): the file
/// loads on appear; a missing file renders the camera
/// placeholder instead of crashing or going blank.
private struct ProgressEntryPhotoView: View {
    var filename: String
    @State private var image: UIImage?
    /// Patch 295: distinguishes still-loading from a file
    /// that is actually missing (the placeholder used to
    /// read "Photo" forever, hiding the loss).
    @State private var loadFinished = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                .fill(PlatonColor.surfaceSecondary)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                VStack(spacing: PlatonLayout.space6) {
                    Image(systemName: loadFinished ? "photo.badge.exclamationmark" : "camera")
                    Text(loadFinished ? "Photo missing" : "Photo")
                        .platonFont(PlatonType.caption, weight: .semibold)
                        .tracking(PlatonType.trackingCaption)
                        .multilineTextAlignment(.center)
                }
                .padding(PlatonLayout.space4)
                .foregroundStyle(PlatonColor.muted)
            }
        }
        .aspectRatio(3 / 3.3, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
        // Patch 264: downsampled thumbnail, decoded off the
        // main actor; the placeholder shows until it lands.
        .task(id: filename) {
            let name = filename
            loadFinished = false
            image = await Task.detached(priority: .userInitiated) {
                ProgressPhotoStore.loadThumbnail(filename: name)
            }.value
            loadFinished = true
        }
    }
}

/// Add / edit progress entry form (Patch 102): the reference's
/// "Add progress" page. Photos come from the photo library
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
    /// Patch 474: every progress entry, newest first, so a
    /// new entry's Measurements estimator can prefill
    /// Waist/Neck/Hip from Body measurements instead of
    /// asking for the same tape numbers twice.
    var photoSets: [ProgressPhotoSet] = []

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
    /// Patch 206 (F158): the slider only counts as a user-entered
    /// estimate once touched (or when editing an entry that
    /// already stored one). Before that there is NO percent —
    /// the old form silently stored the 25% default.
    @State private var sliderTouched: Bool
    /// Photos not placed in a Front/Side/Back slot (import
    /// extras, sparse or duplicate slot labels, unknown
    /// labels): preserved untouched on edit (Patch 206,
    /// F146; Patch 513) instead of deleted by the kept-diff.
    private let extraFilenames: [String]
    /// Height text as prefilled, so the profile-height prefill
    /// alone never counts as entry content (F158).
    private let initialHeightText: String
    /// Patch 295: field texts as prefilled, so an untouched
    /// tape site keeps its ORIGINAL two readings at save —
    /// editing an entry used to collapse first/second into
    /// their average (first == second == average).
    private let initialWaistText: String
    private let initialNeckText: String
    private let initialHipText: String
    @State private var saveError: String?
    @State private var waistText: String
    @State private var neckText: String
    @State private var heightText: String
    @State private var hipText: String
    @State private var showPicker = false
    @State private var pickerItem: PhotosPickerItem?
    /// Patch 572: a picked photo loading is busy, not silent.
    @State private var isLoadingPhoto = false
    @State private var pickerSlot = 0
    /// Patch 124: the slot's source choice (camera vs library)
    /// and the camera sheet. The dialog only picks the source;
    /// each source keeps its own presentation.
    @State private var showPhotoSourceDialog = false
    @State private var showCamera = false
    /// Patch 471: no pending-pick/onDismiss hand-off. Patch
    /// 412 held the camera pick and applied it in the
    /// sheet's onDismiss; Michael's Dec 23, 2026 video
    /// showed the identical failure (Use Photo three
    /// times, slots still empty, Save still disabled), so
    /// the pick now writes its slot directly in onPick and
    /// the parent owns dismissal via showCamera.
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

    /// The floating action pill's lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.
    private var progressFormKeyboardLift: CGFloat {
        progressFormKeyboardHeight > 0.5 ? progressFormKeyboardHeight : 0
    }

    init(profile: Profile?, editingSet: ProgressPhotoSet?,
         photoSets: [ProgressPhotoSet] = []) {
        self.profile = profile
        self.editingSet = editingSet
        self.photoSets = photoSets
        let names = editingSet?.photoFilenames ?? []
        self.originalFilenames = names
        _entryDate = State(initialValue: editingSet?.date ?? Date())
        // Patch 275: stored slot identity places each photo
        // back in its Front/Side/Back slot (a Side-only entry
        // no longer reopens as Front). Legacy entries without
        // slots keep filename order.
        let slotNames = (editingSet?.photoSlotsRaw ?? "")
            .split(separator: ",").map(String.init)
        let slotLabels = ["Front", "Side", "Back"]
        // Patch 513: track WHICH originals placement used,
        // by index. Extras used to be "filenames after the
        // first three", so a sparse entry (three filenames,
        // only Side labelled) or duplicate slot labels left
        // photos neither placed nor extra — and Save then
        // deleted those unplaced originals. Extras are now
        // every original placement did not use, in stored
        // order, whatever the slot metadata says.
        var placedIndices: Set<Int> = []
        let placed: [String?] = (0..<3).map { idx in
            if let pos = slotNames.firstIndex(of: slotLabels[idx]),
               names.indices.contains(pos) {
                placedIndices.insert(pos)
                return names[pos]
            }
            if slotNames.isEmpty, names.indices.contains(idx) {
                placedIndices.insert(idx)
                return names[idx]
            }
            return nil
        }
        self.extraFilenames = names.enumerated()
            .filter { !placedIndices.contains($0.offset) }
            .map(\.element)
        _slotFilenames = State(initialValue: placed)
        _slotImages = State(initialValue: placed.map { name in
            name.flatMap { ProgressPhotoStore.loadImage(filename: $0) }
        })
        _slotNewData = State(initialValue: [nil, nil, nil])
        let isFemale = profile?.sex == .female
        // Patch 474 (user, Dec 23, 2026): measurements
        // integrate with the rest of the app — the latest
        // Body measurements reading per site, in inches,
        // so a new entry prefills from them. Editing an
        // entry still shows that entry's own readings.
        func latestInches(_ site: String) -> Double? {
            for set in photoSets {
                if let tape = set.tapeMeasurements.first(where: { $0.site == site }) {
                    let average = (tape.first + tape.second) / 2
                    let inches = tape.unit == "cm" ? cmToInches(average) : average
                    if inches > 0 { return inches }
                }
            }
            return nil
        }
        _method = State(initialValue: {
            // Patch 206 (F158): an entry with tape measurements
            // reopens in Measurements mode — previously any stored
            // percent reopened Visual, so editing waist/neck saved
            // the old slider value and ignored the new estimate.
            if let set = editingSet {
                let hasTape = set.tapeMeasurements.contains { ["Waist", "Neck", "Hip"].contains($0.site) }
                if hasTape { return .measurements }
                return set.bodyFatPct != nil ? .visual : .measurements
            }
            // Patch 474: with Waist and Neck already measured
            // in Body measurements, a new entry opens on the
            // Measurements estimate those numbers feed.
            if latestInches("Waist") != nil, latestInches("Neck") != nil {
                return .measurements
            }
            return isFemale ? .measurements : .visual
        }())
        _sliderPercent = State(initialValue: editingSet?.bodyFatPct ?? 20)
        _sliderTouched = State(initialValue: editingSet?.bodyFatPct != nil)
        // Patch 124: field texts are DISPLAY units — the
        // profile's length preference. Stored tape values stay
        // inches, so an inches value converts to centimetres
        // for display; a stored "cm" value (CSV import) is
        // honoured as centimetres and converted to inches
        // first, so the display conversion is never applied
        // twice.
        let metricLength = profile?.unitsLength == .centimeters
        func tapeNumber(_ site: String) -> String {
            if let tape = editingSet?.tapeMeasurements.first(where: { $0.site == site }) {
                let average = (tape.first + tape.second) / 2
                let inches = tape.unit == "cm" ? cmToInches(average) : average
                return (metricLength ? inchesToCm(inches) : inches).cleanNumber
            }
            // Patch 474: a new entry prefills Waist/Neck/Hip
            // from the latest Body measurements. Like the
            // profile-height prefill, an untouched prefill
            // saves nothing by itself (see canSave and
            // savedBodyFatPct) — it only saves the re-typing.
            if editingSet == nil, ["Waist", "Neck", "Hip"].contains(site),
               let inches = latestInches(site) {
                return (metricLength ? inchesToCm(inches) : inches).cleanNumber
            }
            return ""
        }
        _waistText = State(initialValue: tapeNumber("Waist"))
        _neckText = State(initialValue: tapeNumber("Neck"))
        _heightText = State(initialValue: {
            // Patch 623 (user, Dec 29, 2026): height reads
            // feet/inches (73 in -> 6 ft 1 in), never total
            // inches — the same Patch 342 format profile
            // uses. Metric stays centimetres. Stored
            // inches unchanged.
            func display(_ inches: Double) -> String {
                metricLength ? inchesToCm(inches).cleanNumber
                    : formatHeightFeetInches(totalInches: inches)
            }
            if let tape = editingSet?.tapeMeasurements.first(where: { $0.site == "Height" }) {
                let average = (tape.first + tape.second) / 2
                let inches = tape.unit == "cm" ? cmToInches(average) : average
                if inches > 0 { return display(inches) }
            }
            if editingSet == nil, let inches = profile?.heightInches {
                return display(inches)
            }
            return ""
        }())
        _hipText = State(initialValue: tapeNumber("Hip"))
        self.initialHeightText = _heightText.wrappedValue
        self.initialWaistText = _waistText.wrappedValue
        self.initialNeckText = _neckText.wrappedValue
        self.initialHipText = _hipText.wrappedValue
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
        // Patch 679: a comma decimal (28,4) reads as
        // 28.4 — the estimate silently vanished on it.
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        if !cleaned.contains(".") {
            cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
        }
        guard let value = Double(cleaned) else { return nil }
        return useMetricLength ? cmToInches(value) : value
    }

    /// Patch 623: height text back to stored inches.
    /// Imperial parses the Patch 342 feet/inches field
    /// (6 ft 1 in, 6 1, 6ft 1in, bare 73 all work); inches
    /// part must be under 12. Metric is centimetres.
    /// The Navy formula and stored tape see the same
    /// total inches as before — display only changed.
    private var heightInchesValue: Double? {
        let trimmed = heightText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if useMetricLength {
            guard let cm = Double(trimmed) else { return nil }
            return cmToInches(cm)
        }
        guard let parts = parseHeightFeetInches(trimmed),
              let feet = Double(parts.feet) else { return nil }
        let inches = parts.inches.isEmpty ? 0 : Double(parts.inches)
        guard let inches, feet >= 0, inches >= 0, inches < 12 else { return nil }
        let total = feet * 12 + inches
        return total > 0 ? total : nil
    }

    private var navyEstimate: Double? {
        guard let waist = inchesValue(waistText),
              let neck = inchesValue(neckText),
              let height = heightInchesValue else { return nil }
        let hip = isFemale ? inchesValue(hipText) : nil
        return navyBodyFatPercent(waist: waist, neck: neck, height: height, hip: hip, isFemale: isFemale)
    }

    /// Patch 474: any estimator field changed from its
    /// prefilled text. A new entry whose Waist/Neck/Hip
    /// came from Body measurements stores no percent and
    /// enables no Save until the user actually changes
    /// something — the prefill is a starting point, not
    /// a new measurement.
    private var estimatorFieldsChanged: Bool {
        waistText != initialWaistText || neckText != initialNeckText
            || hipText != initialHipText || heightText != initialHeightText
    }

    /// The percent stored on the entry: the slider value in
    /// Visual mode, the Navy estimate in Measurements mode, nil
    /// when Measurements has no valid estimate.
    private var savedBodyFatPct: Double? {
        // Patch 206 (F158): untouched slider stores nothing.
        if method == .visual { return sliderTouched ? sliderPercent : nil }
        if editingSet == nil, !estimatorFieldsChanged { return nil }
        return navyEstimate
    }

    /// A save needs something real: a photo or a measurement —
    /// the same rule the old tape form enforced.
    private var canSave: Bool {
        // Patch 206 (F158): save needs user-entered content — a
        // photo, a touched slider, a valid Navy estimate, or a
        // typed measurement. The profile-height PREFILL does not
        // count, so the form is no longer saveable on open.
        let hasPhoto = slotImages.contains { $0 != nil } || slotFilenames.contains { $0 != nil }
        let typedTexts = [waistText, neckText, hipText]
        // Patch 474: on a new entry, prefilled Body
        // measurements do not count as typed content —
        // only a field the user changed does.
        let hasTyped = editingSet == nil
            ? estimatorFieldsChanged
            : typedTexts.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let heightEdited = heightText != initialHeightText
            && !heightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasEstimate = (method == .visual && sliderTouched)
            || (navyEstimate != nil && (editingSet != nil || estimatorFieldsChanged))
        return hasPhoto || hasTyped || heightEdited || hasEstimate
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Progress photos")
                .platonFont(PlatonType.title2, weight: .bold)
            Text("It is recommended to take at least one progress picture every month to log your journey.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            HStack {
                Text("Entry date")
                    .platonFont(PlatonType.body, weight: .semibold)
                Spacer()
                PlatonDateField(date: $entryDate, range: Date.distantPast...Date())
            }
            if !extraFilenames.isEmpty {
                Text("This entry has \(extraFilenames.count) more photo\(extraFilenames.count == 1 ? "" : "s") outside the Front/Side/Back slots — \(extraFilenames.count == 1 ? "it is" : "they are") kept as-is when you save.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            HStack(spacing: PlatonLayout.gapRow) {
                photoSlotTile(index: 0, label: "Front")
                photoSlotTile(index: 1, label: "Side")
                photoSlotTile(index: 2, label: "Back")
            }
            Text("Body fat estimation methods")
                .platonFont(PlatonType.title2, weight: .bold)
            Text("Adjust the slider to match your body with the comparison images.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            // Patch 206 (F168): the shared segment control, not
            // the system segmented picker.
            PlatonSegmentControl(
                options: [BodyFatMethod.visual, BodyFatMethod.measurements],
                selection: $method
            ) { $0 == .visual ? "Visual" : "Measurements" }
            if isFemale {
                Text("Comparison images show a male physique. A women's set is not available in this build.")
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            if method == .visual {
                visualSection
            } else {
                measurementsSection
            }
            Button(editingSet == nil ? "Save new progress entry" : "Save changes") { save() }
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
                    .platonFont(PlatonType.body, weight: .bold)
                    .foregroundStyle(PlatonColor.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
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
        // Patch 105: the floating copy of the Save button
        // offset to sit directly above the keyboard — the
        // reported overlap plus a 12pt gap — with the page
        // margin on the sides. Patch 602: no Done pill
        // beside it (Apple way). It exists only while the
        // keyboard is up; with the keyboard down the
        // in-flow button is the only one. `.offset` (not
        // padding) carries the lift, so only the buttons' own
        // rects are tappable. No toolbar of any kind — the
        // Patch 91.7 ban stands.
        .overlay(alignment: .bottom) {
            if isProgressFormKeyboardUp {
                HStack(alignment: .bottom, spacing: PlatonLayout.space10) {
                    floatingProgressFormButton
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(progressFormKeyboardLift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
                // Patch 557: no lift animation — the pill tracks
                // the keyboard layout guide 1:1 (Patch 257).
            }
        }
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images, photoLibrary: .shared())
        // Patch 124: the slot's source choice — camera (when the
        // device has one) or the photo library. The dialog only
        // picks the source; each source keeps its own
        // presentation, and the picked image lands in the slot
        // through the same slotImages/slotNewData path.
        // Patch 728: on an overlay dialog host with the
        // scoped accent tint — Cancel reads Apple's
        // blue; tinting the page would re-tint
        // everything under it.
        .overlay {
            Color.clear.platonDialogHost()
                .tint(PlatonColor.accent)
                .confirmationDialog(
                    "Add a photo",
                    isPresented: $showPhotoSourceDialog,
                    titleVisibility: .visible
                ) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button("Take photo") { showCamera = true }
                    }
                    Button("Choose from library") { showPicker = true }
                    Button("Cancel", role: .cancel) { }
                }
        }
        // Patch 473: full-screen Platón camera (was a
        // sheet holding the stock picker).
        .fullScreenCover(isPresented: $showCamera) {
            ProgressCameraView(
                slotLabel: ["Front", "Side", "Back"][pickerSlot],
                onPick: { image in
                    // Patch 471: one dismissal owner — the
                    // parent binding. The pick writes its
                    // slot first, then the cover closes;
                    // nothing waits on onDismiss, and no
                    // instant-transition modifier sits on
                    // this presentation.
                    showCamera = false
                    guard let image else {
                        saveError = "That photo couldn't be prepared, so it wasn't added. Try taking it again."
                        return
                    }
                    // Patch 295 (P1): a nil jpegData used
                    // to place the image in the slot with
                    // no data behind it — Save then
                    // silently kept the old photo (or
                    // none). Refuse the photo and say so.
                    guard let data = image.jpegData(compressionQuality: 0.85) else {
                        saveError = "That photo couldn't be prepared, so it wasn't added. Try taking it again."
                        return
                    }
                    slotImages[pickerSlot] = image
                    slotNewData[pickerSlot] = data
                },
                onCancel: { showCamera = false }
            )
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            let slot = pickerSlot
            pickerItem = nil
            isLoadingPhoto = true
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    isLoadingPhoto = false
                    // Patch 295: a failed/unreadable pick used
                    // to do nothing at all, silently.
                    if let data, let image = UIImage(data: data) {
                        slotImages[slot] = image
                        slotNewData[slot] = data
                    } else {
                        saveError = "That photo couldn't be loaded, so it wasn't added. Try a different photo."
                    }
                }
            }
        }
        .overlay {
            if isLoadingPhoto {
                // Patch 572: busy grammar for the photo load.
                HStack(spacing: PlatonLayout.gapRow) {
                    SwiftUI.ProgressView()
                        .controlSize(.small)
                    Text("Loading photo…")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                }
                .padding(.horizontal, PlatonLayout.pillPadH)
                .frame(minHeight: PlatonLayout.hitTarget)
                .background(PlatonColor.surfaceSolid)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, PlatonLayout.gap)
                .accessibilityLabel("Loading photo")
            }
            if let saveError {
                // Patch 565: non-modal banner, editor stays live.
                PlatonFeedbackBanner(message: saveError) { self.saveError = nil }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, PlatonLayout.gap)
            }
            // Patch 568: native destructive confirm.
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: $showDeleteConfirm,
                    title: "Delete this entry?",
                    message: "The saved photos and measurements will be removed.",
                    confirmLabel: "Delete",
                    destructive: true,
                    onConfirm: { deleteEntry() },
                    clear: { showDeleteConfirm = false })
        }
    }

    /// The floating Save copy (Patch 105): the same label,
    /// action, styling, and save guard as the in-flow button
    /// (add vs edit wording included). It exists only while
    /// the keyboard is up.
    private var floatingProgressFormButton: some View {
        Button(editingSet == nil ? "Save new progress entry" : "Save changes") { save() }
            .platonPrimary()
            .disabled(!canSave)
    }

    /// Visual estimator: the nearest comparison image, the big
    /// percent, and the 5–40% slider. The stored percent is the
    /// slider value; the image is the nearest stop.
    private var visualSection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            ZStack {
                RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                    .fill(PlatonColor.surfaceSecondary)
                if sliderTouched, let uiImage = UIImage(named: bodyFatComparisonAssetName(for: sliderPercent)) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                } else {
                    Text(sliderTouched ? "Comparison image missing" : "Comparison images appear once you move the slider")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 420)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            if sliderTouched {
                Text("\(Int(sliderPercent))%")
                    .platonFont(PlatonType.hero, weight: .bold)
                    .foregroundStyle(PlatonColor.accent)
            } else {
                // Patch 206 (F158): unset until the user moves it.
                Text("Move the slider to set your estimate")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
            }
            Slider(value: $sliderPercent, in: 5...40, step: 1)
                .tint(PlatonColor.accent)
                .onChange(of: sliderPercent) { _, _ in
                    sliderTouched = true
                    // Patch 575: the slider owns this touch;
                    // an enclosing tab swipe stands down.
                    NotificationCenter.default.post(
                        name: .platonInnerHorizontalDragged, object: nil)
                }
                .accessibilityLabel("Body fat estimate percent")
        }
    }

    /// Measurements estimator: typeable waist / neck / height
    /// (+ hip for women), in the profile's length unit
    /// (centimetres when Units is metric, inches otherwise),
    /// with the live Navy estimate below — or the honest prompt
    /// when the inputs cannot produce one.
    private var measurementsSection: some View {
        VStack(spacing: PlatonLayout.gap) {
            measurementField(label: "Waist", text: $waistText)
            measurementField(label: "Neck", text: $neckText)
            heightField
            if isFemale {
                measurementField(label: "Hip", text: $hipText)
            }
            if let estimate = navyEstimate {
                Text("Estimated body fat: \(String(format: "%.1f", estimate))%")
                    .platonFont(PlatonType.body, weight: .bold)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Enter measurements to estimate")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Patch 623: imperial height is one feet/inches
    /// field (6 ft 1 in) with no "in" suffix; metric keeps
    /// the centimetre field and suffix.
    private var heightField: some View {
        HStack(spacing: PlatonLayout.gap) {
            Text("Height")
                .platonFont(PlatonType.body, weight: .semibold)
                .frame(width: 64, alignment: .leading)
            if useMetricLength {
                PlatonTextInput(placeholder: "—", text: $heightText, keyboardType: .decimalPad)
                Text("cm")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            } else {
                PlatonTextInput(placeholder: "6 ft 1 in", text: $heightText, keyboardType: .numbersAndPunctuation)
            }
        }
    }

    private func measurementField(label: String, text: Binding<String>) -> some View {
        HStack(spacing: PlatonLayout.gap) {
            Text(label)
                .platonFont(PlatonType.body, weight: .semibold)
                .frame(width: 64, alignment: .leading)
            PlatonTextInput(placeholder: "—", text: text, keyboardType: .decimalPad)
            Text(useMetricLength ? "cm" : "in")
                .platonFont(PlatonType.sub, weight: .medium)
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
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                        .fill(PlatonColor.surfaceSecondary)
                    if let image = slotImages[index] {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else if slotFilenames[index] != nil {
                        // Patch 295: stored filename but the
                        // file is gone — say so (it rendered
                        // as an empty slot, invisible and,
                        // with no ×, unremovable).
                        VStack(spacing: PlatonLayout.space5) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .platonFont(PlatonType.title3)
                                .foregroundStyle(PlatonColor.danger)
                            Text("Photo missing")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.danger)
                                .multilineTextAlignment(.center)
                            Text(label)
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .padding(PlatonLayout.space4)
                    } else {
                        VStack(spacing: PlatonLayout.space5) {
                            ZStack {
                                Circle()
                                    .fill(PlatonColor.accent)
                                    .frame(width: 26, height: 26)
                                Image(systemName: "plus")
                                    .platonFont(PlatonType.sub, weight: .bold)
                                    .foregroundStyle(PlatonColor.buttonInk)
                            }
                            Text(label)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                        }
                    }
                }
                .aspectRatio(3 / 3.1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
            }
            .buttonStyle(PlatonPressOpacityStyle())
            if slotImages[index] != nil || slotFilenames[index] != nil {
                Button { clearSlot(index) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .platonFont(PlatonType.title3)
                        .foregroundStyle(PlatonColor.text)
                        .background(Circle().fill(PlatonColor.surface))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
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
        // Patch 601: one entry per day. Creating an entry,
        // or re-dating an edited entry onto a day another
        // entry already occupies, is blocked before any
        // photo or record write — the form stays exactly
        // as typed and nothing is merged or overwritten.
        // Editing values on the entry's own day is never
        // blocked, so a legacy same-day duplicate stays
        // value-editable. (Dec 28, 2026: re-dating the
        // Dec 23 entry onto Dec 28 left one Dec 23-labelled
        // entry holding Dec 28 values, chips gone.)
        let targetDay = entryDate.dayStart
        let isCreatingOrRedating = editingSet.map { $0.date.dayStart != targetDay } ?? true
        if isCreatingOrRedating,
           photoSets.contains(where: {
               $0.persistentModelID != editingSet?.persistentModelID
                   && $0.date.dayStart == targetDay
           }) {
            saveError = "There's already an entry on \(targetDay.formatted(date: .abbreviated, time: .omitted)). Pick a different date, or go back and edit that entry instead. Nothing was changed."
            return
        }
        // Patch 295: a typed-but-invalid measurement used to
        // be silently dropped at save (the entry saved
        // without it). Validate BEFORE writing any photo
        // files, naming the offending field.
        let measurementFields: [(String, String)] = [("Waist", waistText), ("Neck", neckText)]
            + (isFemale ? [("Hip", hipText)] : [])
        for (site, text) in measurementFields {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard let value = inchesValue(text), value.isFinite, value > 0 else {
                saveError = "The \(site.lowercased()) measurement can't be read — type it like 32 or 32.5, or clear the field. Nothing was saved."
                return
            }
        }
        // Patch 623: height validates through the
        // feet/inches parser (or centimetres metric).
        if !heightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           heightInchesValue == nil {
            saveError = useMetricLength
                ? "The height measurement can't be read — type it like 185, or clear the field. Nothing was saved."
                : "The height measurement can't be read — type it like 6 ft 1 in, or clear the field. Nothing was saved."
            return
        }
        // Patch 206 (F146, P0): write replacement photos FIRST.
        // Any failed write aborts the save with an error, removes
        // the new files just written, and keeps every original —
        // previously a failed write silently saved without the
        // new photo and deleted the old one.
        var filenames: [String] = []
        var slotLabels: [String] = []
        var newlyWritten: [String] = []
        for index in 0..<3 {
            // Patch 295: an image in the slot with neither new
            // data nor a stored filename must encode here or
            // abort — never save silently without the photo.
            var slotData = slotNewData[index]
            if slotData == nil, slotFilenames[index] == nil, let image = slotImages[index] {
                guard let encoded = image.jpegData(compressionQuality: 0.85) else {
                    for written in newlyWritten { ProgressPhotoStore.delete(filename: written) }
                    saveError = "A photo couldn't be prepared, so nothing was changed. Remove it and add it again."
                    return
                }
                slotData = encoded
            }
            if let data = slotData {
                // Patch 295: never write unreadable data as a
                // .jpg — abort with the originals intact.
                guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) else {
                    for written in newlyWritten { ProgressPhotoStore.delete(filename: written) }
                    saveError = "A photo couldn't be prepared, so nothing was changed. Remove it and add it again."
                    return
                }
                guard let name = ProgressPhotoStore.saveJPEG(jpeg) else {
                    for written in newlyWritten { ProgressPhotoStore.delete(filename: written) }
                    saveError = "A photo couldn't be saved to this device, so nothing was changed. Free up some space and try again."
                    return
                }
                newlyWritten.append(name)
                filenames.append(name)
                slotLabels.append(["Front", "Side", "Back"][index])
            } else if let existing = slotFilenames[index] {
                filenames.append(existing)
                slotLabels.append(["Front", "Side", "Back"][index])
            }
        }
        // Photos outside the slots are preserved as-is
        // (F146; Patch 513: every unplaced original, not
        // just filenames past the third).
        filenames.append(contentsOf: extraFilenames)
        // Managed sites are rewritten from the fields; every
        // other stored site (legacy tape entries) is kept.
        var tapes = editingSet?.tapeMeasurements ?? []
        // Patch 295: Hip is only managed for female profiles —
        // a stored Hip tape on a male profile is legacy data
        // and must survive an edit, not be deleted by it.
        tapes.removeAll { ["Waist", "Neck", "Height"].contains($0.site) || (isFemale && $0.site == "Hip") }
        let fields: [(String, String, String)] = [
            ("Waist", waistText, initialWaistText),
            ("Neck", neckText, initialNeckText),
            ("Height", heightText, initialHeightText),
        ] + (isFemale ? [("Hip", hipText, initialHipText)] : [])
        for (site, text, initialText) in fields {
            // Patch 295: untouched field — keep the original
            // tape record exactly (both readings, stored
            // unit). The profile-height prefill has no
            // original, so it no longer saves itself as a
            // measurement just because other content saved.
            if text == initialText {
                if let original = editingSet?.tapeMeasurements.first(where: { $0.site == site }) {
                    tapes.append(original)
                }
                continue
            }
            // Patch 124: field texts are display units — a
            // metric entry converts back to the stored inches
            // here, so the stored unit stays "in" either way.
            // (Validity was checked at the top of save().)
            let parsedValue = site == "Height" ? heightInchesValue : inchesValue(text)
            if let value = parsedValue, value > 0 {
                // One entered reading: first == second, so the
                // average is exactly the entered value. No
                // second reading is invented.
                tapes.append(TapeMeasurement(site: site, first: value, second: value, unit: "in"))
            }
        }
        if let set = editingSet {
            set.date = entryDate.dayStart
            set.photoFilenames = filenames
            set.photoSlotsRaw = slotLabels.joined(separator: ",")
            set.tapeMeasurements = tapes
            set.bodyFatPct = savedBodyFatPct
        } else {
            let set = ProgressPhotoSet(
                date: entryDate.dayStart,
                photoFilenames: filenames,
                tapeMeasurements: tapes,
                bodyFatPct: savedBodyFatPct,
                photoSlotsRaw: slotLabels.joined(separator: ",")
            )
            modelContext.insert(set)
        }
        do {
            try modelContext.save()
        } catch {
            // Record didn't save: roll back, remove new files,
            // keep originals exactly as they were.
            modelContext.rollback()
            for written in newlyWritten { ProgressPhotoStore.delete(filename: written) }
            saveError = "This entry couldn't be saved, so nothing was changed. Try again."
            return
        }
        // Only after the record saved: delete originals the user
        // removed/replaced (never the preserved extras).
        let kept = Set(filenames)
        for old in originalFilenames where !kept.contains(old) {
            ProgressPhotoStore.delete(filename: old)
        }
        dismiss()
    }

    private func deleteEntry() {
        guard let set = editingSet else { return }
        // Patch 206 (F146): files go only after the record delete
        // SAVES — a failed save must not leave a record pointing
        // at deleted photos.
        let filenames = set.photoFilenames
        modelContext.delete(set)
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            saveError = "This entry couldn't be deleted, so nothing was changed. Try again."
            return
        }
        for filename in filenames {
            ProgressPhotoStore.delete(filename: filename)
        }
        dismiss()
    }

}

/// Patch 473 (user, Dec 23, 2026): the progress-photo
/// camera window. The stock `UIImagePickerController`
/// (Patch 124) showed a small preview block between huge
/// black bars, with no slot name and no framing help —
/// "the camera window is not the best lol". This is a
/// Platón camera instead: full-screen preview, the slot
/// named at the top (Front / Side / Back), a framing
/// guide to fit the whole body in, optional thirds grid,
/// tap to focus, front/back flip, and a self-timer
/// (off / 3s / 10s) so the phone can be propped up and
/// stepped back from. Capture lands on a Retake / Use
/// photo review; Use photo hands the image to the same
/// `slotImages` / `slotNewData` path as before, and the
/// parent still owns dismissal (Patch 471). The Take
/// photo choice is offered only when the device has a
/// camera, so the Simulator keeps the library-only flow.
private struct ProgressCameraView: View {
    var slotLabel: String
    var onPick: (UIImage?) -> Void
    var onCancel: () -> Void

    @State private var position: AVCaptureDevice.Position = .back
    @State private var timerSeconds = 0
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var capturedImage: UIImage?
    @State private var deniedMessage: String?
    @State private var captureRequest = 0
    @State private var capturing = false
    @State private var focusRequest = 0
    @State private var focusPoint: CGPoint = .zero
    @State private var showFocusRing = false
    @State private var showGrid = false
    @State private var cameraError: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let capturedImage {
                review(image: capturedImage)
            } else if let deniedMessage {
                denied(message: deniedMessage)
            } else {
                camera
            }
        }
        .statusBarHidden(true)
        .onDisappear { countdownTask?.cancel() }
        // Patch 572: denied state refreshes on return from
        // Settings — allowing camera there brings the
        // camera back without reopening (the scanner
        // already did this; progress photos did not).
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.willEnterForegroundNotification)) { _ in
            if deniedMessage != nil,
               AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
                deniedMessage = nil
            }
        }
    }

    // MARK: Live camera

    private var camera: some View {
        GeometryReader { proxy in
            ZStack {
                ProgressCameraPreview(
                    position: position,
                    captureRequest: captureRequest,
                    focusRequest: focusRequest,
                    focusPoint: focusPoint,
                    onPhoto: { image in
                        capturing = false
                        capturedImage = image
                    },
                    onError: {
                        // A failed capture is transient —
                        // stay in the camera and say so,
                        // never tear the session down.
                        capturing = false
                        cameraError = "That photo didn't take. Try again."
                    },
                    onDenied: { message in
                        deniedMessage = message
                    }
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .onTapGesture { location in
                    focusPoint = location
                    focusRequest += 1
                    showFocusRing = true
                }

                if showGrid {
                    gridLines(size: proxy.size)
                }

                // Framing guide: fit the whole body inside,
                // the same crop every week.
                RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(0.55),
                        style: StrokeStyle(lineWidth: 1.5, dash: [7, 6])
                    )
                    .padding(.horizontal, 28)
                    .padding(.top, 164)
                    .padding(.bottom, 172)
                    .allowsHitTesting(false)

                if showFocusRing {
                    RoundedRectangle(cornerRadius: PlatonLayout.radius4, style: .continuous)
                        .strokeBorder(PlatonColor.volt, lineWidth: 1.5)
                        .frame(width: 64, height: 64)
                        .position(focusPoint)
                        .allowsHitTesting(false)
                        .task(id: focusRequest) {
                            try? await Task.sleep(nanoseconds: 700_000_000)
                            showFocusRing = false
                        }
                }

                VStack(spacing: PlatonLayout.space10) {
                    topBar
                    Text("Fit your whole body in the frame")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, PlatonLayout.space12)
                        .padding(.vertical, PlatonLayout.space6)
                        .background(Capsule().fill(Color.black.opacity(0.38)))
                    Spacer()
                    if let cameraError {
                        Text(cameraError)
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, PlatonLayout.space12)
                            .padding(.vertical, PlatonLayout.space6)
                            .background(Capsule().fill(PlatonColor.danger.opacity(0.85)))
                    }
                    bottomBar
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.top, 56)
                .padding(.bottom, 34)

                if let countdown {
                    Text("\(countdown)")
                        .platonFont(96, weight: .bold, design: .rounded)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 12)
                        .allowsHitTesting(false)
                }
            }
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack {
            cameraButton(systemName: "xmark", label: "Close camera") {
                countdownTask?.cancel()
                onCancel()
            }
            Spacer()
            Text("\(slotLabel) photo")
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(.white)
                .padding(.horizontal, PlatonLayout.space14)
                .padding(.vertical, PlatonLayout.space8)
                .background(Capsule().fill(Color.black.opacity(0.38)))
            Spacer()
            Button {
                timerSeconds = timerSeconds == 0 ? 3 : (timerSeconds == 3 ? 10 : 0)
            } label: {
                HStack(spacing: PlatonLayout.space4) {
                    Image(systemName: "timer")
                        .platonFont(PlatonType.body, weight: .semibold)
                    if timerSeconds > 0 {
                        Text("\(timerSeconds)s")
                            .platonFont(PlatonType.sub, weight: .bold)
                    }
                }
                .foregroundStyle(timerSeconds > 0 ? PlatonColor.volt : .white)
                .padding(.horizontal, PlatonLayout.space12)
                .frame(height: 44)
                .background(Capsule().fill(Color.black.opacity(0.38)))
                .contentShape(Capsule())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel(timerSeconds == 0
                ? "Self-timer off"
                : "Self-timer \(timerSeconds) seconds")
        }
    }

    private var bottomBar: some View {
        HStack {
            cameraButton(
                systemName: showGrid ? "grid.circle.fill" : "grid.circle",
                label: showGrid ? "Hide grid" : "Show grid"
            ) {
                showGrid.toggle()
            }
            Spacer()
            Button {
                shutterTapped()
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(Color.white, lineWidth: 4)
                        .frame(width: 76, height: 76)
                    Circle()
                        .fill(countdown == nil ? Color.white : PlatonColor.volt)
                        .frame(width: 62, height: 62)
                }
                .contentShape(Circle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .disabled(capturing)
            .accessibilityLabel(countdown == nil ? "Take photo" : "Cancel timer")
            Spacer()
            cameraButton(systemName: "arrow.triangle.2.circlepath.camera", label: "Flip camera") {
                position = position == .back ? .front : .back
            }
        }
        .padding(.horizontal, 18)
    }

    private func cameraButton(
        systemName: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .platonFont(PlatonType.title3, weight: .semibold)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.black.opacity(0.38)))
                .contentShape(Circle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel(label)
    }

    private func gridLines(size: CGSize) -> some View {
        Path { path in
            for fraction in [1.0 / 3.0, 2.0 / 3.0] {
                path.move(to: CGPoint(x: size.width * fraction, y: 0))
                path.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
                path.move(to: CGPoint(x: 0, y: size.height * fraction))
                path.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
            }
        }
        .stroke(Color.white.opacity(0.35), lineWidth: 1)
        .allowsHitTesting(false)
    }

    private func shutterTapped() {
        if countdown != nil {
            countdownTask?.cancel()
            countdown = nil
            return
        }
        guard timerSeconds > 0 else {
            captureNow()
            return
        }
        countdownTask?.cancel()
        countdownTask = Task { @MainActor in
            var remaining = timerSeconds
            while remaining > 0 {
                countdown = remaining
                PlatonHaptics.light()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                remaining -= 1
            }
            countdown = nil
            captureNow()
        }
    }

    private func captureNow() {
        guard !capturing else { return }
        cameraError = nil
        capturing = true
        PlatonHaptics.medium()
        captureRequest += 1
    }

    // MARK: Review

    private func review(image: UIImage) -> some View {
        ZStack {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
            VStack {
                Text("\(slotLabel) photo")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, PlatonLayout.space14)
                    .padding(.vertical, PlatonLayout.space8)
                    .background(Capsule().fill(Color.black.opacity(0.38)))
                    .padding(.top, 56)
                Spacer()
                HStack(spacing: PlatonLayout.space12) {
                    Button {
                        capturedImage = nil
                    } label: {
                        Text("Retake")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Capsule().fill(Color.black.opacity(0.45)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    Button {
                        onPick(image)
                    } label: {
                        Text("Use photo")
                            .platonFont(PlatonType.body, weight: .bold)
                            .foregroundStyle(PlatonColor.voltInk)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Capsule().fill(PlatonColor.volt))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.bottom, 34)
            }
        }
    }

    // MARK: Camera unavailable / denied

    private func denied(message: String) -> some View {
        VStack(spacing: PlatonLayout.space14) {
            Image(systemName: "camera.slash")
                .platonFont(40, weight: .medium)
                .foregroundStyle(.white.opacity(0.85))
            Text(message)
                .platonFont(PlatonType.body, weight: .medium)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            HStack(spacing: PlatonLayout.space12) {
                Button {
                    onCancel()
                } label: {
                    Text("Close")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .frame(height: 48)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                        .contentShape(Capsule())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Open Settings")
                        .platonFont(PlatonType.body, weight: .bold)
                        .foregroundStyle(PlatonColor.voltInk)
                        .padding(.horizontal, 22)
                        .frame(height: 48)
                        .background(Capsule().fill(PlatonColor.volt))
                        .contentShape(Capsule())
                }
                .buttonStyle(PlatonPressOpacityStyle())
            }
        }
        .padding(.horizontal, 32)
    }
}

/// The live preview + capture session behind
/// `ProgressCameraView`, following the scanner's session
/// pattern (Patch 399): one serial queue owns
/// start/stop/teardown, callbacks refresh on every
/// update (Patch 241), nothing reports synchronously
/// from `makeUIView`.
private struct ProgressCameraPreview: UIViewRepresentable {
    var position: AVCaptureDevice.Position
    var captureRequest: Int
    var focusRequest: Int
    var focusPoint: CGPoint
    var onPhoto: (UIImage) -> Void
    var onError: () -> Void
    var onDenied: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPhoto: onPhoto, onError: onError, onDenied: onDenied)
    }

    func makeUIView(context: Context) -> ProgressPreviewView {
        let view = ProgressPreviewView()
        context.coordinator.start(in: view, position: position)
        return view
    }

    func updateUIView(_ uiView: ProgressPreviewView, context: Context) {
        context.coordinator.onPhoto = onPhoto
        context.coordinator.onError = onError
        context.coordinator.onDenied = onDenied
        context.coordinator.apply(
            position: position,
            captureRequest: captureRequest,
            focusRequest: focusRequest,
            focusPoint: focusPoint,
            in: uiView
        )
    }

    static func dismantleUIView(_ uiView: ProgressPreviewView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject, AVCapturePhotoCaptureDelegate {
        private static let cameraOffMessage = "Camera access is off. Allow camera access in Settings to take a progress photo, or choose one from your library."
        private static let cameraUnavailableMessage = "The camera couldn't start on this device. You can still choose a photo from your library."

        var onPhoto: (UIImage) -> Void
        var onError: () -> Void
        var onDenied: (String) -> Void

        private var session: AVCaptureSession?
        private var photoOutput: AVCapturePhotoOutput?
        private var device: AVCaptureDevice?
        /// Patch 622: Apple's rotation coordinator owns
        /// preview/capture angles for the active camera;
        /// recreated on every camera switch because it is
        /// bound to one device + preview layer pair.
        private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
        private var rotationObservations: [NSKeyValueObservation] = []
        private weak var previewLayer: AVCaptureVideoPreviewLayer?
        private var currentPosition: AVCaptureDevice.Position = .back
        private var cancelled = false
        private var lastCaptureRequest = 0
        private var lastFocusRequest = 0
        private let sessionQueue = DispatchQueue(
            label: "platon.progress-camera.session", qos: .userInitiated)

        init(onPhoto: @escaping (UIImage) -> Void,
             onError: @escaping () -> Void,
             onDenied: @escaping (String) -> Void) {
            self.onPhoto = onPhoto
            self.onError = onError
            self.onDenied = onDenied
        }

        func start(in view: ProgressPreviewView, position: AVCaptureDevice.Position) {
            currentPosition = position
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                configure(in: view, position: position)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    guard let self, !cancelled else { return }
                    if granted {
                        DispatchQueue.main.async { [weak self] in
                            guard let self, !cancelled else { return }
                            self.configure(in: view, position: self.currentPosition)
                        }
                    } else {
                        reportDenied(Self.cameraOffMessage)
                    }
                }
            default:
                reportDenied(Self.cameraOffMessage)
            }
        }

        func apply(position: AVCaptureDevice.Position,
                   captureRequest: Int,
                   focusRequest: Int,
                   focusPoint: CGPoint,
                   in view: ProgressPreviewView) {
            if position != currentPosition {
                currentPosition = position
                switchCamera(to: position, in: view)
            }
            if focusRequest != lastFocusRequest {
                lastFocusRequest = focusRequest
                focus(at: focusPoint, in: view)
            }
            if captureRequest != lastCaptureRequest {
                lastCaptureRequest = captureRequest
                capturePhoto()
            }
        }

        func teardown() {
            cancelled = true
            rotationObservations.forEach { $0.invalidate() }
            rotationObservations = []
            rotationCoordinator = nil
            previewLayer = nil
            guard let running = session else { return }
            session = nil
            photoOutput = nil
            device = nil
            sessionQueue.async {
                running.stopRunning()
            }
        }

        private func configure(in view: ProgressPreviewView, position: AVCaptureDevice.Position) {
            guard !cancelled,
                  let device = AVCaptureDevice.default(
                    .builtInWideAngleCamera, for: .video, position: position),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                reportDenied(Self.cameraUnavailableMessage)
                return
            }
            let session = AVCaptureSession()
            session.sessionPreset = .photo
            let photoOutput = AVCapturePhotoOutput()
            guard session.canAddInput(input),
                  session.canAddOutput(photoOutput),
                  let previewLayer = view.previewLayer else {
                reportDenied(Self.cameraUnavailableMessage)
                return
            }
            session.addInput(input)
            session.addOutput(photoOutput)
            previewLayer.session = session
            previewLayer.videoGravity = .resizeAspectFill
            self.session = session
            self.photoOutput = photoOutput
            self.device = device
            self.previewLayer = previewLayer
            installRotationCoordinator(device: device, previewLayer: previewLayer)
            applyMirroring(previewLayer.connection, mirrored: position == .front)
            applyMirroring(photoOutput.connection(with: .video), mirrored: position == .front)
            sessionQueue.async { [weak self] in
                guard let self, session === self.session else { return }
                session.startRunning()
            }
        }

        private func switchCamera(to position: AVCaptureDevice.Position, in view: ProgressPreviewView) {
            guard let session else { return }
            sessionQueue.async { [weak self] in
                guard let self, session === self.session, !cancelled,
                      let newDevice = AVCaptureDevice.default(
                        .builtInWideAngleCamera, for: .video, position: position),
                      let newInput = try? AVCaptureDeviceInput(device: newDevice) else {
                    return
                }
                let oldInputs = session.inputs
                session.beginConfiguration()
                for oldInput in oldInputs {
                    session.removeInput(oldInput)
                }
                if session.canAddInput(newInput) {
                    session.addInput(newInput)
                } else {
                    // Never leave the session input-less:
                    // put the old camera back.
                    for oldInput in oldInputs where session.canAddInput(oldInput) {
                        session.addInput(oldInput)
                    }
                }
                session.commitConfiguration()
                DispatchQueue.main.async { [weak self] in
                    guard let self, !cancelled else { return }
                    device = newDevice
                    if let previewLayer = view.previewLayer {
                        self.previewLayer = previewLayer
                        installRotationCoordinator(
                            device: newDevice, previewLayer: previewLayer)
                    }
                    applyMirroring(view.previewLayer?.connection, mirrored: position == .front)
                    applyMirroring(photoOutput?.connection(with: .video), mirrored: position == .front)
                }
            }
        }

        /// Patch 622 (user, Dec 29, 2026): back-camera
        /// preview arrived rotated 90 degrees — the person
        /// sideways in a portrait frame. The old code set
        /// a hardcoded 90-degree angle once during setup,
        /// before the preview connection was live, so it
        /// never landed. Apple's rotation coordinator
        /// reports the correct preview and capture angles
        /// for the active camera and keeps reporting them
        /// as they change; observing it (initial value
        /// included) applies the angle whenever the
        /// connection exists, front and back alike, so
        /// the preview and the captured photo are both
        /// upright in this portrait-only app.
        private func installRotationCoordinator(
            device: AVCaptureDevice,
            previewLayer: AVCaptureVideoPreviewLayer
        ) {
            rotationObservations.forEach { $0.invalidate() }
            let coordinator = AVCaptureDevice.RotationCoordinator(
                device: device, previewLayer: previewLayer)
            rotationCoordinator = coordinator
            rotationObservations = [
                coordinator.observe(
                    \.videoRotationAngleForHorizonLevelPreview,
                    options: [.initial, .new]
                ) { [weak self] _, change in
                    guard let angle = change.newValue else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !cancelled else { return }
                        applyRotationAngle(angle, to: previewLayer.connection)
                    }
                },
                coordinator.observe(
                    \.videoRotationAngleForHorizonLevelCapture,
                    options: [.initial, .new]
                ) { [weak self] _, change in
                    guard let angle = change.newValue else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !cancelled else { return }
                        applyRotationAngle(
                            angle, to: photoOutput?.connection(with: .video))
                    }
                },
            ]
        }

        private func applyRotationAngle(
            _ angle: CGFloat, to connection: AVCaptureConnection?
        ) {
            guard let connection,
                  connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }

        /// The front camera mirrors like a mirror — what
        /// you frame is what lands in the slot; the back
        /// camera never mirrors.
        private func applyMirroring(_ connection: AVCaptureConnection?, mirrored: Bool) {
            guard let connection, connection.isVideoMirroringSupported else { return }
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }

        private func focus(at layerPoint: CGPoint, in view: ProgressPreviewView) {
            guard let device, let previewLayer = view.previewLayer else { return }
            let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: layerPoint)
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported,
                   device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported,
                   device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                // Focus is best-effort; a lock failure must
                // never take the camera down.
            }
        }

        private func capturePhoto() {
            guard let photoOutput else {
                reportError()
                return
            }
            // The session takes a beat to start (the black
            // first frame in Michael's video); a shutter
            // tap in that window waits for it instead of
            // failing.
            sessionQueue.async { [weak self] in
                guard let self, !cancelled else { return }
                if session?.isRunning != true {
                    session?.startRunning()
                }
                guard session?.isRunning == true else {
                    reportError()
                    return
                }
                let settings = AVCapturePhotoSettings()
                settings.flashMode = photoOutput.supportedFlashModes.contains(.auto) ? .auto : .off
                photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }

        func photoOutput(
            _ output: AVCapturePhotoOutput,
            didFinishProcessingPhoto photo: AVCapturePhoto,
            error: Error?
        ) {
            guard !cancelled else { return }
            guard error == nil,
                  let data = photo.fileDataRepresentation(),
                  let image = UIImage(data: data) else {
                reportError()
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !cancelled else { return }
                onPhoto(image)
            }
        }

        private func reportError() {
            DispatchQueue.main.async { [weak self] in
                guard let self, !cancelled else { return }
                onError()
            }
        }

        private func reportDenied(_ message: String) {
            DispatchQueue.main.async { [weak self] in
                guard let self, !cancelled else { return }
                onDenied(message)
            }
        }
    }
}

private final class ProgressPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
}


/// Patch 471 (user, Dec 23, 2026): Body measurements —
/// mockup A. Patch 475 (same day): no longer always open
/// on the Progress tab — it sits behind its Bonus
/// tracking pill, same as Progress photos, and this is
/// the pushed page's content (the chrome carries the
/// title, the pill carries the subline, so neither
/// repeats here). Patch 476 (same day): the General /
/// Favorites segment is gone — he asked where Favorites
/// even came from — so the page is just the measurement
/// cards flanking the character, Waist-Hip Ratio
/// underneath, and the character is centered against
/// the card columns instead of pinned to the top with
/// dead space under his feet. Values are the
/// latest reading per site across progress entries (sites
/// can come from different dates, like the reference);
/// stored tape values stay inches, display follows the
/// profile's length preference. Tapping a card opens the
/// ruler sheet to add or change that measurement. A
/// separate struct, never inline in the tab body:
/// view-type depth (Patch 100.8).
private struct BodyMeasurementsSection: View {
    var photoSets: [ProgressPhotoSet]
    var profile: Profile?
    /// Patch 596: History pill (top-right, mockup B)
    /// pushes the dated entries list.
    var onOpenHistory: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @State private var editingSite: String?
    /// Patch 605 (user, Dec 28, 2026): the info circle
    /// on the Waist-Hip card — he did not know what
    /// "lower-risk" meant, so the card explains itself.
    @State private var showWaistHipInfo = false

    /// Patch 604 (user, Dec 28, 2026, voice): his exact
    /// measuring order, dictated step by step — Neck,
    /// Shoulder, Chest, Waist, Abdomen, Hip, then the
    /// whole left leg (L-Thigh, L-Calf), the whole right
    /// leg (R-Thigh, R-Calf), the whole left arm
    /// (L-Forearm, L-Bicep), and the whole right arm
    /// last (R-Forearm, R-Bicep). Supersedes Patch 472's
    /// order, which paired both thighs, both calves,
    /// both forearms, then both biceps. Cards still read
    /// across the rows, left card then right card (603
    /// layout untouched): left column holds the odd
    /// steps, right column the even steps, and the last
    /// two steps keep the bottom row — so each row now
    /// reads as one limb. Display order only: stored
    /// site names and readings never change.
    private static let leftSites = ["Neck", "Chest", "Abdomen", "L-Thigh", "R-Thigh", "L-Forearm"]
    private static let rightSites = ["Shoulder", "Waist", "Hip", "L-Calf", "R-Calf", "L-Bicep"]
    private static let bottomSites = ["R-Forearm", "R-Bicep"]
    /// Canonical measuring order, first to last. Drives
    /// the card grid, the ruler/tape Next sequence
    /// (MeasurementEditSheet receives this list) and the
    /// History entry rows, so every surface walks the
    /// body the same way he does.
    static let allSites = [
        "Neck", "Shoulder", "Chest", "Waist", "Abdomen", "Hip",
        "L-Thigh", "L-Calf", "R-Thigh", "R-Calf",
        "L-Forearm", "L-Bicep", "R-Forearm", "R-Bicep",
    ]

    private var useMetricLength: Bool { profile?.unitsLength == .centimeters }
    private var unitLabel: String { useMetricLength ? "cm" : "inch" }
    /// Patch 603 (mockup B, user pick Dec 28, 2026):
    /// two-row cards — label + delta chip on the top
    /// row, value below with the full unit. The chip
    /// no longer shares the value's row, so Patch 597's
    /// shortened "in" beside a chip is retired; the
    /// widest reading (Shoulder 42.16 inch) gets the
    /// full card width and never shrinks.

    /// Latest reading for a site, in inches, with its date.
    /// photoSets arrive newest-first; a stored "cm" value
    /// (CSV import) converts to inches, never double-counted.
    private func latest(_ site: String) -> (inches: Double, date: Date)? {
        for set in photoSets {
            if let tape = set.tapeMeasurements.first(where: { $0.site == site }) {
                let average = (tape.first + tape.second) / 2
                let inches = tape.unit == "cm" ? cmToInches(average) : average
                if inches > 0 { return (inches, set.date) }
            }
        }
        return nil
    }

    private func displayText(_ site: String) -> String {
        guard let reading = latest(site) else { return "—" }
        let shown = useMetricLength ? inchesToCm(reading.inches) : reading.inches
        return String(format: "%.2f", shown)
    }

    /// Patch 596 (user pick B, Dec 28, 2026): inline
    /// change vs the previous entry, right of the value.
    /// Entries are the dated sets carrying at least one
    /// body-measurement site, newest first (photoSets
    /// arrive that way). A site missing from the latest
    /// or the previous entry gets no chip — never a
    /// quiet comparison against an older date than the
    /// caption names. Colour was neutral in Patch 596;
    /// Patch 604 colours the chip by site (see
    /// deltaTone) — the sign still shows, so colour is
    /// never the only meaning.
    private var measurementEntries: [ProgressPhotoSet] {
        photoSets.filter { set in
            set.tapeMeasurements.contains {
                Self.allSites.contains($0.site) && ($0.first + $0.second) / 2 > 0
            }
        }
    }

    private func readingInches(in set: ProgressPhotoSet, site: String) -> Double? {
        guard let tape = set.tapeMeasurements.first(where: { $0.site == site }) else { return nil }
        let average = (tape.first + tape.second) / 2
        let inches = tape.unit == "cm" ? cmToInches(average) : average
        return inches > 0 ? inches : nil
    }

    /// Signed two-decimal change in display units:
    /// "+0.01", "-0.01", plain "0.00" for no change
    /// (a change that rounds to zero shows no sign).
    static func deltaText(_ delta: Double) -> String {
        if abs(delta) < 0.005 { return "0.00" }
        return String(format: "%+.2f", delta)
    }

    /// Patch 601 (display defence only): the comparison
    /// entry is the first entry on a strictly earlier
    /// day than the latest — never a same-day duplicate,
    /// so chips can never read Dec 28 vs Dec 28. Normal
    /// distinct days compare exactly as before.
    private func distinctPreviousEntry(in entries: [ProgressPhotoSet]) -> ProgressPhotoSet? {
        guard let current = entries.first else { return nil }
        return entries.first { $0.date.dayStart < current.date.dayStart }
    }

    /// Signed change for a site in inches (Patch 604:
    /// the value, not just its text, so the chip colour
    /// reads the same number the sign shows).
    private func deltaValue(for site: String) -> Double? {
        let entries = measurementEntries
        guard let currentEntry = entries.first,
              let previousEntry = distinctPreviousEntry(in: entries),
              let current = readingInches(in: currentEntry, site: site),
              let previous = readingInches(in: previousEntry, site: site)
        else { return nil }
        return current - previous
    }

    private func deltaShownText(_ deltaInches: Double) -> String {
        let shown = useMetricLength ? inchesToCm(deltaInches) : deltaInches
        return Self.deltaText(shown)
    }

    /// Patch 604 (user correction, Dec 28, 2026): chip
    /// colour is SITE-based, never goal-based — the same
    /// reading means the same thing on a cut, in
    /// maintenance, and on a bulk. Down-is-good sites
    /// (Neck, Waist, Abdomen, Hip — the fat-carrying
    /// tape sites) read green when smaller, red when
    /// bigger. Every muscle site (Shoulder, Chest, both
    /// thighs, calves, forearms, biceps) reads green
    /// when bigger, red when smaller — so a shrinking
    /// bicep is red even on a cut, never painted as a
    /// win. Any change that shows as 0.00 is neutral
    /// grey; every shown nonzero change colours, no
    /// dead band. Tokens are the Patch 561
    /// contrast-checked volt/danger and their soft chip
    /// fills; no new colours.
    enum DeltaTone {
        case good, bad, neutral
    }

    static let downIsGoodSites: Set<String> = [
        "Neck", "Waist", "Abdomen", "Hip",
    ]

    static func deltaTone(delta: Double,
                          downIsGood: Bool) -> DeltaTone {
        if abs(delta) < 0.005 { return .neutral }
        let movingDown = delta < 0
        return movingDown == downIsGood ? .good : .bad
    }

    static func deltaInk(_ tone: DeltaTone) -> Color {
        switch tone {
        case .good: return PlatonColor.volt
        case .bad: return PlatonColor.danger
        case .neutral: return PlatonColor.muted
        }
    }

    /// Soft chip fill per tone; neutral keeps whichever
    /// surface the chip already sat on, so a 0.00 chip
    /// looks exactly as it did before Patch 604.
    static func deltaFill(_ tone: DeltaTone, neutral: Color) -> Color {
        switch tone {
        case .good: return PlatonColor.voltSoft
        case .bad: return PlatonColor.dangerSoft
        case .neutral: return neutral
        }
    }

    /// Plain words for VoiceOver, so the site meaning is
    /// spoken, not colour-only.
    static func deltaToneWords(_ tone: DeltaTone) -> String {
        switch tone {
        case .good: return "moving the right way"
        case .bad: return "moving the wrong way"
        case .neutral: return "unchanged"
        }
    }

    /// Waist-Hip change, only when both entries carry
    /// both Waist and Hip (same no-chip rule).
    private var waistHipDeltaValue: Double? {
        let entries = measurementEntries
        guard let currentEntry = entries.first,
              let previousEntry = distinctPreviousEntry(in: entries),
              let waist = readingInches(in: currentEntry, site: "Waist"),
              let hip = readingInches(in: currentEntry, site: "Hip"), hip > 0,
              let prevWaist = readingInches(in: previousEntry, site: "Waist"),
              let prevHip = readingInches(in: previousEntry, site: "Hip"), prevHip > 0
        else { return nil }
        return waist / hip - prevWaist / prevHip
    }

    /// Caption naming the comparison date — never
    /// assumed to be "last week". First entry says so;
    /// no entry, no caption.
    private var comparisonCaption: String? {
        let entries = measurementEntries
        guard let latestEntry = entries.first else { return nil }
        let latestDate = latestEntry.date.formatted(date: .abbreviated, time: .omitted)
        // Patch 601: caption names the same distinct-day
        // previous entry the chips compare against.
        guard let previousEntry = distinctPreviousEntry(in: entries) else {
            return "First entry · \(latestDate) — changes appear after your next entry"
        }
        let previousDate = previousEntry.date.formatted(date: .abbreviated, time: .omitted)
        // Patch 604: the caption names the site rule the
        // chip colours follow, so green/red never reads
        // as a mystery judgement.
        return "\(latestDate) · changes vs \(previousDate) · green = waist down, muscle up"
    }

    /// The inline chip (mockup B), coloured by site
    /// since Patch 604; neutral keeps the old look.
    private func deltaChip(_ text: String, tone: DeltaTone) -> some View {
        Text(text)
            .platonFont(PlatonType.caption, weight: .semibold)
            .foregroundStyle(Self.deltaInk(tone))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            // Patch 597 (fit): tighter chip padding so
            // value + unit + chip fit the side cards
            // without the value shrinking first.
            .padding(.horizontal, PlatonLayout.space4)
            .padding(.vertical, PlatonLayout.space2)
            .background(Self.deltaFill(tone, neutral: PlatonColor.surface))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
    }

    var body: some View {
        PlatonCard {
            VStack(spacing: PlatonLayout.gap) {
                // Patch 596: caption left (comparison date
                // named), History pill top-right — visible
                // the second the page opens, no scrolling.
                HStack(alignment: .center, spacing: PlatonLayout.space10) {
                    if let comparisonCaption {
                        Text(comparisonCaption)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Button { onOpenHistory() } label: {
                        HStack(spacing: PlatonLayout.space4) {
                            Image(systemName: "clock.arrow.circlepath")
                            Text("History")
                        }
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                        .padding(.horizontal, PlatonLayout.space10)
                        .frame(minHeight: 44)
                        .background(PlatonColor.surfaceSecondary)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Measurement history")
                }
                measurementsLayout
                waistHipCard
            }
        }
        // Patch 605: same native info pattern as the
        // Progress tiles / check-in confidence info
        // (Patch 568) — alert, Done, no custom chrome.
        .overlay {
            Color.clear.platonDialogHost()
                .platonNativeInfo(
                    isPresented: $showWaistHipInfo,
                    title: "About these numbers",
                    message: waistHipInfoText,
                    buttonLabel: "Done",
                    clear: { showWaistHipInfo = false })
        }
        .sheet(item: Binding(
            get: { editingSite.map { MeasurementSiteChoice(site: $0) } },
            set: { editingSite = $0?.site }
        )) { choice in
            MeasurementEditSheet(
                startSite: choice.site,
                sites: Self.allSites,
                readings: Dictionary(uniqueKeysWithValues:
                    Self.allSites.compactMap { site in
                        latest(site).map { (site, $0.inches) }
                    }),
                readingDates: Dictionary(uniqueKeysWithValues:
                    Self.allSites.compactMap { site in
                        latest(site).map { (site, $0.date) }
                    }),
                useMetricLength: useMetricLength,
                onSave: { site, inches, date in
                    save(site: site, inches: inches, date: date)
                })
        }
    }

    private var measurementsLayout: some View {
        // Patch 605 (mockup B, user pick Dec 28, 2026):
        // Patch 603 over-tightened — the cards squeezed
        // while a big dead gap sat above the tab pill.
        // The gap is redistributed: row gaps space6 ->
        // space8 and cards 52 -> 57pt (below), so the
        // page fills the screen and ends right above
        // the tab pill, never clipped by it, with
        // worst-case change chips present. Spacing
        // only, locked type scale untouched.
        VStack(spacing: PlatonLayout.space8) {
            // Patch 476: center alignment, not top — the
            // character is shorter than the six card rows,
            // so top alignment pinned his head to the first
            // row and left the dead space under his feet
            // ("looks weird at the top"). Centered, the
            // space splits evenly above and below him, and
            // the frame centers him in his column too.
            HStack(alignment: .center, spacing: PlatonLayout.space8) {
                VStack(spacing: PlatonLayout.space8) {
                    ForEach(Self.leftSites, id: \.self) { site in
                        measurementCard(site)
                    }
                }
                Image("character-figure-front")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityHidden(true)
                VStack(spacing: PlatonLayout.space8) {
                    ForEach(Self.rightSites, id: \.self) { site in
                        measurementCard(site)
                    }
                }
            }
            // Patch 604: the last two steps of his order
            // (R-Forearm, R-Bicep — the whole right arm)
            // keep the bottom row under the character.
            // Patch 606 (user, Dec 28, 2026 screenshot):
            // "Right forearm bicep and right bicep should
            // look like the other ones. (The size of
            // their boxes)" — the two-card row stretched
            // each card to half the page while every
            // other card is one of three columns beside
            // the character. The bottom row now mirrors
            // that same three-column structure — card,
            // character-width clear column, card — so
            // R-Forearm sits under the left column and
            // R-Bicep under the right column at exactly
            // the same box size as the other twelve.
            // Width only: card height, row spacing and
            // the Patch 605 fill above the tab pill are
            // untouched.
            HStack(spacing: PlatonLayout.space8) {
                VStack(spacing: PlatonLayout.space8) {
                    measurementCard(Self.bottomSites[0])
                }
                Color.clear
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                VStack(spacing: PlatonLayout.space8) {
                    measurementCard(Self.bottomSites[1])
                }
            }
        }
    }

    private func measurementCard(_ site: String) -> some View {
        let deltaInches = deltaValue(for: site)
        let tone = deltaInches.map {
            Self.deltaTone(
                delta: $0,
                downIsGood: Self.downIsGoodSites.contains(site))
        }
        return Button { editingSite = site } label: {
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                // Patch 603 (mockup B, user pick Dec 28,
                // 2026): top row is label + delta chip,
                // value below — the chip never crowds or
                // shrinks the number, at any reading.
                HStack(alignment: .center, spacing: PlatonLayout.space4) {
                    Text(site)
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if let deltaInches, let tone {
                        deltaChip(deltaShownText(deltaInches), tone: tone)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space3) {
                    Text(displayText(site))
                        .platonFont(PlatonType.title3, weight: .bold)
                        .foregroundStyle(PlatonColor.text)
                        .monospacedDigit()
                        .lineLimit(1)
                    Text(unitLabel)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, PlatonLayout.space6)
            // Patch 597 (fit): space11 -> space8 buys
            // 6pt of content width in the narrow side
            // cards; bicep row shares the card, same
            // padding, so the grid stays uniform.
            .padding(.horizontal, PlatonLayout.space8)
            // Patch 605: 52 -> 57, part of spreading
            // the dead bottom gap through the page.
            .frame(minHeight: 57)
            .background(PlatonColor.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                    .stroke(PlatonColor.glassLine, lineWidth: 1)
            )
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("\(site), \(displayText(site)) \(unitLabel)\(deltaInches.map { ", change \(deltaShownText($0)) vs previous entry, \(Self.deltaToneWords(tone ?? .neutral))" } ?? ""). Tap to change.")
    }

    /// Waist ÷ hip from the latest readings, with the
    /// sex-specific lower-risk line (under 0.90 men,
    /// under 0.85 women) marked on the bar — not the
    /// reference's bands, which did not match its own
    /// number. V-taper (shoulder ÷ waist) rides below
    /// when both readings exist.
    @ViewBuilder
    private var waistHipCard: some View {
        let waist = latest("Waist")?.inches
        let hip = latest("Hip")?.inches
        let shoulder = latest("Shoulder")?.inches
        VStack(spacing: PlatonLayout.space6) {
            Text("Waist-Hip Ratio")
                .platonFont(PlatonType.body, weight: .bold)
            if let waist, let hip, hip > 0 {
                let ratio = waist / hip
                let threshold = profile?.sex == .female ? 0.85 : 0.90
                HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space6) {
                    Text(String(format: "%.2f", ratio))
                        .platonFont(PlatonType.hero, weight: .bold)
                        .foregroundStyle(PlatonColor.accent)
                        .monospacedDigit()
                        .platonRollingNumber(value: ratio)
                    // Patch 596: ratio change inline too.
                    // Patch 604: site rule — a lower ratio
                    // is the good direction, so down reads
                    // green, up reads red.
                    if let waistHipDeltaValue {
                        deltaChip(
                            Self.deltaText(waistHipDeltaValue),
                            tone: Self.deltaTone(
                                delta: waistHipDeltaValue,
                                downIsGood: true))
                    }
                }
                ratioBar(ratio: ratio, threshold: threshold)
            } else {
                Text("Add Waist and Hip to see your ratio")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            // Patch 605 (mockup B, user pick Dec 28,
            // 2026): the cramped one-line summary becomes
            // three mini-stat columns under the bar —
            // Lower-risk | V-taper | Est. body fat —
            // each label over its value, hairline
            // dividers between. Patch 474: the Navy
            // estimate is shown as an estimate only; it
            // never overwrites a DEXA or a saved entry
            // percent. A stat with no readings shows an
            // honest dash, never a confident zero.
            waistHipMiniStats(waist: waist, hip: hip, shoulder: shoulder)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, PlatonLayout.space10)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
        // Patch 605 (user, Dec 28, 2026): a little
        // information circle, top-right of the whole
        // card, because "lower-risk" meant nothing to
        // him. Top-right (not next to "Lower-risk")
        // because it explains every number on the
        // card — ratio, lower-risk, V-taper and
        // estimated body fat. Caption-size glyph
        // (his pick from the side-by-side mockup:
        // left placement, right size), muted ink,
        // invisible 44pt hit target; it overlays the
        // title row's empty corner so it adds no
        // height to the page.
        .overlay(alignment: .topTrailing) {
            Button {
                showWaistHipInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .platonFont(PlatonType.caption, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: PlatonLayout.hitTarget,
                           height: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("About Waist-Hip Ratio, lower-risk, V-taper and estimated body fat")
        }
    }

    /// Patch 605 (mockup B): the three mini-stats under
    /// the ratio bar. Threshold logic is the card's
    /// existing one (under 0.90 men, under 0.85
    /// women) — no new thresholds. V-taper is
    /// shoulder divided by waist; estimated body fat
    /// is the Navy tape estimate (Patch 474).
    private func waistHipMiniStats(waist: Double?, hip: Double?, shoulder: Double?) -> some View {
        let threshold = profile?.sex == .female ? 0.85 : 0.90
        let vTaperText: String = {
            guard let waist, let shoulder, waist > 0 else { return "—" }
            return String(format: "%.2f", shoulder / waist)
        }()
        let bodyFatText: String = {
            guard let waist, let neck = latest("Neck")?.inches,
                  let height = profile?.heightInches,
                  let estimate = navyBodyFatPercent(
                      waist: waist, neck: neck, height: height,
                      hip: hip,
                      isFemale: profile?.sex == .female)
            else { return "—" }
            return "~\(String(format: "%.1f", estimate))%"
        }()
        return HStack(alignment: .top, spacing: PlatonLayout.space8) {
            waistHipMiniStat(
                label: "Lower-risk",
                value: "under \(String(format: "%.2f", threshold))")
            waistHipMiniStatDivider
            waistHipMiniStat(label: "V-taper", value: vTaperText)
            waistHipMiniStatDivider
            waistHipMiniStat(label: "Est. body fat", value: bodyFatText)
        }
        .frame(maxWidth: .infinity)
    }

    private func waistHipMiniStat(label: String, value: String) -> some View {
        VStack(spacing: PlatonLayout.space2) {
            Text(label)
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .platonFont(PlatonType.body, weight: .bold)
                .foregroundStyle(PlatonColor.text)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var waistHipMiniStatDivider: some View {
        Rectangle()
            .fill(PlatonColor.glassLine)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    /// Patch 605: plain-English explanation behind the
    /// info circle. Thresholds are the card's existing
    /// ones; when a ratio exists the text names where
    /// it sits against the line, honestly — above the
    /// line is never called lower-risk.
    private var waistHipInfoText: String {
        let isFemale = profile?.sex == .female
        let threshold = isFemale ? 0.85 : 0.90
        let thresholdText = String(format: "%.2f", threshold)
        var lines: [String] = []
        var ratioLine = "Waist-Hip Ratio is your waist measurement divided by your hip measurement. "
        ratioLine += "Under \(thresholdText) for \(isFemale ? "women" : "men") is the lower-risk range — it means less of your size is carried around the middle, which is the pattern linked with lower health risk. "
        if let waist = latest("Waist")?.inches,
           let hip = latest("Hip")?.inches, hip > 0 {
            let ratio = waist / hip
            let ratioText = String(format: "%.2f", ratio)
            ratioLine += ratio < threshold
                ? "Yours is currently \(ratioText), inside that range."
                : "Yours is currently \(ratioText), above the \(thresholdText) line — a smaller waist or bigger hips brings it down. It is a guide, not a diagnosis."
        } else {
            ratioLine += "Add Waist and Hip measurements to see yours."
        }
        lines.append(ratioLine)
        lines.append("V-taper is your shoulder measurement divided by your waist. Higher means your shoulders are wider compared with your waist.")
        lines.append("Estimated body fat is the Navy tape estimate from your waist, neck and height\(isFemale ? ", plus hip," : ""). It is a rough estimate from measurements, not a scan — a DEXA measures it directly.")
        return lines.joined(separator: "\n\n")
    }

    /// Bar spanning 0.70–1.10: volt under the threshold,
    /// amber at/over it, marker at the ratio.
    private func ratioBar(ratio: Double, threshold: Double) -> some View {
        let low = 0.70
        let high = 1.10
        let thresholdFraction = (threshold - low) / (high - low)
        let markerFraction = min(max((ratio - low) / (high - low), 0), 1)
        return GeometryReader { geometry in
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    Capsule().fill(PlatonColor.volt)
                        .frame(width: geometry.size.width * CGFloat(thresholdFraction))
                    Capsule().fill(PlatonColor.amber)
                }
                .frame(height: 8)
                Circle()
                    .fill(PlatonColor.surface)
                    .overlay(Circle().stroke(PlatonColor.accent, lineWidth: 2))
                    .frame(width: 16, height: 16)
                    .offset(x: geometry.size.width * CGFloat(markerFraction) - 8)
            }
        }
        .frame(height: 16)
        .padding(.horizontal, PlatonLayout.space8)
    }

    /// Writes one measurement onto the progress entry for
    /// that date (creating a measurements-only entry when
    /// none exists), replacing that site's reading there.
    /// Patch 516: returns the checked-save result so the
    /// sheet stays open on failure instead of closing as
    /// if the reading saved (the shared save alert still
    /// surfaces through MainTabView).
    @discardableResult
    private func save(site: String, inches: Double?, date: Date) -> Bool {
        let day = date.dayStart
        let set = photoSets.first { $0.date.dayStart == day }
            ?? ProgressPhotoSet(date: day)
        if set.modelContext == nil { modelContext.insert(set) }
        var tapes = set.tapeMeasurements
        tapes.removeAll { $0.site == site }
        if let inches, inches > 0 {
            tapes.append(TapeMeasurement(
                site: site, first: inches, second: inches, unit: "in"))
        }
        set.tapeMeasurements = tapes
        // A brand-new entry left with nothing in it (the
        // measurement was cleared) does not stay behind.
        if set.photoFilenames.isEmpty, tapes.isEmpty, set.bodyFatPct == nil {
            modelContext.delete(set)
        }
        return modelContext.platonSaveChecked()
    }
}


/// Patch 596 (user pick B, Dec 28, 2026): measurement
/// history — the dated entries that already exist,
/// newest first, each site's value with its inline
/// change vs the entry before it (mockup panel C).
/// Latest is marked; Edit opens the existing
/// progress-entry form for that entry, so editing an
/// old entry recomputes every chip and deleting the
/// latest falls back to the one before it. Display
/// only: no entry is created, moved, or rewritten.
/// A separate struct, never inline in the destination
/// switch: view-type depth (Patch 100.8).
private struct MeasurementHistoryView: View {
    var photoSets: [ProgressPhotoSet]
    var profile: Profile?
    var onOpenForm: (PersistentIdentifier?) -> Void

    private var useMetricLength: Bool { profile?.unitsLength == .centimeters }
    private var unitLabel: String { useMetricLength ? "cm" : "inch" }

    /// Dated sets carrying at least one body-measurement
    /// site, newest first (photoSets arrive that way).
    private var entries: [ProgressPhotoSet] {
        photoSets.filter { set in
            set.tapeMeasurements.contains {
                BodyMeasurementsSection.allSites.contains($0.site)
                    && ($0.first + $0.second) / 2 > 0
            }
        }
    }

    private func readingInches(in set: ProgressPhotoSet, site: String) -> Double? {
        guard let tape = set.tapeMeasurements.first(where: { $0.site == site }) else { return nil }
        let average = (tape.first + tape.second) / 2
        let inches = tape.unit == "cm" ? cmToInches(average) : average
        return inches > 0 ? inches : nil
    }

    /// Patch 601 (display defence only): an entry
    /// compares against the first entry on a strictly
    /// earlier day — never a same-day duplicate, so a
    /// card can never read "Changes vs" its own date.
    /// Normal distinct days compare exactly as before.
    private func distinctPreviousEntry(before set: ProgressPhotoSet) -> ProgressPhotoSet? {
        entries.first { $0.date.dayStart < set.date.dayStart }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if entries.isEmpty {
                PlatonEmptyState(
                    icon: "ruler",
                    title: "No measurements yet",
                    message: "Your dated measurement entries will show up here once you add one."
                )
                .padding(.top, PlatonLayout.space8)
            } else {
                ForEach(Array(entries.enumerated()), id: \.element.persistentModelID) { index, set in
                    entryCard(set, previous: distinctPreviousEntry(before: set),
                              isLatest: index == 0)
                }
            }
        }
    }

    private func entryCard(_ set: ProgressPhotoSet, previous: ProgressPhotoSet?,
                           isLatest: Bool) -> some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.surface,
                   verticalPadding: 16, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                HStack(spacing: PlatonLayout.space10) {
                    Text(set.date.formatted(date: .abbreviated, time: .omitted))
                        .platonFont(PlatonType.body, weight: .bold)
                        .foregroundStyle(PlatonColor.text)
                        .lineLimit(1)
                    if isLatest {
                        Text("Latest")
                            .platonFont(PlatonType.caption, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.horizontal, PlatonLayout.space6)
                            .padding(.vertical, PlatonLayout.space2)
                            .background(PlatonColor.surfaceSecondary)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
                    }
                    Spacer(minLength: 0)
                    Button { onOpenForm(set.persistentModelID) } label: {
                        HStack(spacing: PlatonLayout.space3) {
                            Text("Edit")
                            Image(systemName: "chevron.right")
                        }
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Edit entry from \(set.date.formatted(date: .abbreviated, time: .omitted))")
                }
                if let previous {
                    // Patch 604: same site-coloured chips
                    // as the main cards; caption names the
                    // site rule here too.
                    Text("Changes vs \(previous.date.formatted(date: .abbreviated, time: .omitted)) · green = waist down, muscle up")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                ForEach(BodyMeasurementsSection.allSites, id: \.self) { site in
                    if let inches = readingInches(in: set, site: site) {
                        siteRow(site: site, inches: inches,
                                previousInches: previous.flatMap {
                                    readingInches(in: $0, site: site)
                                })
                    }
                }
            }
        }
    }

    private func siteRow(site: String, inches: Double,
                         previousInches: Double?) -> some View {
        let shown = useMetricLength ? inchesToCm(inches) : inches
        return HStack(spacing: PlatonLayout.space10) {
            Text(site)
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.accent)
                .lineLimit(1)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space6) {
                Text(String(format: "%.2f", shown))
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text(unitLabel)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if let previousInches {
                    let deltaInches = inches - previousInches
                    let deltaShown = useMetricLength
                        ? inchesToCm(deltaInches) : deltaInches
                    let tone = BodyMeasurementsSection.deltaTone(
                        delta: deltaInches,
                        downIsGood: BodyMeasurementsSection
                            .downIsGoodSites.contains(site))
                    Text(BodyMeasurementsSection.deltaText(deltaShown))
                        .platonFont(PlatonType.caption, weight: .semibold)
                        .foregroundStyle(BodyMeasurementsSection.deltaInk(tone))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, PlatonLayout.space6)
                        .padding(.vertical, PlatonLayout.space2)
                        .background(BodyMeasurementsSection.deltaFill(
                            tone, neutral: PlatonColor.surfaceSecondary))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
                }
            }
        }
        .padding(.top, PlatonLayout.space10)
    }
}

/// Identifiable wrapper so the edit sheet can use
/// `sheet(item:)` with a plain site name.
private struct MeasurementSiteChoice: Identifiable {
    var site: String
    var id: String { site }
}

/// Patch 474 (user, Dec 23, 2026): measurement input,
/// mockup A — ruler, then Next. Tapping a card opens the
/// ruler for that site; Next saves it and walks to the
/// next site in measuring order (Patch 604: Neck first,
/// R-Bicep last), Skip moves on without saving, and Confirm —
/// where mockup A had pin-to-favorites, which he asked
/// to remove — saves just this one and closes, so
/// measuring only your neck never drags you through
/// the other thirteen. The date is the measuring
/// session's date (today unless changed) and carries
/// across Next steps; each step saves as it goes, so
/// closing halfway keeps what was entered.
private struct MeasurementEditSheet: View {
    var startSite: String
    /// Every site in measuring order (Patch 604).
    var sites: [String]
    var useMetricLength: Bool
    /// (site, inches or nil to clear, date) -> saved?
    /// Patch 516: false keeps the sheet on this site.
    var onSave: (String, Double?, Date) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var value: Double
    @State private var date: Date
    /// Patch 483 (user, Dec 23, 2026): latest reading
    /// per site, inches — the tape starts where he
    /// measured last time (Abdomen 30.30 today means
    /// 30.30 when he opens Abdomen next week), never
    /// back at a default. State, not a frozen snapshot:
    /// a reading saved during this walk updates the
    /// memory at once, so the tape can never restart
    /// from a value older than one he just confirmed.
    @State private var readings: [String: Double]
    /// Date of each latest reading, so Clear removes
    /// that reading, not an empty entry today.
    @State private var readingDates: [String: Date]
    /// First-appearance guard for the Patch 483
    /// re-seed below, so picking a date can never
    /// reset a tape he has already slid.
    @State private var seededFromLastReading = false
    /// Patch 707: the person actually moved/typed this
    /// site's value during this step. Distinguishes a
    /// deliberate reading that happens to equal the
    /// starting midpoint (saves) from a never-measured
    /// site nobody touched (must not save the midpoint).
    @State private var hasTouchedValue = false
    /// Patch 571 (#24): tapping the big number types the
    /// reading instead of sliding for it. While editing,
    /// the tape and nudges stand down so two inputs never
    /// fight over the value.
    @State private var isTypingValue = false
    @State private var typedValueText = ""
    @FocusState private var typedValueFocused: Bool
    /// Patch 734: last focus change, for the tap-outside
    /// guard below (the live-workout Patch 715 pattern).
    @State private var typedFocusChangedAt = Date.distantPast

    init(startSite: String, sites: [String],
         readings: [String: Double],
         readingDates: [String: Date],
         useMetricLength: Bool,
         onSave: @escaping (String, Double?, Date) -> Bool) {
        self.startSite = startSite
        self.sites = sites
        self.useMetricLength = useMetricLength
        self.onSave = onSave
        let startIndex = sites.firstIndex(of: startSite) ?? 0
        _index = State(initialValue: startIndex)
        _date = State(initialValue: Date())
        _readings = State(initialValue: readings)
        _readingDates = State(initialValue: readingDates)
        _value = State(initialValue: Self.startValue(
            site: sites.indices.contains(startIndex) ? sites[startIndex] : startSite,
            readings: readings, useMetricLength: useMetricLength))
    }

    private var site: String {
        sites.indices.contains(index) ? sites[index] : startSite
    }
    private var nextSite: String? {
        sites.indices.contains(index + 1) ? sites[index + 1] : nil
    }
    private var currentInches: Double? { readings[site] }

    /// Ruler starting position (Patch 483): the latest
    /// reading for this site — last week's number, so
    /// he only slides the change — or the middle of
    /// the site's plausible range only when the site
    /// was never measured (Hip at 49.00 in his
    /// screenshot, card still "—"). Snapped to
    /// hundredths and clamped to the site range, same
    /// value semantics as dragging and nudging, so a
    /// remembered reading outside today's range can
    /// never strand the tape off its own scale.
    /// Nothing is saved until Confirm or Next, so the
    /// starting position alone writes no history.
    private static func startValue(site: String,
                                   readings: [String: Double],
                                   useMetricLength: Bool) -> Double {
        let range = inchRange(for: site)
        let startInches = readings[site]
            ?? (range.lowerBound + range.upperBound) / 2
        let display = useMetricLength
            ? inchesToCm(startInches) : startInches
        let displayRange = useMetricLength
            ? inchesToCm(range.lowerBound)...inchesToCm(range.upperBound)
            : range
        let snapped = (display * 100).rounded() / 100
        return min(max(snapped, displayRange.lowerBound),
                   displayRange.upperBound)
    }

    /// Patch 571 (#24): commit a typed reading — snapped
    /// and clamped exactly like the tape. Blank or
    /// unparseable text reverts to the tape's value;
    /// nothing is saved by typing alone.
    private func commitTypedValue() {
        guard isTypingValue else { return }
        isTypingValue = false
        typedValueFocused = false
        if let typed = Double(typedValueText.trimmingCharacters(
            in: .whitespaces)) {
            // Patch 707: typing a value is touching it, even
            // when the typed number equals the midpoint.
            hasTouchedValue = true
            let snapped = (typed * 100).rounded() / 100
            value = min(max(snapped, displayRange.lowerBound),
                        displayRange.upperBound)
        }
    }

    /// Save the current step and remember it in this
    /// sheet at once (Patch 483): the readings the
    /// tape starts from include what he just
    /// confirmed, not only what history held when
    /// the sheet opened.
    @discardableResult
    private func saveCurrent() -> Bool {
        commitTypedValue()
        // Patch 707: an untouched never-measured site
        // cannot save its starting midpoint as a reading,
        // whatever path got here (Confirm is also disabled
        // in that state; this guard covers a typed value
        // that failed to parse and reverted to the
        // midpoint). Returning false keeps the sheet open
        // on this site; nothing is written.
        if isUntouchedNeverMeasured { return false }
        // Patch 571 (#24): a rubber-band overshoot is a
        // feel, never a saved reading past the range.
        value = min(max(value, displayRange.lowerBound),
                    displayRange.upperBound)
        let inches = useMetricLength ? cmToInches(value) : value
        // Patch 516: an untouched tape whose starting
        // position was CLAMPED into the site range (a
        // stored reading outside today's plausible range,
        // e.g. from an import) must not overwrite the
        // stored reading with the clamp bound. Sliding
        // the tape at all makes it a real measurement
        // and saves normally.
        if let stored = readings[site],
           value == Self.startValue(site: site, readings: readings,
                                    useMetricLength: useMetricLength),
           abs(inches - stored) > 0.01 {
            return true
        }
        guard onSave(site, inches, date) else { return false }
        readings[site] = inches
        readingDates[site] = date
        return true
    }

    /// Plausible tape range per site, in inches. The
    /// slider works in display units; these bounds
    /// convert with the value.
    private static func inchRange(for site: String) -> ClosedRange<Double> {
        switch site {
        case "Neck": return 8...24
        case "Shoulder": return 30...70
        case "L-Bicep", "R-Bicep": return 6...30
        case "Chest": return 24...70
        case "Abdomen", "Waist", "Hip": return 18...80
        case "L-Thigh", "R-Thigh": return 10...45
        case "L-Calf", "R-Calf": return 6...30
        case "L-Forearm", "R-Forearm": return 5...20
        default: return 5...80
        }
    }

    private var displayRange: ClosedRange<Double> {
        let inches = Self.inchRange(for: site)
        return useMetricLength
            ? inchesToCm(inches.lowerBound)...inchesToCm(inches.upperBound)
            : inches
    }

    private var unitLabel: String { useMetricLength ? "cm" : "inch" }

    /// Patch 478 (user, Dec 23, 2026, mockup D):
    /// nudge buttons flanking the number step the
    /// reading by exactly 0.01 for fine adjustment
    /// after dragging the tape close. Snapped to
    /// hundredths and clamped to the site range,
    /// same value semantics as the tape itself.
    private func nudge(by step: Double) {
        // Patch 707: nudging is touching, even if a later
        // nudge lands back on the midpoint.
        hasTouchedValue = true
        let snapped = ((value + step) * 100).rounded() / 100
        value = min(max(snapped, displayRange.lowerBound),
                    displayRange.upperBound)
    }

    private func nudgeButton(symbol: String, step: Double,
                             label: String) -> some View {
        let atBound = step < 0
            ? value <= displayRange.lowerBound
            : value >= displayRange.upperBound
        return PlatonRepeatButton(action: { nudge(by: step) }, dimsWhenDisabled: false) {
            VStack(spacing: PlatonLayout.space2) {
                Image(systemName: symbol)
                    .platonFont(17, weight: .bold)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(PlatonColor.glassLine,
                                             lineWidth: 1))
                Text("0.01")
                    .platonFont(PlatonType.caption, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .monospacedDigit()
            }
            .opacity(atBound ? 0.35 : 1)
            .contentShape(Rectangle())
        }
        .disabled(atBound)
        .accessibilityLabel(label)
    }

    /// Patch 513: a never-measured site opens at the
    /// middle of its range. Walking Next through it
    /// untouched used to save that midpoint as a real
    /// reading — invented history for every site he did
    /// not measure. Untouched means the tape still sits
    /// exactly on the starting midpoint; sliding or
    /// nudging away from it is a real measurement and
    /// saves.
    /// Patch 707 (Dec 30 simulation: Neck 16.00, Waist
    /// 49.00 prefilled — a careless Confirm saved
    /// nonsense): Confirm no longer saves the untouched
    /// midpoint either. It is disabled in this state
    /// (the shared button style's existing disabled
    /// dimming — no new look), and saveCurrent refuses
    /// as a backstop. Next still walks on without saving
    /// (Patch 513, acts as Skip), and a deliberate
    /// slide/nudge/type that lands exactly on the
    /// midpoint is touched, so it saves normally.
    private var isUntouchedNeverMeasured: Bool {
        readings[site] == nil
            && !hasTouchedValue
            && value == Self.startValue(site: site, readings: readings,
                                        useMetricLength: useMetricLength)
    }

    /// Save this step, then walk to the next site. The
    /// session date carries over; the ruler restarts on
    /// the next site's latest reading. Patch 513: Next on
    /// an untouched never-measured site acts as Skip.
    private func advance(saving: Bool) {
        // Patch 571 (#24): Skip discards a typed-but-
        // uncommitted reading; Next commits it via
        // saveCurrent.
        if !saving {
            isTypingValue = false
            typedValueFocused = false
        } else {
            // Commit before the untouched check below, or
            // a typed reading on a never-measured site
            // would read as untouched and be skipped.
            commitTypedValue()
        }
        // Patch 516: a failed save stays on this site.
        if saving, !isUntouchedNeverMeasured, !saveCurrent() { return }
        guard nextSite != nil else {
            dismiss()
            return
        }
        index += 1
        isTypingValue = false
        typedValueFocused = false
        // Patch 707: each site starts untouched again.
        hasTouchedValue = false
        value = Self.startValue(site: site, readings: readings,
                                useMetricLength: useMetricLength)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            HStack(alignment: .firstTextBaseline) {
                Text(site)
                    .platonFont(PlatonType.title2, weight: .bold)
                Spacer()
                Text("\(index + 1) of \(sites.count)")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .monospacedDigit()
            }
            // Progress through the measuring order.
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(PlatonColor.remainder)
                    Capsule().fill(PlatonColor.accent)
                        .frame(width: geometry.size.width
                               * CGFloat(index + 1) / CGFloat(max(sites.count, 1)))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            Text(nextSite == nil
                 ? "Last one. Slide the tape to your measurement, tap minus or plus to fine-tune, then confirm."
                 : "Slide the tape to your measurement, tap minus or plus to fine-tune. Confirm saves just this one; Next keeps measuring.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            // Patch 477 (user, Dec 23, 2026): the tape
            // look from his reference — "What happened
            // to the tape measurement look lol". Patch
            // 471 shipped a plain slider; the number now
            // sits centered over a draggable tape with
            // tick marks and a fixed center needle, so
            // you slide the tape under the needle like
            // reading a real tape measure.
            // Patch 478 (mockup D): minus/plus circles
            // flank the number, 0.01 a tap, like the
            // mockup he picked over plain tape (A).
            HStack(alignment: .center, spacing: PlatonLayout.space4) {
                nudgeButton(symbol: "minus", step: -0.01,
                            label: "Decrease by 0.01 \(unitLabel)")
                    .disabled(isTypingValue)
                Spacer()
                // Patch 571 (#24): the number is tappable
                // to type — same hero type, same spot;
                // the field only exists while editing.
                // Return/Done commits (snap + clamp like
                // the tape); tapping away commits too.
                if isTypingValue {
                    HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space4) {
                        TextField("", text: $typedValueText)
                            .platonFont(PlatonType.hero, weight: .bold)
                            .monospacedDigit()
                            .multilineTextAlignment(.center)
                            .keyboardType(.decimalPad)
                            .submitLabel(.done)
                            .focused($typedValueFocused)
                            .frame(width: 150)
                            .onAppear { typedValueFocused = true }
                            .onSubmit { commitTypedValue() }
                            .onChange(of: typedValueFocused) { _, focused in
                                if !focused { commitTypedValue() }
                            }
                            .accessibilityLabel("\(site) measurement in \(unitLabel)")
                        Text(unitLabel)
                            .platonFont(PlatonType.body, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                } else {
                    Button {
                        typedValueText = String(format: "%.2f", value)
                        isTypingValue = true
                        typedValueFocused = true
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space4) {
                            Text(String(format: "%.2f", value))
                                .platonFont(PlatonType.hero, weight: .bold)
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.text)
                            Text(unitLabel)
                                .platonFont(PlatonType.body, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .frame(minHeight: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel(
                        "\(site) measurement, \(String(format: "%.2f", value)) \(unitLabel)")
                    .accessibilityHint("Tap to type the measurement")
                }
                Spacer()
                nudgeButton(symbol: "plus", step: 0.01,
                            label: "Increase by 0.01 \(unitLabel)")
                    .disabled(isTypingValue)
            }
            MeasurementTapeRuler(
                // Patch 707: sliding the tape is touching it,
                // even if it settles back on the midpoint.
                // Programmatic reseeds write `value` directly
                // and never pass through this binding.
                value: Binding(
                    get: { value },
                    set: { hasTouchedValue = true; value = $0 }),
                range: displayRange,
                useMetricLength: useMetricLength,
                site: site)
                .allowsHitTesting(!isTypingValue)
            HStack(spacing: PlatonLayout.gap) {
                PlatonDateField(date: $date, range: Date.distantPast...Date())
                if nextSite != nil {
                    Button("Skip") { advance(saving: false) }
                        .platonSecondary()
                }
            }
            HStack(spacing: PlatonLayout.gap) {
                if nextSite != nil {
                    Button("Confirm") {
                        if saveCurrent() { dismiss() }
                    }
                    .platonSecondary()
                    // Patch 707: disabled (shared style's
                    // existing dimming) while a
                    // never-measured site sits untouched on
                    // its midpoint. Typing re-enables it;
                    // saveCurrent re-checks after committing
                    // the typed value.
                    .disabled(isUntouchedNeverMeasured
                              && !isTypingValue)
                    Button("Next: \(nextSite ?? "")") { advance(saving: true) }
                        .platonPrimary()
                } else {
                    Button("Confirm") {
                        if saveCurrent() { dismiss() }
                    }
                    .platonPrimary()
                    // Patch 707: see the Confirm above.
                    .disabled(isUntouchedNeverMeasured
                              && !isTypingValue)
                }
            }
            if currentInches != nil {
                Button("Clear this measurement", role: .destructive) {
                    // Patch 516: stay open if the clear
                    // did not save.
                    if onSave(site, nil, readingDates[site] ?? date) {
                        readings[site] = nil
                        readingDates[site] = nil
                        dismiss()
                    }
                }
                .tint(PlatonColor.danger) // Patch 728: icon/ink red, not global volt
                .platonFont(PlatonType.body, weight: .semibold)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(.horizontal, PlatonLayout.margin)
        // Patch 538: site title clears the sheet corner;
        // the fixed detent grows by the same 8 below so
        // the Clear button keeps its bottom clearance.
        .padding(.top, PlatonLayout.sheetHeaderTop)
        .padding(.bottom, PlatonLayout.margin)
        // Patch 477: content pinned to the top of a
        // fixed-height sheet — the medium detent left
        // the form floating mid-sheet with blank space
        // above and below it in his screenshot.
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .topLeading)
        // Patch 478: 500, not 477's 460 — the nudge
        // circles make the number row taller and the
        // Clear button must stay inside the detent.
        .presentationDetents([.height(508), .large]) // Patch 538: +8 top clearance
        // Patch 566 (#14): two detents, so the grabber
        // shows — the one rule for every partial sheet.
        .presentationDragIndicator(.visible)
        .background(PlatonField())
        // Patch 734: no scroll view in this fixed-height
        // sheet, so interactive swipe-down has nothing to
        // ride — a tap outside the field drops the decimal
        // pad instead (Patch 715 pattern), committing the
        // typed reading exactly as tapping away always has.
        // SIMULTANEOUS, so Confirm/Next/Skip/Clear and the
        // date field keep working; commit is idempotent
        // (Confirm/Next commit first, Skip reseeds the next
        // site either way) and the tape drag is not a tap.
        // The 0.3s guard keeps the tap INTO the number from
        // resigning it. No Done pill (Patch 602 stands).
        .simultaneousGesture(
            TapGesture().onEnded {
                guard typedValueFocused,
                      Date().timeIntervalSince(typedFocusChangedAt) > 0.3
                else { return }
                typedValueFocused = false
            }
        )
        .onChange(of: typedValueFocused) { _, _ in
            typedFocusChangedAt = Date()
        }
        // Patch 602: no Done pill (Apple way). The typed
        // reading commits on focus loss and Return, and
        // Confirm/Next commit first — verified in code.
        // Patch 483: re-seed once on first appearance
        // from the latest reading, so the tape opens
        // on last time's number even if SwiftUI kept
        // this sheet's state from an earlier open.
        .onAppear {
            guard !seededFromLastReading else { return }
            seededFromLastReading = true
            // Patch 707: a fresh open starts untouched.
            hasTouchedValue = false
            value = Self.startValue(site: site, readings: readings,
                                    useMetricLength: useMetricLength)
        }
    }
}

/// Patch 477 (user, Dec 23, 2026): the tape measure
/// itself. Tick marks slide under a fixed accent
/// needle at the center; dragging left raises the
/// reading, dragging right lowers it, like pulling a
/// tape. Minor ticks every 0.1 inch (0.5 cm), taller
/// at the half (whole cm), tallest and numbered at
/// every inch (5 cm). The value still snaps to 0.01
/// and clamps to the site's range, exactly as the
/// Patch 471 slider did — only the look and the hand
/// motion changed. A light selection tick fires as
/// each minor mark passes the needle. Separate named
/// struct, never inline in the sheet body: view-type
/// depth (Patch 100.8).
private struct MeasurementTapeRuler: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var useMetricLength: Bool
    var site: String

    /// Reading when the current drag began, so the
    /// tape tracks the finger from where it grabbed.
    @State private var dragStartValue: Double?
    /// Patch 571 (#24): direction lock for the current
    /// touch — nil undecided, true the tape owns it
    /// (horizontal), false the sheet owns it (vertical
    /// drag dismisses; the tape restores its start value
    /// and stands down for the rest of the touch).
    @State private var dragIsHorizontal: Bool?
    /// Resets even when the system cancels the touch
    /// (sheet dismissal), so a cancelled drag can never
    /// leave the tape locked or tracking from a stale
    /// start value.
    @GestureState private var tapeTouchActive = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Points per display unit. Centimetres scale by
    /// the same 2.54, so the tape moves the same
    /// physical distance per inch either way.
    private var pointsPerUnit: Double { useMetricLength ? 16 : 40 }
    /// Smallest tick spacing, in display units.
    private var minorStep: Double { useMetricLength ? 0.5 : 0.1 }
    /// Minor ticks per numbered major tick.
    private var minorsPerMajor: Int { 10 }
    /// Minor ticks per taller medium tick.
    private var minorsPerMedium: Int { useMetricLength ? 2 : 5 }
    /// Which minor tick the needle is on, for the
    /// selection haptic as marks pass.
    private var tickIndex: Int {
        Int((value / minorStep).rounded())
    }

    private func clamped(_ raw: Double) -> Double {
        let snapped = (raw * 100).rounded() / 100
        return min(max(snapped, range.lowerBound), range.upperBound)
    }

    /// Patch 571 (#24): past either end the tape
    /// rubber-bands instead of stopping dead — the
    /// reading strains ~24pt past the bound on Apple's
    /// diminishing curve and springs back to the bound
    /// on release (the momentum projection still clamps
    /// hard, so a flick into the end lands on it).
    private func rubberClamped(_ raw: Double) -> Double {
        let snapped = (raw * 100).rounded() / 100
        let asymptote = 24 / pointsPerUnit
        if snapped < range.lowerBound {
            let excess = range.lowerBound - snapped
            return range.lowerBound
                - asymptote * excess / (excess + asymptote)
        }
        if snapped > range.upperBound {
            let excess = snapped - range.upperBound
            return range.upperBound
                + asymptote * excess / (excess + asymptote)
        }
        return snapped
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let halfUnits = Double(width / 2) / pointsPerUnit
            let firstTick = Int(((value - halfUnits) / minorStep).rounded(.down))
            let lastTick = Int(((value + halfUnits) / minorStep).rounded(.up))
            ZStack {
                ForEach(Array(firstTick...lastTick), id: \.self) { tick in
                    tickMark(tick, width: width)
                }
                needle(width: width)
            }
        }
        .frame(height: 104)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                .stroke(PlatonColor.glassLine, lineWidth: 1)
        )
        .contentShape(Rectangle())
        // Patch 571 (#24): simultaneous, never exclusive —
        // the old exclusive drag trapped vertical touches,
        // so the sheet could not be dismissed from the
        // tape. Direction lock decides by 12pt: vertical
        // hands the touch to the sheet's own drag (the
        // tape restores its start value), horizontal
        // keeps the tape for the whole touch.
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($tapeTouchActive) { _, state, _ in
                    state = true
                }
                .onChanged { drag in
                    if dragStartValue == nil { dragStartValue = value }
                    let start = dragStartValue ?? value
                    if dragIsHorizontal == nil {
                        let dx = abs(drag.translation.width)
                        let dy = abs(drag.translation.height)
                        if max(dx, dy) > 12 {
                            dragIsHorizontal = dx >= dy
                            if dragIsHorizontal == false {
                                value = start
                            } else {
                                // Patch 575: the tape owns
                                // this touch; an enclosing
                                // tab swipe stands down.
                                NotificationCenter.default.post(
                                    name: .platonInnerHorizontalDragged,
                                    object: nil)
                            }
                        }
                    }
                    guard dragIsHorizontal != false else { return }
                    // Patch 566 (Apple-feel #12): grabbing
                    // the tape mid-glide takes it over
                    // instantly — no animation fights the
                    // finger.
                    var transaction = Transaction()
                    transaction.animation = nil
                    withTransaction(transaction) {
                        value = rubberClamped(
                            start - Double(drag.translation.width) / pointsPerUnit)
                    }
                }
                .onEnded { drag in
                    let wasVertical = dragIsHorizontal == false
                    dragStartValue = nil
                    dragIsHorizontal = nil
                    // A sheet-dismiss drag never glides the
                    // tape on its way out.
                    guard !wasVertical else { return }
                    // Patch 571 (#24): released in the
                    // rubber zone — spring back to the
                    // bound (cut under Reduce Motion).
                    if value < range.lowerBound
                        || value > range.upperBound {
                        let bound = clamped(value)
                        if reduceMotion {
                            value = bound
                        } else {
                            withAnimation(PlatonMotion.spring) {
                                value = bound
                            }
                        }
                        return
                    }
                    // Patch 566 (#12): the tape has momentum.
                    // A flick glides to where the finger's
                    // velocity was heading (the system's
                    // predicted end), decelerating on a
                    // spring, instead of stopping dead at
                    // lift-off like a dragged picture. A slow
                    // release predicts ~itself, so precise
                    // placement is unchanged; the value still
                    // snaps to 0.01 and clamps to the site
                    // range. Reduce Motion: no glide.
                    guard !reduceMotion else { return }
                    let projected = clamped(
                        value - Double(
                            drag.predictedEndTranslation.width
                                - drag.translation.width) / pointsPerUnit)
                    guard projected != value else { return }
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) {
                        value = projected
                    }
                }
        )
        .onChange(of: tapeTouchActive) { _, active in
            // Deferred one beat: on a normal release
            // onEnded owns the cleanup (it needs the lock
            // state); this only rescues a cancelled touch
            // whose onEnded never came.
            if !active {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    if !tapeTouchActive {
                        dragStartValue = nil
                        dragIsHorizontal = nil
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: tickIndex)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(site) measurement")
        .accessibilityValue(
            "\(String(format: "%.2f", value)) \(useMetricLength ? "centimeters" : "inches")")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = clamped(value + minorStep)
            case .decrement: value = clamped(value - minorStep)
            @unknown default: break
            }
        }
    }

    /// One tick: minor short, medium taller, major
    /// tallest with its number underneath, all rising
    /// from the same baseline like a printed tape.
    @ViewBuilder
    private func tickMark(_ tick: Int, width: CGFloat) -> some View {
        let tickValue = Double(tick) * minorStep
        let x = width / 2 + CGFloat((tickValue - value) * pointsPerUnit)
        let isMajor = tick % minorsPerMajor == 0
        let isMedium = tick % minorsPerMedium == 0
        let height: CGFloat = isMajor ? 36 : (isMedium ? 25 : 14)
        let baseline: CGFloat = 58
        Rectangle()
            .fill(isMajor ? PlatonColor.text : PlatonColor.muted)
            .frame(width: isMajor ? 2 : 1, height: height)
            .position(x: x, y: baseline - height / 2)
        if isMajor {
            Text(String(format: "%.0f", tickValue))
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
                .monospacedDigit()
                .position(x: x, y: baseline + 14)
        }
    }

    /// Fixed center needle: accent line down to the
    /// baseline with a small triangle under it, so the
    /// reading is whatever mark sits under the line.
    private func needle(width: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(PlatonColor.accent)
                .frame(width: 2.5, height: 48)
                .position(x: width / 2, y: 34)
            Image(systemName: "arrowtriangle.up.fill")
                .platonFont(10, weight: .bold)
                .foregroundStyle(PlatonColor.accent)
                .position(x: width / 2, y: 90)
        }
        .accessibilityHidden(true)
    }
}


// MARK: - Daily check-in trend (Patch 275)

/// Soreness (1–5) and sleep hours over the last 30 daily
/// check-ins, shared chart style + scrub callout. Empty until
/// the first daily check-in is saved. Patch 390: collapsed by default.
/// Patch 392: the toggle is the parent's Bonus tracking
/// row; this card is the expanded content only, and the
/// parent owns the state so a tab return collapses it.
private struct DailyCheckInTrendCard: View {
    var entries: [DailyCheckInEntry]
    @State private var selectedDate: Date?

    private var recent: [DailyCheckInEntry] { Array(entries.suffix(30)) }

    /// Patch 301: entries the chart can actually plot. A
    /// check-in with neither soreness nor sleep hours (effort /
    /// quality only) used to draw a tall empty chart.
    private var plottable: [DailyCheckInEntry] {
        recent.filter { $0.date != nil && ($0.soreness > 0 || $0.sleepHours != nil) }
    }
    private var hasSleep: Bool { plottable.contains { $0.sleepHours != nil } }

    /// Patch 301: the Y axis fits the data instead of a fixed
    /// 0...10 — soreness alone reads on its own 0...5 scale
    /// (a 1/5 dot sat on the floor of 0...10, invisible);
    /// sleep bars stretch it to whole hours above the tallest
    /// bar, at least 8 so the soreness line keeps headroom.
    private var yDomain: ClosedRange<Double> {
        guard hasSleep else { return 0...5 }
        let tallest = plottable.compactMap(\.sleepHours).max() ?? 0
        return 0...max(8, tallest.rounded(.up))
    }

    /// Patch 301: pad the X domain so one or two check-ins sit
    /// centred in a week-wide window instead of collapsing to
    /// an edge with no date labels; longer spans get a day of
    /// breathing room each side.
    private var xDomain: ClosedRange<Date>? {
        let dates = plottable.compactMap(\.date)
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let day: TimeInterval = 86_400
        let span = last.timeIntervalSince(first)
        if span < 6 * day {
            let mid = first.addingTimeInterval(span / 2)
            return mid.addingTimeInterval(-3 * day)...mid.addingTimeInterval(3 * day)
        }
        return first.addingTimeInterval(-day)...last.addingTimeInterval(day)
    }

    var body: some View {
        // Patch 392/486: chart content only — it sits at
        // the top of the combined Check-ins page.
        if recent.isEmpty {
            // Patch 535: proper empty state.
            PlatonEmptyState(
                icon: "checkmark.circle",
                title: "No daily check-ins yet",
                message: "Answer the Dashboard check-in and your soreness and sleep trend will show here.",
                compact: true
            )
        } else {
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    summaryChips
                    if plottable.isEmpty {
                        Text("Logged — add soreness or sleep hours in the Dashboard check-in and the trend will show here.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    } else {
                        chart
                        // Patch 682: two series, two scales —
                        // say so under the chart instead of
                        // letting one axis imply they compare.
                        Text("Blue bars: sleep hours. Amber line: soreness, 1 barely sore to 5 very sore. The two use different scales.")
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
            }
        }
    }

    /// Patch 301: compact (118pt, was 160), explicit amber
    /// points so a single check-in is a visible dot (a lone
    /// LineMark draws no line), fixed-width sleep bars so one
    /// bar is a bar, not a hairline or a full-width block.
    private var chart: some View {
        Chart {
            ForEach(plottable.filter { $0.sleepHours != nil }) { entry in
                if let date = entry.date, let hours = entry.sleepHours {
                    BarMark(
                        x: .value("Day", date, unit: .day),
                        y: .value("Sleep hours", hours),
                        width: .fixed(16))
                    .foregroundStyle(PlatonColor.accent.opacity(0.45))
                    .cornerRadius(PlatonLayout.radius4)
                }
            }
            ForEach(plottable.filter { $0.soreness > 0 }) { entry in
                if let date = entry.date {
                    LineMark(
                        x: .value("Day", date),
                        y: .value("Soreness", Double(entry.soreness)))
                    .foregroundStyle(PlatonColor.amber)
                    .lineStyle(StrokeStyle(lineWidth: PlatonChartStyle.primaryLineWidth))
                    PointMark(
                        x: .value("Day", date),
                        y: .value("Soreness", Double(entry.soreness)))
                    .foregroundStyle(PlatonColor.amber)
                    .symbolSize(64)
                }
            }
            // Patch 532: the rule snaps to the selected
            // entry's day like every other chart (it used to
            // ride the raw finger date, drifting between
            // check-ins while the callout snapped), in the
            // shared muted dashed style.
            if let scrubDate = selectedEntry?.date {
                RuleMark(x: .value("Day", scrubDate))
                    .foregroundStyle(PlatonColor.muted.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
        }
        .chartYScale(domain: yDomain)
        .chartXScale(domain: xDomain ?? Date()...Date())
        .platonChartYAxis()
        .platonChartXAxis()
        // Patch 532: shared Stocks-style scrub (release
        // snaps back, tick per check-in).
        .platonChartScrub(
            selection: $selectedDate,
            tick: selectedEntry.flatMap { $0.date }
        )
        .platonChartAccessibility(
            title: "Daily check-in trend",
            summary: "Soreness out of 5 and sleep hours over the last \(plottable.count) check-ins.",
            yAxisTitle: "Soreness and sleep hours",
            series: [
                PlatonChartDescriptor.Series(
                    name: "Sleep hours",
                    points: plottable.compactMap { entry in
                        guard let date = entry.date, let hours = entry.sleepHours
                        else { return nil }
                        return (label: date.formatted(.dateTime.month(.abbreviated).day()),
                                value: hours)
                    }),
                PlatonChartDescriptor.Series(
                    name: "Soreness",
                    points: plottable.filter { $0.soreness > 0 }.compactMap { entry in
                        guard let date = entry.date else { return nil }
                        return (label: date.formatted(.dateTime.month(.abbreviated).day()),
                                value: Double(entry.soreness))
                    }),
            ])
        .frame(height: 118)
        // Patch 532: callout flips to the side away from the
        // scrubbed check-in, like every other chart (it used
        // to pin top-leading and cover early check-ins).
        .overlay(alignment: calloutAlignment) {
            if let selected = selectedEntry {
                PlatonChartCallout(
                    title: selected.date?.formatted(.dateTime.month(.abbreviated).day()) ?? selected.dayKey,
                    rows: calloutRows(for: selected))
            }
        }
    }

    /// Patch 301: the summary as stat chips — count, average
    /// soreness (amber dot), average sleep (blue bar) — which
    /// also serve as the chart legend, replacing both text
    /// lines that framed the old empty chart.
    private var summaryChips: some View {
        let soreness = recent.filter { $0.soreness > 0 }
        let sleep = recent.compactMap(\.sleepHours)
        return HStack(spacing: PlatonLayout.space8) {
            summaryChip(icon: "checkmark.circle", color: PlatonColor.volt,
                        text: "\(recent.count) check-in\(recent.count == 1 ? "" : "s")")
            if !soreness.isEmpty {
                let avg = Double(soreness.reduce(0) { $0 + $1.soreness }) / Double(soreness.count)
                summaryChip(icon: "circle.fill", color: PlatonColor.amber,
                            text: "Soreness \(String(format: "%.1f", avg))/5")
            }
            if !sleep.isEmpty {
                let avg = sleep.reduce(0, +) / Double(sleep.count)
                summaryChip(icon: "moon.fill", color: PlatonColor.accent,
                            text: "Sleep \(String(format: "%.1f", avg))h")
            }
            Spacer(minLength: 0)
        }
    }

    private func summaryChip(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: PlatonLayout.space5) {
            Image(systemName: icon)
                .platonFont(PlatonType.caption, weight: .bold)
                .foregroundStyle(color)
            Text(text)
                .platonFont(PlatonType.footnote, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(PlatonColor.text)
                .lineLimit(1)
        }
        .padding(.horizontal, PlatonLayout.space9)
        .padding(.vertical, PlatonLayout.space5)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(Capsule())
    }

    /// Patch 532: which top corner the scrub callout sits
    /// in — trailing while scrubbing the leading half of
    /// the plotted window, leading otherwise, so it never
    /// covers the check-in being read.
    private var calloutAlignment: Alignment {
        guard let scrubDate = selectedEntry?.date,
              let domain = xDomain,
              domain.upperBound > domain.lowerBound else {
            return .topLeading
        }
        let fraction = scrubDate.timeIntervalSince(domain.lowerBound)
            / domain.upperBound.timeIntervalSince(domain.lowerBound)
        return fraction < 0.5 ? .topTrailing : .topLeading
    }

    private var selectedEntry: DailyCheckInEntry? {
        guard let selectedDate else { return nil }
        return recent.min {
            abs(($0.date ?? .distantPast).timeIntervalSince(selectedDate))
                < abs(($1.date ?? .distantPast).timeIntervalSince(selectedDate))
        }
    }

    private func calloutRows(for entry: DailyCheckInEntry) -> [PlatonChartCalloutRow] {
        var rows: [PlatonChartCalloutRow] = []
        if entry.soreness > 0 {
            rows.append(PlatonChartCalloutRow(
                color: PlatonColor.amber, label: "Soreness", value: "\(entry.soreness)/5"))
        }
        if let hours = entry.sleepHours {
            rows.append(PlatonChartCalloutRow(
                color: PlatonColor.accent, label: "Sleep",
                value: "\(String(format: "%.1f", hours))h\(entry.sleepQuality.isEmpty ? "" : " · \(entry.sleepQuality)")"))
        } else if !entry.sleepQuality.isEmpty {
            rows.append(PlatonChartCalloutRow(
                color: PlatonColor.accent, label: "Sleep", value: entry.sleepQuality))
        }
        if !entry.effort.isEmpty {
            rows.append(PlatonChartCalloutRow(
                color: PlatonColor.muted, label: "Effort", value: entry.effort.capitalized))
        }
        return rows
    }
}

// MARK: - Visual check-in (Patch 284)

/// Weekly visual check-in prompt on the Progress Entries
/// page: shown when no photo set falls in the trailing
/// 7 days (the check-in window rule, `visualCheckInDue`).
/// Tapping opens the existing Add Progress form — Front /
/// Side / Back slots already live there. Advisory only.
private struct VisualCheckInPromptCard: View {
    var photoSets: [ProgressPhotoSet]
    var onCreate: () -> Void

    var body: some View {
        if visualCheckInDue(photoSetDates: photoSets.map(\.date), windowEnd: Date()) {
            PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    HStack(spacing: PlatonLayout.gap) {
                        Image(systemName: "camera")
                            .foregroundStyle(PlatonColor.accent)
                        Text("Visual check-in due")
                            .platonFont(PlatonType.body, weight: .bold)
                            .foregroundStyle(PlatonColor.text)
                    }
                    Text(photoSets.isEmpty
                        ? "No progress photos yet. Add Front, Side, and Back photos so you can compare week to week."
                        : "No photo set in the last 7 days. Add this week's Front, Side, and Back photos.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                    Button("Add this week's photos") { onCreate() }
                        .platonPrimary()
                }
            }
        }
    }
}

/// Front/Side/Back compare (Patch 284): pick any two photo
/// sets and one slot; the two photos sit side by side with
/// their dates, days apart, and recorded body-fat estimates
/// when present. A set missing the chosen slot says so
/// plainly instead of showing another angle. Defaults:
/// earliest vs latest set, Front.
private struct ProgressPhotoCompareCard: View {
    var photoSets: [ProgressPhotoSet]

    @State private var slot = "Front"
    @State private var earlierID: PersistentIdentifier?
    @State private var laterID: PersistentIdentifier?

    private var datedSets: [ProgressPhotoSet] {
        photoSets.filter { !$0.photoFilenames.isEmpty }
            .sorted { $0.date < $1.date }
    }
    private var earlier: ProgressPhotoSet? {
        datedSets.first { $0.persistentModelID == earlierID } ?? datedSets.first
    }
    private var later: ProgressPhotoSet? {
        datedSets.first { $0.persistentModelID == laterID } ?? datedSets.last
    }

    var body: some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Compare")
                    .platonFont(PlatonType.body, weight: .bold)
                    .foregroundStyle(PlatonColor.text)
                PlatonSegmentControl(options: ["Front", "Side", "Back"], selection: $slot) { $0 }
                HStack(alignment: .top, spacing: PlatonLayout.gap) {
                    compareColumn(set: earlier, selection: $earlierID)
                    compareColumn(set: later, selection: $laterID)
                }
                if let earlier, let later {
                    let days = Calendar.current.dateComponents(
                        [.day],
                        from: Calendar.current.startOfDay(for: earlier.date),
                        to: Calendar.current.startOfDay(for: later.date)).day ?? 0
                    Text(days == 0
                        ? "Same day — pick two different dates to compare."
                        : "\(abs(days)) day\(abs(days) == 1 ? "" : "s") apart")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
        }
    }

    @ViewBuilder
    private func compareColumn(
        set: ProgressPhotoSet?,
        selection: Binding<PersistentIdentifier?>
    ) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            Menu {
                Picker("Compare date", selection: selection) {
                    ForEach(datedSets) { candidate in
                        Text(candidate.date.formatted(date: .abbreviated, time: .omitted))
                            .tag(candidate.persistentModelID as PersistentIdentifier?)
                    }
                }
            } label: {
                HStack(spacing: PlatonLayout.space4) {
                    Text(set?.date.formatted(date: .abbreviated, time: .omitted) ?? "—")
                        .platonFont(PlatonType.sub, weight: .bold)
                        .foregroundStyle(PlatonColor.text)
                    Image(systemName: "chevron.down")
                        .platonFont(PlatonType.caption, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                }
                .frame(minHeight: 44)
            }
            .accessibilityLabel("Compare date, \(set?.date.formatted(date: .abbreviated, time: .omitted) ?? "none")")
            if let set,
               let filename = progressPhotoFilename(
                   slot: slot, filenames: set.photoFilenames,
                   slotsRaw: set.photoSlotsRaw) {
                ProgressEntryPhotoView(filename: filename)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                        .fill(PlatonColor.surfaceSecondary)
                    VStack(spacing: PlatonLayout.space6) {
                        Image(systemName: "camera")
                        Text("No \(slot) photo")
                            .platonFont(PlatonType.caption, weight: .semibold)
                    }
                    .foregroundStyle(PlatonColor.muted)
                }
                .aspectRatio(3 / 3.3, contentMode: .fit)
            }
            if let bodyFatPct = set?.bodyFatPct {
                Text("Body fat \(String(format: "%.1f", bodyFatPct))%")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
