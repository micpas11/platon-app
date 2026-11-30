import SwiftUI
import SwiftData
import Charts

/// Destinations inside the Progress tab's single NavigationStack.
/// Photo/tape is owned by Worker E and is a pushed page (no own
/// NavigationStack, converted in Patch 24); the goal,
/// micro-settings, and check-in pages are defined in this file.
/// Explanatory tile popovers are kept as popovers (see report).
private enum ProgressPage: Hashable {
    case goal
    case photoTape
    case microSettings
    case checkIn
}

struct ProgressView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]
    @Query(sort: \FoodEntry.date) private var foodEntries: [FoodEntry]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @Query(sort: \ProgressPhotoSet.date, order: .reverse) private var photoSets: [ProgressPhotoSet]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query private var cycleStates: [CycleState]

    @State private var weightExpanded = false
    @State private var nutritionExpanded = false
    @State private var workoutsExpanded = false
    @State private var path: [ProgressPage] = []
    /// Selected micros, persisted with @AppStorage as a
    /// comma-joined string (micro names contain no commas), so the
    /// choice survives relaunch. Defaults: Fiber, Sodium, Sugar.
    @AppStorage("progress.selectedMicros") private var selectedMicrosRaw: String = "Fiber,Sodium,Sugar"
    @State private var showTDEEPopover = false
    @State private var showStreakPopover = false
    @State private var showAvgCalPopover = false
    @State private var selectedWeightDate: Date?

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

    /// Days with any logged activity under the uniform
    /// active-day rule (SM-5, Patch 31): a day counts as active
    /// if it has a WeighIn, a FoodEntry, a WorkoutSession, OR
    /// an ActivityLog of any kind. See
    /// `uniformActiveDayStarts` below.
    private var loggedDays: Set<Date> {
        uniformActiveDayStarts(
            weighInDates: weighIns.map(\.date),
            foodEntryDates: foodEntries.map(\.date),
            sessionDates: sessions.map(\.date),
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
    /// the existing personal records. No "Last 14 days" /
    /// "Remaining Today" / "This week" scope label is shown:
    /// none of those scopes is computed in this file (see
    /// report), so no scope label is invented.
    private var weightSummaryValue: String {
        rollingAverage.map { "\($0.cleanNumber) lb" } ?? "—"
    }

    private var weightSummarySubline: String {
        weighIns.isEmpty ? "No weigh-ins yet" : "Rolling 7-day average"
    }

    private var weightChangePillText: String {
        guard let change = datedWeeklyAverages.last?.changeVsPrior else { return "—" }
        return change >= 0 ? "↑ \(change.cleanNumber)" : "↓ \(abs(change).cleanNumber)"
    }

    private var nutritionSummaryValue: String {
        "\(microLoggedDaysCount) days"
    }

    private var nutritionPillText: String {
        averageCalories.map { "\($0.cleanNumber) cal" } ?? "—"
    }

    private var workoutsSummaryValue: String {
        "\(sessions.count) session\(sessions.count == 1 ? "" : "s")"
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
        return PlatonTargets.tdee(profile: profile, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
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
              let weight = profile.weightLbs else { return nil }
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

    /// Weight Confidence with its provenance surfaced: the score
    /// is over the trailing 30 days, and the longest gap and the
    /// recency behind it are stated instead of left as unused
    /// computed values. (The `segments` 0–7 scale has no dot UI
    /// slot in this view, so it stays unused — flagged, not
    /// invented into the text.)
    private var weightConfidenceText: String {
        let result = weightConfidence(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date(),
            windowDays: 30
        )
        let loggedDays = Int((result.coverage * 30).rounded())
        let recency = result.recencyDays == 0 ? "weighed in today" : result.recencyDays == 1 ? "last weighed in 1 day ago" : "last weighed in \(result.recencyDays) days ago"
        return "Score \(Int(result.score))/100 · \(result.band.rawValue.capitalized) confidence · \(loggedDays) of the last 30 days logged · longest gap \(result.longestGapDays) days · \(recency)"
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

    /// Check-ins and photo/tape sets merged and sorted newest
    /// first by date, for the single chronological Progress
    /// Entries list.
    private var sortedProgressEntries: [ProgressEntryItem] {
        (checkIns.map(ProgressEntryItem.checkIn) + photoSets.map(ProgressEntryItem.photoSet))
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Header (reference): eyebrow + big title.
                    // The inline `.navigationTitle("Progress")`
                    // below is kept, as on Dashboard (in-content
                    // greeting + inline nav title coexist there).
                    VStack(alignment: .leading, spacing: 2) {
                        Text("THE LONG VIEW")
                            .font(.system(size: PlatonType.caption, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("Progress")
                            .font(.system(size: PlatonType.hero, weight: .bold))
                    }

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
                                    .font(.system(size: PlatonType.caption, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Change >") { path.append(.goal) }
                                    .font(.system(size: PlatonType.sub))
                            }
                            if let profile {
                                Text(profile.goal.label)
                                    .font(.system(size: PlatonType.hero, weight: .bold))
                                if profile.goal != .maintain {
                                    Text("\(profile.paceLbsPerWeek.cleanNumber) lb per week")
                                        .font(.system(size: PlatonType.body))
                                }
                                HStack(spacing: 6) {
                                    Image(systemName: "calendar")
                                        .font(.system(size: PlatonType.sub))
                                    Text("Starts with your first logged day")
                                        .font(.system(size: PlatonType.sub))
                                }
                                .foregroundStyle(.secondary)
                            } else {
                                Text("No goal set yet.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if checkInDue {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Weekly check-in due")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Button("Open check-in") { path.append(.checkIn) }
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
                                    .foregroundStyle(.secondary)
                                Button("Enter check-in late") { path.append(.checkIn) }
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
                        pillText: weightChangePillText,
                        pillSystemImage: nil,
                        pillColor: PlatonColor.accent,
                        isExpanded: $weightExpanded
                    ) {
                        weightSection
                    }
                    summaryCard(
                        eyebrow: "NUTRITION",
                        systemImage: "fork.knife",
                        value: nutritionSummaryValue,
                        subline: "With food logged",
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
                        subline: "Finished workouts",
                        pillText: workoutsPillText,
                        pillSystemImage: "trophy.fill",
                        pillColor: PlatonColor.accent,
                        isExpanded: $workoutsExpanded
                    ) {
                        workoutsSection
                    }

                    // Bonus Tracking: eyebrow header (reference),
                    // then the Steps row and Progress Photos card.
                    Text("BONUS TRACKING")
                        .font(.system(size: PlatonType.caption, weight: .semibold))
                        .foregroundStyle(.secondary)
                    VStack(spacing: PlatonLayout.gap) {
                        stepsRow
                        Button {
                            path.append(.photoTape)
                        } label: {
                            PlatonCard {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(PlatonColor.accent.opacity(0.12))
                                            .frame(width: 44, height: 44)
                                        Image(systemName: "camera")
                                            .font(.system(size: PlatonType.title2))
                                            .foregroundStyle(PlatonColor.accent)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Progress Photos")
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                        Text("\(photoSets.count) entries · capture only, no body-fat estimate")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    // Recovery: only when Health sync is enabled.
                    if profile?.healthSyncEnabled == true {
                        recoverySection
                    }

                    // Progress Entries: check-ins and photo/tape
                    // sets merged into one list, newest first, so a
                    // newer photo entry never sits below an older
                    // check-in.
                    PlatonSectionHeader(title: "Progress Entries")
                    if checkIns.isEmpty && photoSets.isEmpty {
                        PlatonEmptyState(message: "No progress entries yet.", systemImage: "list.bullet")
                    } else {
                        ForEach(sortedProgressEntries) { entry in
                            switch entry {
                            case .checkIn(let record):
                                PlatonCard {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Check-in · \(record.weekStartDate, style: .date)")
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                        Text(record.verdict)
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(.secondary)
                                        if let change = record.appliedCalorieChange {
                                            Text("Suggested calorie change: \(change > 0 ? "+" : "")\(change) cal · not applied automatically")
                                                .font(.system(size: PlatonType.sub))
                                        }
                                    }
                                }
                            case .photoSet(let set):
                                PlatonCard {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Photo / tape entry · \(set.date, style: .date)")
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                        // No camera path exists in this
                                        // build, so the count is
                                        // always 0: say so instead of
                                        // presenting a bare "0 photos".
                                        Text("\(set.photoFilenames.isEmpty ? "No photos stored in this build" : "\(set.photoFilenames.count) photos") · \(set.tapeMeasurements.count) tape measurements")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(.secondary)
                                        if let note = set.note, !note.isEmpty {
                                            Text(note)
                                                .font(.system(size: PlatonType.sub))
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
            .navigationTitle("Progress")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ProgressPage.self) { page in
                switch page {
                case .goal:
                    if let profile { GoalPickerPage(profile: profile).platonPageTitle("Goal") }
                case .photoTape:
                    // Owned by Worker E (PhotoTapeStubView): a
                    // pushed page, no own NavigationStack
                    // (converted in Patch 24).
                    PhotoTapeStubView()
                case .microSettings:
                    MicroSettingsPage(selected: selectedMicrosBinding)
                        .platonPageTitle("Micro Consumption")
                case .checkIn:
                    CheckInPage(profile: profile, datedWeeklyAverages: datedWeeklyAverages, weighInDates: weighIns.map(\.date))
                        .platonPageTitle("Weekly check-in")
                }
            }
        }
    }

    // MARK: - Sections

    /// One summary card (Patch 41, layout only): icon tile,
    /// eyebrow, big value, subline, pill, and chevron in a
    /// `PlatonCard`; tapping the card toggles the SAME expanded
    /// detail content as before, rendered BELOW the card and
    /// otherwise untouched. The chevron keeps the previous
    /// up/down expanded-state direction. No scope label is
    /// rendered under the pill: no scope for any section is
    /// computed in this file. The icon tile copies the
    /// `PlatonCardRow` tile (44pt, accent at 12% opacity).
    /// Private to this file — no new shared component.
    private func summaryCard<Content: View>(
        eyebrow: String,
        systemImage: String,
        value: String,
        subline: String,
        pillText: String,
        pillSystemImage: String?,
        pillColor: Color,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                isExpanded.wrappedValue.toggle()
            } label: {
                PlatonCard {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(PlatonColor.accent.opacity(0.12))
                                .frame(width: 44, height: 44)
                            Image(systemName: systemImage)
                                .font(.system(size: PlatonType.title2))
                                .foregroundStyle(PlatonColor.accent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(eyebrow)
                                .font(.system(size: PlatonType.caption, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(value)
                                .font(.system(size: PlatonType.title, weight: .semibold))
                                .lineLimit(1)
                            Text(subline)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let pillSystemImage {
                            HStack(spacing: 4) {
                                Image(systemName: pillSystemImage)
                                Text(pillText)
                            }
                            .lineLimit(1)
                            .font(.system(size: PlatonType.caption, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(pillColor.opacity(0.18))
                            .foregroundStyle(pillColor)
                            .clipShape(Capsule())
                        } else {
                            PlatonChip(text: pillText, color: pillColor)
                        }
                        Image(systemName: isExpanded.wrappedValue ? "chevron.up" : "chevron.down")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            if isExpanded.wrappedValue {
                content()
            }
        }
    }

    private var weightSection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if weighIns.isEmpty {
                PlatonEmptyState(message: "No weigh-ins yet.", systemImage: "scalemass")
            } else {
                Chart(weighIns) { entry in
                    LineMark(
                        x: .value("Date", entry.date),
                        y: .value("Weight", entry.weightLbs)
                    )
                    PointMark(
                        x: .value("Date", entry.date),
                        y: .value("Weight", entry.weightLbs)
                    )
                    // Period markers: logged period days only (never
                    // predicted), only when cycle tracking is on for
                    // a Female profile. The values are never altered
                    // or dropped — the marker only annotates the day.
                    if showPeriodMarkers, isPeriodDay(date: entry.date, starts: periodStarts, averageLength: cycleStates.first?.averageCycleLengthDays) {
                        PointMark(
                            x: .value("Date", entry.date),
                            y: .value("Weight", entry.weightLbs)
                        )
                        .symbolSize(90)
                        .foregroundStyle(PlatonColor.cycle)
                    }
                    // Scrubbing selection: a rule at the touched
                    // date, with the selected weigh-in read out
                    // below the chart. Period markers above keep
                    // working alongside it.
                    if let selectedWeightDate {
                        RuleMark(x: .value("Selected date", selectedWeightDate))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: 160)
                .chartXSelection(value: $selectedWeightDate)
                .chartYAxis { AxisMarks(position: .leading) }

                if let selected = selectedWeightEntry {
                    Text("Selected: \(selected.date, style: .date) · \(selected.weightLbs.cleanNumber) lb")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                }

                if showPeriodMarkers, !periodStarts.isEmpty {
                    Text("Pink dots mark logged period days. Values are never changed or dropped.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }

                if let average = rollingAverage {
                    Text("Rolling 7-day average: \(average.cleanNumber) lb")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                }

                // Weight Change table from Logic-style weekly averages.
                VStack(alignment: .leading, spacing: 4) {
                    Text("Weight Change")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    // Rows keyed by week-start date, not by the
                    // "MMM d" label: two weeks starting the same
                    // month/day in different years share a label
                    // and would share a ForEach id.
                    ForEach(datedWeeklyAverages, id: \.weekStart) { row in
                        HStack {
                            Text("Week of \(row.weekLabel)")
                                .font(.system(size: PlatonType.sub))
                            Spacer()
                            Text("Avg \(row.averageLbs.cleanNumber) lb")
                                .font(.system(size: PlatonType.sub))
                            if let change = row.changeVsPrior {
                                Text("\(change >= 0 ? "↑" : "↓") \(abs(change).cleanNumber)")
                                    .font(.system(size: PlatonType.sub))
                            } else {
                                Text("--").font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if datedWeeklyAverages.isEmpty {
                        Text("No weekly averages yet.")
                            .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                    }
                }

                PlatonCard {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Weight Confidence")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text(weightConfidenceText)
                            .font(.system(size: PlatonType.body))
                    }
                }
            }
        }
    }

    private var nutritionSection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            HStack(spacing: PlatonLayout.gap) {
                tile(title: "Streak", value: "\(streak) days") {
                    showStreakPopover = true
                }
                .popover(isPresented: $showStreakPopover) {
                    // Wording states the uniform active-day rule
                    // (SM-5): weigh-in, meal, workout, OR any
                    // activity counts. The definition itself is
                    // `uniformActiveDayStarts` (ActivityLog days
                    // count since Patch 31).
                    popoverText(
                        "Streak counts consecutive days with at least one logged weigh-in, meal, workout, or activity of any kind. It counts through today when today is logged; when today is not logged yet, a streak through yesterday is still alive.",
                        onDone: { showStreakPopover = false }
                    )
                }
                tile(title: "Avg Calories", value: averageCalories.map { "\($0.cleanNumber) cal" } ?? "—") {
                    showAvgCalPopover = true
                }
                .popover(isPresented: $showAvgCalPopover) {
                    popoverText(
                        "Average calories per day across days with logged foods only. Days with no logged foods are not counted.",
                        onDone: { showAvgCalPopover = false }
                    )
                }
                tile(title: "Est. TDEE", value: estimatedTDEE.map { "\($0.cleanNumber) cal" } ?? "—") {
                    showTDEEPopover = true
                }
                .popover(isPresented: $showTDEEPopover) {
                    tdeePopover
                }
            }

            // Weekly macro chart from real logged data only.
            PlatonCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Weekly macros")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    if foodEntries.isEmpty {
                        Text("No logged foods yet.")
                            .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                    } else {
                        let totals = weeklyMacroTotals
                        // No target exists for a weekly total, so the
                        // bars are scaled to the week's largest macro
                        // (relative lengths) instead of always full.
                        let scale = max(totals.protein, totals.carbs, totals.fat, 1)
                        MacroBarRow(label: "Protein", value: totals.protein, color: PlatonColor.protein, unit: "g", topOfRange: scale)
                        MacroBarRow(label: "Carbs", value: totals.carbs, color: PlatonColor.carbs, unit: "g", topOfRange: scale)
                        MacroBarRow(label: "Fat", value: totals.fat, color: PlatonColor.fat, unit: "g", topOfRange: scale)
                    }
                }
            }

            // Micro Consumption, below Macro Consumption.
            PlatonCard {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Micro Consumption")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Spacer()
                        Button { path.append(.microSettings) } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Micro settings")
                    }
                    if selectedMicros.isEmpty {
                        Text("No micros selected. Choose up to 4 in Micro settings.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(selectedMicros).sorted(), id: \.self) { micro in
                        microRow(micro)
                    }
                    Text("Amounts only. Values show only what was listed for logged foods, averaged over \(microLoggedDaysCount == 1 ? "1 day" : "\(microLoggedDaysCount) days") with logged foods.")
                        .font(.system(size: PlatonType.caption))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var weeklyMacroTotals: (protein: Double, carbs: Double, fat: Double) {
        let start = Calendar.current.startOfWeek(for: Date(), weekStart: profile?.weekStart ?? .monday)
        let entries = foodEntries.filter { $0.date >= start }
        return (
            entries.reduce(0) { $0 + $1.protein },
            entries.reduce(0) { $0 + $1.carbs },
            entries.reduce(0) { $0 + $1.fat }
        )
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
        return HStack {
            Text(micro).font(.system(size: PlatonType.body))
            Spacer()
            if let value {
                Text("\(value.cleanNumber) \(unit)/day avg")
                    .font(.system(size: PlatonType.body))
            } else {
                Text("not listed").font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
            }
        }
    }

    private var workoutsSection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if sessions.isEmpty {
                PlatonEmptyState(message: "No finished workouts yet.", systemImage: "dumbbell")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(consistencyText)
                        .font(.system(size: PlatonType.body))
                    Text("Counts active days in the last 28 days under the uniform active-day rule: a day with a weigh-in, logged food, finished workout, or activity of any kind. No planned total is tracked, so this is active days only — not a percentage of a plan.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                Text("Recent Workouts")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                ForEach(sessions.prefix(5)) { session in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.workoutName)
                                .font(.system(size: PlatonType.body, weight: .medium))
                            Text("\(session.exercises.count) exercises · \(session.durationMinutes.map { "\($0) min" } ?? "duration not recorded")")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(session.date, style: .date)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Personal records")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                // PR semantics, stated explicitly (SM-3,
                // assistant-chosen wording): Progress PRs are
                // global bests; wrap-up PRs compare only the
                // previous session of the same workout, so the
                // two lists cannot be confused.
                Text("Progress PRs are the best estimated 1RM for each exercise across ALL sessions, whatever workout they were in. Wrap-up PRs are different: they compare only the previous session of the SAME workout.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                let prs = personalRecords
                if prs.isEmpty {
                    Text("No personal records yet.")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                } else {
                    ForEach(prs, id: \.self) { record in
                        Label(record, systemImage: "trophy.fill")
                            .font(.system(size: PlatonType.body))
                    }
                }
                Text("Volume trend")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                Text("Working volume counts completed working and drop sets only — warmup and deload sets are excluded. Each workout is compared only with its own previous session.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                ForEach(volumeTrend, id: \.workoutName) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.workoutName)
                            .font(.system(size: PlatonType.body, weight: .medium))
                        Text("Latest · \(row.latestDate, style: .date): \(row.latestVolume.cleanNumber) lb·reps")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                        if let previousDate = row.previousDate, let previousVolume = row.previousVolume {
                            let change = row.latestVolume - previousVolume
                            Text("Previous · \(previousDate, style: .date): \(previousVolume.cleanNumber) lb·reps · \(volumeChangeText(change))")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        } else {
                            Text("First logged session for this workout — no previous volume to compare.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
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

    private var personalRecords: [String] {
        // Keyed by exerciseId (sessions carry it): same-named
        // exercises from different library entries no longer merge
        // into one record. The displayed name is the name on the
        // entry that set the best, and the date is the session date
        // that set it (sets carry no date of their own).
        var best: [String: (name: String, estimate: Double, date: Date)] = [:]
        for session in sessions {
            for exercise in session.exercises {
                for set in exercise.sets where set.isComplete && (set.type == .working || set.type == .drop) {
                    // PRs count completed working + drop sets only: warmup and
                    // light-deload sets never set records, and neither do
                    // unticked sets (H-9: unticked sets count for nothing).
                    let estimate = estimated1RM(weight: set.weight, reps: set.reps)
                    if estimate > (best[exercise.exerciseId]?.estimate ?? 0) {
                        best[exercise.exerciseId] = (name: exercise.exerciseName, estimate: estimate, date: session.date)
                    }
                }
            }
        }
        return best.values.map { "\($0.name): estimated 1RM \($0.estimate.cleanNumber) lb · \($0.date.formatted(date: .abbreviated, time: .omitted))" }.sorted()
    }

    private var stepsRow: some View {
        // STOPPED (Patch 41, flagged): the reference Steps row
        // shows "N / goal steps today", a progress bar, a
        // percent, and a chevron to a destination. None of
        // those exists in this file — no step count, no step
        // goal, no HealthKit fetch, and no destination — so
        // inventing them would be invented data/behavior. Only
        // the walking icon tile was added; every word, the
        // "—" value, and the non-interactive behavior are
        // exactly as before, including the "Not connected"
        // text when Health sync is off.
        PlatonCard {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(PlatonColor.accent.opacity(0.12))
                        .frame(width: 44, height: 44)
                    Image(systemName: "figure.walk")
                        .font(.system(size: PlatonType.title2))
                        .foregroundStyle(PlatonColor.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Steps")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    if profile?.healthSyncEnabled == true {
                        Text("Health sync is on, but no step data has been imported in this build.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Not connected. Turn on Health sync in Settings to connect Apple Health.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("—")
                    .font(.system(size: PlatonType.title2, weight: .semibold))
            }
        }
    }

    private var recoverySection: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            PlatonSectionHeader(title: "Recovery")
            Text("Connect Apple Health on your iPhone to import sleep, resting heart rate, HRV, and steps. No data has been imported in this build.")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            HStack(spacing: PlatonLayout.gap) {
                recoveryTile(title: "Sleep", value: "—")
                recoveryTile(title: "Resting HR", value: "—")
                recoveryTile(title: "HRV", value: "—")
                recoveryTile(title: "Steps", value: "—")
            }
        }
    }

    private func recoveryTile(title: String, value: String) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: PlatonType.caption)).foregroundStyle(.secondary)
                Text(value).font(.system(size: PlatonType.title3, weight: .semibold))
                Text("No data yet").font(.system(size: PlatonType.caption)).foregroundStyle(.secondary)
            }
        }
    }

    private func tile(title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PlatonCard {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(title).font(.system(size: PlatonType.caption)).foregroundStyle(.secondary)
                        Image(systemName: "info.circle").font(.system(size: PlatonType.caption)).foregroundStyle(.secondary)
                    }
                    Text(value).font(.system(size: PlatonType.title3, weight: .semibold))
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var tdeePopover: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let breakdown = tdeeBreakdown, let profile {
                Text(breakdown.usedBlend ? "Blended estimate" : "Picker-only estimate")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                breakdownRow("BMR (Mifflin-St Jeor)", "\(breakdown.bmr.cleanNumber) cal")
                breakdownRow("Activity picker (\(activityLevelLabel(profile.activityLevel)))", "\(breakdown.pickerTDEE.cleanNumber) cal")
                if let measured = breakdown.measured {
                    breakdownRow("Measured activity — logged cardio only (28 days, recency-weighted, active days only)", "\(measured.cleanNumber) cal/day")
                } else {
                    Text("Fewer than 7 active days logged, so the picker value is used on its own.")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                }
                breakdownRow("Estimated TDEE\(breakdown.usedBlend ? " (blended)" : " (picker-only)")", "\(breakdown.blended.cleanNumber) cal")
                // The old caption claimed the value used "only what
                // you entered in your profile", which is false
                // whenever the blend is active: the blend also uses
                // logged cardio calories. This caption states
                // exactly what the blend uses, matching the
                // Settings intro wording.
                Text(breakdown.usedBlend
                    ? "Blended estimate: Mifflin-St Jeor BMR × activity picker, blended 50/50 with measured activity — logged cardio calories only, recency-weighted over the last 28 days, active days only — and capped at ±15% of the picker value. No step data in this build."
                    : "Picker-only estimate: Mifflin-St Jeor BMR × activity picker, from what you entered in your profile. No step data in this build. With 7 or more active days of logged cardio in the last 28 days, the live estimate blends in measured activity instead.")
                    .font(.system(size: PlatonType.caption)).foregroundStyle(.secondary)
            } else {
                Text("Set up your profile (sex, age, height, weight) to see an estimated TDEE.")
                    .font(.system(size: PlatonType.sub))
            }
            // Done/close affordance (UM-23, assistant-chosen):
            // every tile popover carries one.
            Button("Done") { showTDEEPopover = false }
                .platonSecondary()
        }
        .padding()
        // Adaptive sizing (UM-23): max-width, not a fixed 300pt.
        .frame(maxWidth: 340)
    }

    private func activityLevelLabel(_ level: ActivityLevel) -> String {
        switch level {
        case .sedentary: return "Sedentary"
        case .light: return "Lightly active"
        case .moderate: return "Moderately active"
        case .active: return "Active"
        case .veryActive: return "Very active"
        }
    }

    private func breakdownRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: PlatonType.sub))
            Spacer()
            Text(value).font(.system(size: PlatonType.sub, weight: .semibold))
        }
    }

    /// Tile popover body (UM-23): adaptive max-width, not a
    /// fixed 280pt, with a Done/close affordance. No custom
    /// presentation adaptation is set, so on iPhone these
    /// present as sheets (the system default for popovers),
    /// dismissible via Done, drag, or tap-outside — verify on
    /// device (D-40).
    private func popoverText(_ text: String, onDone: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text(text)
                .font(.system(size: PlatonType.sub))
            Button("Done", action: onDone)
                .platonSecondary()
        }
        .padding()
        .frame(maxWidth: 340)
    }
}

/// Day-starts with any logged activity under the uniform
/// active-day rule (SM-5, Patch 31, assistant-decided uniform
/// rule, identical in all Patch 31 workers' briefs): a day
/// counts as active if it has a WeighIn, a FoodEntry, a
/// WorkoutSession, OR an ActivityLog of any kind. Drives the
/// streak, the streak popover wording, and consistency
/// counting in Progress. TDEE blending is unchanged (the
/// delegated model, untouched).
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

/// One row of the merged, chronological Progress Entries list.
/// Identity is the underlying stored record's object identity, so
/// two entries on the same day never share an id.
private enum ProgressEntryItem: Identifiable {
    case checkIn(CheckInRecord)
    case photoSet(ProgressPhotoSet)

    var id: ObjectIdentifier {
        switch self {
        case .checkIn(let record): return ObjectIdentifier(record)
        case .photoSet(let set): return ObjectIdentifier(set)
        }
    }

    var date: Date {
        switch self {
        case .checkIn(let record): return record.weekStartDate
        case .photoSet(let set): return set.date
        }
    }
}

private struct MacroBarRow: View {
    var label: String
    var value: Double
    var color: Color
    var unit: String
    var topOfRange: Double

    var body: some View {
        HStack {
            Text(label).font(.system(size: PlatonType.body)).frame(width: 64, alignment: .leading)
            PlatonBar(value: value, topOfRange: topOfRange, fillColor: color, height: 8)
                .frame(maxWidth: .infinity)
            Text("\(value.cleanNumber) \(unit)").font(.system(size: PlatonType.sub)).frame(width: 76, alignment: .trailing)
        }
    }
}

private struct GoalPickerPage: View {
    var profile: Profile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var goal: Goal = .maintain
    @State private var pace = ""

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
        // No Cancel toolbar item (UM-22): pushed page, back
        // chevron is the exit; Save below is the draft-commit
        // action and stays.
            VStack(spacing: PlatonLayout.gap) {
                    ForEach([Goal.loseFat, Goal.maintain, Goal.leanBulk], id: \.self) { option in
                        Button(option.label) {
                            goal = option
                            if option == .maintain {
                                // Clear the in-sheet pace too, so
                                // switching back does not resurrect it.
                                pace = ""
                            }
                        }
                        .buttonStyle(PlatonButtonStyle(isPrimary: goal == option))
                    }
                    if goal != .maintain {
                        HStack(spacing: PlatonLayout.gap) {
                            ForEach(presetPaces, id: \.self) { preset in
                                Button("\(preset.cleanNumber) lb/week") { pace = String(preset) }
                                    .buttonStyle(PlatonButtonStyle(isPrimary: paceValue == preset))
                            }
                        }
                        HStack {
                            Text("Pace (lb per week)")
                            Spacer()
                            TextField("0.5", text: $pace)
                                .keyboardType(.decimalPad)
                                .platonField()
                                .frame(width: 90)
                        }
                        if paceOverCap {
                            Text("Pace is capped at 2.0 lb per week.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                    }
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
                    .disabled(goal != .maintain && (paceValue ?? 0) <= 0)
                }
            .platonPushedPage()
            .onAppear {
                    goal = profile.goal
                    // A stored pace of 0 means Maintain cleared it:
                    // start blank instead of resurrecting it.
                    pace = profile.paceLbsPerWeek == 0 ? "" : String(profile.paceLbsPerWeek)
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
                        .foregroundStyle(.secondary)
                    if capMessageShown {
                        Text("Pick up to 4 — turn one off first.")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                    }
                    Text("Only Fiber, Sodium, and Sugar have data from logged foods in this build. The others will read “not listed”.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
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
                    }
                }
            .platonPushedPage()
    }
}

private struct CheckInPage: View {
    var profile: Profile?
    var datedWeeklyAverages: [(weekStart: Date, weekLabel: String, averageLbs: Double, changeVsPrior: Double?)]
    var weighInDates: [Date] = []

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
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

    var body: some View {
        // Pushed-page chrome (UH-1/UM-31): ScrollView + glass
        // field background + margin + 96pt bottom clearance, so
        // tall content (evidence text) scrolls at large Dynamic
        // Type. No Cancel toolbar item (UM-22): pushed page,
        // back chevron is the exit; Save check-in below is the
        // action (draft-commit, kept).
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    if hasGapWeek {
                        Text("No weigh-ins last week — rate cannot be computed.")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("The two most recent weighed weeks are not next to each other, so comparing them would not be a one-week rate. Log weigh-ins for the missing week, then check in again.")
                            .font(.system(size: PlatonType.body))
                    } else if isStale {
                        Text("Weigh-ins are too old for a check-in verdict.")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("The most recent weighed week is older than last week. Log weigh-ins for a recent week, then check in again.")
                            .font(.system(size: PlatonType.body))
                    } else if isPartial {
                        Text("Not enough weigh-ins in the most recent week for a verdict.")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("Only \(latestWeekLoggedDays) day\(latestWeekLoggedDays == 1 ? "" : "s") with weigh-ins in the most recent week. Log weigh-ins on at least 3 days that week, then check in again.")
                            .font(.system(size: PlatonType.body))
                    } else if let verdictText {
                        Text(verdictText)
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        if let evidenceText {
                            Text(evidenceText)
                                .font(.system(size: PlatonType.body))
                        }
                        Text("Rates within ±0.2 lb/week of your target count as on track. Advisory only — nothing changes automatically.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Two weeks of weigh-ins are needed for a check-in verdict.")
                            .font(.system(size: PlatonType.body))
                    }
                    // No-verdict check-ins CAN be recorded (UM-20):
                    // when no verdict is computable the guard text
                    // above is the evidence, and saving stores
                    // the existing "No verdict yet" fallback
                    // instead of dead-ending "enter late".
                    if verdictText == nil {
                        Text("No verdict can be computed from the evidence above. Saving records this check-in as “No verdict yet” — advisory only, nothing changes automatically.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    TextField("Suggested calorie change (optional)", text: $suggestedChangeText)
                        .keyboardType(.numbersAndPunctuation)
                        .platonField()
                    if !isSuggestionValid {
                        Text("Enter a whole number (for example 150 or -150), or leave it blank. Decimals and units are not accepted.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.danger)
                    }
                    Text("Recording a suggestion does not change your calorie target.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    Button("Save check-in") {
                        guard let profile else { return }
                        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
                        let trimmed = suggestedChangeText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let record = CheckInRecord(
                            weekStartDate: weekStart,
                            verdict: verdictText ?? "No verdict yet",
                            appliedCalorieChange: trimmed.isEmpty ? nil : Int(trimmed)
                        )
                        modelContext.insert(record)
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
    }
}
