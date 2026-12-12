import SwiftUI
import SwiftData
import Charts
import Foundation

// MARK: - Patch 107 (F34–F38): Progress analysis pages
//
// The three pushed destination pages behind the Progress tab's
// "See Full Analysis" buttons, plus the chart views extracted from
// the tab so the card and the destination share one body each
// (duplicated 100+ line chart bodies WILL drift — see the
// Patch 107 scoping document). Every block is functional off real
// logged data; there are no placeholder blocks. Each destination
// page owns its own @Query + @State (the StepGoalDetailView
// pattern); sections are named child View structs, AnyView-erased
// at the page boundary (Patch 100.8 view-type-depth lesson).
//
// Everything-functional + formatting rules in force here: macro
// displays use `macroWholeNumber`; explicit `%+.1f` only for the
// weight deltas the user specified (F34 pill, mini-cards); the
// Weight Change table renders medians to one decimal (Patch 173)
// and keeps `cleanNumber` for the change column.

// MARK: - Shared helpers

/// Thousands-separated integers, as the reference's
/// `toLocaleString("en-US")` tick labels. Mirrors ProgressView's
/// private `groupedInteger` (private there, so repeated here —
/// the StepGoalDetailView `grouped()` precedent).
func analysisGroupedInteger(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en-US")
    formatter.numberStyle = .decimal
    formatter.maximumFractionDigits = 0
    return formatter.string(from: NSNumber(value: value)) ?? "\(cappedInt(value))"
}

/// Target range band for one macro-chart metric. Moved verbatim
/// from ProgressView's private `targetBand(for:)` (Patch 59):
/// calories = centre ± 50; with all four custom values set, the
/// highs are the custom tops and the lows follow the override
/// rule; otherwise the Logic recommendation ranges. Nil when no
/// target can be derived. Callers pass the inputs explicitly —
/// this file has no access to ProgressView's private state.
func progressTargetBand(
    for metric: MacroChartMetric,
    profile: Profile?,
    calculationWeight: Double?,
    cardioCaloriesByDay: [Date: Double]
) -> (low: Double, high: Double)? {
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

/// Weigh-ins in a `.pg-range` window ("14d"/"30d"/"6mo"/"All"),
/// mirroring ProgressView's `rangedWeighIns` with the range passed
/// explicitly so the card and the destination can each own theirs.
func analysisRangedWeighIns(weighIns: [WeighIn], range: String, today: Date = Date()) -> [WeighIn] {
    guard range != "All" else { return weighIns }
    let days = range == "14d" ? 14 : range == "30d" ? 30 : 183
    guard let start = Calendar.current.date(byAdding: .day, value: -(days - 1), to: today.dayStart) else { return weighIns }
    return weighIns.filter { $0.date >= start }
}

/// Range titles for the Weight destination header (prototype
/// `titles` dict in `pgRenderWeight`).
func analysisRangeTitle(_ range: String) -> String {
    switch range {
    case "14d": return "Past 14 days"
    case "30d": return "Past 30 days"
    case "6mo": return "Past 6 months"
    default: return "All time"
    }
}

/// F34 (Q1, option c): recent-7-days median minus prior-7-days median,
/// both windows anchored to today — the prototype's `weekly`
/// value. Nil when either window has no readings ("—" on the
/// pill). Patch 190 (F134): the Weight destination's Weekly
/// Trend mini-card no longer shares this computation — it
/// uses its own ranged weekly-median series; the Progress
/// card pill in ProgressView.swift still does.
func fourteenDayWeightDelta(weighIns: [WeighIn], today: Date = Date()) -> Double? {
    let readings = weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) }
    guard let recent = Platon.rollingMedian(weighIns: readings, endDate: today, days: 7),
          let priorEnd = Calendar.current.date(byAdding: .day, value: -7, to: today),
          let prior = Platon.rollingMedian(weighIns: readings, endDate: priorEnd, days: 7) else { return nil }
    return recent - prior
}

/// Signed one-decimal weight delta ("-2.0 lbs", "+1.5 lbs") or
/// "—" when nil. Explicit `%+.1f`: `cleanNumber` would print
/// "-2" and drop the sign.
func signedWeightText(_ value: Double?) -> String {
    guard let value else { return "—" }
    return String(format: "%+.1f lbs", value)
}

/// Per-day macro sums keyed by day start, for the adherence
/// calendar and the weekly-average tiles.
func analysisDailySums(entries: [FoodEntry]) -> [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)] {
    var sums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)] = [:]
    for entry in entries {
        let day = entry.date.dayStart
        var sum = sums[day] ?? (calories: 0, protein: 0, carbs: 0, fat: 0)
        sum.calories += entry.calories
        sum.protein += entry.protein
        sum.carbs += entry.carbs
        sum.fat += entry.fat
        sums[day] = sum
    }
    return sums
}

/// Sums over one 7-day week starting `weekStart`, plus how many
/// of the 7 days have logged foods.
func analysisWeekSum(
    sums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)],
    weekStart: Date
) -> (calories: Double, protein: Double, carbs: Double, fat: Double, loggedDays: Int) {
    var total = (calories: 0.0, protein: 0.0, carbs: 0.0, fat: 0.0)
    var loggedDays = 0
    for offset in 0..<7 {
        guard let day = Calendar.current.date(byAdding: .day, value: offset, to: weekStart) else { continue }
        if let sum = sums[day.dayStart] {
            total.calories += sum.calories
            total.protein += sum.protein
            total.carbs += sum.carbs
            total.fat += sum.fat
            loggedDays += 1
        }
    }
    return (total.calories, total.protein, total.carbs, total.fat, loggedDays)
}

// MARK: - Consistency + streak (Q2, option a)

/// Weeks trained, current/best week streaks, and this week's
/// finished-workout count. A week counts with ≥ 1 finished
/// workout (a session with recorded exercises — the Patch 99.11
/// rule). Weeks follow `weekStart`; the window is the current
/// week + the 3 before it.
struct AnalysisConsistency {
    let percent: Int
    let streakWeeks: Int
    let bestWeeks: Int
    let sessionsThisWeek: Int
}

func analysisConsistency(sessions: [WorkoutSession], weekStart: WeekStart, today: Date = Date()) -> AnalysisConsistency {
    let finished = sessions.filter { !$0.exercises.isEmpty }
    let currentStart = Calendar.current.startOfWeek(for: today, weekStart: weekStart)
    func start(offsetWeeks: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offsetWeeks * 7, to: currentStart) ?? currentStart
    }
    func hasFinishedSession(inWeekStarting week: Date) -> Bool {
        guard let end = Calendar.current.date(byAdding: .day, value: 7, to: week) else { return false }
        return finished.contains { $0.date >= week && $0.date < end }
    }
    let trainedWeeks = (0..<4).filter { hasFinishedSession(inWeekStarting: start(offsetWeeks: -$0)) }.count
    let percent = Int((Double(trainedWeeks) / 4.0 * 100).rounded())
    // Streak: consecutive finished weeks ending this week.
    var streak = 0
    var offset = 0
    while hasFinishedSession(inWeekStarting: start(offsetWeeks: -offset)) {
        streak += 1
        offset += 1
    }
    // Best: longest consecutive run over all history.
    var finishedWeekStarts: Set<Date> = []
    for session in finished {
        finishedWeekStarts.insert(Calendar.current.startOfWeek(for: session.date, weekStart: weekStart))
    }
    var best = 0
    var run = 0
    var previous: Date?
    for week in finishedWeekStarts.sorted() {
        if let previous, let expected = Calendar.current.date(byAdding: .day, value: 7, to: previous), week == expected {
            run += 1
        } else {
            run = 1
        }
        best = max(best, run)
        previous = week
    }
    let thisWeekEnd = Calendar.current.date(byAdding: .day, value: 7, to: currentStart) ?? currentStart
    let sessionsThisWeek = finished.filter { $0.date >= currentStart && $0.date < thisWeekEnd }.count
    return AnalysisConsistency(percent: percent, streakWeeks: streak, bestWeeks: best, sessionsThisWeek: sessionsThisWeek)
}

/// Counting sets (completed working + drop) in the current
/// calendar month — the Monthly Vol. tile is a SET COUNT, not
/// lb·reps (prototype tile reads "0 / sets this month").
func analysisMonthlyCountingSets(sessions: [WorkoutSession], today: Date = Date()) -> Int {
    let calendar = Calendar.current
    let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today.dayStart
    guard let nextMonth = calendar.date(byAdding: .month, value: 1, to: monthStart) else { return 0 }
    // Patch 107.4: broken into separately-typed steps — the
    // chained filter/flatMap/filter/count expression timed out
    // the type checker. Same result: completed working/drop
    // sets in the current calendar month.
    let monthSessions: [WorkoutSession] = sessions.filter { $0.date >= monthStart && $0.date < nextMonth }
    let monthExercises: [LoggedExercise] = monthSessions.flatMap { $0.exercises }
    let monthSets: [LoggedSet] = monthExercises.flatMap { $0.sets }
    return monthSets.filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }.count
}

// MARK: - Personal records (Q4, recommended default)

/// One global-best record per exercise, with the previous-best
/// (second-best) estimate for the delta pill. Best = max Epley
/// estimate over completed working/drop sets; the date is the
/// session date that set it. Sorted newest first (Q4, option a).
struct AnalysisPR: Identifiable {
    let id: String
    let exerciseId: String
    let name: String
    let estimate: Double
    let previousBest: Double?
    let date: Date
    let weight: Double
    let reps: Int
}

func analysisPersonalRecords(sessions: [WorkoutSession]) -> [AnalysisPR] {
    var byExercise: [String: (name: String, values: [(estimate: Double, date: Date, weight: Double, reps: Int)])] = [:]
    for session in sessions {
        for exercise in session.exercises {
            for set in exercise.sets where set.isComplete && (set.type == .working || set.type == .drop) {
                let estimate = estimated1RM(weight: set.weight, reps: set.reps)
                var entry = byExercise[exercise.exerciseId] ?? (name: exercise.exerciseName, values: [])
                entry.name = exercise.exerciseName
                entry.values.append((estimate: estimate, date: session.date, weight: set.weight, reps: set.reps))
                byExercise[exercise.exerciseId] = entry
            }
        }
    }
    return byExercise.map { exerciseId, entry in
        let sorted = entry.values.sorted { $0.estimate > $1.estimate }
        let best = sorted[0]
        let previous = sorted.count > 1 ? sorted[1].estimate : nil
        return AnalysisPR(
            id: exerciseId,
            exerciseId: exerciseId,
            name: entry.name,
            estimate: best.estimate,
            previousBest: previous,
            date: best.date,
            weight: best.weight,
            reps: best.reps
        )
    }.sorted { $0.date > $1.date }
}

