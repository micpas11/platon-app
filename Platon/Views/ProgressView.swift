import SwiftUI
import SwiftData
import Charts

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
    @State private var showGoalPicker = false
    @State private var showPhotoTape = false
    @State private var showMicroSettings = false
    /// Selected micros, persisted with @AppStorage as a
    /// comma-joined string (micro names contain no commas), so the
    /// choice survives relaunch. Defaults: Fiber, Sodium, Sugar.
    @AppStorage("progress.selectedMicros") private var selectedMicrosRaw: String = "Fiber,Sodium,Sugar"
    @State private var showTDEEPopover = false
    @State private var showStreakPopover = false
    @State private var showAvgCalPopover = false
    @State private var showCheckIn = false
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

    private var loggedDays: Set<Date> {
        Set(weighIns.map(\.date.dayStart) + foodEntries.map(\.date.dayStart) + sessions.map(\.date.dayStart))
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

    /// Weekly averages from Logic: oldest week first, only weeks with
    /// weigh-ins, change nil for the earliest week.
    private var weeklyAverages: [(weekLabel: String, averageLbs: Double, changeVsPrior: Double?)] {
        guard let profile else { return [] }
        return Platon.weeklyAverages(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            weekStart: profile.weekStart
        )
    }

    /// The same weekly averages, carrying each week's start date so
    /// the check-in sheet can detect a gap week instead of comparing
    /// non-adjacent weeks as if they were consecutive.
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

    private var weightConfidenceText: String {
        let result = weightConfidence(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date(),
            windowDays: 30
        )
        return "Score \(Int(result.score))/100 · \(result.band.rawValue.capitalized) confidence · \(Int(result.coverage * 100))% of days logged in the last 30 days"
    }

    private var checkInDue: Bool {
        guard let profile else { return false }
        let weekday = Calendar.current.component(.weekday, from: Date())
        guard weekday == profile.checkInWeekday else { return false }
        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
        return !checkIns.contains { $0.weekStartDate.isSameDay(as: weekStart) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Goal card.
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Goal")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            if let profile {
                                // Pace only applies to Lose Fat / Lean Bulk;
                                // Maintain has no weekly rate.
                                if profile.goal == .maintain {
                                    Text(profile.goal.label)
                                        .font(.system(size: PlatonType.body))
                                } else {
                                    Text("\(profile.goal.label) · \(profile.paceLbsPerWeek.cleanNumber) lb per week")
                                        .font(.system(size: PlatonType.body))
                                }
                            } else {
                                Text("No goal set yet.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                            Button("Change") { showGoalPicker = true }
                                .font(.system(size: PlatonType.sub))
                        }
                    }

                    if checkInDue {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Weekly check-in due")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Button("Open check-in") { showCheckIn = true }
                                    .platonPrimary()
                            }
                        }
                    }

                    // Weight (expandable).
                    expandableSection(title: "Weight", isExpanded: $weightExpanded) {
                        weightSection
                    }
                    // Nutrition (expandable).
                    expandableSection(title: "Nutrition", isExpanded: $nutritionExpanded) {
                        nutritionSection
                    }
                    // Workouts (expandable).
                    expandableSection(title: "Workouts", isExpanded: $workoutsExpanded) {
                        workoutsSection
                    }

                    // Bonus Tracking: vertical stack.
                    PlatonSectionHeader(title: "Bonus Tracking")
                    VStack(spacing: PlatonLayout.gap) {
                        stepsRow
                        Button {
                            showPhotoTape = true
                        } label: {
                            PlatonCard {
                                HStack {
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

                    // Progress Entries.
                    PlatonSectionHeader(title: "Progress Entries")
                    if checkIns.isEmpty && photoSets.isEmpty {
                        PlatonEmptyState(message: "No progress entries yet.", systemImage: "list.bullet")
                    } else {
                        ForEach(checkIns) { record in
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
                        }
                        // Photo/tape sets are progress entries too:
                        // previously only check-ins were listed here.
                        ForEach(photoSets) { set in
                            PlatonCard {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Photo / tape entry · \(set.date, style: .date)")
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                    Text("\(set.photoFilenames.count) photos · \(set.tapeMeasurements.count) tape measurements")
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
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            .navigationTitle("Progress")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showGoalPicker) {
                if let profile { GoalPickerSheet(profile: profile) }
            }
            .sheet(isPresented: $showPhotoTape) {
                PhotoTapeStubView()
            }
            .sheet(isPresented: $showMicroSettings) {
                MicroSettingsSheet(selected: selectedMicrosBinding)
            }
            .sheet(isPresented: $showCheckIn) {
                CheckInSheet(profile: profile, datedWeeklyAverages: datedWeeklyAverages)
            }
        }
    }

    // MARK: - Sections

    private func expandableSection<Content: View>(title: String, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                isExpanded.wrappedValue.toggle()
            } label: {
                HStack {
                    Text(title).font(.system(size: PlatonType.title2, weight: .semibold))
                    Spacer()
                    Image(systemName: isExpanded.wrappedValue ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary)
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
                    ForEach(weeklyAverages, id: \.weekLabel) { row in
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
                    if weeklyAverages.isEmpty {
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
                    popoverText("Streak counts consecutive days with at least one logged weigh-in, meal, or workout, ending today.")
                }
                tile(title: "Avg Calories", value: averageCalories.map { "\($0.cleanNumber) cal" } ?? "—") {
                    showAvgCalPopover = true
                }
                .popover(isPresented: $showAvgCalPopover) {
                    popoverText("Average calories per day across days with logged foods only. Days with no logged foods are not counted.")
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
                        Button { showMicroSettings = true } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Micro settings")
                    }
                    ForEach(Array(selectedMicros).sorted(), id: \.self) { micro in
                        microRow(micro)
                    }
                    Text("Amounts only. Values show only what was listed for logged foods.")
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
                    Text("Counts finished workouts logged in the last 28 days. No planned total is tracked, so this is completed sessions only — not a percentage of a plan.")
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
            }
        }
    }

    /// Consistency as a real rate over a stated window: finished
    /// workouts in the last 28 days, as a per-week average. No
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
        let recent = sessions.filter { $0.date.dayStart >= start && $0.date.dayStart <= end }.count
        let perWeek = Double(recent) / 4
        return "Consistency (last 4 weeks): \(recent) finished workouts · \(perWeek.cleanNumber) per week on average."
    }

    private var personalRecords: [String] {
        // Keyed by exerciseId (sessions carry it): same-named
        // exercises from different library entries no longer merge
        // into one record. The displayed name is the name on the
        // entry that set the best.
        var best: [String: (name: String, estimate: Double)] = [:]
        for session in sessions {
            for exercise in session.exercises {
                for set in exercise.sets where set.isComplete && (set.type == .working || set.type == .drop) {
                    // PRs count completed working + drop sets only: warmup and
                    // light-deload sets never set records, and neither do
                    // unticked sets (H-9: unticked sets count for nothing).
                    let estimate = estimated1RM(weight: set.weight, reps: set.reps)
                    if estimate > (best[exercise.exerciseId]?.estimate ?? 0) {
                        best[exercise.exerciseId] = (name: exercise.exerciseName, estimate: estimate)
                    }
                }
            }
        }
        return best.values.map { "\($0.name): estimated 1RM \($0.estimate.cleanNumber) lb" }.sorted()
    }

    private var stepsRow: some View {
        PlatonCard {
            HStack {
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
                    breakdownRow("Measured activity (28 days)", "\(measured.cleanNumber) cal/day")
                } else {
                    Text("Fewer than 7 active days logged, so the picker value is used on its own.")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                }
                breakdownRow("Estimated TDEE", "\(breakdown.blended.cleanNumber) cal")
                Text("Blended values are capped at ±15% of the picker value. Uses only what you entered in your profile — no step data in this build.")
                    .font(.system(size: PlatonType.caption)).foregroundStyle(.secondary)
            } else {
                Text("Set up your profile (sex, age, height, weight) to see an estimated TDEE.")
                    .font(.system(size: PlatonType.sub))
            }
        }
        .padding()
        .frame(width: 300)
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

    private func popoverText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: PlatonType.sub))
            .padding()
            .frame(width: 280)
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

private struct GoalPickerSheet: View {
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
        PlatonSheet {
            NavigationStack {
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
                                .textFieldStyle(.roundedBorder)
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
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Goal")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .onAppear {
                    goal = profile.goal
                    // A stored pace of 0 means Maintain cleared it:
                    // start blank instead of resurrecting it.
                    pace = profile.paceLbsPerWeek == 0 ? "" : String(profile.paceLbsPerWeek)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}

/// Micro settings: 8 micros, pick up to 4. Amounts only.
/// The selection is persisted by the caller (see ProgressView's
/// @AppStorage-backed binding).
private struct MicroSettingsSheet: View {
    @Binding var selected: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var capMessageShown = false

    private let allMicros = ["Fiber", "Sodium", "Sugar", "Calcium", "Iron", "Potassium", "Vitamin C", "Vitamin D"]

    var body: some View {
        PlatonSheet {
            NavigationStack {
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
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Micro Consumption")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }
}

private struct CheckInSheet: View {
    var profile: Profile?
    var datedWeeklyAverages: [(weekStart: Date, weekLabel: String, averageLbs: Double, changeVsPrior: Double?)]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var appliedChange = ""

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

    private var verdict: CheckInVerdict {
        guard !hasGapWeek, datedWeeklyAverages.count >= 2, let profile else { return .notEnoughData }
        let last = datedWeeklyAverages[datedWeeklyAverages.count - 1]
        let prior = datedWeeklyAverages[datedWeeklyAverages.count - 2]
        let targetRate: Double
        switch profile.goal {
        case .loseFat: targetRate = -profile.paceLbsPerWeek
        case .leanBulk: targetRate = profile.paceLbsPerWeek
        case .maintain: targetRate = 0
        }
        return checkInVerdict(
            lastWeekAvg: last.averageLbs,
            priorWeekAvg: prior.averageLbs,
            targetRateLbsPerWeek: targetRate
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
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    if hasGapWeek {
                        Text("No weigh-ins last week — rate cannot be computed.")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("The two most recent weighed weeks are not next to each other, so comparing them would not be a one-week rate. Log weigh-ins for the missing week, then check in again.")
                            .font(.system(size: PlatonType.body))
                    } else if let verdictText {
                        Text(verdictText)
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("Rates within ±0.2 lb/week of your target count as on track. Advisory only — nothing changes automatically.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Two weeks of weigh-ins are needed for a check-in verdict.")
                            .font(.system(size: PlatonType.body))
                    }
                    TextField("Suggested calorie change (optional)", text: $appliedChange)
                        .keyboardType(.numbersAndPunctuation)
                        .textFieldStyle(.roundedBorder)
                    Text("Recording a suggestion does not change your calorie target.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    Button("Save check-in") {
                        guard let profile else { return }
                        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
                        let record = CheckInRecord(
                            weekStartDate: weekStart,
                            verdict: verdictText ?? "No verdict yet",
                            appliedCalorieChange: Int(appliedChange)
                        )
                        modelContext.insert(record)
                        try? modelContext.save()
                        dismiss()
                    }
                    .platonPrimary()
                    .disabled(verdictText == nil)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Weekly check-in")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}