/// Exercise names whose best set in `session` equals the global
/// best — the PRs set during that session. Used for the
/// Highlights line and the per-row PR-count trophies.
func analysisPRsSet(in session: WorkoutSession, allSessions: [WorkoutSession]) -> [String] {
    var globalBest: [String: Double] = [:]
    for record in analysisPersonalRecords(sessions: allSessions) {
        globalBest[record.exerciseId] = record.estimate
    }
    var names: [String] = []
    for exercise in session.exercises {
        let bestInSession = exercise.sets
            .filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }
            .map { estimated1RM(weight: $0.weight, reps: $0.reps) }
            .max()
        if let best = bestInSession, let global = globalBest[exercise.exerciseId], best >= global {
            names.append(exercise.exerciseName)
        }
    }
    return names
}

// MARK: - "Equivalent to" tile (Q3, answered: random objects)

/// Starter comparison list (Patch 107, Q3 — ASSISTANT-CHOSEN,
/// flagged for the user's veto in the fix log). One object is
/// picked at random per workout, seeded by the session so the
/// tile is stable while viewing and varies across workouts.
/// Count = total lifted ÷ object weight.
struct EquivalentObject {
    let singular: String
    let plural: String
    let weightLbs: Double
}

let equivalentObjects: [EquivalentObject] = [
    EquivalentObject(singular: "gallon of milk", plural: "gallons of milk", weightLbs: 8.6),
    EquivalentObject(singular: "housecat", plural: "housecats", weightLbs: 10),
    EquivalentObject(singular: "bowling ball", plural: "bowling balls", weightLbs: 14),
    EquivalentObject(singular: "bicycle", plural: "bicycles", weightLbs: 30),
    EquivalentObject(singular: "bag of dog food", plural: "bags of dog food", weightLbs: 40),
    EquivalentObject(singular: "golden retriever", plural: "golden retrievers", weightLbs: 65),
    EquivalentObject(singular: "adult human", plural: "adult humans", weightLbs: 170),
    EquivalentObject(singular: "refrigerator", plural: "refrigerators", weightLbs: 250),
    EquivalentObject(singular: "grizzly bear", plural: "grizzly bears", weightLbs: 600),
    EquivalentObject(singular: "grand piano", plural: "grand pianos", weightLbs: 700),
    EquivalentObject(singular: "horse", plural: "horses", weightLbs: 1000),
    EquivalentObject(singular: "small car", plural: "small cars", weightLbs: 3000),
    EquivalentObject(singular: "African elephant", plural: "African elephants", weightLbs: 12000),
    EquivalentObject(singular: "blue whale", plural: "blue whales", weightLbs: 300000),
]

/// The comparison for one workout, or nil when nothing was
/// lifted. Candidates are the objects no heavier than the
/// total (so the count is ≥ 1); when the total is lighter than
/// every object, the lightest object is used with a fractional
/// count. The pick is a stable FNV-1a hash of `seed` — NOT
/// `Hasher`, whose seed is randomized per launch.
func equivalentComparison(totalLifted: Double, seed: String) -> (count: Double, object: EquivalentObject)? {
    guard totalLifted > 0 else { return nil }
    let candidates = equivalentObjects.filter { $0.weightLbs <= totalLifted }
    let pool = candidates.isEmpty ? [equivalentObjects[0]] : candidates
    var hash: UInt64 = 14_695_981_109_346_563_037
    for byte in seed.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 1_099_511_628_211
    }
    let pick = pool[Int(hash % UInt64(pool.count))]
    return (totalLifted / pick.weightLbs, pick)
}

// MARK: - Top 5 Foods (Q7, rank-number tiles)

struct TopFood: Identifiable {
    let id: String
    let name: String
    let brand: String?
    let logCount: Int
    let totalCalories: Double
}

/// Groups entries by `foodKey ?? "name|brand"`, counts entries,
/// sums calories, sorts count desc (tie: calories desc), top 5.
/// The display name/brand come from the group's latest entry.
func analysisTopFoods(entries: [FoodEntry]) -> [TopFood] {
    var groups: [String: (name: String, brand: String?, count: Int, calories: Double, latest: Date)] = [:]
    for entry in entries {
        let key = entry.foodKey ?? "\(entry.foodName)|\(entry.brand ?? "")"
        var group = groups[key] ?? (name: entry.foodName, brand: entry.brand, count: 0, calories: 0, latest: entry.date)
        group.count += 1
        group.calories += entry.calories
        if entry.date > group.latest {
            group.latest = entry.date
            group.name = entry.foodName
            group.brand = entry.brand
        }
        groups[key] = group
    }
    let sorted = groups.map { key, group in
        TopFood(id: key, name: group.name, brand: group.brand, logCount: group.count, totalCalories: group.calories)
    }.sorted { ($0.logCount, $0.totalCalories) > ($1.logCount, $1.totalCalories) }
    return Array(sorted.prefix(5))
}

// MARK: - Adherence calendar states

enum AdherenceDayState {
    case inRange
    case allMacrosHit
    case offTarget
    case missed
    case future
    case noTarget
}

/// Day state from the prototype's `pgRenderCal`: In range =
/// calories within the calorie band; ★ All-macros-hit = in range
/// AND protein ≥ protein-band low; Off Target = food logged but
/// calories outside the band; Missed = nothing logged (past days
/// only); future days are blank; noTarget when no band is
/// derivable (fewer than 3 weigh-in days).
func adherenceDayState(
    day: Date,
    hasFood: Bool,
    calories: Double,
    protein: Double,
    calorieBand: (low: Double, high: Double)?,
    proteinLow: Double?,
    today: Date = Date()
) -> AdherenceDayState {
    if day.dayStart > today.dayStart { return .future }
    guard let band = calorieBand else { return .noTarget }
    guard hasFood else { return .missed }
    let inRange = calories >= band.low && calories <= band.high
    if inRange, let proteinLow, protein >= proteinLow { return .allMacrosHit }
    return inRange ? .inRange : .offTarget
}

// MARK: - Exercise progress points

/// One point per session containing the exercise: heaviest
/// counting set, per-exercise session volume, max Epley 1RM.
struct ExerciseProgressPoint {
    let date: Date
    let weight: Double
    let volume: Double
    let oneRM: Double
}

func analysisExercisePoints(sessions: [WorkoutSession], exerciseId: String) -> [ExerciseProgressPoint] {
    sessions.compactMap { session in
        guard let exercise = session.exercises.first(where: { $0.exerciseId == exerciseId }) else { return nil }
        let counting = exercise.sets.filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }
        guard !counting.isEmpty else { return nil }
        return ExerciseProgressPoint(
            date: session.date,
            weight: counting.map(\.weight).max() ?? 0,
            volume: counting.reduce(0) { $0 + $1.weight * Double($1.reps) },
            oneRM: counting.map { estimated1RM(weight: $0.weight, reps: $0.reps) }.max() ?? 0
        )
    }.sorted { $0.date < $1.date }
}

/// Metric selector for Exercise Progress (Weight/Volume/1RM).
enum ExerciseProgressMetric: String, CaseIterable, Hashable {
    case weight
    case volume
    case oneRM

    var label: String {
        switch self {
        case .weight: return "Weight"
        case .volume: return "Volume"
        case .oneRM: return "1RM"
        }
    }

    func value(from point: ExerciseProgressPoint) -> Double {
        switch self {
        case .weight: return point.weight
        case .volume: return point.volume
        case .oneRM: return point.oneRM
        }
    }
}

// MARK: - Shared small views

/// The "See Full … Analysis →" link button, shared by the three
/// cards and the destination pages. Same geometry as the
/// long-standing "See all" link (accent, gap 5, 8/2 padding,
/// 36pt min-height).
struct AnalysisLinkButton: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .semibold))
            }
            .font(.system(size: PlatonType.sub, weight: .semibold))
            .foregroundStyle(PlatonColor.accent)
            .padding(.vertical, 8)
            .padding(.horizontal, 2)
            .frame(minHeight: 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

/// One PR row: thumbnail, name + date, `W × R` badge, green
/// delta pill vs the previous best (only when a previous best
/// exists and the delta is positive), "Max Weight" caption.
/// Shared by the Workouts card's Recent PRs and the destination
/// history rows.
struct AnalysisPRRow: View {
    var record: AnalysisPR

    /// Patch 152 (W4-16): the unit preference for the delta
    /// pill; stored weights stay lbs, display converts.
    @Query private var profiles: [Profile]
    private var isMetric: Bool { profiles.first?.unitsWeight == .kilograms }

    /// Patch 152 (W4-16): the vs-previous-best delta in the
    /// preference unit, via the existing `lbsToKg` helper.
    private func deltaText(previous: Double) -> String {
        let delta = record.estimate - previous
        let display = isMetric ? lbsToKg(delta) : delta
        return "+\(display.cleanNumber) \(isMetric ? "kg" : "lb")"
    }

    var body: some View {
        HStack(spacing: 12) {
            ExerciseThumbnailView(exerciseId: record.exerciseId, size: 48)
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
                if let previous = record.previousBest, record.estimate - previous > 0 {
                    Text(deltaText(previous: previous))
                        .font(.system(size: PlatonType.footnote, weight: .bold))
                        .monospacedDigit()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(PlatonColor.volt.opacity(0.15))
                        .foregroundStyle(PlatonColor.volt)
                        .clipShape(Capsule())
                }
                Text("Max Weight")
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

// MARK: - Weight chart (shared by the card and the destination)

enum WeightChartMode {
    case card
    case analysis
}

/// The weigh-in chart, extracted whole from `weightSection` so
/// the card and the destination share one body. Card mode is the
/// original chart verbatim (scale-only marks, solid rule, same-day
/// tooltip, "Scale weight" legend, 168pt). Analysis mode adds the
/// Trend line (centered moving average from `trendSeries`),
/// the Trend legend entry, 210pt height, a dashed rule, and
/// nearest-entry snapping with a dual-value callout (F36).
struct WeightChartView: View {
    var weighIns: [WeighIn]
    @Binding var range: String
    var showPeriodMarkers: Bool
    var periodStarts: [Date]
    var averageCycleLengthDays: Int?
    var height: CGFloat
    var mode: WeightChartMode

    @State private var selectedDate: Date?

    private var ranged: [WeighIn] {
        analysisRangedWeighIns(weighIns: weighIns, range: range)
    }

    private var points: [(date: Date, weight: Double, trend: Double?)] {
        let weights = ranged.map(\.weightLbs)
        let trendValues = mode == .analysis ? trendSeries(values: weights) : []
        return ranged.enumerated().map { index, entry in
            (date: entry.date, weight: entry.weightLbs, trend: mode == .analysis ? trendValues[index] : nil)
        }
    }

    /// Y domain padded around the plotted values (F46). Charts
    /// defaults to including zero, which flattens a 142–146 lb
    /// series into a flat line at the top of the chart. Padding
    /// is 25% of the plotted span, at least 1 lb each side, so
    /// day-to-day changes register; trend values are included
    /// so the Trend line is never clipped.
    private var yDomain: ClosedRange<Double> {
        let values = points.flatMap { [$0.weight, $0.trend].compactMap { $0 } }
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let pad = max((high - low) * 0.25, 1.0)
        return max(0, low - pad)...(high + pad)
    }

    /// The point the callout describes. Card: the latest reading
    /// on the selected day, or nothing (the original behavior).
    /// Analysis: the plotted entry nearest the touch (F36) — a
    /// selection between entries snaps to the closest one.
    private var calloutPoint: (date: Date, weight: Double, trend: Double?)? {
        guard let selectedDate, !points.isEmpty else { return nil }
        switch mode {
        case .card:
            guard let latest = ranged.filter({ $0.date.isSameDay(as: selectedDate) }).max(by: { $0.date < $1.date }) else { return nil }
            return (latest.date, latest.weightLbs, nil)
        case .analysis:
            return points.min(by: { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) })
        }
    }

    private var ruleDate: Date? {
        guard selectedDate != nil else { return nil }
        switch mode {
        case .card: return selectedDate
        case .analysis: return calloutPoint?.date
        }
    }

    var body: some View {
        if weighIns.isEmpty {
            ProgressEmptyText(message: "No weigh-ins yet.", variant: .hist)
        } else {
            ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .topTrailing) {
                        Chart(Array(points.enumerated()), id: \.offset) { _, point in
                            // Patch 173/173.1: the two series carry
                            // explicit `.foregroundStyle(by:)` series
                            // values. Without them, Charts
                            // drew the scale and trend LineMarks as
                            // ONE merged path (scale/trend vertices
                            // interleaved — the sawtooth with vertical
                            // jumps), so the trend never read as its
                            // own line. The `chartForegroundStyleScale`
                            // below colors each series; card mode has
                            // only the scale series (trend is nil).
                            LineMark(
                                x: .value("Date", point.date),
                                y: .value("Weight", point.weight)
                            )
                            .foregroundStyle(by: .value("Series", "Scale weight"))
                            PointMark(
                                x: .value("Date", point.date),
                                y: .value("Weight", point.weight)
                            )
                            .foregroundStyle(by: .value("Series", "Scale weight"))
                            if let trendValue = point.trend {
                                LineMark(
                                    x: .value("Date", point.date),
                                    y: .value("Trend", trendValue)
                                )
                                .foregroundStyle(by: .value("Series", "Trend"))
                            }
                            if showPeriodMarkers, isPeriodDay(date: point.date, starts: periodStarts, averageLength: averageCycleLengthDays) {
                                PointMark(
                                    x: .value("Date", point.date),
                                    y: .value("Weight", point.weight)
                                )
                                .symbolSize(90)
                                .foregroundStyle(PlatonColor.cycle)
                            }
                            if let ruleDate {
                                RuleMark(x: .value("Selected date", ruleDate))
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: mode == .analysis ? [6, 4] : []))
                            }
                            if mode == .analysis, let callout = calloutPoint, let trendValue = callout.trend {
                                PointMark(
                                    x: .value("Date", callout.date),
                                    y: .value("Trend", trendValue)
                                )
                                .symbolSize(60)
                                .foregroundStyle(PlatonColor.voltMuted)
                            }
                        }
                        .frame(height: height)
                        .chartForegroundStyleScale([
                            "Scale weight": PlatonColor.faint,
                            "Trend": PlatonColor.voltMuted
                        ])
                        .chartXSelection(value: $selectedDate)
                        .chartYScale(domain: yDomain)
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

                        if let callout = calloutPoint {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(callout.date, style: .date)
                                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.bottom, 4)
                                if let trendValue = callout.trend {
                                    HStack(spacing: 7) {
                                        Circle()
                                            .fill(PlatonColor.voltMuted)
                                            .frame(width: 8, height: 8)
                                        Text("Trend weight")
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .foregroundStyle(PlatonColor.muted)
                                        Spacer()
                                        Text("\(trendValue.cleanNumber) lb")
                                            .font(.system(size: PlatonType.sub, weight: .bold))
                                            .monospacedDigit()
                                    }
                                }
                                HStack(spacing: 7) {
                                    Circle()
                                        .fill(PlatonColor.accent)
                                        .frame(width: 8, height: 8)
                                    Text(mode == .analysis ? "Scale weight" : "Weight")
                                        .font(.system(size: PlatonType.sub, weight: .medium))
                                        .foregroundStyle(PlatonColor.muted)
                                    Spacer()
                                    Text("\(callout.weight.cleanNumber) lb")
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

                    // `.pg-legend`: the card chart draws ONE
                    // series — the raw scale weights — so the
                    // legend names only that series. The
                    // "Trend" item appears only in analysis
                    // mode, where the second series is drawn.
                    HStack(spacing: 18) {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(PlatonColor.faint)
                                .frame(width: 20, height: 3)
                            Text("Scale weight")
                        }
                        if mode == .analysis {
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(PlatonColor.voltMuted)
                                    .frame(width: 20, height: 3)
                                Text("Trend")
                            }
                        }
                    }
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9)

                    ProgressPillGroup(
                        options: ["14d", "30d", "6mo", "All"],
                        selection: $range,
                        horizontalPadding: 0,
                        minHeight: 40
                    )
                    .padding(.top, 14)
                }
            }
        }
    }
}

// MARK: - Weight destination sections

/// A ≤12-point sparkline (prototype `sparklineSample`: ≤ 12
/// points, stride-sampled) — of the trend series for Overall
/// Change, of the weekly medians for Weekly Trend (Patch 153).
struct WeightSparklineView: View {
    var values: [Double]

    private var points: [(index: Int, value: Double)] {
        values.enumerated().map { (index: $0.offset, value: $0.element) }
    }

    var body: some View {
        Chart(points, id: \.index) { point in
            LineMark(
                x: .value("Index", point.index),
                y: .value("Weight", point.value)
            )
            PointMark(
                x: .value("Index", point.index),
                y: .value("Weight", point.value)
            )
            .symbolSize(16)
        }
        .foregroundStyle(PlatonColor.voltMuted)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
    }
}

/// One mini-card: title, signed 1-decimal value, subline,
/// sparkline. Used for Overall Change and Weekly Trend.
struct AnalysisMiniCard: View {
    var title: String
    var valueText: String
    var subline: String
    var sparkValues: [Double]

    var body: some View {
        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                Text(valueText)
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .monospacedDigit()
                Text(subline)
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                WeightSparklineView(values: sparkValues)
                    .frame(height: 32)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct WeightAnalysisHeaderView: View {
    var range: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("YOUR PROGRESS")
                .font(.system(size: PlatonType.footnote, weight: .bold))
                .foregroundStyle(PlatonColor.accent)
            Text(analysisRangeTitle(range))
                .font(.system(size: PlatonType.title, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WeightMiniCardsView: View {
    var overallChange: Double?
    var weeklyDelta: Double?
    var rangeTitle: String
    var sparkValues: [Double]
    /// Patch 153 (F110): the Weekly Trend card's own series —
    /// weekly medians, NOT the Overall Change trend series the
    /// two cards previously shared.
    var weeklySparkValues: [Double]

    var body: some View {
        HStack(spacing: PlatonLayout.gap) {
            AnalysisMiniCard(
                title: "Overall Change",
                valueText: signedWeightText(overallChange),
                subline: rangeTitle,
                sparkValues: sparkValues
            )
            AnalysisMiniCard(
                title: "Weekly Trend",
                valueText: signedWeightText(weeklyDelta),
                // Patch 190 (F134): the subline names the selected
                // range, as the Overall Change card's does — the
                // delta is no longer always the last 14 days, so
                // the old "Last 14 days" label would be wrong on
                // every other range. The card title is unchanged
                // (see the companion for the naming question).
                subline: rangeTitle,
                sparkValues: weeklySparkValues
            )
        }
    }
}

/// The Weight Change table with DATE-RANGE rows ("MMM d - MMM d")
/// — the spec'd F35 replacement for the "Week of MMM d" rows.
/// Rows whose weeks are not adjacent to the previous row show
/// "--" for the change (the `areAdjacentWeeks` rule). Values
/// keep the rendering: one-decimal medians (Patch 173), arrow +
/// `cleanNumber` changes (amber up / volt down).
struct WeightChangeTableView: View {
    var medians: [(weekStart: Date, weekLabel: String, medianLbs: Double, changeVsPrior: Double?)]

    private var rangeLabelFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }

    private var rowData: [(weekStart: Date, label: String, medianLbs: Double, changeVsPrior: Double?)] {
        medians.enumerated().map { index, week in
            let end = Calendar.current.date(byAdding: .day, value: 6, to: week.weekStart) ?? week.weekStart
            let label = "\(rangeLabelFormatter.string(from: week.weekStart)) - \(rangeLabelFormatter.string(from: end))"
            if index == 0 { return (week.weekStart, label, week.medianLbs, week.changeVsPrior) }
            let previous = medians[index - 1]
            guard areAdjacentWeeks(previous.weekStart, week.weekStart) else {
                return (week.weekStart, label, week.medianLbs, nil)
            }
            return (week.weekStart, label, week.medianLbs, week.changeVsPrior)
        }
    }

    var body: some View {
        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Week")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Trend")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Change")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.system(size: PlatonType.footnote, weight: .bold))
                .foregroundStyle(PlatonColor.muted)
                Divider()
                if rowData.isEmpty {
                    ProgressEmptyText(message: "No weekly trends yet.", variant: .hist)
                } else {
                    ForEach(rowData, id: \.weekStart) { row in
                        HStack(spacing: 10) {
                            Text(row.label)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(row.medianLbs.isFinite ? String(format: "%.1f", row.medianLbs) : "—") lb")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let change = row.changeVsPrior {
                                Text("\(change >= 0 ? "↑" : "↓") \(abs(change).cleanNumber)")
                                    .foregroundStyle(change >= 0 ? PlatonColor.amber : PlatonColor.volt)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            } else {
                                Text("--")
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .monospacedDigit()
                    }
                }
            }
        }
    }
}

/// The Weight Confidence card, moved verbatim from the expanded
/// card: band-colored header, 7 segment capsules from the Logic
/// `segments` 0–7 scale, and the provenance explainer. Bar/head
/// color follows the band: volt (high), amber (medium),
/// effort-max (low).
struct WeightConfidenceCardView: View {
    var weighIns: [WeighIn]

    var body: some View {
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
}

/// The weekly check-in summary card, moved verbatim from the
/// expanded card: the `.pg-wc-card` 3-column row summarizing the
/// latest record and the next scheduled day.
struct CheckInSummaryCardView: View {
    var checkIns: [CheckInRecord]
    var profile: Profile?

    var body: some View {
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
}

// MARK: - Weight destination page (F35 + F36)

/// Order: header, mini-cards, chart, confidence, table,
/// check-in summary (spec §2). The page's own range state
/// defaults to 14d, independent of the card's range.
struct WeightAnalysisView: View {
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]
    @Query private var profiles: [Profile]
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @Query private var cycleStates: [CycleState]

    @State private var range: String = "14d"

    private var profile: Profile? { profiles.first }

    private var ranged: [WeighIn] {
        analysisRangedWeighIns(weighIns: weighIns, range: range)
    }

    /// Patch 190 (F134): the Overall Change number is the
    /// first-to-last change of the SAME trend series its
    /// sparkline plots (`overallTrendSeries`, below) — never
    /// the raw first-to-last scale readings, so a one-day spike
    /// cannot make the card disagree with its own sparkline.
    /// With fewer than two points in that series the change is
    /// undefined and this returns nil, which
    /// `signedWeightText` renders "—" (the
    /// `fourteenDayWeightDelta` precedent) — never "+0.0 lbs"
    /// for a single reading. `trendSeries` smoothing is
    /// unchanged. VETO-FLAGGED (Patch 190): `trendSeries` is a
    /// centered moving average, so with only 2–3 readings in
    /// range its endpoints collapse toward their shared mean
    /// and the change reads near +0.0 even when the readings
    /// differ; that is the pre-existing sparkline's own
    /// flattening, not a new aggregation. A different
    /// small-range rule needs a product call — see the
    /// companion.
    private var overallChange: Double? {
        guard overallTrendSeries.count >= 2,
              let first = overallTrendSeries.first,
              let last = overallTrendSeries.last else { return nil }
        return last - first
    }

    /// Patch 190 (F134): the Weekly Trend number is the
    /// first-to-last change of the SAME ranged weekly-median
    /// series its sparkline plots (`rangedWeeklyMedians`,
    /// below), so the delta window follows the selected range
    /// at every range instead of always being the last 14
    /// days. With fewer than two weekly medians the change is
    /// undefined and this returns nil ("—"). The card title is
    /// unchanged; whether "Weekly Trend" still fits a
    /// whole-range change is a product call — see the
    /// companion.
    private var weeklyDelta: Double? {
        guard rangedWeeklyMedians.count >= 2,
              let first = rangedWeeklyMedians.first?.medianLbs,
              let last = rangedWeeklyMedians.last?.medianLbs else { return nil }
        return last - first
    }

    /// The trend series plotted by the Overall Change
    /// sparkline. Patch 190 shares this one computation
    /// between `sparkValues` and `overallChange` so the card
    /// number and its sparkline cannot disagree.
    /// `trendSeries` smoothing is unchanged.
    private var overallTrendSeries: [Double] {
        trendSeries(values: ranged.map(\.weightLbs))
    }

    private var sparkValues: [Double] {
        sparklineSample(overallTrendSeries)
    }

    /// Patch 190 (F134): the ranged weekly medians are one
    /// shared computation for `weeklySparkValues` and
    /// `weeklyDelta`, so the Weekly Trend number and its
    /// sparkline cannot disagree about the window. The
    /// aggregation itself is Patch 153's, unchanged; no
    /// profile means no medians, so both the sparkline and
    /// the delta are empty/undefined.
    private var rangedWeeklyMedians: [(weekStart: Date, weekLabel: String, medianLbs: Double, changeVsPrior: Double?)] {
        guard let profile else { return [] }
        return Platon.datedWeeklyMedians(
            weighIns: ranged.map { (date: $0.date, weightLbs: $0.weightLbs) },
            weekStart: profile.weekStart
        )
    }

    /// Patch 153 (F110): the Weekly Trend sparkline plots the
    /// weekly medians — the same `datedWeeklyMedians` aggregation
    /// the Weight Change table on this page uses (multiple
    /// readings on one day averaged first, then the median of
    /// the daily values per week, grouped by the profile's week
    /// start; see `weeklyMediansDated` in WeightLogic.swift). It
    /// aggregates the same range-filtered `ranged` weigh-ins as
    /// the Overall Change series, so the range pills move both
    /// sparklines together. No `trendSeries` smoothing: the table
    /// plots these medians raw, and the sparkline must depict
    /// them, not a smoothed copy. `sparklineSample` only caps
    /// the series at 12 points, as for the Overall Change card.
    /// Values are plotted only (no unit text), so no unit
    /// conversion applies here; Patch 152's conversions elsewhere
    /// in this file are untouched.
    private var weeklySparkValues: [Double] {
        sparklineSample(rangedWeeklyMedians.map(\.medianLbs))
    }

    private var showPeriodMarkers: Bool {
        profile?.cycleTrackingEnabled == true && profile?.sex == .female
    }

    private var periodStarts: [Date] {
        cycleStates.first?.periodStarts ?? []
    }

    private var datedMedians: [(weekStart: Date, weekLabel: String, medianLbs: Double, changeVsPrior: Double?)] {
        guard let profile else { return [] }
        return Platon.datedWeeklyMedians(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            weekStart: profile.weekStart
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if weighIns.isEmpty {
                ProgressEmptyText(message: "No weigh-ins yet.", variant: .hist)
            } else {
                AnyView(WeightAnalysisHeaderView(range: range))
                AnyView(WeightMiniCardsView(
                    overallChange: overallChange,
                    weeklyDelta: weeklyDelta,
                    rangeTitle: analysisRangeTitle(range),
                    sparkValues: sparkValues,
                    weeklySparkValues: weeklySparkValues
                ))
                AnyView(WeightChartView(
                    weighIns: weighIns,
                    range: $range,
                    showPeriodMarkers: showPeriodMarkers,
                    periodStarts: periodStarts,
                    averageCycleLengthDays: cycleStates.first?.averageCycleLengthDays,
                    height: 210,
                    mode: .analysis
                ))
                if showPeriodMarkers, !periodStarts.isEmpty {
                    AnyView(
                        Text("Pink dots mark logged period days. Values are never changed or dropped.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.muted)
                    )
                }
                AnyView(WeightConfidenceCardView(weighIns: weighIns))
                AnyView(WeightChangeTableView(medians: datedMedians))
                AnyView(CheckInSummaryCardView(checkIns: checkIns, profile: profile))
            }
        }
        .platonPushedPage()
    }
}

// MARK: - Weekly macro chart (shared by the card and the destination)

/// The Weekly Intake chart, extracted whole from
/// `weeklyMacroChart` so the card and the destination share one
/// body. Chart FIRST on the destination card (spec §3). The
/// weeknav is the original 0/1 This/Last Week selector; the
/// range band, bar colors, single-letter labels, and legend are
/// copied verbatim. State is passed in as bindings; the band
/// computation is `progressTargetBand` with the same inputs
/// `targetBand` used.
struct WeeklyMacroChartView: View {
    var foodEntries: [FoodEntry]
    var weekStartDay: WeekStart
    @Binding var weekOffset: Int
    @Binding var metric: MacroChartMetric
    var profile: Profile?
    var calculationWeight: Double?
    var cardioCaloriesByDay: [Date: Double]

    var body: some View {
        // Patch 93.4: the displayed week follows `weekOffset`
        // (0 = this week, 1 = last week), so the weeknav
        // chevrons below actually navigate.
        let baseWeekStart = Calendar.current.startOfWeek(for: Date(), weekStart: weekStartDay)
        let weekStart = Calendar.current.date(byAdding: .day, value: -weekOffset * 7, to: baseWeekStart) ?? baseWeekStart
        let days = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: weekStart) }
        let values: [Double] = days.map { day in
            foodEntries
                .filter { $0.date.dayStart == day.dayStart }
                .reduce(0) { $0 + metric.value(from: $1) }
        }
        let band = progressTargetBand(for: metric, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay)
        // Y-axis max (JS L40523–40532): with a band, from the
        // band high (×1.2 rounded to 100 for calories, ×1.25
        // rounded to 10 otherwise); without one, from the
        // values (×1.2, same rounding).
        let maxValue: Double = {
            if let band {
                if metric == .calories { return max(1, (band.high * 1.2 / 100).rounded(.up) * 100) }
                return max(1, (band.high * 1.25 / 10).rounded(.up) * 10)
            }
            let raw = max(10, (values.max() ?? 0) * 1.2)
            if metric == .calories { return (raw / 100).rounded(.up) * 100 }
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
                        // Patch 158 (W4-10): 44pt hit targets —
                        // the chevron glyphs are unchanged (was 30pt).
                        Button { weekOffset = min(1, weekOffset + 1) } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(minWidth: 44, minHeight: 44)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .buttonStyle(.plain)
                        Text(weekOffset == 0 ? "This Week" : "Last Week")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        Button { weekOffset = max(0, weekOffset - 1) } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(minWidth: 44, minHeight: 44)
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
                                    Text(analysisGroupedInteger(ticks[index]))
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
                        selection: $metric,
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
}

// MARK: - Nutrition destination sections

/// One of the four Weekly Average / Macro Consumption tiles.
/// Plain stats, no popovers (spec §3). Value + subline + delta
/// line; "—" for the delta when last week has no logged days.
struct AnalysisStatTile: View {
    var title: String
    var valueText: String
    var subline: String
    var deltaText: String?

    var body: some View {
        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                Text(valueText)
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .monospacedDigit()
                Text(subline)
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                if let deltaText {
                    Text(deltaText)
                        .font(.system(size: PlatonType.footnote, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The four Weekly Average / Macro Consumption tiles: weekly
/// average (÷ 7 calendar days, Q8 option a) for Calories /
/// Protein / Carbs / Fat, each with its target range and a
/// vs-last-week arrow delta.
struct NutritionAverageTilesView: View {
    var foodEntries: [FoodEntry]
    var profile: Profile?
    var calculationWeight: Double?
    var cardioCaloriesByDay: [Date: Double]

    private var weekStartDay: WeekStart { profile?.weekStart ?? .monday }

    private var sums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)] {
        analysisDailySums(entries: foodEntries)
    }

    private var thisWeekStart: Date {
        Calendar.current.startOfWeek(for: Date(), weekStart: weekStartDay)
    }

    private var thisWeek: (calories: Double, protein: Double, carbs: Double, fat: Double, loggedDays: Int) {
        analysisWeekSum(sums: sums, weekStart: thisWeekStart)
    }

    private var lastWeek: (calories: Double, protein: Double, carbs: Double, fat: Double, loggedDays: Int) {
        let start = Calendar.current.date(byAdding: .day, value: -7, to: thisWeekStart) ?? thisWeekStart
        return analysisWeekSum(sums: sums, weekStart: start)
    }

    private func band(for metric: MacroChartMetric) -> (low: Double, high: Double)? {
        progressTargetBand(for: metric, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay)
    }

    private func tile(
        title: String,
        metric: MacroChartMetric,
        thisValue: Double,
        lastValue: Double,
        unit: String
    ) -> AnalysisStatTile {
        let average = thisValue / 7
        let lastAverage = lastValue / 7
        let rangeText: String
        if let band = band(for: metric) {
            rangeText = "Target \(band.low.macroWholeNumber)–\(band.high.macroWholeNumber) \(unit)"
        } else {
            rangeText = "No target yet"
        }
        let deltaText: String
        if lastWeek.loggedDays == 0 {
            deltaText = "—"
        } else {
            let delta = average - lastAverage
            let arrow = delta > 0 ? "↑" : delta < 0 ? "↓" : "→"
            deltaText = "\(arrow) \(abs(delta).macroWholeNumber) \(unit) vs last week"
        }
        return AnalysisStatTile(
            title: title,
            valueText: "\(average.macroWholeNumber) \(unit)",
            subline: rangeText,
            deltaText: deltaText
        )
    }

    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            HStack(spacing: PlatonLayout.gap) {
                tile(title: "Calories", metric: .calories, thisValue: thisWeek.calories, lastValue: lastWeek.calories, unit: "cal")
                tile(title: "Protein", metric: .protein, thisValue: thisWeek.protein, lastValue: lastWeek.protein, unit: "g")
            }
            HStack(spacing: PlatonLayout.gap) {
                tile(title: "Carbs", metric: .carbs, thisValue: thisWeek.carbs, lastValue: lastWeek.carbs, unit: "g")
                tile(title: "Fat", metric: .fat, thisValue: thisWeek.fat, lastValue: lastWeek.fat, unit: "g")
            }
        }
    }
}

/// Month View / Target Adherence calendar. Month stepper from
/// the first logged-food month to the current month; day states
/// from `adherenceDayState`; honors `profile.weekStart`; past
/// days tappable, future days blank; selected-day detail card.
/// When no band is derivable, plain days + an honest note.
struct AdherenceCalendarView: View {
    var foodEntries: [FoodEntry]
    var profile: Profile?
    var calculationWeight: Double?
    var cardioCaloriesByDay: [Date: Double]

    @State private var monthOffset: Int = 0
    @State private var selectedDay: Date = Date()

    private var weekStartDay: WeekStart { profile?.weekStart ?? .monday }
    private var calendar: Calendar { Calendar.current }

    private var sums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)] {
        analysisDailySums(entries: foodEntries)
    }

    private var calorieBand: (low: Double, high: Double)? {
        progressTargetBand(for: .calories, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay)
    }

    private var proteinLow: Double? {
        progressTargetBand(for: .protein, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay)?.low
    }

    private var currentMonthStart: Date {
        let components = calendar.dateComponents([.year, .month], from: Date())
        return calendar.date(from: components) ?? Date().dayStart
    }

    private var displayedMonthStart: Date {
        calendar.date(byAdding: .month, value: monthOffset, to: currentMonthStart) ?? currentMonthStart
    }

    private var earliestMonthStart: Date {
        guard let earliest = foodEntries.map(\.date).min() else { return currentMonthStart }
        let components = calendar.dateComponents([.year, .month], from: earliest)
        return calendar.date(from: components) ?? currentMonthStart
    }

    private var minMonthOffset: Int {
        let components = calendar.dateComponents([.month], from: earliestMonthStart, to: currentMonthStart)
        return -(components.month ?? 0)
    }

    private var monthTitle: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: displayedMonthStart)
    }

    private var firstWeekdayNumber: Int { weekStartDay == .sunday ? 1 : 2 }

    private var weekdayHeaders: [String] {
        let symbols = calendar.shortWeekdaySymbols
        // Patch 107.4: broken into separately-typed steps — the
        // Array-slice concatenation timed out the type checker.
        // Same rotation: week-start-first weekday symbols.
        let startIndex = firstWeekdayNumber - 1
        let head: [String] = Array(symbols[startIndex...])
        let tail: [String] = Array(symbols[..<startIndex])
        let rotated = head + tail
        return rotated.map { $0.uppercased() }
    }

    private var weeks: [[Date?]] {
        guard let range = calendar.range(of: .day, in: .month, for: displayedMonthStart) else { return [] }
        let leadingBlanks = (calendar.component(.weekday, from: displayedMonthStart) - firstWeekdayNumber + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: leadingBlanks)
        for day in range {
            if let date = calendar.date(byAdding: .day, value: day - 1, to: displayedMonthStart) {
                cells.append(date)
            }
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
    }

    private func state(for day: Date) -> AdherenceDayState {
        let sum = sums[day.dayStart]
        return adherenceDayState(
            day: day,
            hasFood: sum != nil,
            calories: sum?.calories ?? 0,
            protein: sum?.protein ?? 0,
            calorieBand: calorieBand,
            proteinLow: proteinLow
        )
    }

    private func dayCell(_ day: Date?) -> some View {
        Group {
            if let day {
                let dayState = state(for: day)
                let isSelected = day.isSameDay(as: selectedDay)
                Button {
                    if dayState != .future { selectedDay = day }
                } label: {
                    VStack(spacing: 0) {
                        Text("\(calendar.component(.day, from: day))")
                            .font(.system(size: PlatonType.body, weight: isSelected ? .bold : .semibold))
                            .monospacedDigit()
                            .foregroundStyle(dayForeground(dayState))
                            .frame(width: 36, height: 36)
                            .background(dayFill(dayState))
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .stroke(PlatonColor.accent, lineWidth: isSelected ? 2 : 0)
                            )
                        Image(systemName: "star.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(PlatonColor.amber)
                            .frame(height: 10)
                            .opacity(dayState == .allMacrosHit ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .disabled(dayState == .future)
            } else {
                Spacer()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func dayForeground(_ state: AdherenceDayState) -> Color {
        switch state {
        case .inRange, .allMacrosHit: return PlatonColor.accent
        case .offTarget: return PlatonColor.amber
        case .missed: return PlatonColor.muted
        case .future: return PlatonColor.faint
        case .noTarget: return PlatonColor.text
        }
    }

    private func dayFill(_ state: AdherenceDayState) -> Color {
        switch state {
        case .inRange, .allMacrosHit: return PlatonColor.linkSoft
        case .offTarget, .missed, .future, .noTarget: return .clear
        }
    }

    private var selectedDetail: some View {
        let sum = sums[selectedDay.dayStart]
        let dayState = state(for: selectedDay)
        return ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(selectedDay, style: .date)
                    .font(.system(size: PlatonType.body, weight: .bold))
                if dayState == .future {
                    Text("Future day — nothing logged yet.")
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                } else if let sum {
                    detailRow(label: "Calories", value: sum.calories, unit: "cal", band: calorieBand)
                    if let proteinBand = progressTargetBand(for: .protein, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay) {
                        detailRow(label: "Protein", value: sum.protein, unit: "g", band: proteinBand)
                    }
                    if let carbsBand = progressTargetBand(for: .carbs, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay) {
                        detailRow(label: "Carbs", value: sum.carbs, unit: "g", band: carbsBand)
                    }
                    if let fatBand = progressTargetBand(for: .fat, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay) {
                        detailRow(label: "Fat", value: sum.fat, unit: "g", band: fatBand)
                    }
                } else {
                    Text("Nothing logged this day.")
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detailRow(label: String, value: Double, unit: String, band: (low: Double, high: Double)?) -> some View {
        HStack {
            Text(label)
                .font(.system(size: PlatonType.footnote, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            Spacer()
            if let band {
                Text("\(value.macroWholeNumber) \(unit)  ·  target \(band.low.macroWholeNumber)–\(band.high.macroWholeNumber) \(unit)")
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .monospacedDigit()
            } else {
                Text("\(value.macroWholeNumber) \(unit)")
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .monospacedDigit()
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Month View")
                    .font(.system(size: PlatonType.body, weight: .bold))
                Spacer()
                Button {
                    if monthOffset > minMonthOffset { monthOffset -= 1 }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(monthOffset > minMonthOffset ? PlatonColor.accent : PlatonColor.faint)
                        .frame(width: 36, height: 36)
                        .background(PlatonColor.surface3)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(monthOffset <= minMonthOffset)
                .accessibilityLabel("Previous month")
                Text(monthTitle)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .frame(minWidth: 140)
                Button {
                    if monthOffset < 0 { monthOffset += 1 }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(monthOffset < 0 ? PlatonColor.accent : PlatonColor.faint)
                        .frame(width: 36, height: 36)
                        .background(PlatonColor.surface3)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(monthOffset >= 0)
                .accessibilityLabel("Next month")
            }
            HStack {
                ForEach(weekdayHeaders, id: \.self) { header in
                    Text(header)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(PlatonColor.faint)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(weeks.indices, id: \.self) { weekIndex in
                HStack(spacing: 0) {
                    ForEach(weeks[weekIndex].indices, id: \.self) { dayIndex in
                        dayCell(weeks[weekIndex][dayIndex])
                    }
                }
            }
            HStack(spacing: 14) {
                legendItem(fill: PlatonColor.linkSoft, label: "In range")
                legendItem(fill: .clear, label: "★ All macros hit", star: true)
                legendItem(fill: .clear, label: "Off target", textColor: PlatonColor.amber)
                legendItem(fill: .clear, label: "Missed", textColor: PlatonColor.muted)
            }
            .padding(.top, 2)
            if calorieBand == nil {
                Text("Targets need at least 3 days of weigh-ins before adherence can be judged.")
                    .font(.system(size: PlatonType.footnote))
                    .foregroundStyle(PlatonColor.muted)
            }
            selectedDetail
        }
    }

    private func legendItem(fill: Color, label: String, star: Bool = false, textColor: Color = PlatonColor.muted) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(fill)
                .frame(width: 10, height: 10)
                .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 0.5))
            if star {
                Image(systemName: "star.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(PlatonColor.amber)
            }
            Text(label)
                .font(.system(size: PlatonType.footnote, weight: .medium))
                .foregroundStyle(textColor)
        }
    }
}

/// All Time / Top 5 Foods: #1 hero row + #2–#5 rows with
/// rank-number tiles (Q7). No food artwork exists in the app.
struct TopFoodsView: View {
    var entries: [FoodEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("All Time")
                .font(.system(size: PlatonType.footnote, weight: .bold))
                .foregroundStyle(PlatonColor.muted)
            let top = analysisTopFoods(entries: entries)
            if top.isEmpty {
                ProgressEmptyText(message: "No logged foods yet.", variant: .hist)
            } else {
                ForEach(Array(top.enumerated()), id: \.element.id) { index, food in
                    let isHero = index == 0
                    HStack(spacing: 12) {
                        Text("\(index + 1)")
                            .font(.system(size: isHero ? PlatonType.title2 : PlatonType.body, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(isHero ? PlatonColor.accent : PlatonColor.muted)
                            .frame(width: 36, height: 36)
                            .background(isHero ? PlatonColor.linkSoft : PlatonColor.surface3)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(food.name)
                                .font(.system(size: isHero ? PlatonType.body : PlatonType.sub, weight: .semibold))
                                .lineLimit(1)
                            if let brand = food.brand, !brand.isEmpty {
                                Text(brand)
                                    .font(.system(size: PlatonType.footnote, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(food.logCount) ×")
                                .font(.system(size: PlatonType.body, weight: .bold))
                                .monospacedDigit()
                            Text("\(food.totalCalories.macroWholeNumber) cal")
                                .font(.system(size: PlatonType.footnote, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                                .monospacedDigit()
                        }
                    }
                    .padding(.vertical, isHero ? 12 : 9)
                    .padding(.horizontal, 16)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                }
            }
        }
    }
}

/// Micro Consumption at the bottom of the destination (the
/// existing tile + rows + gear, moved whole). `selectedMicros`
/// is the card's binding, passed through.
struct AnalysisMicroTile: View {
    var foodEntries: [FoodEntry]
    var selectedMicros: Set<String>
    var onOpenMicroSettings: () -> Void

    /// A nutrient no entry lists returns nil ("not listed"),
    /// never zero. Patch 189 (F132): the five nutrients below
    /// now pass the entry's stored values through — the same
    /// `FoodEntry` field reads the Full Breakdown path uses
    /// for its `microDaySums` mapping — instead of hardcoded
    /// nils. The averaging itself is unchanged: `microAverage`
    /// still divides the listed sum by logged days.
    private var microAverages: [MicroKey: Double?] {
        let loggedDaysCount = Set(foodEntries.map(\.date.dayStart)).count
        return microAverage(
            entries: foodEntries.map { entry in
                (fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
                 calcium: entry.calcium, iron: entry.iron, potassium: entry.potassium,
                 vitaminC: entry.vitaminC, vitaminD: entry.vitaminD)
            },
            loggedDays: loggedDaysCount
        )
    }

    private var microLoggedDaysCount: Int {
        Set(foodEntries.map(\.date.dayStart)).count
    }

    var body: some View {
        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Micro Consumption")
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(-0.24)
                    Spacer()
                    Button(action: onOpenMicroSettings) {
                        Image(systemName: "gearshape")
                            .font(.system(size: PlatonType.body))
                            .foregroundStyle(PlatonColor.faint)
                            // Patch 158 (W4-10): 44pt hit target —
                            // the glyph is unchanged (was 36pt).
                            .frame(minWidth: 44, minHeight: 44)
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

    /// Copied verbatim from ProgressView's private `microRow`:
    /// display-string → MicroKey, unit per nutrient, "not listed"
    /// when no entry lists the nutrient, divider between rows.
    private func microRow(_ micro: String) -> some View {
        let key: MicroKey? = [
            "Fiber": MicroKey.fiber, "Sodium": MicroKey.sodium, "Sugar": MicroKey.sugar,
            "Calcium": MicroKey.calcium, "Iron": MicroKey.iron, "Potassium": MicroKey.potassium,
            "Vitamin C": MicroKey.vitaminC, "Vitamin D": MicroKey.vitaminD,
        ][micro]
        let value = key.flatMap { microAverages[$0] } ?? nil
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
        .padding(EdgeInsets(top: isFirst ? 4 : 13, leading: 0, bottom: 13, trailing: 0))
        .overlay(alignment: .top) {
            if !isFirst {
                Rectangle()
                    .fill(PlatonColor.line)
                    .frame(height: 1)
            }
        }
    }
}

// MARK: - Nutrition destination page (F37)

/// Order: Weekly Intake chart, Weekly Average / Macro
/// Consumption tiles, Month View / Target Adherence, All Time /
/// Top 5 Foods, Micro Consumption (spec §3).
struct NutritionAnalysisView: View {
    @Query(sort: \FoodEntry.date) private var foodEntries: [FoodEntry]
    @Query private var profiles: [Profile]
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]

    @Binding var selectedMicros: Set<String>
    var onOpenMicroSettings: () -> Void

    @State private var chartWeekOffset: Int = 0
    @State private var chartMetric: MacroChartMetric = .calories

    private var profile: Profile? { profiles.first }

    private var calculationWeight: Double? {
        Platon.tdeeWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date()
        )
    }

    private var cardioCaloriesByDay: [Date: Double] {
        groupCardioCaloriesByDay(activities: activities.map { (date: $0.date, kind: $0.kind, calories: $0.calories) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if foodEntries.isEmpty {
                ProgressEmptyText(message: "No logged foods yet.", variant: .hist)
            } else {
                AnyView(WeeklyMacroChartView(
                    foodEntries: foodEntries,
                    weekStartDay: profile?.weekStart ?? .monday,
                    weekOffset: $chartWeekOffset,
                    metric: $chartMetric,
                    profile: profile,
                    calculationWeight: calculationWeight,
                    cardioCaloriesByDay: cardioCaloriesByDay
                ))
                AnyView(NutritionAverageTilesView(
                    foodEntries: foodEntries,
                    profile: profile,
                    calculationWeight: calculationWeight,
                    cardioCaloriesByDay: cardioCaloriesByDay
                ))
                AnyView(AdherenceCalendarView(
                    foodEntries: foodEntries,
                    profile: profile,
                    calculationWeight: calculationWeight,
                    cardioCaloriesByDay: cardioCaloriesByDay
                ))
                AnyView(TopFoodsView(entries: foodEntries))
                AnyView(AnalysisMicroTile(
                    foodEntries: foodEntries,
                    selectedMicros: selectedMicros,
                    onOpenMicroSettings: onOpenMicroSettings
                ))
            }
        }
        .platonPushedPage()
    }
}

// MARK: - Workouts destination sections (F38)

/// One compact stat tile for the Last Completed card: title +
/// value, no subline.
struct SessionStatTile: View {
    var title: String
    var value: String

    var body: some View {
        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 12, horizontalPadding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                Text(value)
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// HISTORY — the Last Completed card: name, date, exercise
/// count, the working-volume % pill vs the previous session of
/// the same workout name (Q9; no pill when there is no previous
/// session or the previous volume is zero), Duration / Lifted /
/// Equivalent-to tiles, and the Highlights PR line.
struct LastCompletedCardView: View {
    var session: WorkoutSession
    var previousSession: WorkoutSession?

    /// Patch 152 (W4-16): the unit preference for the Lifted
    /// tile; the stored working volume stays in lb·reps.
    @Query private var profiles: [Profile]
    private var isMetric: Bool { profiles.first?.unitsWeight == .kilograms }

    /// Patch 152 (W4-16): a stored volume as displayed, via
    /// the existing `lbsToKg` helper.
    private func volumeText(_ volume: Double) -> String {
        let display = isMetric ? lbsToKg(volume) : volume
        return "\(display.cleanNumber) \(isMetric ? "kg" : "lb")·reps"
    }

    private var changePillText: String? {
        guard let previous = previousSession, previous.workingVolume > 0 else { return nil }
        let pct = (session.workingVolume - previous.workingVolume) / previous.workingVolume * 100
        let rounded = pct.rounded()
        if rounded == 0, pct != 0 {
            return String(format: "%+.1f%% vs previous", pct)
        }
        return String(format: "%+.0f%% vs previous", pct)
    }

    private var equivalent: (count: Double, object: EquivalentObject)? {
        equivalentComparison(
            totalLifted: session.workingVolume,
            seed: "\(session.date.timeIntervalSince1970)-\(session.workoutName)"
        )
    }

    var body: some View {
        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.workoutName)
                            .font(.system(size: PlatonType.title2, weight: .bold))
                        Text(session.date, style: .date)
                            .font(.system(size: PlatonType.footnote, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    Spacer()
                    if let changePillText {
                        Text(changePillText)
                            .font(.system(size: PlatonType.footnote, weight: .bold))
                            .monospacedDigit()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(PlatonColor.volt.opacity(0.15))
                            .foregroundStyle(PlatonColor.volt)
                            .clipShape(Capsule())
                    }
                }
                Text("\(session.exercises.count) exercises")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                HStack(spacing: PlatonLayout.gap) {
                    SessionStatTile(
                        title: "Duration",
                        value: session.durationMinutes.map { "\($0) min" } ?? "—"
                    )
                    SessionStatTile(
                        title: "Lifted",
                        value: volumeText(session.workingVolume)
                    )
                    if let equivalent {
                        let noun = equivalent.count == 1 ? equivalent.object.singular : equivalent.object.plural
                        SessionStatTile(
                            title: "Equivalent to",
                            value: "\(equivalent.count.cleanNumber) \(noun)"
                        )
                    }
                }
                HighlightsLineView(session: session)
            }
        }
    }
}

/// The Highlights line: the exercise names whose best set in
/// `session` equals the global best (PRs set during the
/// session), or "No new PRs" when none.
struct HighlightsLineView: View {
    var session: WorkoutSession
    @Query(sort: \WorkoutSession.date, order: .reverse) private var allSessions: [WorkoutSession]

    var body: some View {
        let names = analysisPRsSet(in: session, allSessions: allSessions)
        if names.isEmpty {
            Text("No new PRs")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "trophy.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PlatonColor.amber)
                Text("Highlights: \(names.joined(separator: ", "))")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
            }
        }
    }
}

/// HISTORY — Recent Workouts: the 3 most recent finished
/// sessions + an in-place "See all" expand toggle (Q5), each row
/// with a PR-count trophy when the session set PRs.
struct RecentWorkoutsListView: View {
    var sessions: [WorkoutSession]
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let visible = showAll ? sessions : Array(sessions.prefix(3))
            ForEach(visible) { session in
                RecentWorkoutRowView(session: session)
            }
            if sessions.count > 3 {
                Button { showAll.toggle() } label: {
                    HStack(spacing: 5) {
                        Text(showAll ? "Show less" : "See all")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                }
                .foregroundStyle(PlatonColor.accent)
                .padding(.vertical, 8)
                .padding(.horizontal, 2)
                .frame(minHeight: 36)
                .buttonStyle(.plain)
            }
        }
    }
}

struct RecentWorkoutRowView: View {
    var session: WorkoutSession
    @Query(sort: \WorkoutSession.date, order: .reverse) private var allSessions: [WorkoutSession]

    var body: some View {
        let prCount = analysisPRsSet(in: session, allSessions: allSessions).count
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(session.workoutName)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                Text(session.date, style: .date)
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if prCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PlatonColor.amber)
                    Text("\(prCount)")
                        .font(.system(size: PlatonType.sub, weight: .bold))
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 16)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .padding(.top, 8)
    }
}

// MARK: - Exercise Progress (PERSONAL RECORDS)

/// Exercise Progress: picker with search over exercises WITH
/// logged history (default: most recently logged), Weight /
/// Volume / 1RM selector + range selector, progression chart
/// with a PR trophy marker at the global-best session, Max
/// Weight / Max Volume / Est. 1RM tiles with dates, and the
/// "Full <Exercise> History →" button (Q6).
struct ExerciseProgressSectionView: View {
    var sessions: [WorkoutSession]
    var onOpenExerciseHistory: (String, String) -> Void

    @State private var selectedExerciseId: String?
    @State private var pickerExpanded = false
    @State private var pickerQuery = ""
    @State private var metric: ExerciseProgressMetric = .weight
    @State private var range = "14d"

    /// Patch 152 (W4-16): the unit preference for the Max
    /// Weight / Max Volume / Est. 1RM tiles; stored values
    /// stay lbs, display converts via `lbsToKg`.
    @Query private var profiles: [Profile]
    private var isMetric: Bool { profiles.first?.unitsWeight == .kilograms }
    private var weightUnit: String { isMetric ? "kg" : "lb" }
    private var volumeUnit: String { isMetric ? "kg·reps" : "lb·reps" }
    private func convertedValue(_ value: Double?) -> Double? {
        guard let value else { return nil }
        return isMetric ? lbsToKg(value) : value
    }

    private var loggedExercises: [(exerciseId: String, name: String, latestDate: Date)] {
        var map: [String: (name: String, latest: Date)] = [:]
        for session in sessions {
            for exercise in session.exercises {
                var entry = map[exercise.exerciseId] ?? (name: exercise.exerciseName, latest: session.date)
                entry.name = exercise.exerciseName
                if session.date > entry.latest { entry.latest = session.date }
                map[exercise.exerciseId] = entry
            }
        }
        return map.map { (exerciseId: $0.key, name: $0.value.name, latestDate: $0.value.latest) }
            .sorted { $0.latestDate > $1.latestDate }
    }

    private var selectedExercise: (exerciseId: String, name: String, latestDate: Date)? {
        let list = loggedExercises
        if let id = selectedExerciseId, let found = list.first(where: { $0.exerciseId == id }) { return found }
        return list.first
    }

    private var filteredExercises: [(exerciseId: String, name: String, latestDate: Date)] {
        let query = pickerQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return Array(loggedExercises.prefix(12)) }
        return loggedExercises
            .filter { $0.name.localizedCaseInsensitiveContains(query) }
            .prefix(12)
            .map { $0 }
    }

    private var allPoints: [ExerciseProgressPoint] {
        guard let exercise = selectedExercise else { return [] }
        return analysisExercisePoints(sessions: sessions, exerciseId: exercise.exerciseId)
    }

    private var rangedPoints: [ExerciseProgressPoint] {
        guard range != "All" else { return allPoints }
        let days = range == "14d" ? 14 : range == "30d" ? 30 : 183
        guard let start = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Date().dayStart) else { return allPoints }
        return allPoints.filter { $0.date >= start }
    }

    private var bestRecord: AnalysisPR? {
        guard let exercise = selectedExercise else { return nil }
        return analysisPersonalRecords(sessions: sessions).first { $0.exerciseId == exercise.exerciseId }
    }

    /// Index of the ranged point holding the global best (the
    /// PR marker); nil when the global best falls outside the
    /// selected range.
    private var markerIndex: Int? {
        guard let record = bestRecord else { return nil }
        let candidates = rangedPoints.enumerated().filter { $0.element.oneRM == record.estimate }
        return candidates.max(by: { $0.element.date < $1.element.date })?.offset
    }

    private func maxTile(title: String, value: Double?, date: Date?, unit: String) -> AnalysisStatTile {
        AnalysisStatTile(
            title: title,
            valueText: value.map { "\($0.cleanNumber) \(unit)" } ?? "—",
            subline: date.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none) } ?? "No sessions",
            deltaText: nil
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { pickerExpanded.toggle() } label: {
                HStack(spacing: 12) {
                    if let selected = selectedExercise {
                        ExerciseThumbnailView(exerciseId: selected.exerciseId, size: 40)
                        Text(selected.name)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("No logged exercises yet")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Image(systemName: pickerExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                }
                .padding(.horizontal, 12)
                .frame(height: 52)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            if pickerExpanded {
                TextField("Search exercises", text: $pickerQuery)
                    .font(.system(size: PlatonType.body))
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                if filteredExercises.isEmpty {
                    Text("No exercises match.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                } else {
                    ForEach(filteredExercises, id: \.exerciseId) { exercise in
                        Button {
                            selectedExerciseId = exercise.exerciseId
                            pickerExpanded = false
                        } label: {
                            HStack(spacing: 12) {
                                ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 40)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(exercise.name)
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(exercise.latestDate, style: .date)
                                        .font(.system(size: PlatonType.footnote, weight: .medium))
                                        .foregroundStyle(PlatonColor.muted)
                                }
                                if exercise.exerciseId == selectedExercise?.exerciseId {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(PlatonColor.accent)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ProgressPillGroup(
                options: ExerciseProgressMetric.allCases,
                selection: $metric,
                title: { $0.label },
                horizontalPadding: 0,
                minHeight: 40
            )
            ProgressPillGroup(
                options: ["14d", "30d", "6mo", "All"],
                selection: $range,
                horizontalPadding: 0,
                minHeight: 40
            )

            ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
                if rangedPoints.isEmpty {
                    ProgressEmptyText(message: "No sessions for this exercise in this range.", variant: .hist)
                } else {
                    Chart(Array(rangedPoints.enumerated()), id: \.offset) { index, point in
                        LineMark(
                            x: .value("Date", point.date),
                            y: .value(metric.label, metric.value(from: point))
                        )
                        PointMark(
                            x: .value("Date", point.date),
                            y: .value(metric.label, metric.value(from: point))
                        )
                        if index == markerIndex {
                            PointMark(
                                x: .value("Date", point.date),
                                y: .value(metric.label, metric.value(from: point))
                            )
                            .symbolSize(90)
                            .foregroundStyle(PlatonColor.amber)
                            .annotation(position: .top, alignment: .center) {
                                Image(systemName: "trophy.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(PlatonColor.amber)
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month, count: 1)) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                .foregroundStyle(PlatonColor.glassLine)
                            AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(PlatonColor.faint)
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                .foregroundStyle(PlatonColor.glassLine)
                            AxisValueLabel {
                                if let value = value.as(Double.self) {
                                    Text("\(value.cleanNumber)")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(PlatonColor.faint)
                                }
                            }
                        }
                    }
                    .frame(height: 168)
                }
            }

            HStack(spacing: PlatonLayout.gap) {
                maxTile(
                    title: "Max Weight",
                    value: convertedValue(rangedPoints.map(\.weight).max()),
                    date: rangedPoints.max(by: { $0.weight < $1.weight })?.date,
                    unit: weightUnit
                )
                maxTile(
                    title: "Max Volume",
                    value: convertedValue(rangedPoints.map(\.volume).max()),
                    date: rangedPoints.max(by: { $0.volume < $1.volume })?.date,
                    unit: volumeUnit
                )
                maxTile(
                    title: "Est. 1RM",
                    value: convertedValue(rangedPoints.map(\.oneRM).max()),
                    date: rangedPoints.max(by: { $0.oneRM < $1.oneRM })?.date,
                    unit: weightUnit
                )
            }

            if let selected = selectedExercise {
                AnalysisLinkButton(title: "Full \(selected.name) History") {
                    onOpenExerciseHistory(selected.exerciseId, selected.name)
                }
            }
        }
    }
}

// MARK: - Muscle coverage (MUSCLE COVERAGE)

/// The muscle figure block, moved verbatim from the expanded
/// card (Patch 59): weeknav, coverage pill, per-muscle set rows
/// + pips, the reused `HumanSilhouette` figure (no per-muscle
/// highlights, no reference SVG), the metric selector, and the
/// per-workout metric rows. Own week/metric state, passed in as
/// bindings from the destination page.
struct MuscleFigureBlockView: View {
    var sessions: [WorkoutSession]
    var weekStart: WeekStart
    @Binding var weekOffset: Int
    @Binding var showBackFigure: Bool
    @Binding var muscleMetric: MuscleMetric

    /// Patch 152 (W4-16): the unit preference for the volume
    /// metric row; stored volumes stay lbs.
    @Query private var profiles: [Profile]
    private var isMetric: Bool { profiles.first?.unitsWeight == .kilograms }

    private var coverage: (rows: [(name: String, count: Int)], pct: Int) {
        let muscles = ["Chest", "Back", "Shoulders", "Biceps", "Triceps", "Quadriceps", "Hamstrings", "Glutes", "Calves", "Abs"]
        let groupMap: [String: String] = [
            "CHEST": "Chest", "BACK": "Back", "SHOULDERS": "Shoulders", "BICEPS": "Biceps",
            "TRICEPS": "Triceps", "QUADRICEPS": "Quadriceps", "HAMSTRINGS": "Hamstrings",
            "GLUTES": "Glutes", "CALVES": "Calves", "ABS / CORE": "Abs",
        ]
        var counts: [String: Int] = Dictionary(uniqueKeysWithValues: muscles.map { ($0, 0) })
        let weekStartDate = Calendar.current.startOfWeek(for: Date(), weekStart: weekStart)
        guard let start = Calendar.current.date(byAdding: .day, value: -weekOffset * 7, to: weekStartDate),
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

    private var metricRows: [(workoutName: String, latestDate: Date, latestVolume: Double, sessionCount: Int, exerciseCount: Int)] {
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

    private func metricValue(for row: (workoutName: String, latestDate: Date, latestVolume: Double, sessionCount: Int, exerciseCount: Int)) -> String {
        switch muscleMetric {
        case .volume:
            // Patch 152 (W4-16): the volume in the preference
            // unit, via the existing `lbsToKg` helper.
            let display = isMetric ? lbsToKg(row.latestVolume) : row.latestVolume
            return "\(display.cleanNumber) \(isMetric ? "kg" : "lb")·reps"
        case .sessions: return "\(row.sessionCount) sessions"
        case .exercises: return "\(row.exerciseCount) exercises"
        }
    }

    var body: some View {
        let blockCoverage = coverage
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                // Patch 158 (W4-10): 44pt hit targets — the
                // chevron glyphs are unchanged (was 30pt).
                Button { weekOffset = min(1, weekOffset + 1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                Text(weekOffset == 0 ? "This Week" : "Last Week")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                Button { weekOffset = max(0, weekOffset - 1) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)
            (Text("\(blockCoverage.pct)%")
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
                    if blockCoverage.rows.isEmpty {
                        Text("No sets logged this week — finish workouts and coverage builds from them.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.vertical, 9)
                    } else {
                        ForEach(blockCoverage.rows, id: \.name) { row in
                            VStack(alignment: .leading, spacing: 0) {
                                (Text(row.name + " | ")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    + Text("\(row.count)")
                                        .font(.system(size: PlatonType.body, weight: .bold))
                                    + Text(" of 10 sets")
                                        .font(.system(size: PlatonType.sub, weight: .medium))
                                        .foregroundStyle(PlatonColor.muted))
                                    .monospacedDigit()
                                    .lineLimit(1)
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
            ForEach(metricRows, id: \.workoutName) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(row.workoutName)
                            .font(.system(size: PlatonType.sub, weight: .bold))
                        Spacer()
                        Text(metricValue(for: row))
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
}

// MARK: - Volume trend (moved to the bottom of the destination)

/// The volume trend block, moved verbatim from the expanded
/// card: per-workout latest vs previous working volume, each
/// workout compared only with its own previous session.
struct VolumeTrendSectionView: View {
    var sessions: [WorkoutSession]

    /// Patch 152 (W4-16): the unit preference for the volume
    /// lines; stored volumes stay lbs, display converts via
    /// the existing `lbsToKg` helper.
    @Query private var profiles: [Profile]
    private var isMetric: Bool { profiles.first?.unitsWeight == .kilograms }

    private func volumeText(_ volume: Double) -> String {
        let display = isMetric ? lbsToKg(volume) : volume
        return "\(display.cleanNumber) \(isMetric ? "kg" : "lb")·reps"
    }

    private var trend: [(workoutName: String, latestDate: Date, latestVolume: Double, previousDate: Date?, previousVolume: Double?)] {
        workoutVolumeTrend(sessions: sessions.map {
            (date: $0.date, workoutName: $0.workoutName, volume: $0.workingVolume)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Volume trend")
                .font(.system(size: PlatonType.body, weight: .bold))
                .tracking(-0.24)
                .padding(.top, 20)
                .padding(.bottom, 10)
            Text("Working volume counts completed working and drop sets only — warmup and deload sets are excluded. Each workout is compared only with its own previous session.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            ForEach(trend, id: \.workoutName) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(row.workoutName)
                            .font(.system(size: PlatonType.sub, weight: .bold))
                        Spacer()
                        Text(volumeText(row.latestVolume))
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.muted)
                    }
                    Text("Latest · \(row.latestDate, style: .date): \(volumeText(row.latestVolume))")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                    if let previousDate = row.previousDate, let previousVolume = row.previousVolume {
                        let change = row.latestVolume - previousVolume
                        Text("Previous · \(previousDate, style: .date): \(volumeText(previousVolume)) · \(volumeChangeText(change, isMetric: isMetric))")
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

// MARK: - Workouts destination page (F38)

/// Order: HISTORY (Last Completed + Recent Workouts), PERSONAL
/// RECORDS (Exercise Progress), MUSCLE COVERAGE (figure block),
/// Volume trend at the bottom (spec §5).
struct WorkoutsAnalysisView: View {
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query private var profiles: [Profile]

    var onOpenExerciseHistory: (String, String) -> Void

    @State private var muscleWeekOffset = 0
    @State private var showBackFigure = false
    @State private var muscleMetric: MuscleMetric = .volume

    private var profile: Profile? { profiles.first }

    private var finishedSessions: [WorkoutSession] {
        sessions.filter { !$0.exercises.isEmpty }
    }

    private var lastCompleted: WorkoutSession? { finishedSessions.first }

    private var previousSameName: WorkoutSession? {
        guard let last = lastCompleted else { return nil }
        return finishedSessions.dropFirst().first { $0.workoutName == last.workoutName }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if finishedSessions.isEmpty {
                ProgressEmptyText(message: "No finished workouts yet.", variant: .hist)
            } else {
                AnyView(sectionEyebrow("HISTORY"))
                if let last = lastCompleted {
                    AnyView(LastCompletedCardView(session: last, previousSession: previousSameName))
                }
                AnyView(RecentWorkoutsListView(sessions: finishedSessions))
                AnyView(sectionEyebrow("PERSONAL RECORDS"))
                AnyView(ExerciseProgressSectionView(
                    sessions: sessions,
                    onOpenExerciseHistory: onOpenExerciseHistory
                ))
                AnyView(sectionEyebrow("MUSCLE COVERAGE"))
                AnyView(MuscleFigureBlockView(
                    sessions: sessions,
                    weekStart: profile?.weekStart ?? .monday,
                    weekOffset: $muscleWeekOffset,
                    showBackFigure: $showBackFigure,
                    muscleMetric: $muscleMetric
                ))
                AnyView(VolumeTrendSectionView(sessions: sessions))
            }
        }
        .platonPushedPage()
    }

    private func sectionEyebrow(_ title: String) -> some View {
        Text(title)
            .font(.system(size: PlatonType.footnote, weight: .bold))
            .foregroundStyle(PlatonColor.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Per-exercise history (Q6)

/// The pushed per-exercise history list: every session that
/// logged the exercise, newest first, with the session's sets
/// for the exercise (weight × reps, set-type tag for
/// non-working sets, "not completed" for incomplete sets).
struct ExerciseHistoryView: View {
    var exerciseId: String
    var exerciseName: String

    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]

    /// Patch 152 (W4-16): the unit preference for the per-
    /// session volume; stored volumes stay lbs, display
    /// converts via the existing `lbsToKg` helper.
    @Query private var profiles: [Profile]
    private var isMetric: Bool { profiles.first?.unitsWeight == .kilograms }

    private func volumeText(_ volume: Double) -> String {
        let display = isMetric ? lbsToKg(volume) : volume
        return "\(display.cleanNumber) \(isMetric ? "kg" : "lb")·reps"
    }

    private var matching: [WorkoutSession] {
        sessions.filter { $0.exercises.contains { $0.exerciseId == exerciseId } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if matching.isEmpty {
                ProgressEmptyText(message: "No logged sessions for this exercise yet.", variant: .hist)
            } else {
                ForEach(matching) { session in
                    if let exercise = session.exercises.first(where: { $0.exerciseId == exerciseId }) {
                        let counting = exercise.sets.filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }
                        let volume = counting.reduce(0) { $0 + $1.weight * Double($1.reps) }
                        ProgressFlatTile(fill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(session.workoutName)
                                            .font(.system(size: PlatonType.body, weight: .bold))
                                        Text(session.date, style: .date)
                                            .font(.system(size: PlatonType.footnote, weight: .medium))
                                            .foregroundStyle(PlatonColor.muted)
                                    }
                                    Spacer()
                                    Text(volumeText(volume))
                                        .font(.system(size: PlatonType.sub, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(PlatonColor.muted)
                                }
                                ForEach(Array(exercise.sets.enumerated()), id: \.offset) { _, set in
                                    HStack(spacing: 8) {
                                        Text("\(set.weight.cleanNumber) × \(set.reps)")
                                            .font(.system(size: PlatonType.sub, weight: .semibold))
                                            .monospacedDigit()
                                        if set.type != .working {
                                            Text(set.type.rawValue)
                                                .font(.system(size: PlatonType.footnote, weight: .medium))
                                                .foregroundStyle(PlatonColor.muted)
                                        }
                                        Spacer()
                                        if !set.isComplete {
                                            Text("not completed")
                                                .font(.system(size: PlatonType.footnote, weight: .medium))
                                                .foregroundStyle(PlatonColor.muted)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .platonPushedPage()
    }
}
