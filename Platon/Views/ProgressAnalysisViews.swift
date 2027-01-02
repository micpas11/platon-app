import SwiftUI
import SwiftData
import Charts
import Foundation
import TipKit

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
/// Patch 261: shared static formatters (were allocated per
/// call/row; formatter creation is expensive). Main-actor UI
/// use only, like every call site.
private let analysisGroupedFormatter: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en-US")
    formatter.numberStyle = .decimal
    formatter.maximumFractionDigits = 0
    return formatter
}()

func analysisGroupedInteger(_ value: Double) -> String {
    analysisGroupedFormatter.string(from: NSNumber(value: value)) ?? "\(cappedInt(value))"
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
                // Patch 374: goal-based range lows, matching the
                // recommendation ranges (cut protein floor is
                // higher than maintain's).
                let ranges = Platon.macroTargets(calorieCenter: cappedInt(center), weightLbs: weight, goal: profile.goal)
                let pLo = Double(ranges.protein.lowerBound)
                let fLo = Double(ranges.fat.lowerBound)
                let point = recommendedMacroTargets(calorieCenter: cappedInt(center), weightLbs: weight, goal: profile.goal)
                let cMid = Double(point.carbs)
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
            // Patch 331: a low custom override could invert
            // the band (low > top) and break the chart rect.
            return (min(low, top), top)
        }
        guard let weight = calculationWeight else { return nil }
        let ranges = Platon.macroTargets(calorieCenter: cappedInt(center), weightLbs: weight, goal: profile.goal)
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
    // Patch 206 (F156): future-dated rows are excluded at every
    // range, All included.
    let past = weighIns.filter { $0.date.dayStart <= today.dayStart }
    guard range != "All" else { return past }
    let days = range == "14d" ? 14 : range == "30d" ? 30 : 183
    guard let start = Calendar.current.date(byAdding: .day, value: -(days - 1), to: today.dayStart) else { return past }
    return past.filter { $0.date >= start }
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

/// Patch 316: ONE overall-change computation for every weight
/// surface — the Progress card pill and the Overall Change
/// box (card + destination) all read this, so they can never
/// contradict each other again (the card showed +0.2 lbs,
/// the chart header −0.3 lb, and the reference layout
/// +1.6 lbs for the same 14 days).
/// Patch 513: the endpoints are the standing trend — the
/// rolling 7-day MEDIAN (Patch 169) ending on the first and
/// last readings in range — not the chart's centred moving
/// MEAN. Chart smoothing stays display-only; a numeric box
/// must not silently inherit mean behaviour (one spike
/// reading moved the box). The first endpoint's window
/// reaches back over all past weigh-ins, like the old
/// smoothing did, so the range edge does not truncate it.
/// Nil under two readings in range ("—").
func weightOverallChange(weighIns: [WeighIn], range: String, today: Date = Date()) -> Double? {
    let ranged = analysisRangedWeighIns(weighIns: weighIns, range: range, today: today)
    guard ranged.count >= 2,
          let first = ranged.first, let last = ranged.last else { return nil }
    let past = weighIns
        .filter { $0.date.dayStart <= today.dayStart }
        .map { (date: $0.date, weightLbs: $0.weightLbs) }
    guard let startTrend = rollingMedian(weighIns: past, endDate: first.date),
          let endTrend = rollingMedian(weighIns: past, endDate: last.date)
    else { return nil }
    return endTrend - startTrend
}

/// Patch 316: the Weekly Change box is the overall change
/// averaged per week across the span the range actually
/// covers (first to last reading in range, at least one
/// week) — +1.6 lbs over 14 days reads +0.8 lbs on average,
/// matching the reference layout and staying arithmetically
/// tied to the Overall box beside it at every range.
func weightWeeklyChange(weighIns: [WeighIn], range: String, today: Date = Date()) -> Double? {
    weightWeeklyChange(
        overall: weightOverallChange(weighIns: weighIns, range: range, today: today),
        weighIns: weighIns, range: range, today: today)
}

/// Patch 513: weekly from an already-computed overall, so a
/// surface showing both boxes computes the change once
/// instead of twice per body pass.
func weightWeeklyChange(overall: Double?, weighIns: [WeighIn], range: String, today: Date = Date()) -> Double? {
    guard let overall else { return nil }
    let ranged = analysisRangedWeighIns(weighIns: weighIns, range: range, today: today)
    guard let first = ranged.first, let last = ranged.last else { return nil }
    let spanDays = last.date.timeIntervalSince(first.date) / 86_400
    return overall / max(1, spanDays / 7)
}

/// Signed one-decimal weight delta ("-2.0 lbs", "+1.5 lbs") or
/// "—" when nil. Explicit `%+.1f`: `cleanNumber` would print
/// "-2" and drop the sign.
func signedWeightText(_ value: Double?, isMetric: Bool = false) -> String {
    guard let value else { return "—" }
    // Patch 206 (F157): kg preference honoured; imperial keeps
    // the long-standing "lbs" spelling on this surface.
    let display = isMetric ? lbsToKg(value) : value
    // Patch 443: -0.04 rendered "-0.0 lbs" — near-zero is
    // unsigned zero, not a loss.
    if abs(display) < 0.05 { return "0.0 \(isMetric ? "kg" : "lbs")" }
    return String(format: "%+.1f %@", display, isMetric ? "kg" : "lbs")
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
    weekStart: Date,
    today: Date = Date()
) -> (calories: Double, protein: Double, carbs: Double, fat: Double, loggedDays: Int) {
    var total = (calories: 0.0, protein: 0.0, carbs: 0.0, fat: 0.0)
    var loggedDays = 0
    for offset in 0..<7 {
        guard let day = Calendar.current.date(byAdding: .day, value: offset, to: weekStart) else { continue }
        // Patch 206 (F156): days after today never contribute,
        // even if future-dated entries exist for them.
        guard day.dayStart <= today.dayStart else { continue }
        if let sum = sums[day.dayStart] {
            total.calories += sum.calories
            total.protein += sum.protein
            total.carbs += sum.carbs
            total.fat += sum.fat
            // Patch 331: a 0-calorie day is not a logged day.
            if sum.calories > 0 { loggedDays += 1 }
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
    // Patch 206 (F156/F192): empty and future-dated sessions
    // never count as trained.
    let finished = sessions.filter { !$0.exercises.isEmpty && $0.date.dayStart <= today.dayStart }
    let currentStart = Calendar.current.startOfWeek(for: today, weekStart: weekStart)
    func start(offsetWeeks: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offsetWeeks * 7, to: currentStart) ?? currentStart
    }
    func hasFinishedSession(inWeekStarting week: Date) -> Bool {
        guard let end = Calendar.current.date(byAdding: .day, value: 7, to: week) else { return false }
        return finished.contains { $0.date >= week && $0.date < end }
    }
    // Patch 206 (F190): the incomplete current week is not
    // judged as a missed week. Percent covers the last 4
    // COMPLETE weeks (shifting to include this week once it has
    // a finished session), and the streak stays alive through
    // last week until this week ends — the day-streak rule.
    let currentTrained = hasFinishedSession(inWeekStarting: currentStart)
    let windowBase = currentTrained ? 0 : 1
    let trainedWeeks = (0..<4).filter { hasFinishedSession(inWeekStarting: start(offsetWeeks: -(windowBase + $0))) }.count
    let percent = Int((Double(trainedWeeks) / 4.0 * 100).rounded())
    var streak = 0
    var offset = windowBase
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
    let monthSessions: [WorkoutSession] = sessions.filter { $0.date >= monthStart && $0.date < nextMonth && $0.date.dayStart <= today.dayStart }
    let monthExercises: [LoggedExercise] = monthSessions.flatMap { $0.exercises }
    let monthSets: [LoggedSet] = monthExercises.flatMap { $0.sets }
    return monthSets.filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }.count
}

// MARK: - Personal records (Patch 521: one PR definition)

/// Patch 521 (Michael, Dec 25, 2026): ONE PR definition
/// app-wide, the both-count rule — "if prior is 100x5, and
/// i do 100x6 thats a PR, but if also do 105X5 thats also
/// a PR". A counting set is a PR when, against the history
/// from EARLIER DAYS, it beats the best reps ever done at
/// that exact weight OR beats the heaviest weight ever
/// done (reps > 0). Bodyweight counts the same way: more
/// reps at zero added weight beats the best reps at zero.
/// A tie is not a PR. The first-ever performance of a lift
/// sets the baseline and is NOT a PR (nothing was beaten;
/// veto-able, flagged in the fix log). Sets in the same
/// session never set the bar for each other, and sessions
/// on the same calendar day are judged against the history
/// before that day (intra-day order is not stored), so a
/// PR earned in March still counts in March after April
/// beats it. One PR per exercise per session: the trophy
/// sits on the session's heaviest PR set (then most reps,
/// then earliest). Merged exercise ids are canonicalized
/// (Patches 510/512/516), so merged history is one lift.
/// Counting sets are completed working/drop sets with
/// reps > 0 and weight >= 0; warmup, light/deload,
/// unticked, zero-rep, and timed-hold sets never earn or
/// establish a PR. Every PR surface (live trophy and
/// header badge, wrap-up badge, schedule counts, Progress
/// counts/records/Highlights, exercise-history trophy)
/// reads this one engine.

/// The bar a new set must beat for one exercise: the
/// heaviest weight ever done and the best reps at each
/// weight ever done, from earlier days only.
struct PRBaseline {
    var heaviestWeight: Double?
    var bestRepsByWeight: [Double: Int] = [:]

    func isPR(weight: Double, reps: Int) -> Bool {
        guard reps > 0, weight >= 0, weight.isFinite,
              let heaviestWeight else { return false }
        if weight > heaviestWeight { return true }
        guard let bestReps = bestRepsByWeight[weight] else {
            return false
        }
        return reps > bestReps
    }

    mutating func record(weight: Double, reps: Int) {
        guard reps > 0, weight >= 0, weight.isFinite else { return }
        heaviestWeight = max(heaviestWeight ?? weight, weight)
        bestRepsByWeight[weight] = max(bestRepsByWeight[weight] ?? reps, reps)
    }
}

/// Whether a set can earn or establish a PR. Patch 678:
/// a 0-load set on a loaded exercise (machine / dumbbell /
/// barbell / custom weight-and-reps) is not a performance —
/// the fabricated effort-tick sets Patch 677 stopped
/// creating — so it neither earns nor establishes a PR,
/// exactly as it no longer sets the mesocycle usual.
/// Bodyweight and band/ring work still counts at zero
/// added weight, so more reps at 0 remains a PR there.
func prCountingSet(_ set: LoggedSet, requiresLoad: Bool = false) -> Bool {
    set.isComplete
        && (set.type == .working || set.type == .drop)
        && set.reps > 0
        && set.weight >= 0
        && set.weight.isFinite
        && (!requiresLoad || set.weight > 0)
}

/// Patch 678: whether this lift's sets must carry load to
/// count, from the one rule (`exerciseRequiresLoad`, Patch
/// 677). A logged id with no library entry (removed custom)
/// does not require load, so its bodyweight history stands.
func prRequiresLoad(canonicalId: String) -> Bool {
    exerciseRequiresLoad(ExerciseLibrary.entry(forId: canonicalId))
}

// MARK: - One exercise-history engine (Patch 678)

/// Patch 678: Philosopher, the long-press preview, the live
/// Previous column, exercise history, and the PR engine each
/// read history their own way and disagreed — future
/// sessions counted as "last time" in some, duplicate cards
/// merged in some and first-card-only in others, same-day
/// order left to the query, name/alias matches pulling in a
/// different lift, and 0-load sets on loaded exercises
/// establishing PR bars. One engine now: canonical id only,
/// duplicate cards in a session read together, a single
/// date cutoff, deterministic order. The cutoff is the
/// earlier of the context day and today — a future-dated
/// workout preview never reads sessions that have not
/// happened yet, and a past review never reads sessions
/// after its day. Previous is the most recent entry on or
/// before the cutoff; the PR bar is built from days
/// strictly before the context day and never after today.
func exerciseHistoryCutoffDay(contextDay: Date, today: Date = Date()) -> Date {
    min(contextDay.dayStart, today.dayStart)
}

/// One session's performance of one lift, duplicate cards
/// merged (sets in card order, first note/feedback kept).
struct ExerciseHistoryEntry {
    let date: Date
    let workoutName: String
    let sessionId: PersistentIdentifier
    let logged: LoggedExercise
    /// Patch 723: the session's stamped mesocycle week
    /// label, when it has one.
    var mesocycleWeekLabel: String? = nil
}

/// Every entry for one lift on or before `throughDay`,
/// oldest first. Same-day order is deterministic (workout
/// name, then session identity): intra-day order is not
/// stored, so every surface at least agrees on the same
/// "most recent" instead of each query ordering its own.
func exerciseHistoryEntries(
    sessions: [WorkoutSession], exerciseId: String,
    throughDay: Date, excludingSessionId: PersistentIdentifier? = nil
) -> [ExerciseHistoryEntry] {
    let canonicalId = ExerciseLibrary.canonicalExerciseId(exerciseId)
    let cutoff = throughDay.dayStart
    var entries: [ExerciseHistoryEntry] = []
    for session in sessions
    where session.date.dayStart <= cutoff
        && session.persistentModelID != excludingSessionId {
        let cards = session.exercises.filter {
            ExerciseLibrary.canonicalExerciseId($0.exerciseId) == canonicalId
        }
        guard let first = cards.first else { continue }
        var merged = first
        if cards.count > 1 {
            merged.sets = cards.flatMap(\.sets)
            merged.note = cards.compactMap(\.note)
                .first { !$0.isEmpty } ?? first.note
            merged.feedback = cards.compactMap(\.feedback).first
        }
        entries.append(ExerciseHistoryEntry(
            date: session.date, workoutName: session.workoutName,
            sessionId: session.persistentModelID, logged: merged,
            mesocycleWeekLabel: session.mesocycleWeekLabel))
    }
    return entries.sorted { a, b in
        if a.date.dayStart != b.date.dayStart {
            return a.date.dayStart < b.date.dayStart
        }
        if a.workoutName != b.workoutName {
            return a.workoutName < b.workoutName
        }
        return String(describing: a.sessionId)
            < String(describing: b.sessionId)
    }
}

/// Previous: the most recent entry with a completed set —
/// a session with nothing ticked never hides an older real
/// performance (the live column's long-standing rule, now
/// every surface's).
func exercisePreviousEntry(
    _ entries: [ExerciseHistoryEntry]
) -> ExerciseHistoryEntry? {
    entries.last { $0.logged.sets.contains(where: \.isComplete) }
}

/// Patch 684: the best counting set among `sets` for one
/// lift — the Quick Optimizations / Progress Reviews
/// best-set readers were the Patch 678 residual, still
/// reading raw ids, future sessions, and 0-load sets on
/// loaded exercises their own way. Ranking matches
/// `bestWorkingSet` (estimated 1RM, then volume); reps
/// break the remaining tie so a bodyweight best is the
/// most reps at zero added weight, the PR rule, instead
/// of whichever 0-load set came first. Only counting
/// sets (`prCountingSet`) can be the best, so a
/// fabricated 0-load set on a loaded lift never is.
func exerciseBestSet(
    sets: [LoggedSet], canonicalId: String
) -> (weight: Double, reps: Int)? {
    let requiresLoad = prRequiresLoad(canonicalId: canonicalId)
    var best: (weight: Double, reps: Int)?
    var bestKey = (-1.0, -1.0, -1)
    for set in sets where prCountingSet(set, requiresLoad: requiresLoad) {
        let key = (
            estimated1RM(weight: set.weight, reps: set.reps),
            set.weight * Double(set.reps),
            set.reps)
        if key > bestKey {
            bestKey = key
            best = (weight: set.weight, reps: set.reps)
        }
    }
    return best
}

/// Patch 684: best counting set per exercise over one
/// workout's own recorded sessions, on the Patch 678
/// history engine — canonical ids (a merged duplicate's
/// history counts toward the canonical lift), duplicate
/// cards in a session read together, nothing after
/// today. Keyed by canonical id. One reader for the
/// Quick Optimizations fallback Best line and the
/// Progress Reviews list, which each carried their own
/// copy of the old raw scan.
func exerciseBestSetByExercise(
    sessions: [WorkoutSession], workoutName: String,
    today: Date = Date()
) -> [String: (weight: Double, reps: Int)] {
    let own = sessions.filter { $0.workoutName == workoutName }
    var canonicalIds: [String] = []
    for session in own {
        for exercise in session.exercises {
            let canonicalId = ExerciseLibrary
                .canonicalExerciseId(exercise.exerciseId)
            if !canonicalIds.contains(canonicalId) {
                canonicalIds.append(canonicalId)
            }
        }
    }
    var bests: [String: (weight: Double, reps: Int)] = [:]
    for canonicalId in canonicalIds {
        let entries = exerciseHistoryEntries(
            sessions: own, exerciseId: canonicalId,
            throughDay: exerciseHistoryCutoffDay(
                contextDay: today, today: today))
        let sets = entries.flatMap(\.logged.sets)
        if let best = exerciseBestSet(
            sets: sets, canonicalId: canonicalId) {
            bests[canonicalId] = best
        }
    }
    return bests
}

/// Timed holds keep their own longest-time record; they
/// never earn a weight/reps PR (Patch 185).
func prExerciseIsTimedHold(_ exercise: LoggedExercise) -> Bool {
    if let entry = ExerciseLibrary.entry(forId: exercise.exerciseId) {
        return isTimedHold(entry: entry)
    }
    return isTimedHold(name: exercise.exerciseName)
}

/// One exercise's most recent PR: the representative PR
/// set (heaviest, then most reps) from the latest day a
/// PR was earned on that lift. `estimate` is that set's
/// Epley estimate and `previousBest` the best estimate
/// from earlier days, kept only for the row's delta
/// subline — the PR itself is decided by the both-count
/// rule above, never by the estimate.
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

/// Everything the PR surfaces need from one chronological
/// pass over history.
struct PRHistoryResult {
    var countsBySession: [PersistentIdentifier: Int] = [:]
    var namesBySession: [PersistentIdentifier: [String]] = [:]
    /// Session -> canonical exercise id -> the set id that
    /// carries the session's one trophy for that exercise.
    var trophySetIdBySession: [PersistentIdentifier: [String: UUID]] = [:]
    var latestRecordByExercise: [String: AnalysisPR] = [:]
    /// Patch 542: every PR session date per canonical
    /// exercise id, oldest first — the exercise chart puts
    /// a trophy at EACH one, not only the most recent.
    var prDatesByExercise: [String: [Date]] = [:]
}

/// The one PR engine. Sessions are walked day by day,
/// oldest first; each day is judged against the baseline
/// built from earlier days, then folded into it. Future
/// sessions never count yet.
func prHistory(
    sessions: [WorkoutSession], today: Date = Date()
) -> PRHistoryResult {
    let today = today.dayStart
    let past = sessions
        .filter { $0.date.dayStart <= today }
        .sorted { a, b in
            if a.date.dayStart != b.date.dayStart {
                return a.date.dayStart < b.date.dayStart
            }
            if a.workoutName != b.workoutName {
                return a.workoutName < b.workoutName
            }
            // Patch 678: deterministic same-day order, the
            // history engine's tie-break.
            return String(describing: a.persistentModelID)
                < String(describing: b.persistentModelID)
        }
    // Display name is the newest spelling logged.
    var newestName: [String: String] = [:]
    var newestDate: [String: Date] = [:]
    for session in past {
        for exercise in session.exercises {
            let canonicalId = ExerciseLibrary.canonicalExerciseId(exercise.exerciseId)
            if session.date >= (newestDate[canonicalId] ?? .distantPast) {
                newestDate[canonicalId] = session.date
                newestName[canonicalId] = exercise.exerciseName
            }
        }
    }
    var result = PRHistoryResult()
    var baselines: [String: PRBaseline] = [:]
    var bestEstimateBeforeDay: [String: Double] = [:]
    var index = 0
    while index < past.count {
        let day = past[index].date.dayStart
        var daySessions: [WorkoutSession] = []
        while index < past.count, past[index].date.dayStart == day {
            daySessions.append(past[index])
            index += 1
        }
        // Judged against earlier days only: snapshot the
        // bar before any of today's sessions fold in.
        let dayBaselines = baselines
        let dayBestEstimates = bestEstimateBeforeDay
        // Representative PR set per exercise for the whole
        // day, for the Recent PRs record row.
        var dayRecords: [String: (set: LoggedSet, date: Date)] = [:]
        for session in daySessions {
            var earned: [String: LoggedSet] = [:]
            var names: [String] = []
            for exercise in session.exercises
            where !prExerciseIsTimedHold(exercise) {
                let canonicalId = ExerciseLibrary.canonicalExerciseId(exercise.exerciseId)
                guard let baseline = dayBaselines[canonicalId] else {
                    continue
                }
                for set in exercise.sets
                where prCountingSet(
                    set, requiresLoad: prRequiresLoad(canonicalId: canonicalId)) {
                    guard baseline.isPR(weight: set.weight, reps: set.reps)
                    else { continue }
                    if earned[canonicalId] == nil {
                        names.append(exercise.exerciseName)
                    }
                    if let current = earned[canonicalId] {
                        if (set.weight, set.reps) > (current.weight, current.reps) {
                            earned[canonicalId] = set
                        }
                    } else {
                        earned[canonicalId] = set
                    }
                }
            }
            for canonicalId in earned.keys {
                result.prDatesByExercise[canonicalId, default: []]
                    .append(session.date)
            }
            result.countsBySession[session.persistentModelID] = earned.count
            result.namesBySession[session.persistentModelID] = names
            result.trophySetIdBySession[session.persistentModelID] =
                earned.mapValues(\.id)
            for (canonicalId, set) in earned {
                if let current = dayRecords[canonicalId] {
                    if (set.weight, set.reps)
                        > (current.set.weight, current.set.reps) {
                        dayRecords[canonicalId] = (set, session.date)
                    }
                } else {
                    dayRecords[canonicalId] = (set, session.date)
                }
            }
        }
        for (canonicalId, record) in dayRecords {
            let previous = dayBestEstimates[canonicalId]
            result.latestRecordByExercise[canonicalId] = AnalysisPR(
                id: canonicalId,
                exerciseId: canonicalId,
                name: ExerciseLibrary.entry(forId: canonicalId)?.name
                    ?? newestName[canonicalId] ?? canonicalId,
                estimate: estimated1RM(weight: record.set.weight, reps: record.set.reps),
                previousBest: (previous ?? 0) > 0 ? previous : nil,
                date: record.date,
                weight: record.set.weight,
                reps: record.set.reps
            )
        }
        // Fold the day into the bar for later days.
        for session in daySessions {
            for exercise in session.exercises
            where !prExerciseIsTimedHold(exercise) {
                let canonicalId = ExerciseLibrary.canonicalExerciseId(exercise.exerciseId)
                var baseline = baselines[canonicalId] ?? PRBaseline()
                for set in exercise.sets
                where prCountingSet(
                    set, requiresLoad: prRequiresLoad(canonicalId: canonicalId)) {
                    baseline.record(weight: set.weight, reps: set.reps)
                    let estimate = estimated1RM(weight: set.weight, reps: set.reps)
                    if estimate > (bestEstimateBeforeDay[canonicalId] ?? 0) {
                        bestEstimateBeforeDay[canonicalId] = estimate
                    }
                }
                baselines[canonicalId] = baseline
            }
        }
    }
    return result
}

/// Recent PRs: one row per lift, its most recent PR,
/// newest first. A lift performed once has a baseline,
/// not a PR, so it appears here only after a later
/// performance beats that baseline.
func analysisPersonalRecords(sessions: [WorkoutSession]) -> [AnalysisPR] {
    prHistory(sessions: sessions).latestRecordByExercise.values
        .sorted { a, b in
            a.date != b.date ? a.date > b.date : a.name < b.name
        }
}

/// Exercise names that earned a PR in `session`, judged
/// against earlier days only, so a later session beating
/// it never takes the name away. Used for the Highlights
/// line.
func analysisPRsSet(in session: WorkoutSession, allSessions: [WorkoutSession]) -> [String] {
    prHistory(sessions: allSessions)
        .namesBySession[session.persistentModelID] ?? []
}

/// PR counts for many sessions in one history pass: one
/// per exercise per session, however many PR sets it had.
func analysisPRCounts(sessions: [WorkoutSession], allSessions: [WorkoutSession]) -> [PersistentIdentifier: Int] {
    let counts = prHistory(sessions: allSessions).countsBySession
    var result: [PersistentIdentifier: Int] = [:]
    for session in sessions {
        result[session.persistentModelID] =
            counts[session.persistentModelID] ?? 0
    }
    return result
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
    // Patch 206 (F156): future-dated entries don't rank yet.
    let entries = entries.filter { $0.date.dayStart <= Date().dayStart }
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
    /// Patch 206 (F190): today, not yet judgeable — the day is
    /// not over, so under-target-so-far is neither Missed nor
    /// Off Target.
    case todayPending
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
    let isToday = day.dayStart == today.dayStart
    guard hasFood else { return isToday ? .todayPending : .missed }
    let inRange = calories >= band.low && calories <= band.high
    if inRange, let proteinLow, protein >= proteinLow { return .allMacrosHit }
    if inRange { return .inRange }
    // Already over the band today is a fact; under it is not yet.
    if isToday, calories < band.low { return .todayPending }
    return .offTarget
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
    // Patch 206 (F156/F199): future sessions excluded; duplicate
    // entries of the exercise in one session are read together.
    sessions.filter { $0.date.dayStart <= Date().dayStart }.compactMap { session in
        // Patch 516: merged history charts together.
        let canonicalId = ExerciseLibrary.canonicalExerciseId(exerciseId)
        let counting = session.exercises
            .filter { ExerciseLibrary.canonicalExerciseId($0.exerciseId) == canonicalId }
            .flatMap(\.sets)
            .filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }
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

/// The "See Full … Analysis →" button, shared by the three
/// cards and the destination pages. Patch 316: a full-width
/// outlined button (title leading, arrow trailing) matching
/// the reference weight card's flow, in Platón tokens — the
/// old bare text link read as a caption under the chart.
/// One component, so Weight/Nutrition/Workouts stay uniform.
struct AnalysisLinkButton: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: PlatonLayout.space5) {
                Text(title)
                Spacer(minLength: 0)
                Image(systemName: "arrow.right")
                    .platonFont(PlatonType.body, weight: .semibold)
            }
            .platonFont(PlatonType.sub, weight: .semibold)
            .foregroundStyle(PlatonColor.accent)
            .padding(.horizontal, PlatonLayout.cardPadH + 4)
            .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                    .stroke(PlatonColor.accent.opacity(0.55), lineWidth: 1)
            )
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }
}

/// Patch 306: the one "Show all / Show less" toggle for capped
/// Progress lists (PRs, muscle metric rows, volume rows) —
/// 44pt hit target, count in the label so the cap is honest.
struct AnalysisShowAllButton: View {
    var isShowingAll: Bool
    var totalCount: Int
    var action: () -> Void

    var body: some View {
        // Patch 569 (#12): shared disclosure — tick + spring
        // here cover every show-all caller; the chevron is
        // one glyph rotating, endpoints unchanged.
        Button { PlatonDisclosure.toggle(action) } label: {
            HStack(spacing: PlatonLayout.space5) {
                Text(isShowingAll ? "Show less" : "Show all \(totalCount)")
                Image(systemName: "chevron.down")
                    .platonDisclosureChevron(expanded: isShowingAll)
                    .platonFont(PlatonType.footnote, weight: .bold)
            }
            .platonFont(PlatonType.sub, weight: .semibold)
            .foregroundStyle(PlatonColor.accent)
            .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityValue(isShowingAll ? "Expanded" : "Collapsed")
    }
}

/// Patch 306: a collapsible section on the full Workout
/// analysis page. The header is one summary row (title +
/// one-line summary + chevron); the content only renders
/// when open, so the page opens calm instead of showing
/// every chart, figure, and list at once. Content is an
/// `AnyView` section boundary (stack-depth rule).
/// Patch 466 (Michael, Dec 22, 2026): `alwaysExpanded`
/// sections keep the same header with no chevron and no
/// tap — the content is simply always there (Muscle
/// Coverage; he should not have to open it every time).
struct AnalysisSectionDisclosure: View {
    var title: String
    var summary: String
    @Binding var isExpanded: Bool
    var alwaysExpanded: Bool = false
    var content: AnyView
    /// Patch 560: at accessibility text sizes the summary
    /// wraps instead of shrinking back down.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private func header(showChevron: Bool) -> some View {
        HStack(spacing: PlatonLayout.gapRow) {
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                Text(title)
                    .platonEyebrow()
                Text(summary)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showChevron {
                Image(systemName: "chevron.down")
                    .platonDisclosureChevron(expanded: isExpanded) // Patch 569 (#12)
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.faint)
            }
        }
        .frame(minHeight: PlatonLayout.hitTarget)
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if alwaysExpanded {
                header(showChevron: false)
            } else {
                // Patch 569 (#12): shared disclosure — this
                // section cut and never ticked.
                Button { PlatonDisclosure.toggle { isExpanded.toggle() } } label: {
                    header(showChevron: true)
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            }
            if alwaysExpanded || isExpanded {
                content
            }
        }
    }
}

/// Patch 306: the expanded Workouts card, redesigned calm —
/// one consistency summary (percent + capped bar + this-week
/// chip), three stat tiles, then Recent PRs capped at the
/// newest five with Show all / Show less. Named child view
/// so the Progress root body stays shallow.
struct WorkoutProgressSummaryView: View {
    var consistency: AnalysisConsistency
    var finishedCount: Int
    var monthlySets: Int
    var records: [AnalysisPR]
    var onOpen: () -> Void

    @State private var showAllPRs = false

    var body: some View {
        // Patch 370: row stack takes the uniform `gapRow`;
        // the PR rows and the Show all / See full links below
        // are separated by it (no per-row top padding).
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
                VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                    // Patch 560: baseline HStack.
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("\(consistency.percent)%")
                            .platonFont(PlatonType.title, weight: .bold)
                            .monospacedDigit()
                        Text(" consistent")
                            .platonFont(PlatonType.body, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                        .lineLimit(1)
                    Text("Last 4 weeks")
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer(minLength: 0)
                PlatonChip(
                    text: "\(consistency.sessionsThisWeek) this week",
                    color: PlatonColor.amber,
                    systemImage: "trophy.fill"
                )
            }
            PlatonBar(
                value: Double(consistency.percent),
                topOfRange: 100,
                fillColor: PlatonColor.volt,
                height: 6
            )
            HStack(spacing: PlatonLayout.gap) {
                AnalysisStatTile(
                    title: "Streak",
                    valueText: "\(consistency.streakWeeks) wk",
                    subline: "Best \(consistency.bestWeeks) wk",
                    deltaText: nil
                )
                AnalysisStatTile(
                    title: "Workouts",
                    valueText: "\(finishedCount)",
                    subline: "All time",
                    deltaText: nil
                )
                AnalysisStatTile(
                    title: "Sets",
                    valueText: "\(monthlySets)",
                    subline: "This month",
                    deltaText: nil
                )
            }
            HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.gapRow) {
                Text("Recent PRs")
                    .platonFont(PlatonType.body, weight: .bold)
                    .tracking(PlatonType.trackingSection)
                Spacer(minLength: 0)
                if !records.isEmpty {
                    Text("\(records.count)")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            if records.isEmpty {
                // Patch 535: proper empty state (compact —
                // it sits inside the Workouts card).
                PlatonEmptyState(
                    icon: "trophy",
                    title: "No personal records yet",
                    message: "Personal records from your finished workouts will show up here.",
                    compact: true
                )
            } else {
                // Patch 306: newest five only until Show all —
                // records arrive newest-first from
                // `analysisPersonalRecords`.
                ForEach(showAllPRs ? records : Array(records.prefix(5))) { record in
                    AnalysisPRRow(record: record)
                }
                if records.count > 5 {
                    AnalysisShowAllButton(isShowingAll: showAllPRs, totalCount: records.count) {
                        showAllPRs.toggle()
                    }
                }
            }
            AnalysisLinkButton(title: "See full workout analysis", action: onOpen)
        }
    }
}

/// One PR row (Patch 306, calmer): thumbnail, name + one
/// date/delta subline, `W × R` badge. The stacked delta pill
/// and "Max weight" caption are gone — the delta rides the
/// subline. Shared by the Workouts card's Recent PRs and the
/// destination history rows.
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
        return "+\(display.cleanNumber) \(isMetric ? "kg" : "lbs")"
    }

    var body: some View {
        HStack(spacing: PlatonLayout.gap) {
            ExerciseThumbnailView(exerciseId: record.exerciseId, size: 40)
            VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                // Patch 481 (mockup 4A): long PR names wrap
                // to two lines instead of truncating.
                Text(record.name)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                // Patch 306: date and the vs-previous-best delta
                // share one subline (delta in volt when present).
                HStack(spacing: PlatonLayout.space5) {
                    Text(record.date, style: .date)
                        .foregroundStyle(PlatonColor.muted)
                    if let previous = record.previousBest, record.estimate - previous > 0 {
                        Text("· \(deltaText(previous: previous))")
                            .fontWeight(.bold)
                            .foregroundStyle(PlatonColor.volt)
                    }
                }
                .platonFont(PlatonType.footnote, weight: .medium)
                .monospacedDigit()
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Patch 206 (F157): badge weight in the preference
            // unit, labelled — it was unlabelled pounds.
            Text("\((isMetric ? lbsToKg(record.weight) : record.weight).cleanNumber) \(isMetric ? "kg" : "lbs") × \(record.reps)")
                .platonFont(PlatonType.footnote, weight: .bold)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, PlatonLayout.compactPadH)
                .padding(.vertical, PlatonLayout.space4)
                .background(PlatonColor.voltSoft)
                .foregroundStyle(PlatonColor.volt)
                .clipShape(Capsule())
        }
        .padding(.vertical, PlatonLayout.space8)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }
}

// MARK: - Weight chart (shared by the card and the destination)

enum WeightChartMode {
    case card
    case analysis
}

/// Patch 611: pins the weight chart's X domain to the true
/// 6mo window when one is passed; nil leaves Charts'
/// data-driven domain untouched (14d/30d unchanged).
/// Without the pin the plot shrank to the plotted marks,
/// so the empty early months never existed on screen to
/// label. Patch 612: All pins too, to the earliest
/// weigh-in/DEXA through today.
private struct WeightChartXDomain: ViewModifier {
    var window: ClosedRange<Date>?

    func body(content: Content) -> some View {
        if let window {
            content.chartXScale(domain: window)
        } else {
            content
        }
    }
}

/// The weigh-in chart, shared by the card and the destination.
/// Patch 316 (reference layout, Platón tokens): NO summary
/// header inside the chart — the card header carries the
/// latest scale reading and the Overall/Weekly boxes carry
/// the change, so nothing contradicts. Grey scale-weight
/// line + dots, blue trend line with soft area under it,
/// Y labels on the right, date labels including the latest
/// reading, legend centred below the chart, full-width
/// range pill under the legend. 6mo/All bucket to weekly
/// medians. Card 168pt, analysis 210pt.
struct WeightChartView: View {
    var weighIns: [WeighIn]
    @Binding var range: String
    var showPeriodMarkers: Bool
    var periodStarts: [Date]
    var averageCycleLengthDays: Int?
    var height: CGFloat
    var mode: WeightChartMode

    @State private var selectedDate: Date?
    /// Patch 536: first-use chart-scrub tip, anchored
    /// on this chart (card or analysis, whichever is
    /// seen first) once it has two points to read.
    @State private var chartScrubTip = ChartScrubTip()
    /// Patch 264: plotted points cached by input signature, so
    /// scrubbing (which only moves `selectedDate`, re-running
    /// this body per tick) does not recompute the trend/buckets
    /// every frame. Reference box: filling it during render
    /// must not invalidate the view (the memo-box pattern used
    /// by Dashboard/Workout caches).
    @State private var pointsCache = PointsCache()
    private final class PointsCache {
        var signature: Int?
        var points: [ChartPoint] = []
    }
    /// Patch 206 (F157): plot + callout in the preference unit.
    @Query private var profiles: [Profile]
    /// Patch 542: chart event annotations — DEXA scans and
    /// weekly check-ins that changed calories, read here so
    /// both call sites (card + analysis) get them with no
    /// new plumbing. Markers show WHEN, never imply because.
    @Query(sort: \DEXAResult.date) private var dexaResults: [DEXAResult]
    @Query(sort: \CheckInRecord.weekStartDate) private var checkInRecords: [CheckInRecord]
    private var isMetric: Bool { profiles.first?.unitsWeight == .kilograms }
    private var weightUnit: String { isMetric ? "kg" : "lbs" }

    /// Patch 262 (charts rec 3): long ranges bucket to weekly
    /// medians instead of plotting hundreds of weigh-in dots.
    private var isBucketed: Bool { range == "6mo" || range == "All" }

    private var ranged: [WeighIn] {
        analysisRangedWeighIns(weighIns: weighIns, range: range)
    }

    /// One plotted point. Short ranges: one per weigh-in, trend =
    /// time-windowed moving average (display smoothing only; the
    /// math trend is the median, Patch 169). Long ranges: one per
    /// weekly bucket (median at the week's centre date), trend
    /// smoothed over the bucket medians. `weekStart`/`loggedDays`
    /// are set only for buckets, for the callout label.
    private typealias ChartPoint = (
        date: Date, weight: Double, trend: Double,
        weekStart: Date?, loggedDays: Int?
    )

    private func points(ranged: [WeighIn]) -> [ChartPoint] {
        // Patch 316: smooth over ALL past weigh-ins, then
        // window — smoothing the ranged subset truncated the
        // ±3-day window at the range edge, inflating the
        // starting trend and making the chart disagree with
        // the Overall Change box.
        let past = weighIns.filter { $0.date.dayStart <= Date().dayStart }
        if isBucketed {
            let allBuckets = weeklyWeightBuckets(
                weighIns: past.map { (date: $0.date, weightLbs: $0.weightLbs) },
                weekStart: profiles.first?.weekStart ?? .monday
            )
            let trendValues = trendSeries(
                points: allBuckets.map { (date: $0.centreDate, weightLbs: $0.medianLbs) }
            )
            // Patch 513: keep a bucket whose WEEK overlaps
            // the range. Comparing the bucket's centre date
            // (midnight-based) with the first reading's
            // timestamp dropped the first bucket whenever
            // its centre fell earlier that same day — on
            // All, the very first week of history vanished.
            let rangeStartDay = ranged.first?.date.dayStart
            return allBuckets.enumerated().compactMap { index, bucket -> ChartPoint? in
                if let rangeStartDay {
                    let weekEnd = Calendar.current.date(
                        byAdding: .day, value: 7, to: bucket.weekStart.dayStart)
                        ?? bucket.weekStart.dayStart
                    guard weekEnd > rangeStartDay else { return nil }
                }
                return (date: bucket.centreDate,
                        weight: displayWeight(bucket.medianLbs, isMetric: isMetric),
                        trend: displayWeight(trendValues[index], isMetric: isMetric),
                        weekStart: bucket.weekStart,
                        loggedDays: bucket.loggedDays)
            }
        }
        let trendValues = trendSeries(
            points: past.map { (date: $0.date, weightLbs: $0.weightLbs) }
        )
        let rangeStart = ranged.first?.date
        return past.enumerated().compactMap { index, entry -> ChartPoint? in
            guard rangeStart == nil || entry.date >= rangeStart! else { return nil }
            return (date: entry.date,
                    weight: displayWeight(entry.weightLbs, isMetric: isMetric),
                    trend: displayWeight(trendValues[index], isMetric: isMetric),
                    weekStart: nil,
                    loggedDays: nil)
        }
    }

    /// Patch 611: the true 6mo window (today back 183 days,
    /// matching `analysisRangedWeighIns` and
    /// `annotationWindow`), or nil for every other range —
    /// 14d/30d keep their data-driven domain exactly
    /// as before.
    private var sixMonthWindow: ClosedRange<Date>? {
        guard range == "6mo" else { return nil }
        let today = Date().dayStart
        guard let start = Calendar.current.date(
            byAdding: .day, value: -182, to: today),
              // Domain ends tomorrow so today's reading
              // sits inside the plot, not on its edge.
              let end = Calendar.current.date(
                byAdding: .day, value: 1, to: today)
        else { return nil }
        return start...end
    }

    /// Patch 612: the earliest date All time must span —
    /// the first weigh-in OR the first DEXA scan, whichever
    /// is earlier. Future-dated rows never count (Patch
    /// 206), and a scan with no recorded weight draws no
    /// dot, so it does not stretch the window either.
    private var earliestAllDate: Date? {
        let today = Date().dayStart
        let firstWeighIn = weighIns
            .filter { $0.date.dayStart <= today }
            .map(\.date.dayStart)
            .min()
        let firstDexa = dexaResults
            .filter {
                $0.date.dayStart <= today
                    && $0.weightLbs > 0 && $0.weightLbs.isFinite
            }
            .map(\.date.dayStart)
            .min()
        return [firstWeighIn, firstDexa].compactMap { $0 }.min()
    }

    /// Patch 612: All spans the earliest weigh-in/DEXA
    /// through today. The annotation window used to start
    /// at the first plotted bucket (~October), so the
    /// June and September DEXA dots silently fell out of
    /// All time and only December showed. On a long span
    /// (45+ days) the domain frames from the start of the
    /// earliest month, so that month gets its axis label
    /// too (Jun–Dec, not a June dot before a Jul label);
    /// a short span pads 2 days instead, so a new history
    /// is not mostly empty month. The domain ends
    /// tomorrow, like 6mo, so today's reading sits
    /// inside the plot, not on its edge.
    private var allTimeWindow: ClosedRange<Date>? {
        guard range == "All", let earliest = earliestAllDate
        else { return nil }
        let today = Date().dayStart
        let calendar = Calendar.current
        let spanDays = today.timeIntervalSince(earliest) / 86_400
        let start: Date?
        if spanDays >= 45 {
            var components = calendar.dateComponents(
                [.year, .month], from: earliest)
            components.day = 1
            start = calendar.date(from: components)
        } else {
            start = calendar.date(
                byAdding: .day, value: -2, to: earliest)
        }
        guard let start,
              let end = calendar.date(
                byAdding: .day, value: 1, to: today)
        else { return nil }
        return start...end
    }

    /// The pinned X domain for the current range, if any:
    /// 6mo (Patch 611) and All (Patch 612) pin; 14d/30d
    /// keep Charts' data-driven domain untouched.
    private var chartXWindow: ClosedRange<Date>? {
        sixMonthWindow ?? allTimeWindow
    }

    /// Patch 316: up to six evenly spaced point dates for the
    /// X axis, always including the first and the LATEST
    /// reading (automatic ticks dropped the newest date).
    /// Patch 611: 6mo instead labels every month in the
    /// window by name (mid-month tick), including months
    /// with no weigh-ins yet — point-derived labels left
    /// the empty Jun–Oct stretch unlabelled, so a true
    /// six-month window read as four broken months.
    /// Patch 612: All labels months the same way once the
    /// span is long enough for months to read (45+ days);
    /// the stride widens (1/2/3/6/12 months) so a multi-
    /// year history still fits at most seven labels with
    /// no crowding. A short All keeps the point dates.
    private func axisDates(points: [ChartPoint]) -> [Date] {
        if let window = chartXWindow,
           window.upperBound.timeIntervalSince(window.lowerBound)
               >= 45 * 86_400 {
            let calendar = Calendar.current
            let monthCount = calendar.dateComponents(
                [.month], from: window.lowerBound,
                to: window.upperBound).month ?? 0
            let stride = [1, 2, 3, 6, 12].first {
                monthCount / $0 <= 6
            } ?? 12
            var dates: [Date] = []
            var components = calendar.dateComponents(
                [.year, .month], from: window.lowerBound)
            components.day = 15
            while let midMonth = calendar.date(from: components),
                  midMonth <= window.upperBound {
                if midMonth >= window.lowerBound {
                    dates.append(midMonth)
                }
                guard let next = calendar.date(
                    byAdding: .month, value: stride, to: midMonth)
                else { break }
                components = calendar.dateComponents(
                    [.year, .month], from: next)
                components.day = 15
            }
            if dates.count >= 2 { return dates }
        }
        guard points.count > 1 else { return points.map(\.date) }
        let count = min(6, points.count)
        var dates: [Date] = []
        for slot in 0..<count {
            let index = Int((Double(slot) * Double(points.count - 1) / Double(count - 1)).rounded())
            let date = points[index].date
            if dates.last != date { dates.append(date) }
        }
        return dates
    }

    /// Y domain padded around the plotted values (F46). Charts
    /// defaults to including zero, which flattens a 142–146 lb
    /// series into a flat line at the top of the chart.
    /// Patch 306: padding is 15% of the span (was 25%, which
    /// squashed the lines into the middle band), at least
    /// 1 lb / 0.5 kg each side, then both ends round OUTWARD
    /// to a clean step so axis labels land on round numbers
    /// instead of 141.37-style ticks. Trend values are
    /// included so the Trend line is never clipped, and a
    /// flat series still gets a real span.
    private func yDomain(points: [ChartPoint]) -> ClosedRange<Double> {
        // Patch 542: DEXA dots sit on the chart, so their
        // weights join the domain — a scan heavier than
        // every weigh-in must not clip off the top.
        let dexaWeights = dexaMarkers(points: points).map(\.weight)
        let values = points.flatMap { [$0.weight, $0.trend] } + dexaWeights
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let span = high - low
        let pad = max(span * 0.15, isMetric ? 0.5 : 1.0)
        let step: Double = span <= 2 ? 0.5 : span <= 5 ? 1 : span <= 20 ? 2 : 5
        let floorValue = max(0, ((low - pad) / step).rounded(.down) * step)
        var ceilValue = ((high + pad) / step).rounded(.up) * step
        if ceilValue <= floorValue { ceilValue = floorValue + step * 2 }
        return floorValue...ceilValue
    }

    /// Patch 542: DEXA scans inside the plotted window —
    /// dot at the scan's own weight (display unit) with its
    /// body-fat % beside it when recorded. A scan outside
    /// the range simply does not draw; nothing is invented.
    /// Patch 575: annotation window is the RANGE window
    /// (today back 14/30/183 days), not the first-to-last
    /// weigh-in extent — a scan after the latest weigh-in,
    /// or before the first one in range, was silently
    /// dropped and the DEXA dot read as missing.
    /// Patch 612: All starts at the earliest weigh-in OR
    /// DEXA (`earliestAllDate`), not the first plotted
    /// bucket — bucket-start hid every scan older than
    /// the first weigh-in week (June + September vanished
    /// on All; only December showed).
    private func annotationWindow(points: [ChartPoint]) -> (start: Date, end: Date)? {
        guard let first = points.first else { return nil }
        let today = Date().dayStart
        if range == "All" {
            return (earliestAllDate ?? first.date.dayStart, today)
        }
        let days = range == "14d" ? 14 : range == "30d" ? 30 : 183
        let start = Calendar.current.date(
            byAdding: .day, value: -(days - 1), to: today) ?? first.date.dayStart
        return (start, today)
    }

    private func dexaMarkers(points: [ChartPoint]) -> [(date: Date, weight: Double, pctText: String?, alignment: Alignment)] {
        guard let window = annotationWindow(points: points) else { return [] }
        return dexaResults.compactMap { result in
            guard result.date.dayStart >= window.start,
                  result.date.dayStart <= window.end,
                  result.weightLbs > 0, result.weightLbs.isFinite
            else { return nil }
            // Patch 610: name the scan in the label — a bare
            // "10.1%" over the lbs axis read as a weight.
            let pctText = result.bodyFatPct.flatMap { pct -> String? in
                guard pct.isFinite, pct > 0 else { return nil }
                return String(format: "DEXA %.1f%%", pct)
            }
            // Patch 610: a scan near either plot edge aligns
            // its label inward so the wider text never clips.
            let span = window.end.timeIntervalSince(window.start)
            let fraction = span > 0
                ? result.date.dayStart.timeIntervalSince(window.start) / span
                : 0.5
            let alignment: Alignment = fraction > 0.85 ? .trailing
                : fraction < 0.15 ? .leading : .center
            return (date: result.date,
                    weight: displayWeight(result.weightLbs, isMetric: isMetric),
                    pctText: pctText,
                    alignment: alignment)
        }
    }

    /// Patch 542: weekly check-ins that actually changed
    /// calories (applied change recorded, non-zero), ticked
    /// at the check-in's week start — the only date the
    /// record carries. A hold (no change) draws nothing.
    private func checkInTicks(points: [ChartPoint]) -> [(date: Date, change: Int)] {
        guard let window = annotationWindow(points: points) else { return [] }
        return checkInRecords.compactMap { record in
            guard let change = record.appliedCalorieChange, change != 0,
                  record.weekStartDate.dayStart >= window.start,
                  record.weekStartDate.dayStart <= window.end
            else { return nil }
            return (date: record.weekStartDate, change: change)
        }
    }

    /// Patch 262: the callout snaps to the plotted point nearest
    /// the touch in both modes (card previously required an exact
    /// same-day hit, so most scrubs showed nothing).
    private func calloutPoint(points: [ChartPoint]) -> ChartPoint? {
        guard let selectedDate, !points.isEmpty else { return nil }
        return points.min(by: {
            abs($0.date.timeIntervalSince(selectedDate))
                < abs($1.date.timeIntervalSince(selectedDate))
        })
    }

    /// Patch 264: everything the plotted points depend on —
    /// range, unit, week start, and every weigh-in's date +
    /// weight (hashed in one cheap pass; an in-place edit to
    /// any reading changes the signature). Scrub state is
    /// deliberately absent: that is the point of the cache.
    private var pointsSignature: Int {
        var hasher = Hasher()
        // Patch 513: today is part of the signature — the
        // ranged window and the future-reading cutoff move
        // at midnight, and a chart left open across it must
        // not serve yesterday's points.
        hasher.combine(Date().dayStart)
        hasher.combine(range)
        hasher.combine(isMetric)
        hasher.combine(profiles.first?.weekStart ?? .monday)
        hasher.combine(weighIns.count)
        for entry in weighIns {
            hasher.combine(entry.date)
            hasher.combine(entry.weightLbs)
        }
        return hasher.finalize()
    }

    private func cachedPoints(ranged: [WeighIn]) -> [ChartPoint] {
        let signature = pointsSignature
        if pointsCache.signature == signature {
            return pointsCache.points
        }
        let computed = points(ranged: ranged)
        pointsCache.signature = signature
        pointsCache.points = computed
        return computed
    }

    var body: some View {
        // Patch 261: ranged/points/callout/domain ONCE per pass,
        // hoisted above the Chart closure (snapshot lesson).
        // Patch 264: points come from the signature cache, so
        // scrub ticks reuse them instead of recomputing.
        let rangedEntries = ranged
        let chartPoints = cachedPoints(ranged: rangedEntries)
        let callout = calloutPoint(points: chartPoints)
        let domain = yDomain(points: chartPoints)
        // Patch 542: annotation marks, computed once.
        let dexaMarks = dexaMarkers(points: chartPoints)
        let tickMarks = checkInTicks(points: chartPoints)
        // Patch 262: callout follows the scrub side — trailing
        // while scrubbing the leading half, and vice versa — so
        // it never covers the point being read.
        let calloutOnTrailing: Bool = {
            guard let callout, let first = chartPoints.first,
                  let last = chartPoints.last,
                  last.date > first.date else { return true }
            let fraction = callout.date.timeIntervalSince(first.date)
                / last.date.timeIntervalSince(first.date)
            return fraction < 0.5
        }()
        if rangedEntries.isEmpty {
            // Patch 206 (W4-21): empty IN RANGE gets the empty
            // state too, not a bare chart with legend/pills.
            // Patch 281 (QA D11): the range pills stay, so an
            // empty 14d is not a dead end — All is one tap.
            VStack(spacing: PlatonLayout.gap) {
                PlatonEmptyState(
                    message: weighIns.isEmpty ? "No weigh-ins yet." : "No weigh-ins in this range.",
                    compact: true, showsIcon: false
                )
                if !weighIns.isEmpty {
                    // Patch 306: the range pill spans the
                    // full width in BOTH the card and the full
                    // view (303.1 did the full view only, so
                    // the card's pill bunched on the left);
                    // the 16pt inset in analysis mode matches
                    // the chart card's content edge (this
                    // empty state sits outside that card).
                    PlatonSegmentControl(
                        options: ["14d", "30d", "6mo", "All"],
                        selection: $range,
                        fillsWidth: true
                    )
                    .padding(.horizontal, mode == .analysis ? 16 : 0)
                    .onChange(of: range) { _, _ in selectedDate = nil }
                }
            }
        } else {
            PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    // Patch 735: title says unit + range, hero
                    // number is the labelled latest trend
                    // endpoint; takeaway sentence below.
                    HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.gap) {
                        Text("Weight trend · \(weightUnit) · \(analysisRangeTitle(range).lowercased())")
                            .platonFont(PlatonType.body, weight: .bold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        if let last = chartPoints.last {
                            Text("\(last.trend.cleanNumber) \(weightUnit)")
                                .platonFont(PlatonType.body, weight: .bold)
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.accent)
                                .lineLimit(1)
                        }
                    }
                    .padding(.bottom, PlatonLayout.space8)
                    ZStack(alignment: calloutOnTrailing ? .topTrailing : .topLeading) {
                        Chart {
                            // Patch 316 (reference layout):
                            // soft area under the blue trend,
                            // grey scale-weight line + dots on
                            // top of it, blue trend line
                            // primary. Named series so Charts
                            // never joins the two lines.
                            ForEach(Array(chartPoints.enumerated()), id: \.offset) { _, point in
                                AreaMark(
                                    x: .value("Date", point.date),
                                    yStart: .value("Floor", domain.lowerBound),
                                    yEnd: .value("Trend", point.trend),
                                    series: .value("Series", "Trend area")
                                )
                                .interpolationMethod(.catmullRom)
                                .foregroundStyle(PlatonChartStyle.areaGradient(PlatonColor.accent))
                            }
                            ForEach(Array(chartPoints.enumerated()), id: \.offset) { _, point in
                                LineMark(
                                    x: .value("Date", point.date),
                                    y: .value("Scale weight", point.weight),
                                    series: .value("Series", "Scale weight")
                                )
                                .interpolationMethod(.linear)
                                .lineStyle(StrokeStyle(
                                    lineWidth: PlatonChartStyle.secondaryLineWidth,
                                    lineCap: .round,
                                    lineJoin: .round
                                ))
                                .foregroundStyle(PlatonColor.muted.opacity(0.75))
                            }
                            ForEach(Array(chartPoints.enumerated()), id: \.offset) { _, point in
                                LineMark(
                                    x: .value("Date", point.date),
                                    y: .value("Trend", point.trend),
                                    series: .value("Series", "Trend")
                                )
                                .interpolationMethod(.catmullRom)
                                .lineStyle(StrokeStyle(
                                    lineWidth: PlatonChartStyle.primaryLineWidth,
                                    lineCap: .round,
                                    lineJoin: .round
                                ))
                                .foregroundStyle(PlatonColor.accent)
                            }
                            ForEach(Array(chartPoints.enumerated()), id: \.offset) { _, point in
                                PointMark(
                                    x: .value("Date", point.date),
                                    y: .value("Scale weight", point.weight)
                                )
                                .symbolSize(26)
                                .foregroundStyle(PlatonColor.muted)
                                if showPeriodMarkers, isPeriodDay(date: point.date, starts: periodStarts, averageLength: averageCycleLengthDays) {
                                    PointMark(
                                        x: .value("Date", point.date),
                                        y: .value("Scale weight", point.weight)
                                    )
                                    .symbolSize(90)
                                    .foregroundStyle(PlatonColor.cycle)
                                }
                            }
                            if let last = chartPoints.last {
                                PointMark(
                                    x: .value("Date", last.date),
                                    y: .value("Trend", last.trend)
                                )
                                .symbolSize(120)
                                .foregroundStyle(PlatonColor.accent.opacity(0.18))
                                PointMark(
                                    x: .value("Date", last.date),
                                    y: .value("Trend", last.trend)
                                )
                                .symbolSize(46)
                                .foregroundStyle(PlatonColor.accent)
                            }
                            // Patch 542: check-in calorie ticks
                            // — a short tick rising from the
                            // floor with the applied change.
                            ForEach(Array(tickMarks.enumerated()), id: \.offset) { _, tick in
                                RuleMark(
                                    x: .value("Check-in", tick.date),
                                    yStart: .value("Floor", domain.lowerBound),
                                    yEnd: .value("Tick top", domain.lowerBound
                                        + (domain.upperBound - domain.lowerBound) * 0.14)
                                )
                                .foregroundStyle(PlatonColor.volt)
                                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                                .annotation(position: .top, alignment: .center) {
                                    Text(tick.change > 0 ? "+\(tick.change.formatted()) Cal" : "\(tick.change.formatted()) Cal")
                                        .platonFont(PlatonType.caption, weight: .bold)
                                        .foregroundStyle(PlatonColor.volt)
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                            }
                            // Patch 542: DEXA dot + body-fat %
                            // at each scan date.
                            ForEach(Array(dexaMarks.enumerated()), id: \.offset) { _, mark in
                                PointMark(
                                    x: .value("DEXA", mark.date),
                                    y: .value("DEXA weight", mark.weight)
                                )
                                .symbolSize(90)
                                .foregroundStyle(PlatonColor.amber)
                                .annotation(position: .top, alignment: mark.alignment) {
                                    // Patch 575: a scan with no
                                    // recorded % still names
                                    // itself, so the dot is
                                    // never anonymous.
                                    Text(mark.pctText ?? "DEXA")
                                        .platonFont(PlatonType.caption, weight: .bold)
                                        .foregroundStyle(PlatonColor.amber)
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                            }
                            if let callout {
                                RuleMark(x: .value("Selected date", callout.date))
                                    .foregroundStyle(PlatonColor.muted.opacity(0.6))
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                PointMark(
                                    x: .value("Date", callout.date),
                                    y: .value("Scale weight", callout.weight)
                                )
                                .symbolSize(52)
                                .foregroundStyle(PlatonColor.muted)
                                PointMark(
                                    x: .value("Date", callout.date),
                                    y: .value("Trend", callout.trend)
                                )
                                .symbolSize(130)
                                .foregroundStyle(PlatonColor.accent.opacity(0.20))
                                PointMark(
                                    x: .value("Date", callout.date),
                                    y: .value("Trend", callout.trend)
                                )
                                .symbolSize(PlatonChartStyle.selectionDotSize)
                                .foregroundStyle(PlatonColor.accent)
                            }
                        }
                        .frame(height: height)
                        // Patch 532: shared Stocks-style scrub
                        // (release snaps back, tick per point).
                        .platonChartScrub(
                            selection: $selectedDate,
                            tick: callout.map { $0.date }
                        )
                        .chartYScale(domain: domain)
                        // Patch 316: Y labels on the right,
                        // date labels pinned to real readings
                        // including the latest.
                        .platonChartYAxis(desiredCount: 4, position: .trailing)
                        // Patch 611: 6mo spans the true
                        // window with a month-name label
                        // per month, empty months included.
                        // Patch 612: All spans earliest
                        // weigh-in/DEXA to today likewise.
                        .modifier(WeightChartXDomain(window: chartXWindow))
                        .platonChartXAxis(dates: axisDates(points: chartPoints), longRange: range == "All", monthOnly: range == "6mo")
                        // Patch 262: animate the chart on range
                        // change, never the container (ghost
                        // lessons).
                        .animation(PlatonChartStyle.animation, value: range)
                        .platonChartAccessibility(
                            title: "Weight trend",
                            summary: chartPoints.last.map { "Latest trend \($0.trend.cleanNumber) \(weightUnit), scale \($0.weight.cleanNumber) \(weightUnit)." } ?? "",
                            yAxisTitle: "Weight (\(weightUnit))",
                            series: [
                                PlatonChartDescriptor.Series(
                                    name: "Trend weight",
                                    points: chartPoints.map {
                                        (label: $0.date.formatted(.dateTime.month(.abbreviated).day()),
                                         value: $0.trend)
                                    }),
                                PlatonChartDescriptor.Series(
                                    name: "Scale weight",
                                    points: chartPoints.map {
                                        (label: $0.date.formatted(.dateTime.month(.abbreviated).day()),
                                         value: $0.weight)
                                    }),
                            ])

                        if let callout {
                            PlatonChartCallout(
                                title: calloutTitle(callout),
                                detail: calloutDetail(callout),
                                rows: [
                                    PlatonChartCalloutRow(
                                        color: PlatonColor.accent,
                                        label: "Trend weight",
                                        value: "\(callout.trend.cleanNumber) \(weightUnit)"
                                    ),
                                    PlatonChartCalloutRow(
                                        color: PlatonColor.muted,
                                        label: "Scale weight",
                                        value: "\(callout.weight.cleanNumber) \(weightUnit)"
                                    )
                                ]
                            )
                        }
                    }
                    // Patch 536: scrub tip above the
                    // chart (arrow down into it), only
                    // with at least two points to read;
                    // the first scrub retires it.
                    .platonTipAnchor(
                        chartScrubTip,
                        isActive: chartPoints.count >= 2,
                        arrowEdge: .bottom
                    ) {
                        chartScrubTip.invalidate(reason: .actionPerformed)
                    }
                    .onChange(of: selectedDate) { _, newDate in
                        if newDate != nil {
                            chartScrubTip.invalidate(reason: .actionPerformed)
                        }
                    }

                    // Patch 316: legend centred BELOW the
                    // chart (was above, under the removed
                    // trend header), matching the marks:
                    // blue line = Trend, grey line = scale.
                    HStack(spacing: 18) {
                        legendItem(color: PlatonColor.accent, label: "Trend", thickness: 3)
                        legendItem(
                            color: PlatonColor.muted,
                            label: isBucketed ? "Weekly weigh-ins" : "Scale weight",
                            thickness: 2
                        )
                        // Patch 542: annotation legend entries
                        // appear only when their marks do.
                        if !dexaMarks.isEmpty {
                            legendItem(color: PlatonColor.amber, label: "DEXA", thickness: 3)
                        }
                        if !tickMarks.isEmpty {
                            legendItem(color: PlatonColor.volt, label: "Calorie change", thickness: 3)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, PlatonLayout.space10)

                    // Patch 735: one plain takeaway sentence.
                    // Trend wording only; drag hint included.
                    Text(weightTakeaway(points: chartPoints))
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, PlatonLayout.space8)

                    // Range pills stay below the chart, the
                    // one placement every chart now shares.
                    // Patch 306: the pill covers the full
                    // chart width on the card too (303.1 was
                    // full-view only), 14d/30d/6mo/All spread
                    // evenly instead of bunching on the left.
                    PlatonSegmentControl(
                        options: ["14d", "30d", "6mo", "All"],
                        selection: $range,
                        fillsWidth: true
                        )
                    .padding(.top, PlatonLayout.cardPadV)
                    // Patch 206 (W4-21): a selection from another
                    // range must not snap the callout to an edge.
                    .onChange(of: range) { _, _ in selectedDate = nil }
                }
            }
        }
    }

    /// Patch 735: plain takeaway from the trend endpoints.
    private func weightTakeaway(points: [ChartPoint]) -> String {
        guard let first = points.first, let last = points.last else {
            return "Drag to see any day."
        }
        guard points.count > 1 else {
            return "One weigh-in in this range — log another to see the trend."
        }
        let change = last.trend - first.trend
        if abs(change) < 0.05 {
            return "Trend is level in this range · drag to see any day."
        }
        let direction = change < 0 ? "Down" : "Up"
        return "\(direction) \(abs(change).cleanNumber) \(weightUnit) in this range · drag to see any day."
    }

    private func legendItem(color: Color, label: String, thickness: CGFloat) -> some View {
        HStack(spacing: PlatonLayout.space6) {
            Capsule()
                .fill(color)
                .frame(width: 18, height: thickness)
            Text(label)
                .platonFont(PlatonType.footnote, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
        }
    }

    private func calloutTitle(_ point: ChartPoint) -> String {
        if let weekStart = point.weekStart {
            return "Week of \(weekStart.formatted(.dateTime.month(.abbreviated).day()))"
        }
        return point.date.formatted(date: .abbreviated, time: .omitted)
    }

    private func calloutDetail(_ point: ChartPoint) -> String? {
        guard let loggedDays = point.loggedDays else { return nil }
        return "Weekly bucket · \(loggedDays) weigh-in day\(loggedDays == 1 ? "" : "s")"
    }
}

// MARK: - Weight destination sections

/// One mini-card: title, signed 1-decimal value, subline.
/// Used for Overall Change and Weekly Trend. Patch 303.2:
/// back to the old simple style at Michael's call — the
/// little line graph is gone, it showed nothing and only
/// made the boxes bigger, so the cards shrink to just
/// the numbers.
struct AnalysisMiniCard: View {
    var title: String
    var valueText: String
    var subline: String

    var body: some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                // Patch 295: one line each — tiles wrapped at
                // the 293 scale and heights mismatched.
                Text(title)
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
                Text(valueText)
                    .platonFont(PlatonType.title2, weight: .bold)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                // Patch 735: essential subline at sub semibold.
                Text(subline)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct WeightAnalysisHeaderView: View {
    var range: String

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space2) {
            Text("YOUR PROGRESS")
                .platonEyebrow()
            Text(analysisRangeTitle(range))
                .platonFont(PlatonType.title, weight: .bold)
                .tracking(PlatonType.trackingPageTitle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WeightMiniCardsView: View {
    var overallChange: Double?
    var weeklyDelta: Double?
    var rangeTitle: String
    var isMetric: Bool = false

    private func directionWord(_ value: Double?) -> String {
        guard let value, abs(value) >= 0.05 else { return "Level" }
        return value < 0 ? "Down" : "Up"
    }

    var body: some View {
        HStack(spacing: PlatonLayout.gap) {
            AnalysisMiniCard(
                title: "Overall change",
                valueText: signedWeightText(overallChange, isMetric: isMetric),
                // Patch 735: direction in words, not sign only.
                subline: "\(directionWord(overallChange)) · \(rangeTitle.lowercased())"
            )
            AnalysisMiniCard(
                // Patch 316: "Weekly Change / On Average" —
                // the overall change averaged per week
                // (`weightWeeklyChange`), as in the reference
                // layout; the old "Weekly Trend" whole-range
                // median delta read as a second, conflicting
                // overall number.
                title: "Weekly change",
                valueText: signedWeightText(weeklyDelta, isMetric: isMetric),
                subline: "\(directionWord(weeklyDelta)) · on average"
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
/// Patch 682: a week is current (partial) from its start
/// day through its sixth day; the seventh day starts the
/// next week. Pure, so the so-far label is testable.
func weightWeekIsCurrent(weekStart: Date, today: Date) -> Bool {
    let calendar = Calendar.current
    let start = calendar.startOfDay(for: weekStart)
    let day = calendar.startOfDay(for: today)
    guard let end = calendar.date(byAdding: .day, value: 7, to: start)
    else { return false }
    return start <= day && day < end
}

struct WeightChangeTableView: View {
    /// Patch 560: wrap at accessibility sizes (see
    /// `AnalysisSectionDisclosure`).
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var medians: [WeeklyMedian]
    /// Patch 303: newest first, capped at eight rows so the
    /// list never grows into a wall; Show all expands it.
    @State private var showAllWeeks = false
    /// Patch 206 (F157): preference unit for median + change.
    @Query private var profiles: [Profile]
    private var isMetric: Bool { profiles.first?.unitsWeight == .kilograms }
    private var weightUnit: String { isMetric ? "kg" : "lbs" }

    // Patch 261: static formatters (were rebuilt per row).
    private static let rangeLabelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }()
    private static let yearLabelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    private var rowData: [(weekStart: Date, label: String, medianLbs: Double, changeVsPrior: Double?, loggedDays: Int, isCurrentWeek: Bool)] {
        medians.enumerated().map { index, week in
            let end = Calendar.current.date(byAdding: .day, value: 6, to: week.weekStart) ?? week.weekStart
            // Patch 206 (W4-21): the year is shown, so multi-year
            // history is unambiguous.
            let sameYear = Calendar.current.component(.year, from: week.weekStart)
                == Calendar.current.component(.year, from: end)
            let label = sameYear
                ? "\(Self.rangeLabelFormatter.string(from: week.weekStart)) - \(Self.yearLabelFormatter.string(from: end))"
                : "\(Self.yearLabelFormatter.string(from: week.weekStart)) - \(Self.yearLabelFormatter.string(from: end))"
            // Patch 682: the current week is partial until
            // it ends — a Monday-only median must not read
            // as a finished week beside full weeks.
            let isCurrentWeek = weightWeekIsCurrent(
                weekStart: week.weekStart, today: Date())
            if index == 0 { return (week.weekStart, label, week.medianLbs, week.changeVsPrior, week.loggedDays, isCurrentWeek) }
            let previous = medians[index - 1]
            guard areAdjacentWeeks(previous.weekStart, week.weekStart) else {
                return (week.weekStart, label, week.medianLbs, nil, week.loggedDays, isCurrentWeek)
            }
            return (week.weekStart, label, week.medianLbs, week.changeVsPrior, week.loggedDays, isCurrentWeek)
        }
    }

    var body: some View {
        // Patch 303: visual weekly list — title + count chip,
        // newest week first and highlighted, each week an inset
        // row with the trend value and a direction pill for the
        // change (was a plain text table, oldest first).
        let rows = Array(rowData.reversed())
        let visibleRows = showAllWeeks ? rows : Array(rows.prefix(8))
        let latestWeekStart = rows.first?.weekStart
        return PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: PlatonLayout.space10) {
                HStack(alignment: .top, spacing: PlatonLayout.gap) {
                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                        Text("Weekly trends")
                            .platonFont(PlatonType.title3, weight: .bold)
                            .lineLimit(1)
                        Text("Your trend, week by week")
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !rows.isEmpty {
                        PlatonChip(
                            text: "\(rows.count) week\(rows.count == 1 ? "" : "s")",
                            kind: .plain
                        )
                    }
                }
                HStack(spacing: PlatonLayout.space10) {
                    Text("Week")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Trend")
                        .frame(width: 76, alignment: .leading)
                    Text("Change")
                        .frame(width: 76, alignment: .trailing)
                }
                .platonFont(PlatonType.caption, weight: .bold)
                .foregroundStyle(PlatonColor.muted)
                .padding(.horizontal, PlatonLayout.space10)
                if rows.isEmpty {
                    PlatonEmptyState(message: "No weekly trends yet.", compact: true, showsIcon: false)
                } else {
                    ForEach(visibleRows, id: \.weekStart) { row in
                        weeklyRow(row, isLatest: row.weekStart == latestWeekStart)
                    }
                    if rows.count > 8 {
                        Button {
                            // Patch 569 (#12): shared disclosure.
                            PlatonDisclosure.toggle { showAllWeeks.toggle() }
                        } label: {
                            HStack(spacing: PlatonLayout.space5) {
                                Text(showAllWeeks ? "Show fewer weeks" : "Show all \(rows.count) weeks")
                                Image(systemName: "chevron.down")
                                    .platonDisclosureChevron(expanded: showAllWeeks)
                                    .platonFont(PlatonType.caption, weight: .bold)
                            }
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.accent)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                    }
                }
            }
        }
    }

    private func weeklyRow(
        _ row: (weekStart: Date, label: String, medianLbs: Double, changeVsPrior: Double?, loggedDays: Int, isCurrentWeek: Bool),
        isLatest: Bool
    ) -> some View {
        HStack(spacing: PlatonLayout.space10) {
            VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                Text(row.label)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.75)
                if isLatest {
                    Text(row.isCurrentWeek
                        ? "This week so far · \(row.loggedDays) day\(row.loggedDays == 1 ? "" : "s") logged"
                        : "Latest week")
                        .platonFont(PlatonType.caption, weight: .bold)
                        .foregroundStyle(PlatonColor.accent)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(row.medianLbs.isFinite ? String(format: "%.1f", displayWeight(row.medianLbs, isMetric: isMetric)) : "—") \(weightUnit)")
                .platonFont(PlatonType.body, weight: .bold)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 76, alignment: .leading)
            changePill(row.changeVsPrior)
                .frame(width: 76, alignment: .trailing)
        }
        .padding(.vertical, PlatonLayout.space9)
        .padding(.horizontal, PlatonLayout.space10)
        .background(isLatest ? PlatonColor.accent.opacity(0.10) : PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    @ViewBuilder
    private func changePill(_ change: Double?) -> some View {
        if let change {
            let color = change == 0 ? PlatonColor.muted : change > 0 ? PlatonColor.amber : PlatonColor.volt
            HStack(spacing: PlatonLayout.space3) {
                Image(systemName: change == 0 ? "minus" : change > 0 ? "arrow.up.right" : "arrow.down.right")
                    .platonFont(PlatonType.caption, weight: .bold)
                // Patch 735: arrow plus word, colour is only
                // reinforcement.
                Text("\(change == 0 ? "level" : change > 0 ? "up" : "down") \(abs(displayWeight(change, isMetric: isMetric)).cleanNumber)")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(color)
            .padding(.horizontal, PlatonLayout.space8)
            .padding(.vertical, PlatonLayout.space4)
            .background(color.opacity(0.14))
            .clipShape(Capsule())
        } else {
            Text("--")
                .platonFont(PlatonType.footnote, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
                .padding(.horizontal, PlatonLayout.space8)
                .padding(.vertical, PlatonLayout.space4)
                .background(PlatonColor.surfaceSecondary)
                .clipShape(Capsule())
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
        // Patch 206 (W4-20): degenerate values are labelled as
        // absence, never printed as measured facts; the score
        // rounds the same value the band uses.
        let recency = result.recencyDays < 0 ? "no weigh-ins yet"
            : result.recencyDays == 0 ? "weighed in today"
            : result.recencyDays == 1 ? "last weighed in 1 day ago"
            : "last weighed in \(result.recencyDays) day\(result.recencyDays == 1 ? "" : "s") ago"
        let gapText = result.longestGapDays < 0
            ? "not enough weigh-ins to measure a gap"
            : "longest gap \(result.longestGapDays) day\(result.longestGapDays == 1 ? "" : "s")"
        return PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: PlatonLayout.space10) {
                    Text("WEIGHT CONFIDENCE")
                        .platonEyebrow()
                    Spacer()
                    Text(result.band.rawValue.uppercased())
                        .platonFont(PlatonType.sub, weight: .bold)
                        .foregroundStyle(bandColor)
                }
                HStack(spacing: PlatonLayout.space5) {
                    ForEach(0..<7, id: \.self) { index in
                        Capsule()
                            .fill(index < result.segments ? bandColor : PlatonColor.surface3)
                            .frame(height: 9)
                    }
                }
                .padding(.top, PlatonLayout.space13)
                Text("Score \(Int(result.score.rounded()))/100 · \(loggedDays) of the last 30 days logged · \(gapText) · \(recency)")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .lineSpacing(14 * 0.55)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space15)
            }
        }
    }
}

/// The weekly check-in summary card, moved verbatim from the
/// expanded card: the `.pg-wc-card` 3-column row summarizing the
/// latest record and the next scheduled day.
///
/// Patch 329: the card is no longer a dead end — the whole card
/// is a button (chevron on the right) opening the latest
/// check-in (329.1: latest only, not the full history), and
/// the verdict wraps in full instead of truncating to
/// "Decrease calori…".
struct CheckInSummaryCardView: View {
    var checkIns: [CheckInRecord]
    var profile: Profile?
    var onOpen: () -> Void = {}

    var body: some View {
        let latest = checkIns.first
        // Patch 206 (F145): a stored weekday outside 1...7
        // (corrupt import) must never trap this page.
        let weekdayName = profile.flatMap { profile -> String? in
            (1...7).contains(profile.checkInWeekday)
                ? Calendar.current.weekdaySymbols[profile.checkInWeekday - 1]
                : nil
        } ?? "—"
        return Button(action: onOpen) {
            PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: 2, horizontalPadding: 16) {
                HStack(spacing: PlatonLayout.gapRow) {
                    VStack(alignment: .leading, spacing: PlatonLayout.space3) {
                        Text("Last check-in")
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                        Text(latest.map { $0.weekStartDate.formatted(date: .abbreviated, time: .omitted) } ?? "None yet")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: PlatonLayout.space3) {
                        Text("Check-in day")
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                        Text(weekdayName)
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: PlatonLayout.space3) {
                        Text("Verdict")
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                        // Patch 329: full verdict, wraps — never
                        // truncated.
                        Text(latest?.verdict ?? "—")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.faint)
                }
                .padding(.vertical, PlatonLayout.space11)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("Latest check-in")
        .accessibilityHint("Opens your latest check-in with its full verdict")
    }
}

/// Patch 329: the page the Weight page's summary card opens.
/// Patch 329.1: only the latest check-in is displayed (not
/// every recorded check-in), verdict in full (never
/// truncated). Tapping the row expands the frozen evidence
/// snapshot behind that verdict. Editing and deleting stay
/// on the Progress tab's Check-ins section; this page is the
/// read-out the summary card was missing.
struct WeeklyCheckInHistoryView: View {
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @State private var expandedIDs: Set<PersistentIdentifier> = []

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Patch 329.1: latest check-in only. The query is
            // reverse-sorted by week start, so `first` is the
            // most recent record.
            if let latest = checkIns.first {
                AnyView(historyRow(latest))
            } else {
                // Patch 535: proper empty state.
                PlatonEmptyState(
                    icon: "checkmark.circle",
                    title: "No check-ins yet",
                    message: "Weekly check-ins start from the Dashboard row when one is due."
                )
            }
        }
        .platonPushedPage()
    }

    private func historyRow(_ record: CheckInRecord) -> some View {
        let expanded = expandedIDs.contains(record.persistentModelID)
        let hasEvidence = record.evidenceSnapshot?.isEmpty == false
        return PlatonCard(density: .flat, flatFill: PlatonColor.surface, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    guard hasEvidence else { return }
                    // Patch 569 (#12): shared disclosure.
                    PlatonDisclosure.toggle {
                        if expanded {
                            expandedIDs.remove(record.persistentModelID)
                        } else {
                            expandedIDs.insert(record.persistentModelID)
                        }
                    }
                } label: {
                    HStack(alignment: .top, spacing: PlatonLayout.gap) {
                        VStack(alignment: .leading, spacing: PlatonLayout.space3) {
                            Text(record.weekStartDate.formatted(.dateTime.month(.wide).day().year()))
                                .platonFont(PlatonType.body, weight: .bold)
                                .foregroundStyle(PlatonColor.text)
                                .lineLimit(1)
                            // Full verdict, wraps — the whole
                            // point of this page.
                            Text(record.verdict)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            if let change = record.appliedCalorieChange, change != 0 {
                                let applied = record.verdict.contains("Accepted — target updated")
                                Label(applied ? "Applied to target" : "Suggested, not applied",
                                      systemImage: applied ? "checkmark.circle.fill" : "lightbulb")
                                    .platonFont(PlatonType.footnote, weight: .semibold)
                                    .foregroundStyle(applied ? PlatonColor.volt : PlatonColor.muted)
                                    .padding(.top, PlatonLayout.space2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if hasEvidence {
                            Image(systemName: "chevron.down")
                                .platonDisclosureChevron(expanded: expanded) // Patch 569 (#12)
                                .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                                .foregroundStyle(PlatonColor.faint)
                                .padding(.top, PlatonLayout.space4)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Check-in, \(record.weekStartDate.formatted(date: .abbreviated, time: .omitted)), \(record.verdict)")
                .accessibilityHint(hasEvidence ? (expanded ? "Tap to collapse" : "Tap for the evidence behind this verdict") : "")
                if expanded, let snapshot = record.evidenceSnapshot {
                    Divider()
                        .padding(.vertical, PlatonLayout.gap)
                    Text(snapshot)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Weight destination page (F35 + F36)

/// Order: header, mini-cards, chart, confidence, table,
/// check-in summary (spec §2). The page's own range state
/// defaults to 14d, independent of the card's range.
struct WeightAnalysisView: View {
    /// Patch 329: tapping the check-in summary card pushes
    /// the latest check-in page (ProgressView owns the path).
    var onOpenCheckInHistory: () -> Void = {}
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]
    @Query private var profiles: [Profile]
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @Query private var cycleStates: [CycleState]

    @State private var range: String = "14d"

    private var profile: Profile? { profiles.first }

    /// Patch 316: Overall/Weekly from the ONE shared
    /// computation (`weightOverallChange` /
    /// `weightWeeklyChange`) — the same numbers the Progress
    /// card pill and boxes show. Replaces the Patch 190
    /// ranged-only trend and weekly-median series, which
    /// disagreed with the card (+0.2 / −0.3 / +1.6 for one
    /// 14-day window). Patch 513: computed once per pass in
    /// `body`; weekly derives from the same overall value.

    private var showPeriodMarkers: Bool {
        profile?.cycleTrackingEnabled == true && profile?.sex == .female
    }

    private var periodStarts: [Date] {
        cycleStates.first?.periodStarts ?? []
    }

    private var datedMedians: [WeeklyMedian] {
        guard let profile else { return [] }
        return Platon.datedWeeklyMedians(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            weekStart: profile.weekStart
        )
    }

    private var tableMedians: [WeeklyMedian] {
        guard range != "All" else { return datedMedians }
        let days = range == "14d" ? 14 : range == "30d" ? 30 : 183
        guard let start = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Date().dayStart),
              let earliestWeek = Calendar.current.date(byAdding: .day, value: -6, to: start) else {
            return datedMedians
        }
        return datedMedians.filter { $0.weekStart.dayStart >= earliestWeek.dayStart }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if weighIns.isEmpty {
                PlatonEmptyState(message: "No weigh-ins yet.", compact: true, showsIcon: false)
            } else {
                AnyView(WeightAnalysisHeaderView(range: range))
                // Patch 513: overall once per pass.
                let overall = weightOverallChange(weighIns: weighIns, range: range)
                AnyView(WeightMiniCardsView(
                    overallChange: overall,
                    weeklyDelta: weightWeeklyChange(
                        overall: overall, weighIns: weighIns, range: range),
                    rangeTitle: analysisRangeTitle(range),
                    isMetric: profile?.unitsWeight == .kilograms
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
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    )
                }
                AnyView(WeightConfidenceCardView(weighIns: weighIns))
                // Patch 206 (W4-21): the table honours the selected
                // range (weeks overlapping it; each row's change
                // still compares with the true prior week).
                AnyView(WeightChangeTableView(medians: tableMedians))
                AnyView(CheckInSummaryCardView(checkIns: checkIns, profile: profile, onOpen: onOpenCheckInHistory))
            }
        }
        .platonPushedPage()
    }
}

// MARK: - Weekly macro chart (shared by the card and the destination)

/// The Weekly Intake chart, shared by the card and the
/// destination. Patch 262: Swift Charts BarMarks + target-band
/// RectangleMark (was hand-drawn), scrub callout, animated
/// metric/week changes, shared chart style. Weeknav is the
/// 0/1 This/Last Week selector; band from `progressTargetBand`.
struct WeeklyMacroChartView: View {
    var foodEntries: [FoodEntry]
    /// Patch 261: shared per-day sums from the nutrition
    /// analysis page (nil on the Progress card, which then
    /// builds them once in body instead of 7 full scans).
    var dailySums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)]? = nil
    var weekStartDay: WeekStart
    @Binding var weekOffset: Int
    @Binding var metric: MacroChartMetric
    var profile: Profile?
    var calculationWeight: Double?
    var cardioCaloriesByDay: [Date: Double]

    /// Patch 262: scrub selection (snaps to the nearest day).
    @State private var selectedDate: Date?

    var body: some View {
        // Patch 93.4: the displayed week follows `weekOffset`
        // (0 = this week, 1 = last week), so the weeknav
        // chevrons below actually navigate.
        let baseWeekStart = Calendar.current.startOfWeek(for: Date(), weekStart: weekStartDay)
        let weekStart = Calendar.current.date(byAdding: .day, value: -weekOffset * 7, to: baseWeekStart) ?? baseWeekStart
        let days = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: weekStart) }
        // Patch 261: values from per-day sums (shared when the
        // caller passes them), not 7 filter+reduce scans of the
        // whole food history. Snapshot once per pass.
        let sums = dailySums ?? analysisDailySums(entries: foodEntries)
        let todayStart = Date().dayStart
        let values: [Double] = days.map { day in
            // Patch 206 (F156): future days of the current week
            // never show future-dated entries as already eaten.
            guard day.dayStart <= todayStart, let sum = sums[day.dayStart] else { return 0 }
            switch metric {
            case .calories: return sum.calories
            case .protein: return sum.protein
            case .carbs: return sum.carbs
            case .fat: return sum.fat
            }
        }
        let band = progressTargetBand(for: metric, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay)
        // Y-axis max: with a band, from the band high (×1.2
        // rounded to 100 for calories, ×1.25 rounded to 10
        // otherwise); without one, from the values (×1.2, same
        // rounding). Over-target bars may exceed the band but
        // the domain also covers the tallest bar.
        let maxValue: Double = {
            let ceiling: Double
            if let band {
                if metric == .calories { ceiling = max(1, (band.high * 1.2 / 100).rounded(.up) * 100) }
                else { ceiling = max(1, (band.high * 1.25 / 10).rounded(.up) * 10) }
            } else {
                let raw = max(10, (values.max() ?? 0) * 1.2)
                if metric == .calories { ceiling = (raw / 100).rounded(.up) * 100 }
                else { ceiling = (raw / 10).rounded(.up) * 10 }
            }
            return max(ceiling, (values.max() ?? 0) * 1.05, 1)
        }()
        let ticks: [Double] = [0, 0.25, 0.5, 0.75, 1].map { (maxValue * $0).rounded() }
        // Patch 262 scrub: nearest displayed day to the touch.
        let selectedIndex: Int? = selectedDate.flatMap { date in
            days.indices.min(by: {
                abs(days[$0].timeIntervalSince(date)) < abs(days[$1].timeIntervalSince(date))
            })
        }
        let unit = metric == .calories ? "Cal" : "g"
        return PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                if foodEntries.isEmpty {
                    PlatonEmptyState(message: "No logged foods yet.", compact: true, showsIcon: false)
                } else {
                    // Patch 735: title says metric + unit +
                    // range; hero is the average over logged
                    // days in the week shown (future/unlogged
                    // days never averaged in as zeros).
                    HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.gap) {
                        Text("\(metric.label) · \(unit) · \(weekOffset == 0 ? "this week" : "last week")")
                            .platonFont(PlatonType.body, weight: .bold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        let loggedValues = days.indices.compactMap { index -> Double? in
                            guard days[index].dayStart <= todayStart,
                                  sums[days[index].dayStart] != nil else { return nil }
                            return values[index]
                        }
                        if !loggedValues.isEmpty {
                            Text("\(analysisGroupedInteger(loggedValues.reduce(0, +) / Double(loggedValues.count))) \(unit) avg")
                                .platonFont(PlatonType.body, weight: .bold)
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.accent)
                                .lineLimit(1)
                        }
                    }
                    // Weeknav: left chevron to the older week,
                    // right chevron back toward this week
                    // (Patch 93.4; 44pt hit targets, Patch 158).
                    HStack(spacing: PlatonLayout.space11) {
                        Button { stepWeek(by: -1) } label: {
                            Image(systemName: "chevron.left")
                                .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                                .frame(minWidth: 44, minHeight: 44)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel("Previous week")
                        Text(weekOffset == 0 ? "This week" : "Last week")
                            .platonFont(PlatonType.body, weight: .semibold)
                        Button { stepWeek(by: 1) } label: {
                            Image(systemName: "chevron.right")
                                .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                                .frame(minWidth: 44, minHeight: 44)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel("Next week")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, PlatonLayout.space4)

                    // Patch 262: Swift Charts bars (was
                    // hand-drawn GeometryReader) — target band
                    // as a RectangleMark with dashed edges,
                    // under-target pale, over-target amber cap
                    // segment above the band top, scrub +
                    // callout, animated metric/week changes.
                    ZStack(alignment: (selectedIndex ?? 0) < 4 ? .topTrailing : .topLeading) {
                        Chart {
                            if let band {
                                RectangleMark(
                                    yStart: .value("Target low", band.low),
                                    yEnd: .value("Target high", band.high)
                                )
                                .foregroundStyle(PlatonColor.linkSoft)
                                RuleMark(y: .value("Target low", band.low))
                                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                                    .foregroundStyle(PlatonColor.accent.opacity(0.55))
                                RuleMark(y: .value("Target high", band.high))
                                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                                    .foregroundStyle(PlatonColor.accent.opacity(0.55))
                            }
                            ForEach(days.indices, id: \.self) { index in
                                let value = values[index]
                                let underTarget = band != nil && value < band!.low
                                let overTarget = band != nil && value > band!.high
                                BarMark(
                                    x: .value("Day", days[index], unit: .day),
                                    y: .value(metric.label, overTarget ? band!.high : value),
                                    width: .ratio(0.55)
                                )
                                .cornerRadius(overTarget ? 0 : 6)
                                .foregroundStyle(
                                    underTarget ? PlatonColor.linkSoft2 : PlatonColor.accent
                                )
                                .opacity(selectedIndex == nil || selectedIndex == index ? 1 : 0.45)
                                if overTarget, let band {
                                    BarMark(
                                        x: .value("Day", days[index], unit: .day),
                                        yStart: .value("Target high", band.high),
                                        yEnd: .value(metric.label, value),
                                        width: .ratio(0.55)
                                    )
                                    .cornerRadius(6)
                                    .foregroundStyle(PlatonColor.amber)
                                    .opacity(selectedIndex == nil || selectedIndex == index ? 1 : 0.45)
                                }
                            }
                            if let selectedIndex {
                                RuleMark(x: .value("Selected day", days[selectedIndex]))
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [6, 4]))
                            }
                        }
                        .frame(height: 168)
                        .chartYScale(domain: 0...maxValue)
                        .chartYAxis {
                            AxisMarks(position: .leading, values: ticks) { value in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: PlatonChartStyle.gridLineWidth))
                                    .foregroundStyle(PlatonColor.line)
                                AxisValueLabel {
                                    if let number = value.as(Double.self) {
                                        Text(analysisGroupedInteger(number))
                                            .platonFont(PlatonType.footnote, weight: .medium)
                                            .foregroundStyle(PlatonColor.muted)
                                    }
                                }
                            }
                        }
                        .platonChartWeekdayAxis()
                        // Patch 532: shared Stocks-style scrub
                        // (release snaps back, tick per day).
                        .platonChartScrub(
                            selection: $selectedDate,
                            tick: selectedIndex.map { days[$0] }
                        )
                        .animation(PlatonChartStyle.animation, value: metric)
                        .animation(PlatonChartStyle.animation, value: weekOffset)
                        .platonChartAccessibility(
                            title: "\(metric.label) by day",
                            summary: band.map { "Target \($0.low.macroWholeNumber) to \($0.high.macroWholeNumber) \(unit) a day." } ?? "Daily \(metric.label.lowercased()) for the week shown.",
                            yAxisTitle: "\(metric.label) (\(unit))",
                            series: [PlatonChartDescriptor.Series(
                                name: metric.label,
                                points: zip(days, values).map { day, value in
                                    (label: day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()),
                                     value: value)
                                })])

                        if let selectedIndex {
                            PlatonChartCallout(
                                title: days[selectedIndex].formatted(.dateTime.weekday(.wide).month(.abbreviated).day()),
                                detail: calloutDetail(
                                    day: days[selectedIndex],
                                    value: values[selectedIndex],
                                    band: band,
                                    unit: unit,
                                    todayStart: todayStart
                                ),
                                rows: [
                                    PlatonChartCalloutRow(
                                        color: PlatonColor.accent,
                                        label: metric.label,
                                        value: days[selectedIndex].dayStart > todayStart
                                            ? "—"
                                            : "\(values[selectedIndex].macroWholeNumber) \(unit)"
                                    )
                                ]
                            )
                        }
                    }
                    .padding(.top, PlatonLayout.space8)

                    // Legend: Target Met / Under Target /
                    // Target Range (colors need naming here,
                    // unlike the weight chart).
                    HStack(spacing: PlatonLayout.space12) {
                        HStack(spacing: PlatonLayout.space6) {
                            Circle()
                                .fill(PlatonColor.accent)
                                .frame(width: 9, height: 9)
                            Text("Target met")
                        }
                        HStack(spacing: PlatonLayout.space6) {
                            Circle()
                                .fill(PlatonColor.linkSoft2)
                                .frame(width: 9, height: 9)
                            Text("Under target")
                        }
                        HStack(spacing: PlatonLayout.space6) {
                            RoundedRectangle(cornerRadius: PlatonLayout.radius3, style: .continuous)
                                .stroke(PlatonColor.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                .frame(width: 11, height: 11)
                            Text("Target range")
                        }
                    }
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, PlatonLayout.space9)
                    // Patch 735: target labelled in words under
                    // the chart, never a bare dashed band.
                    Text(band.map { "Target \(analysisGroupedInteger($0.low))–\(analysisGroupedInteger($0.high)) \(unit) a day · drag to see any day." } ?? "Drag to see any day.")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, PlatonLayout.space8)
                    // Patch 306: full-width pill, evenly spread
                    // (was bunched on the left like the weight
                    // card's range pill).
                    PlatonSegmentControl(
                        options: MacroChartMetric.allCases,
                        selection: $metric,
                        fillsWidth: true
                        ) { $0.label }
                    .padding(.top, PlatonLayout.space13)
                    .onChange(of: metric) { _, _ in selectedDate = nil }
                    .onChange(of: weekOffset) { _, _ in selectedDate = nil }
                }
            }
        }
        // Patch 569 (Apple handling #6): the This/Last week
        // card pages by swipe, not chevrons only — the whole
        // card tracks on the shared gesture, resisting past
        // either end of the two-week range. A scrub starting
        // on the chart still belongs to the chart and a
        // segment slide to the segment (both stand the pager
        // down); the bars already animate the week change.
        .platonDaySwipe(
            canMove: { direction in
                direction < 0 ? weekOffset < 1 : weekOffset > 0
            },
            onMove: { stepWeek(by: $0) }
        )
    }

    /// Patch 569 (#6): one week step for chevron and swipe
    /// alike; direction -1 is the older week (offset 1),
    /// +1 back toward this week (offset 0). One tick when
    /// the week actually changes.
    private func stepWeek(by direction: Int) {
        let next = min(1, max(0, weekOffset - direction))
        guard next != weekOffset else { return }
        PlatonHaptics.selection()
        weekOffset = next
    }

    private func calloutDetail(
        day: Date,
        value: Double,
        band: (low: Double, high: Double)?,
        unit: String,
        todayStart: Date
    ) -> String? {
        if day.dayStart > todayStart { return "Not yet" }
        guard let band else { return nil }
        let range = "Target \(band.low.macroWholeNumber)–\(band.high.macroWholeNumber) \(unit)"
        if value < band.low { return "Under target · \(range)" }
        if value > band.high { return "Over target · \(range)" }
        return "Target met · \(range)"
    }
}

// MARK: - Nutrition destination sections

/// One stat tile. Plain stats, no popovers (spec §3). Value
/// plus an optional subline and/or delta line. Patch 330: the
/// Nutrition tiles pass no subline — value + vs-last-week only.
struct AnalysisStatTile: View {
    var title: String
    var valueText: String
    var subline: String? = nil
    var deltaText: String? = nil

    var body: some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                // Patch 295: one line each (see AnalysisMiniCard).
                Text(title)
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
                Text(valueText)
                    .platonFont(PlatonType.title2, weight: .bold)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let subline {
                    Text(subline)
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                if let deltaText {
                    Text(deltaText)
                        .platonFont(PlatonType.footnote, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The four Weekly Average / Macro Consumption tiles: daily
/// average for Calories / Protein / Carbs / Fat, and how much
/// more or less than last week. Patch 330: value + that one
/// concrete line only — the target-range wording is gone
/// (Michael: "too much wording"); targets still show on the
/// chart above and the Month View calendar below.
struct NutritionAverageTilesView: View {
    var foodEntries: [FoodEntry]
    /// Patch 261: shared per-day sums (see WeeklyMacroChartView).
    var dailySums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)]? = nil
    var profile: Profile?

    private var weekStartDay: WeekStart { profile?.weekStart ?? .monday }

    private var thisWeekStart: Date {
        Calendar.current.startOfWeek(for: Date(), weekStart: weekStartDay)
    }

    private func tile(
        title: String,
        thisValue: Double,
        lastValue: Double,
        unit: String,
        thisLoggedDays: Int,
        lastLoggedDays: Int
    ) -> AnalysisStatTile {
        // Patch 331: both weeks average over LOGGED days.
        // Elapsed-vs-7 compared unlike denominators and
        // inflated the delta whenever last week had unlogged
        // days (or today had nothing logged yet).
        let average = thisLoggedDays > 0 ? thisValue / Double(thisLoggedDays) : 0
        let lastAverage = lastLoggedDays > 0 ? lastValue / Double(lastLoggedDays) : 0
        let deltaText: String
        if lastLoggedDays == 0 {
            deltaText = "No last week to compare"
        } else {
            let delta = (average - lastAverage).rounded()
            if delta > 0 {
                deltaText = "\(delta.macroWholeNumber) \(unit) more than last week"
            } else if delta < 0 {
                deltaText = "\(abs(delta).macroWholeNumber) \(unit) less than last week"
            } else {
                deltaText = "Same as last week"
            }
        }
        return AnalysisStatTile(
            title: title,
            valueText: "\(average.macroWholeNumber) \(unit)",
            deltaText: deltaText
        )
    }

    var body: some View {
        // Patch 261: sums/week totals/elapsed once per pass
        // (was: sums rebuilt for thisWeek, lastWeek, and again
        // inside every tile via lastWeek.loggedDays). Patch 330
        // also drops the per-tile target-band chain entirely.
        let sums = dailySums ?? analysisDailySums(entries: foodEntries)
        let weekStart = thisWeekStart
        let thisWeek = analysisWeekSum(sums: sums, weekStart: weekStart)
        let lastWeekStart = Calendar.current.date(byAdding: .day, value: -7, to: weekStart) ?? weekStart
        let lastWeek = analysisWeekSum(sums: sums, weekStart: lastWeekStart)
        VStack(spacing: PlatonLayout.gap) {
            HStack(spacing: PlatonLayout.gap) {
                tile(title: "Calories", thisValue: thisWeek.calories, lastValue: lastWeek.calories, unit: "Cal", thisLoggedDays: thisWeek.loggedDays, lastLoggedDays: lastWeek.loggedDays)
                tile(title: "Protein", thisValue: thisWeek.protein, lastValue: lastWeek.protein, unit: "g", thisLoggedDays: thisWeek.loggedDays, lastLoggedDays: lastWeek.loggedDays)
            }
            HStack(spacing: PlatonLayout.gap) {
                tile(title: "Carbs", thisValue: thisWeek.carbs, lastValue: lastWeek.carbs, unit: "g", thisLoggedDays: thisWeek.loggedDays, lastLoggedDays: lastWeek.loggedDays)
                tile(title: "Fat", thisValue: thisWeek.fat, lastValue: lastWeek.fat, unit: "g", thisLoggedDays: thisWeek.loggedDays, lastLoggedDays: lastWeek.loggedDays)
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
    /// Patch 261: shared per-day sums (see WeeklyMacroChartView).
    var dailySums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)]? = nil
    var profile: Profile?
    var calculationWeight: Double?
    var cardioCaloriesByDay: [Date: Double]

    @State private var monthOffset: Int = 0
    @State private var selectedDay: Date = Date()

    private var weekStartDay: WeekStart { profile?.weekStart ?? .monday }
    private var calendar: Calendar { Calendar.current }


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

    // Patch 261: static formatter (was rebuilt per render).
    private static let monthTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter
    }()

    private var monthTitle: String {
        Self.monthTitleFormatter.string(from: displayedMonthStart)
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

    private func state(
        for day: Date,
        sums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)],
        calorieBand: (low: Double, high: Double)?,
        proteinLow: Double?
    ) -> AdherenceDayState {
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

    private func dayCell(
        _ day: Date?,
        sums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)],
        calorieBand: (low: Double, high: Double)?,
        proteinLow: Double?
    ) -> some View {
        Group {
            if let day {
                let dayState = state(for: day, sums: sums, calorieBand: calorieBand, proteinLow: proteinLow)
                let isSelected = day.isSameDay(as: selectedDay)
                Button {
                    if dayState != .future { selectedDay = day }
                } label: {
                    VStack(spacing: 0) {
                        Text("\(calendar.component(.day, from: day))")
                            .platonFont(PlatonType.body, weight: isSelected ? .bold : .semibold)
                            .monospacedDigit()
                            .foregroundStyle(dayForeground(dayState))
                            .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                            .background(dayFill(dayState))
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .stroke(PlatonColor.accent, lineWidth: isSelected ? 2 : 0)
                            )
                        Image(systemName: "star.fill")
                            .platonFont(PlatonType.micro, weight: .bold)
                            .foregroundStyle(PlatonColor.amber)
                            .frame(height: 10)
                            .opacity(dayState == .allMacrosHit ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .disabled(dayState == .future)
                .accessibilityLabel(dayAccessibilityLabel(day: day, state: dayState))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
            } else {
                Spacer()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func dayAccessibilityLabel(day: Date, state: AdherenceDayState) -> String {
        let dateText = day.formatted(.dateTime.weekday(.wide).month(.wide).day())
        let stateText: String
        switch state {
        case .inRange: stateText = "in range"
        case .allMacrosHit: stateText = "all macros hit"
        case .offTarget: stateText = "off target"
        case .missed: stateText = "missed"
        case .future: stateText = "future day"
        case .noTarget: stateText = "no target yet"
        case .todayPending: stateText = "today, still in progress"
        }
        return "\(dateText), \(stateText)"
    }

    private func dayForeground(_ state: AdherenceDayState) -> Color {
        switch state {
        case .inRange, .allMacrosHit: return PlatonColor.accent
        case .offTarget: return PlatonColor.amber
        case .missed: return PlatonColor.muted
        case .future: return PlatonColor.faint
        case .noTarget, .todayPending: return PlatonColor.text
        }
    }

    private func dayFill(_ state: AdherenceDayState) -> Color {
        switch state {
        case .inRange, .allMacrosHit: return PlatonColor.linkSoft
        case .offTarget, .missed, .future, .noTarget, .todayPending: return .clear
        }
    }

    private func selectedDetail(
        sums: [Date: (calories: Double, protein: Double, carbs: Double, fat: Double)],
        calorieBand: (low: Double, high: Double)?,
        proteinBand: (low: Double, high: Double)?,
        carbsBand: (low: Double, high: Double)?,
        fatBand: (low: Double, high: Double)?
    ) -> some View {
        let sum = sums[selectedDay.dayStart]
        let dayState = state(for: selectedDay, sums: sums, calorieBand: calorieBand, proteinLow: proteinBand?.low)
        return PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: PlatonLayout.space6) {
                Text(selectedDay, style: .date)
                    .platonFont(PlatonType.body, weight: .bold)
                if dayState == .todayPending, sum == nil {
                    Text("Today isn't over yet, so we won't score it until the day ends.")
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                } else if dayState == .future {
                    Text("Future day — nothing logged yet.")
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                } else if let sum {
                    detailRow(label: "Calories", value: sum.calories, unit: "Cal", band: calorieBand)
                    if let proteinBand {
                        detailRow(label: "Protein", value: sum.protein, unit: "g", band: proteinBand)
                    }
                    if let carbsBand {
                        detailRow(label: "Carbs", value: sum.carbs, unit: "g", band: carbsBand)
                    }
                    if let fatBand {
                        detailRow(label: "Fat", value: sum.fat, unit: "g", band: fatBand)
                    }
                } else {
                    PlatonEmptyState(message: "Nothing logged this day.", compact: true, showsIcon: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detailRow(label: String, value: Double, unit: String, band: (low: Double, high: Double)?) -> some View {
        HStack {
            Text(label)
                .platonFont(PlatonType.footnote, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            Spacer()
            if let band {
                Text("\(value.macroWholeNumber) \(unit)  ·  target \(band.low.macroWholeNumber)–\(band.high.macroWholeNumber) \(unit)")
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .monospacedDigit()
            } else {
                Text("\(value.macroWholeNumber) \(unit)")
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .monospacedDigit()
            }
        }
    }

    var body: some View {
        // Patch 261: sums + all four target bands + calendar
        // scaffolding ONCE per pass. Before, every day cell
        // (~42) rebuilt the daily sums (full history scan) and
        // both bands (target chain) via state(for:), and the
        // detail card rebuilt three more bands.
        let sums = dailySums ?? analysisDailySums(entries: foodEntries)
        let calorieBand = progressTargetBand(for: .calories, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay)
        let proteinBand = progressTargetBand(for: .protein, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay)
        let carbsBand = progressTargetBand(for: .carbs, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay)
        let fatBand = progressTargetBand(for: .fat, profile: profile, calculationWeight: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay)
        let headers = weekdayHeaders
        let calendarWeeks = weeks
        let minOffset = minMonthOffset
        VStack(alignment: .leading, spacing: PlatonLayout.space10) {
            HStack {
                Text("Month view")
                    .platonFont(PlatonType.body, weight: .bold)
                Spacer()
                Button { stepMonth(by: -1) } label: {
                    Image(systemName: "chevron.left")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(monthOffset > minOffset ? PlatonColor.accent : PlatonColor.faint)
                        .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                        .background(PlatonColor.surface3)
                        .clipShape(Circle())
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .disabled(monthOffset <= minOffset)
                .accessibilityLabel("Previous month")
                Text(monthTitle)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .frame(minWidth: 140)
                Button { stepMonth(by: 1) } label: {
                    Image(systemName: "chevron.right")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(monthOffset < 0 ? PlatonColor.accent : PlatonColor.faint)
                        .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                        .background(PlatonColor.surface3)
                        .clipShape(Circle())
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .disabled(monthOffset >= 0)
                .accessibilityLabel("Next month")
            }
            HStack {
                // Patch 206 (W4-19/F240): index identity (short
                // symbols can repeat); caption microtype.
                ForEach(headers.indices, id: \.self) { index in
                    Text(headers[index])
                        .platonFont(PlatonType.caption, weight: .bold)
                        .foregroundStyle(PlatonColor.faint)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(calendarWeeks.indices, id: \.self) { weekIndex in
                HStack(spacing: 0) {
                    ForEach(calendarWeeks[weekIndex].indices, id: \.self) { dayIndex in
                        dayCell(calendarWeeks[weekIndex][dayIndex], sums: sums, calorieBand: calorieBand, proteinLow: proteinBand?.low)
                    }
                }
            }
            HStack(spacing: PlatonLayout.space11) {
                legendItem(fill: PlatonColor.linkSoft, label: "In range")
                legendItem(fill: .clear, label: "★ All macros hit", star: true)
                legendItem(fill: .clear, label: "Off target", textColor: PlatonColor.amber)
                legendItem(fill: .clear, label: "Missed", textColor: PlatonColor.muted)
            }
            .padding(.top, PlatonLayout.space2)
            if calorieBand == nil {
                Text("We need at least 3 days of weigh-ins before we can score this.")
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            selectedDetail(sums: sums, calorieBand: calorieBand, proteinBand: proteinBand, carbsBand: carbsBand, fatBand: fatBand)
        }
        // Patch 569 (Apple handling #6): the month view pages
        // by swipe, not chevrons only — the whole calendar
        // tracks on the shared gesture, resisting past the
        // first logged month and past the current month (the
        // chevrons' caps). Day taps are untouched; the
        // selected day stays where it was, exactly as a
        // chevron step leaves it.
        .platonDaySwipe(
            canMove: { direction in
                direction < 0 ? monthOffset > minOffset : monthOffset < 0
            },
            onMove: { stepMonth(by: $0) }
        )
    }

    /// Patch 569 (#6): one month step for chevron and swipe
    /// alike, clamped to the logged range; one tick when
    /// the month actually changes.
    private func stepMonth(by direction: Int) {
        let next = min(0, max(minMonthOffset, monthOffset + direction))
        guard next != monthOffset else { return }
        PlatonHaptics.selection()
        monthOffset = next
    }

    private func legendItem(fill: Color, label: String, star: Bool = false, textColor: Color = PlatonColor.muted) -> some View {
        HStack(spacing: PlatonLayout.space5) {
            Circle()
                .fill(fill)
                .frame(width: 10, height: 10)
                .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 0.5))
            if star {
                Image(systemName: "star.fill")
                    .platonFont(PlatonType.micro, weight: .bold)
                    .foregroundStyle(PlatonColor.amber)
            }
            Text(label)
                .platonFont(PlatonType.footnote, weight: .medium)
                .foregroundStyle(textColor)
        }
    }
}

/// All Time / Top 5 Foods: #1 hero row + #2–#5 rows with
/// rank-number tiles (Q7). No food artwork exists in the app.
struct TopFoodsView: View {
    var entries: [FoodEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            Text("ALL TIME")
                .platonEyebrow()
            let top = analysisTopFoods(entries: entries)
            if top.isEmpty {
                PlatonEmptyState(message: "No logged foods yet.", compact: true, showsIcon: false)
            } else {
                ForEach(Array(top.enumerated()), id: \.element.id) { index, food in
                    let isHero = index == 0
                    HStack(spacing: PlatonLayout.gap) {
                        Text("\(index + 1)")
                            .platonFont(isHero ? PlatonType.title2 : PlatonType.body, weight: .bold)
                            .monospacedDigit()
                            .foregroundStyle(isHero ? PlatonColor.accent : PlatonColor.muted)
                            .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                            .background(isHero ? PlatonColor.linkSoft : PlatonColor.surface3)
                            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                        VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                            Text(food.name)
                                .platonFont(isHero ? PlatonType.body : PlatonType.sub, weight: .semibold)
                                .lineLimit(1)
                            if let brand = food.brand, !brand.isEmpty {
                                Text(brand)
                                    .platonFont(PlatonType.footnote, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                            Text("\(food.logCount) ×")
                                .platonFont(PlatonType.body, weight: .bold)
                                .monospacedDigit()
                            Text("\(food.totalCalories.macroWholeNumber) Cal")
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .monospacedDigit()
                        }
                    }
                    .padding(.vertical, isHero ? 12 : 9)
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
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
        // Patch 206 (F156/W4-22): past entries only; denominator
        // is days with food totalling > 0 cal (all time, labelled
        // in the footer).
        let past = foodEntries.filter { $0.date.dayStart <= Date().dayStart }
        return microAverageAll(
            entries: past.map { entry in
                (fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
                 calcium: entry.calcium, iron: entry.iron, potassium: entry.potassium,
                 vitaminC: entry.vitaminC, vitaminD: entry.vitaminD,
                 cholesterol: entry.cholesterol, magnesium: entry.magnesium,
                 zinc: entry.zinc, vitaminB12: entry.vitaminB12)
            },
            loggedDays: microLoggedDaysCount
        )
    }

    private var microLoggedDaysCount: Int {
        var totalsByDay: [Date: Double] = [:]
        for entry in foodEntries where entry.date.dayStart <= Date().dayStart {
            totalsByDay[entry.date.dayStart, default: 0] += entry.calories
        }
        return totalsByDay.values.filter { $0 > 0 }.count
    }

    var body: some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Micro consumption")
                        .platonFont(PlatonType.body, weight: .bold)
                        .tracking(PlatonType.trackingSection)
                    Spacer()
                    Button(action: onOpenMicroSettings) {
                        Image(systemName: "gearshape")
                            .platonFont(PlatonType.body)
                            .foregroundStyle(PlatonColor.faint)
                            // Patch 158 (W4-10): 44pt hit target —
                            // the glyph is unchanged (was 36pt).
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Micro settings")
                }
                if selectedMicros.isEmpty {
                    PlatonEmptyState(message: "No vitamins or minerals selected. Choose up to 4 in Micro settings.", compact: true, showsIcon: false)
                }
                // Patch 206 (W4-26): averages computed once for
                // the tile, not once per row.
                let averages = microAverages
                ForEach(Array(selectedMicros).sorted(), id: \.self) { micro in
                    microRow(micro, averages: averages)
                }
                Text("Amounts only, all time. Values show only what was listed for logged foods, averaged over \(microLoggedDaysCount == 1 ? "1 day" : "\(microLoggedDaysCount) days") with logged foods.")
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space8)
            }
        }
    }

    /// Copied verbatim from ProgressView's private `microRow`:
    /// display-string → MicroKey, unit per nutrient, "not listed"
    /// when no entry lists the nutrient, divider between rows.
    private func microRow(_ micro: String, averages: [MicroKey: Double?]) -> some View {
        let key: MicroKey? = [
            "Fiber": MicroKey.fiber, "Sodium": MicroKey.sodium, "Sugar": MicroKey.sugar,
            "Calcium": MicroKey.calcium, "Iron": MicroKey.iron, "Potassium": MicroKey.potassium,
            "Vitamin C": MicroKey.vitaminC, "Vitamin D": MicroKey.vitaminD,
            "Cholesterol": MicroKey.cholesterol, "Magnesium": MicroKey.magnesium,
            "Zinc": MicroKey.zinc, "Vitamin B12": MicroKey.vitaminB12,
        ][micro]
        let value = key.flatMap { averages[$0] } ?? nil
        let unit: String = {
            switch micro {
            case "Sodium", "Calcium", "Iron", "Potassium", "Vitamin C", "Cholesterol", "Magnesium", "Zinc": return "mg"
            case "Vitamin D", "Vitamin B12": return "mcg"
            default: return "g"
            }
        }()
        let isFirst = micro == Array(selectedMicros).sorted().first
        return HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space11) {
            Text(micro)
                .platonFont(PlatonType.body, weight: .semibold)
            Spacer()
            if let value {
                Text("\(value.cleanNumber) \(unit)/day avg")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            } else {
                Text("not listed")
                    .platonFont(PlatonType.sub, weight: .medium)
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
        // Patch 261: shared daily sums + target inputs once
        // for the whole page (chart/tiles/calendar each built
        // their own; calculationWeight/cardio re-derived per
        // section).
        let sums = analysisDailySums(entries: foodEntries)
        let weight = calculationWeight
        let cardio = cardioCaloriesByDay
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if foodEntries.isEmpty {
                PlatonEmptyState(message: "No logged foods yet.", compact: true, showsIcon: false)
            } else {
                AnyView(WeeklyMacroChartView(
                    foodEntries: foodEntries,
                    dailySums: sums,
                    weekStartDay: profile?.weekStart ?? .monday,
                    weekOffset: $chartWeekOffset,
                    metric: $chartMetric,
                    profile: profile,
                    calculationWeight: weight,
                    cardioCaloriesByDay: cardio
                ))
                AnyView(NutritionAverageTilesView(
                    foodEntries: foodEntries,
                    dailySums: sums,
                    profile: profile
                ))
                AnyView(AdherenceCalendarView(
                    foodEntries: foodEntries,
                    dailySums: sums,
                    profile: profile,
                    calculationWeight: weight,
                    cardioCaloriesByDay: cardio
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
        PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 12, horizontalPadding: 14) {
            VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                Text(title)
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                Text(value)
                    .platonFont(PlatonType.title2, weight: .bold)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// HISTORY — the Last Completed card: name, date, exercise
/// count, the working-volume % pill vs the previous session of
/// the same workout name (Q9; no pill when there is no previous
/// session or the previous volume is zero), Duration / Lifted /
/// Sets tiles, and the Highlights PR line.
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
        return "\(display.cleanNumber) \(isMetric ? "kg" : "lbs")·reps"
    }

    private var changePillText: String? {
        guard let previous = previousSession, previous.workingVolume > 0 else { return nil }
        let pct = (session.workingVolume - previous.workingVolume) / previous.workingVolume * 100
        let rounded = pct.rounded()
        if rounded == 0, pct != 0 {
            return String(format: "%+.1f%% vs. previous", pct)
        }
        return String(format: "%+.0f%% vs. previous", pct)
    }

    var body: some View {
        PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: PlatonLayout.space10) {
                HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space10) {
                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                        Text(session.workoutName)
                            .platonFont(PlatonType.title2, weight: .bold)
                        Text(session.date, style: .date)
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    Spacer()
                    if let changePillText {
                        Text(changePillText)
                            .platonFont(PlatonType.footnote, weight: .bold)
                            .monospacedDigit()
                            .padding(.horizontal, PlatonLayout.compactPadH)
                            .padding(.vertical, PlatonLayout.space4)
                            .background(PlatonColor.voltSoft)
                            .foregroundStyle(PlatonColor.volt)
                            .clipShape(Capsule())
                    }
                }
                Text("\(session.exercises.count) exercise\(session.exercises.count == 1 ? "" : "s")")
                    .platonFont(PlatonType.sub, weight: .medium)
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
                    // Patch 481 (mockup 10A): plain copy —
                    // the "Equivalent to N bicycles" tile is
                    // gone; sets is the plain third number.
                    SessionStatTile(
                        title: "Sets",
                        value: "\(session.exercises.reduce(0) { $0 + $1.sets.count })"
                    )
                }
                HighlightsLineView(session: session)
            }
        }
    }
}

/// The Highlights line: the exercise names that earned a
/// PR in `session` (Patch 521 both-count rule, judged
/// against earlier days), or "No new PRs" when none.
struct HighlightsLineView: View {
    var session: WorkoutSession
    @Query(sort: \WorkoutSession.date, order: .reverse) private var allSessions: [WorkoutSession]

    var body: some View {
        let names = analysisPRsSet(in: session, allSessions: allSessions)
        if names.isEmpty {
            Text("No new PRs")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space6) {
                Image(systemName: "trophy.fill")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.amber)
                // Patch 306: cap at two names + "+n more" —
                // a big PR day used to wrap into a paragraph.
                Text("Highlights: \(names.prefix(2).joined(separator: ", "))\(names.count > 2 ? " +\(names.count - 2) more" : "")")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(2)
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
    @Query(sort: \WorkoutSession.date, order: .reverse) private var allSessions: [WorkoutSession]

    var body: some View {
        // Patch 370: uniform `gapRow` between rows (and to
        // the See all / Show less button); rows carry no top
        // padding of their own.
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            let visible = showAll ? sessions : Array(sessions.prefix(3))
            // Patch 264: PR counts for all visible rows in one
            // history pass (`analysisPRCounts`). The Patch 206
            // shape still called the full-history
            // `analysisPRsSet` once per row per render.
            let prCounts = analysisPRCounts(sessions: visible, allSessions: allSessions)
            ForEach(visible) { session in
                RecentWorkoutRowView(
                    session: session,
                    prCount: prCounts[session.persistentModelID] ?? 0
                )
            }
            if sessions.count > 3 {
                // Patch 569 (#12): shared disclosure; the
                // arrow glyph and its endpoints are unchanged.
                Button { PlatonDisclosure.toggle { showAll.toggle() } } label: {
                    HStack(spacing: PlatonLayout.space5) {
                        Text(showAll ? "Show less" : "See all")
                        Image(systemName: "arrow.right")
                            .platonFont(PlatonType.body, weight: .semibold)
                    }
                    .platonFont(PlatonType.sub, weight: .semibold)
                }
                .foregroundStyle(PlatonColor.accent)
                .padding(.vertical, PlatonLayout.space8)
                .padding(.horizontal, PlatonLayout.space2)
                .frame(minHeight: PlatonLayout.hitTarget)
                .buttonStyle(PlatonPressOpacityStyle())
            }
        }
    }
}

struct RecentWorkoutRowView: View {
    var session: WorkoutSession
    var prCount: Int

    var body: some View {
        HStack(spacing: PlatonLayout.gap) {
            VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                Text(session.workoutName)
                    .platonFont(PlatonType.body, weight: .semibold)
                Text(session.date, style: .date)
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if prCount > 0 {
                HStack(spacing: PlatonLayout.space4) {
                    Image(systemName: "trophy.fill")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.amber)
                    Text("\(prCount)")
                        .platonFont(PlatonType.sub, weight: .bold)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, PlatonLayout.space9)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }
}

// MARK: - Exercise Progress (PERSONAL RECORDS)

/// Exercise Progress: picker with search over exercises WITH
/// logged history (default: most recently logged), Weight /
/// Volume / 1RM selector + range selector, progression chart
/// with a PR trophy marker at every PR session (Patch 542;
/// was most-recent only) and pale deload-week shading, Max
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
    /// Patch 262: scrub selection (snaps to nearest session).
    @State private var selectedDate: Date?

    /// Patch 152 (W4-16): the unit preference for the Max
    /// Weight / Max Volume / Est. 1RM tiles; stored values
    /// stay lbs, display converts via `lbsToKg`.
    @Query private var profiles: [Profile]
    private var isMetric: Bool { profiles.first?.unitsWeight == .kilograms }
    private var weightUnit: String { isMetric ? "kg" : "lbs" }
    private var volumeUnit: String { isMetric ? "kg·reps" : "lbs·reps" }
    private func convertedValue(_ value: Double?) -> Double? {
        guard let value else { return nil }
        return isMetric ? lbsToKg(value) : value
    }

    /// Patch 513: memo box for the history scans below.
    /// Every body pass used to rescan all sessions about
    /// four times (selected exercise, picker list, points,
    /// best record — each re-deriving the selected exercise
    /// through its own full scan), and chart scrub ticks
    /// and picker keystrokes repeat the pass. The snapshot
    /// is keyed by a signature over session dates + stored
    /// exercise bytes + today + the selected id, so any
    /// set edit, new session, or midnight busts it; scrub,
    /// metric, range, and picker-query state stay OUT of
    /// the signature and derive from the cached snapshot.
    private final class SnapshotCache {
        var signature: Int?
        var logged: [(exerciseId: String, name: String, latestDate: Date)] = []
        var selected: (exerciseId: String, name: String, latestDate: Date)?
        var points: [ExerciseProgressPoint] = []
        var best: AnalysisPR?
        /// Patch 542: every PR session date for the selected
        /// lift, from the one Patch 521 engine.
        var prDates: [Date] = []
    }
    @State private var snapshotCache = SnapshotCache()

    private var snapshotSignature: Int {
        var hasher = Hasher()
        hasher.combine(Date().dayStart)
        hasher.combine(selectedExerciseId)
        hasher.combine(sessions.count)
        for session in sessions {
            hasher.combine(session.date)
            hasher.combine(session.exercisesData)
        }
        return hasher.finalize()
    }

    private func cachedSnapshot() -> (
        logged: [(exerciseId: String, name: String, latestDate: Date)],
        selected: (exerciseId: String, name: String, latestDate: Date)?,
        points: [ExerciseProgressPoint],
        best: AnalysisPR?,
        prDates: [Date]
    ) {
        let signature = snapshotSignature
        if snapshotCache.signature == signature {
            return (snapshotCache.logged, snapshotCache.selected,
                    snapshotCache.points, snapshotCache.best,
                    snapshotCache.prDates)
        }
        let logged = computeLoggedExercises
        let selected: (exerciseId: String, name: String, latestDate: Date)? = {
            if let id = selectedExerciseId,
               let found = logged.first(where: { $0.exerciseId == id }) {
                return found
            }
            return logged.first
        }()
        let points = selected.map {
            analysisExercisePoints(sessions: sessions, exerciseId: $0.exerciseId)
        } ?? []
        // Patch 542: one engine pass feeds both the latest
        // record and every PR date (was a records-only scan).
        let history = prHistory(sessions: sessions)
        let best = selected.flatMap { exercise in
            history.latestRecordByExercise[exercise.exerciseId]
        }
        let prDates = selected.flatMap { exercise in
            history.prDatesByExercise[exercise.exerciseId]
        } ?? []
        snapshotCache.signature = signature
        snapshotCache.logged = logged
        snapshotCache.selected = selected
        snapshotCache.points = points
        snapshotCache.best = best
        snapshotCache.prDates = prDates
        return (logged, selected, points, best, prDates)
    }

    private var computeLoggedExercises: [(exerciseId: String, name: String, latestDate: Date)] {
        // Patch 206 (F192/F199): only exercises with counting
        // sets are listed (warmup-only/empty opened on an empty
        // chart), future sessions excluded, newest spelling wins.
        var map: [String: (name: String, latest: Date)] = [:]
        for session in sessions where session.date.dayStart <= Date().dayStart {
            for exercise in session.exercises {
                let hasCounting = exercise.sets.contains {
                    $0.isComplete && ($0.type == .working || $0.type == .drop)
                }
                guard hasCounting else { continue }
                // Patch 516: one picker row per canonical
                // exercise, so merged duplicates do not
                // list (and chart) as two lifts.
                let canonicalId = ExerciseLibrary.canonicalExerciseId(exercise.exerciseId)
                var entry = map[canonicalId] ?? (name: exercise.exerciseName, latest: session.date)
                if session.date >= entry.latest {
                    entry.latest = session.date
                    entry.name = exercise.exerciseName
                }
                map[canonicalId] = entry
            }
        }
        return map.map { (exerciseId: $0.key, name: $0.value.name, latestDate: $0.value.latest) }
            .sorted { $0.latestDate > $1.latestDate }
    }

    /// Patch 513: picker filtering over the cached list —
    /// a keystroke no longer rescans history.
    private func filteredExercises(
        from logged: [(exerciseId: String, name: String, latestDate: Date)]
    ) -> [(exerciseId: String, name: String, latestDate: Date)] {
        let query = pickerQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return Array(logged.prefix(12)) }
        return logged
            .filter { $0.name.localizedCaseInsensitiveContains(query) }
            .prefix(12)
            .map { $0 }
    }

    private func rangedPoints(
        from points: [ExerciseProgressPoint]
    ) -> [ExerciseProgressPoint] {
        let past = points.filter { $0.date.dayStart <= Date().dayStart }
        guard range != "All" else { return past }
        let days = range == "14d" ? 14 : range == "30d" ? 30 : 183
        guard let start = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Date().dayStart) else { return past }
        return past.filter { $0.date >= start }
    }

    /// Patch 206 (F157): chart plots the preference unit, like
    /// the Max tiles below it already did.
    private func chartValue(from point: ExerciseProgressPoint) -> Double {
        let raw = metric.value(from: point)
        return isMetric ? lbsToKg(raw) : raw
    }

    /// Patch 542: indices of the ranged points on days a PR
    /// was earned (Patch 521 both-count engine — every PR
    /// session, not only the most recent). One trophy per
    /// PR day: the latest point that day carries it.
    private func markerIndices(
        ranged: [ExerciseProgressPoint],
        prDates: [Date]
    ) -> Set<Int> {
        let prDays = Set(prDates.map(\.dayStart))
        guard !prDays.isEmpty else { return [] }
        var latestByDay: [Date: Int] = [:]
        for (index, point) in ranged.enumerated()
        where prDays.contains(point.date.dayStart) {
            if let current = latestByDay[point.date.dayStart],
               ranged[current].date > point.date {
                continue
            }
            latestByDay[point.date.dayStart] = index
        }
        return Set(latestByDay.values)
    }

    /// Patch 542: deload intervals overlapping the ranged
    /// window, from the profile's mesocycle settings. Off
    /// (or no start date) means no shading — never invented.
    private func deloadIntervals(
        ranged: [ExerciseProgressPoint]
    ) -> [(start: Date, end: Date)] {
        guard let profile = profiles.first,
              profile.mesocycleEnabled,
              let start = profile.mesocycleStartDate,
              let first = ranged.first, let last = ranged.last
        else { return [] }
        return mesocycleDeloadIntervals(
            startDate: start,
            hardWeeks: profile.mesocycleHardWeeks,
            deloadWeeks: profile.mesocycleDeloadWeeks,
            extraDeloadWeeks: max(0, profile.mesocycleDeloadExtensionWeeks ?? 0),
            rangeStart: first.date,
            rangeEnd: last.date
        )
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
        // Patch 261: selected/filtered/ranged/marker/maxima
        // ONCE per pass, hoisted above the Chart closure.
        // Before, `markerIndex` ran inside the Chart closure
        // PER POINT — each time recomputing bestRecord (a full
        // personal-records scan) and rangedPoints (which
        // re-derived selectedExercise via a full history scan
        // and re-built every point); the max tiles re-scanned
        // rangedPoints six more times.
        // Patch 513: one cached snapshot per data change;
        // scrub/metric/range/query passes reuse it.
        let snapshot = cachedSnapshot()
        let selected = snapshot.selected
        let filtered = pickerExpanded ? filteredExercises(from: snapshot.logged) : []
        let ranged = rangedPoints(from: snapshot.points)
        let markers = markerIndices(ranged: ranged, prDates: snapshot.prDates)
        let deloads = deloadIntervals(ranged: ranged)
        let maxWeightPoint = ranged.max(by: { $0.weight < $1.weight })
        let maxVolumePoint = ranged.max(by: { $0.volume < $1.volume })
        let maxOneRMPoint = ranged.max(by: { $0.oneRM < $1.oneRM })
        VStack(alignment: .leading, spacing: PlatonLayout.space10) {
            // Patch 569 (#12): shared disclosure.
            Button { PlatonDisclosure.toggle { pickerExpanded.toggle() } } label: {
                HStack(spacing: PlatonLayout.gap) {
                    if let selected {
                        ExerciseThumbnailView(exerciseId: selected.exerciseId, size: 42)
                        Text(selected.name)
                            .platonFont(PlatonType.body, weight: .semibold)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("No logged exercises yet")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Image(systemName: "chevron.down")
                        .platonDisclosureChevron(expanded: pickerExpanded) // Patch 569 (#12)
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.muted)
                }
                .padding(.horizontal, PlatonLayout.margin)
                // Patch 560: floor, not fixed — a wrapped
                // exercise name at large text sizes grows
                // the row instead of clipping.
                .frame(minHeight: 52)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityValue(pickerExpanded ? "Expanded" : "Collapsed")
            if pickerExpanded {
                // Patch 206 (F227): the shared search field.
                PlatonSearchField(placeholder: "Search exercises", text: $pickerQuery)
                if filtered.isEmpty {
                    PlatonEmptyState(message: "No exercises match.", compact: true, showsIcon: false)
                } else {
                    ForEach(filtered, id: \.exerciseId) { exercise in
                        Button {
                            // Patch 569 (#12): picking closes
                            // the picker on the same spring +
                            // tick instead of cutting shut.
                            PlatonDisclosure.toggle {
                                selectedExerciseId = exercise.exerciseId
                                pickerExpanded = false
                            }
                        } label: {
                            HStack(spacing: PlatonLayout.gap) {
                                ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 42)
                                VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                                    Text(exercise.name)
                                        .platonFont(PlatonType.body, weight: .semibold)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(exercise.latestDate, style: .date)
                                        .platonFont(PlatonType.footnote, weight: .medium)
                                        .foregroundStyle(PlatonColor.muted)
                                }
                                if exercise.exerciseId == selected?.exerciseId {
                                    Image(systemName: "checkmark")
                                        .platonFont(PlatonType.sub, weight: .bold)
                                        .foregroundStyle(PlatonColor.accent)
                                }
                            }
                            .padding(.horizontal, PlatonLayout.margin)
                            .padding(.vertical, PlatonLayout.space8)
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                    }
                }
            }

            // Patch 306: both pills full width, evenly spread.
            PlatonSegmentControl(
                options: ExerciseProgressMetric.allCases,
                selection: $metric,
                fillsWidth: true
                ) { $0.label }
            PlatonSegmentControl(
                options: ["14d", "30d", "6mo", "All"],
                selection: $range,
                fillsWidth: true
                )

            PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
                if ranged.isEmpty {
                    PlatonEmptyState(message: "No sessions for this exercise in this range.", compact: true, showsIcon: false)
                } else {
                    // Patch 262: shared chart style — accent
                    // primary line + soft area, monotone
                    // interpolation (no overshoot past a PR),
                    // endpoints + PR + selection points only,
                    // scrub callout, animated metric/range.
                    // Domain padded, never zero-flattened.
                    let values = ranged.map { chartValue(from: $0) }
                    let low = values.min() ?? 0
                    let high = values.max() ?? 1
                    // Patch 306: pad 15% of span, then round
                    // both ends outward to a clean step so the
                    // axis labels are round numbers; a flat
                    // series still gets a real span.
                    let span = high - low
                    let pad = max(span * 0.15, high * 0.02, 1)
                    let step: Double = span <= 5 ? 1 : span <= 20 ? 2 : span <= 100 ? 5 : span <= 500 ? 25 : 100
                    let domainLow = max(0, ((low - pad) / step).rounded(.down) * step)
                    // Patch 306.1: computed as a let — an
                    // if-assignment inside this ViewBuilder
                    // closure is parsed as a conditional view,
                    // and the assignment () cannot conform
                    // to View (compile error at 3264).
                    let domainHighCeiling = ((high + pad) / step).rounded(.up) * step
                    let domainHigh = domainHighCeiling <= domainLow ? domainLow + step * 2 : domainHighCeiling
                    let domain = domainLow...domainHigh
                    let scrubIndex: Int? = selectedDate.flatMap { date in
                        ranged.indices.min(by: {
                            abs(ranged[$0].date.timeIntervalSince(date))
                                < abs(ranged[$1].date.timeIntervalSince(date))
                        })
                    }
                    // Patch 735: title says metric + unit +
                    // range, hero is the latest value, and a
                    // plain takeaway sits under the chart.
                    VStack(alignment: .leading, spacing: PlatonLayout.space8) {
                        HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.gap) {
                            Text("\(metric.label) · \(metric == .volume ? volumeUnit : weightUnit) · \(analysisRangeTitle(range).lowercased())")
                                .platonFont(PlatonType.body, weight: .bold)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            if let last = ranged.last {
                                Text("\(chartValue(from: last).cleanNumber) \(metric == .volume ? volumeUnit : weightUnit)")
                                    .platonFont(PlatonType.body, weight: .bold)
                                    .monospacedDigit()
                                    .foregroundStyle(PlatonColor.accent)
                                    .lineLimit(1)
                            }
                        }
                    ZStack(alignment: (scrubIndex ?? 0) * 2 < ranged.count ? .topTrailing : .topLeading) {
                        Chart {
                            // Patch 542: pale deload-week
                            // shading under everything, so a
                            // planned dip reads planned.
                            ForEach(Array(deloads.enumerated()), id: \.offset) { _, interval in
                                RectangleMark(
                                    xStart: .value("Deload start", interval.start),
                                    xEnd: .value("Deload end", interval.end),
                                    yStart: .value("Floor", domain.lowerBound),
                                    yEnd: .value("Ceiling", domain.upperBound)
                                )
                                .foregroundStyle(PlatonColor.muted.opacity(0.10))
                            }
                            ForEach(Array(ranged.enumerated()), id: \.offset) { _, point in
                                AreaMark(
                                    x: .value("Date", point.date),
                                    yStart: .value("Base", domain.lowerBound),
                                    yEnd: .value(metric.label, chartValue(from: point))
                                )
                                .interpolationMethod(.monotone)
                                .foregroundStyle(PlatonChartStyle.areaGradient(PlatonColor.accent))
                                LineMark(
                                    x: .value("Date", point.date),
                                    y: .value(metric.label, chartValue(from: point))
                                )
                                .interpolationMethod(.monotone)
                                .lineStyle(StrokeStyle(lineWidth: PlatonChartStyle.primaryLineWidth))
                                .foregroundStyle(PlatonColor.accent)
                            }
                            if let first = ranged.first {
                                PointMark(
                                    x: .value("Date", first.date),
                                    y: .value(metric.label, chartValue(from: first))
                                )
                                .symbolSize(PlatonChartStyle.endpointDotSize)
                                .foregroundStyle(PlatonColor.accent)
                            }
                            if let last = ranged.last, ranged.count > 1 {
                                PointMark(
                                    x: .value("Date", last.date),
                                    y: .value(metric.label, chartValue(from: last))
                                )
                                .symbolSize(PlatonChartStyle.endpointDotSize)
                                .foregroundStyle(PlatonColor.accent)
                            }
                            // Patch 542: a trophy at EVERY PR
                            // session in range (Patch 521
                            // engine), not only the latest.
                            ForEach(Array(markers).sorted(), id: \.self) { marker in
                                PointMark(
                                    x: .value("Date", ranged[marker].date),
                                    y: .value(metric.label, chartValue(from: ranged[marker]))
                                )
                                .symbolSize(90)
                                .foregroundStyle(PlatonColor.amber)
                                .annotation(position: .top, alignment: .center) {
                                    Image(systemName: "trophy.fill")
                                        .platonFont(PlatonType.sub, weight: .bold)
                                        .foregroundStyle(PlatonColor.amber)
                                }
                            }
                            if let scrubIndex {
                                RuleMark(x: .value("Selected date", ranged[scrubIndex].date))
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [6, 4]))
                                PointMark(
                                    x: .value("Date", ranged[scrubIndex].date),
                                    y: .value(metric.label, chartValue(from: ranged[scrubIndex]))
                                )
                                .symbolSize(PlatonChartStyle.selectionDotSize)
                                .foregroundStyle(PlatonColor.accent)
                            }
                        }
                        .chartYScale(domain: domain)
                        // Patch 306: automatic date axis (4
                        // labels) at every range — the monthly
                        // stride left 14d/30d with almost no
                        // date labels.
                        .platonChartXAxis(desiredCount: 4)
                        .platonChartYAxis(format: { $0.cleanNumber })
                        // Patch 532: shared Stocks-style scrub
                        // (release snaps back, tick per session).
                        .platonChartScrub(
                            selection: $selectedDate,
                            tick: scrubIndex.map { ranged[$0].date }
                        )
                        .animation(PlatonChartStyle.animation, value: metric)
                        .animation(PlatonChartStyle.animation, value: range)
                        .platonChartAccessibility(
                            title: "\(selected?.name ?? "Exercise") \(metric.label.lowercased())",
                            summary: ranged.last.map { "Latest \(chartValue(from: $0).cleanNumber) \(metric == .volume ? volumeUnit : weightUnit) on \($0.date.formatted(date: .abbreviated, time: .omitted))." } ?? "",
                            yAxisTitle: "\(metric.label) (\(metric == .volume ? volumeUnit : weightUnit))",
                            series: [PlatonChartDescriptor.Series(
                                name: metric.label,
                                points: ranged.map {
                                    (label: $0.date.formatted(date: .abbreviated, time: .omitted),
                                     value: chartValue(from: $0))
                                })])
                        .frame(height: 168)

                        if let scrubIndex {
                            PlatonChartCallout(
                                title: ranged[scrubIndex].date.formatted(date: .abbreviated, time: .omitted),
                                detail: markers.contains(scrubIndex) ? "Personal record" : nil,
                                rows: [
                                    PlatonChartCalloutRow(
                                        color: PlatonColor.accent,
                                        label: metric.label,
                                        value: "\(chartValue(from: ranged[scrubIndex]).cleanNumber) \(metric == .volume ? volumeUnit : weightUnit)"
                                    )
                                ]
                            )
                        }
                    }
                        if let last = ranged.last {
                            Text("Latest \(chartValue(from: last).cleanNumber) \(metric == .volume ? volumeUnit : weightUnit) on \(last.date.formatted(date: .abbreviated, time: .omitted)) · best \(high.cleanNumber) \(metric == .volume ? volumeUnit : weightUnit) in this range. Drag to see any session.")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                }
            }
            .onChange(of: metric) { _, _ in selectedDate = nil }
            .onChange(of: range) { _, _ in selectedDate = nil }
            .onChange(of: selectedExerciseId) { _, _ in selectedDate = nil }

            // Patch 542: annotation caption, only the marks
            // actually on the chart. Markers show when,
            // never imply because.
            if !markers.isEmpty || !deloads.isEmpty {
                HStack(spacing: 18) {
                    if !markers.isEmpty {
                        HStack(spacing: PlatonLayout.space6) {
                            Image(systemName: "trophy.fill")
                                .platonFont(PlatonType.caption, weight: .bold)
                                .foregroundStyle(PlatonColor.amber)
                            Text("PR session")
                                .platonFont(PlatonType.footnote, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                    if !deloads.isEmpty {
                        HStack(spacing: PlatonLayout.space6) {
                            RoundedRectangle(cornerRadius: PlatonLayout.radius3, style: .continuous)
                                .fill(PlatonColor.muted.opacity(0.25))
                                .frame(width: 18, height: 10)
                            Text("Deload week")
                                .platonFont(PlatonType.footnote, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                    Spacer()
                }
            }

            HStack(spacing: PlatonLayout.gap) {
                maxTile(
                    title: "Max weight",
                    value: convertedValue(maxWeightPoint?.weight),
                    date: maxWeightPoint?.date,
                    unit: weightUnit
                )
                maxTile(
                    title: "Max volume",
                    value: convertedValue(maxVolumePoint?.volume),
                    date: maxVolumePoint?.date,
                    unit: volumeUnit
                )
                maxTile(
                    title: "Estimated 1RM",
                    value: convertedValue(maxOneRMPoint?.oneRM),
                    date: maxOneRMPoint?.date,
                    unit: weightUnit
                )
            }

            if let selected {
                AnalysisLinkButton(title: "Full \(selected.name) History") {
                    onOpenExerciseHistory(selected.exerciseId, selected.name)
                }
            }
        }
        // Patch 602: no Done pill — swipe the keyboard
        // down or tap a row (Apple way).
    }
}

// MARK: - Muscle coverage (MUSCLE COVERAGE)

/// Patch 466 (Michael, Dec 22, 2026): Muscle Coverage
/// counts from the start of the week — "it should come
/// from the start of the week. so monday, it might be
/// pulling from last week." Patch 468 (Michael, Dec 22,
/// 2026, same night): the start of the week is the day
/// picked in Settings → Week starts on — Sunday or
/// Monday (`profile.weekStart`, the same setting the
/// schedule and check-in already follow) — not Monday
/// forced. Plain weekday arithmetic back to that day,
/// then whole weeks back for `weekOffset`; the locale
/// calendar's week numbering never enters it. With
/// Monday picked, Tue Dec 22, 2026 counts Mon Dec 21 –
/// Sun Dec 27; with Sunday picked it counts Sun Dec 20 –
/// Sat Dec 26. Nothing from the week before can leak in
/// either way.
private func muscleCoverageWeekStart(weekOffset: Int, weekStartDay: WeekStart, today: Date = Date()) -> Date {
    let calendar = Calendar.current
    let dayStart = calendar.startOfDay(for: today)
    let weekday = calendar.component(.weekday, from: dayStart) // 1 = Sunday ... 7 = Saturday
    let firstWeekday = weekStartDay == .sunday ? 1 : 2
    let daysBack = (weekday - firstWeekday + 7) % 7
    let weekStart = calendar.date(byAdding: .day, value: -daysBack, to: dayStart) ?? dayStart
    return calendar.date(byAdding: .day, value: -weekOffset * 7, to: weekStart) ?? weekStart
}

/// The muscle figure block, moved verbatim from the expanded
/// card (Patch 59): weeknav, coverage pill, per-muscle set rows
/// + pips, the character figure (Patch 430: shirtless, shorts
/// kept, from Michael's character sheet; coverage glow masked
/// to the artwork). Own week state, passed in as bindings
/// from the destination page. (Patch 463: the Volume/
/// Sessions selector and per-workout list below the figure
/// removed whole at Michael's call.)
struct MuscleFigureBlockView: View {
    var sessions: [WorkoutSession]
    /// Patch 468: Settings → Week starts on (Sunday or
    /// Monday) — the coverage week begins on that day.
    var weekStartDay: WeekStart
    @Binding var weekOffset: Int
    @Binding var showBackFigure: Bool
    /// Patch 206 (F198): coverage mapped through the
    /// canonical muscle names into the coverage buckets.
    /// Patch 710 (Michael, Dec 31, 2026): primary muscle
    /// only — each set counts 1 for its primary muscle
    /// bucket(s) and nothing for secondary muscles (was
    /// primary 1, secondary ½, which read Shoulders 19.5
    /// from press half-credits). The 10-set weekly target
    /// per muscle is labelled in the UI. Library is cached
    /// (W4-26: it was reloaded on every body evaluation).
    // Patch 377: shared ExerciseLibrary.entry(forId:) — the
    // old static dictionary never saw customs created after
    // first access and trapped on duplicate ids.

    /// Patch 719 (Michael, Jan 1, 2027 — Muscle Coverage
    /// vs BWS audit, same Mon Dec 28 – Wed Dec 30, 2026
    /// workouts): three buckets were missing, so their
    /// sets were mislabelled or dropped whole. Traps
    /// paid into Back (Platón Back 12 vs BWS Back 9 +
    /// Traps 3); forearms/grip primaries (dead hang,
    /// wrist work) mapped to nil and vanished, while
    /// brachioradialis — a forearm muscle — paid Biceps;
    /// adductors (hip adduction machine) mapped to nil
    /// and vanished (BWS Adductors 3, Platón no row).
    /// Each now has its own bucket, BWS-shaped. What
    /// 719 deliberately does NOT change, pending
    /// Michael's call: an exercise whose primaries span
    /// two buckets still pays both in full (Patch 710
    /// rule — e.g. face pull rear-delt + traps pays
    /// Shoulders and Traps, where BWS paid Traps only,
    /// which is the remaining Shoulders 8 vs 5 gap);
    /// the flat 10-set target (BWS targets come from
    /// its program: Back 18, Forearms 11, Quads 7…);
    /// and the over-target "✓ N sets" display.
    private func coverageBucket(forCanonical name: String) -> String? {
        switch name {
        case "pec major": return "Chest"
        case "anterior deltoid", "lateral deltoid", "posterior deltoid", "shoulders":
            return "Shoulders"
        case "biceps", "brachialis": return "Biceps"
        case "brachioradialis", "forearms", "grip",
             "forearm flexors", "forearm extensors",
             "wrist flexors", "wrist extensors":
            return "Forearms"
        case "triceps": return "Triceps"
        case "traps": return "Traps"
        case "lats", "rhomboids", "upper back", "spinal erectors", "teres major":
            return "Back"
        case "adductors", "pectineus", "gracilis": return "Adductors"
        case "quadriceps": return "Quadriceps"
        case "hamstrings", "biceps femoris", "semitendinosus", "semimembranosus":
            return "Hamstrings"
        case "glutes", "gluteus medius", "gluteus minimus": return "Glutes"
        case "calves", "gastrocnemius", "soleus": return "Calves"
        case "core", "obliques", "transverse abdominis", "rectus abdominis": return "Abs"
        default: return nil
        }
    }

    private var coverage: (rows: [(name: String, count: Double)], counts: [String: Double], pct: Int) {
        let muscles = ["Chest", "Back", "Shoulders", "Biceps", "Triceps", "Quadriceps", "Hamstrings", "Glutes", "Calves", "Abs", "Traps", "Forearms", "Adductors"]
        var counts: [String: Double] = Dictionary(uniqueKeysWithValues: muscles.map { ($0, 0.0) })
        let start = muscleCoverageWeekStart(weekOffset: weekOffset, weekStartDay: weekStartDay)
        guard let end = Calendar.current.date(byAdding: .day, value: 7, to: start) else { return ([], [:], 0) }
        for session in sessions where session.date >= start && session.date < end
            && session.date.dayStart <= Date().dayStart {
            for exercise in session.exercises {
                guard let entry = ExerciseLibrary.entry(forId: exercise.exerciseId) else { continue }
                let sets = Double(exercise.sets.filter {
                    $0.isComplete && ($0.type == .working || $0.type == .drop)
                }.count)
                guard sets > 0 else { continue }
                // Patch 710 (Michael, Dec 31, 2026): primary
                // muscle only. 3 sets of incline press read
                // Chest 3, Shoulders 0, Triceps 0 — secondary
                // muscles get no half-credit, so no .5 counts.
                // Patch 466's once-per-bucket rule stays:
                // several canonical names land in the same
                // bucket (a shoulder press lists anterior +
                // lateral deltoid as primaries, both
                // "Shoulders"), so buckets are gathered in a
                // set first and each primary bucket is paid
                // the full set count exactly once. An exercise
                // with primaries in two buckets (chin-up:
                // lats + biceps) pays both, as before.
                var primaryBuckets: Set<String> = []
                for raw in entry.primaryMuscles {
                    for name in canonicalMuscleNames(for: raw) {
                        if let bucket = coverageBucket(forCanonical: name) {
                            primaryBuckets.insert(bucket)
                        }
                    }
                }
                for bucket in primaryBuckets {
                    counts[bucket, default: 0] += sets
                }
            }
        }
        // Patch 306: most-trained muscle first, so the list
        // reads top-down instead of fixed anatomy order.
        // Patch 459 (Michael, Dec 22, 2026): the list follows
        // the figure side — flipping FRONT/BACK swaps the
        // body parts beside him, like the reference flow.
        // Front: chest/shoulders/biceps/quadriceps/abs.
        // Back: back/shoulders/triceps/glutes/hamstrings/
        // calves (shoulders read from both sides). Every
        // muscle on the visible side lists, untrained ones
        // at 0 / 10, so the gaps show as rows the same way
        // they show as unlit muscles on the figure. The
        // percent complete below still counts every
        // bucket — flipping never changes the score.
        // Patch 719: Traps + Forearms join the back side,
        // Adductors the front side (BWS sides), same row
        // style; the percent counts all thirteen buckets.
        let sideMuscles = showBackFigure
            ? ["Back", "Traps", "Shoulders", "Triceps", "Forearms", "Glutes", "Hamstrings", "Calves"]
            : ["Chest", "Shoulders", "Biceps", "Quadriceps", "Adductors", "Abs"]
        let rows = sideMuscles.map { name -> (name: String, count: Double) in
            (name, counts[name] ?? 0)
        }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
        let covered: Double = muscles.reduce(0.0) { partial, name in
            partial + min(1, (counts[name] ?? 0) / 10)
        }
        let pct = Int((covered / Double(muscles.count) * 100).rounded())
        return (rows, counts, pct)
    }

    /// Patch 429/430: one soft glow per coverage bucket on
    /// the visible figure side. Patch 458: spots scale to
    /// the figure's actual size (the 50/50 column), keeping
    /// the same fractional centres on the artwork.
    /// Centres sit on the character artwork's muscles (the
    /// figure occupies x 0.122...0.878 of the canvas).
    /// Patch 464 (Michael, Dec 22, 2026): the glow is green
    /// and deepens as sets accumulate — pale mint for the
    /// first sets, volt at the 10-set target, deeper still
    /// past it, matching the segmented bar's ramp
    /// (`coverageGreen`). Strength rises with it, 0.18 at a
    /// token set to 0.60 once well past target, staying
    /// translucent over the art. Buckets with no sets draw
    /// nothing — the gap is the message.
    private func coverageHeatSpots(counts: [String: Double], width: CGFloat, height: CGFloat) -> [CoverageHeatSpot] {
        // (bucket, centre x, centre y, width, height) as
        // fractions of the figure; bilateral muscles list both
        // sides under one bucket.
        let front: [(String, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            ("Shoulders", 0.235, 0.225, 0.150, 0.080),
            ("Shoulders", 0.765, 0.225, 0.150, 0.080),
            ("Chest", 0.387, 0.259, 0.170, 0.076),
            ("Chest", 0.613, 0.259, 0.170, 0.076),
            ("Biceps", 0.225, 0.325, 0.090, 0.130),
            ("Biceps", 0.775, 0.325, 0.090, 0.130),
            ("Abs", 0.500, 0.377, 0.150, 0.140),
            ("Quadriceps", 0.394, 0.685, 0.140, 0.150),
            ("Quadriceps", 0.606, 0.685, 0.140, 0.150),
            // Patch 719: inner thigh, between the quads.
            ("Adductors", 0.462, 0.670, 0.070, 0.130),
            ("Adductors", 0.538, 0.670, 0.070, 0.130)
        ]
        let back: [(String, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            ("Shoulders", 0.235, 0.225, 0.150, 0.080),
            ("Shoulders", 0.765, 0.225, 0.150, 0.080),
            ("Back", 0.500, 0.205, 0.200, 0.080),
            ("Back", 0.387, 0.333, 0.170, 0.190),
            ("Back", 0.613, 0.333, 0.170, 0.190),
            ("Triceps", 0.225, 0.325, 0.090, 0.130),
            ("Triceps", 0.775, 0.325, 0.090, 0.130),
            ("Glutes", 0.402, 0.524, 0.150, 0.105),
            ("Glutes", 0.598, 0.524, 0.150, 0.105),
            ("Hamstrings", 0.402, 0.690, 0.140, 0.150),
            ("Hamstrings", 0.598, 0.690, 0.140, 0.150),
            ("Calves", 0.395, 0.800, 0.120, 0.150),
            ("Calves", 0.605, 0.800, 0.120, 0.150),
            // Patch 719: traps across the upper back,
            // forearms below the triceps on each arm.
            ("Traps", 0.500, 0.190, 0.220, 0.070),
            ("Forearms", 0.205, 0.430, 0.080, 0.120),
            ("Forearms", 0.795, 0.430, 0.080, 0.120)
        ]
        return (showBackFigure ? back : front).enumerated().compactMap { index, spot in
            let count = counts[spot.0] ?? 0
            guard count > 0 else { return nil }
            let fraction = min(1, count / 10)
            // Past-target sets keep deepening the green:
            // 19 sets reads visibly deeper than exactly 10.
            let over = min(0.30, max(0, count - 10) / 10 * 0.30)
            return CoverageHeatSpot(
                id: index,
                x: spot.1 * width,
                y: spot.2 * height,
                width: spot.3 * width,
                height: spot.4 * height,
                strength: min(0.62, 0.18 + 0.32 * fraction + over),
                color: coverageGreen(0.15 + 0.55 * fraction + over)
            )
        }
    }

    var body: some View {
        let blockCoverage = coverage
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: PlatonLayout.space11) {
                // Patch 158 (W4-10): 44pt hit targets — the
                // chevron glyphs are unchanged (was 30pt).
                Button { stepWeek(by: -1) } label: {
                    Image(systemName: "chevron.left")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Previous week")
                Text(weekOffset == 0 ? "This week" : "Last week")
                    .platonFont(PlatonType.body, weight: .semibold)
                Button { stepWeek(by: 1) } label: {
                    Image(systemName: "chevron.right")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Next week")
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, PlatonLayout.space4)
            HStack(spacing: PlatonLayout.gapRow) {
                // Patch 560: baseline HStack.
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(blockCoverage.pct)%")
                        .platonFont(PlatonType.sub, weight: .bold)
                    Text(" complete")
                        .platonFont(PlatonType.sub, weight: .semibold)
                }
                    .padding(.horizontal, PlatonLayout.margin)
                    .padding(.vertical, PlatonLayout.space7)
                    .background(PlatonColor.linkSoft)
                    .foregroundStyle(PlatonColor.linkLight)
                    .clipShape(Capsule())
                Spacer(minLength: 0)
                // Patch 481 (mockup 2A): target is named once,
                // in the section header summary line.
            }
            .padding(.top, PlatonLayout.gap)
            // Patch 735: target named once, essential text
            // at sub semibold.
            Text("Target 10 sets — primary muscle only.")
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, PlatonLayout.gapRow)
            // Patch 458 (mockup C, Michael's pick Dec 22,
            // 2026): 50/50 split — bars take the left half,
            // the character fills the right half at the
            // artwork's own aspect ratio. Bars, numbers,
            // glow and flip are unchanged; only the figure
            // size/placement moved.
            HStack(alignment: .top, spacing: PlatonLayout.margin) {
                VStack(alignment: .leading, spacing: 0) {
                    // Patch 459: rows are never empty — the
                    // visible side's muscles always list,
                    // untrained at 0 / 10.
                    ForEach(blockCoverage.rows, id: \.name) { row in
                        MuscleCoverageRowView(name: row.name, count: row.count)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: PlatonLayout.space2) {
                    // Patch 429/430: the figure carries the
                    // coverage itself — each muscle bucket
                    // glows green on the character, deepening
                    // with its sets like its bar (Patch 464),
                    // so untrained muscles read
                    // as gaps, not just missing rows. The
                    // artwork is Michael's character sheet
                    // figure, shirt removed, shorts kept
                    // (Dec 21, 2026); heat is masked to the
                    // artwork's own alpha so the glow never
                    // spills off the body. The flip control
                    // sits under the label, off the head.
                    ZStack {
                        Image(showBackFigure
                              ? "character-figure-back"
                              : "character-figure-front")
                            .resizable()
                            .scaledToFit()
                        GeometryReader { geo in
                            ZStack {
                                ForEach(coverageHeatSpots(counts: blockCoverage.counts, width: geo.size.width, height: geo.size.height), id: \.id) { spot in
                                    Ellipse()
                                        .fill(spot.color.opacity(spot.strength))
                                        .frame(width: spot.width, height: spot.height)
                                        .position(x: spot.x, y: spot.y)
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                            // Blur scales with the figure so
                            // the glow stays as soft as it was
                            // at 92pt wide (radius 3 there).
                            .blur(radius: geo.size.width / 92 * 3)
                        }
                        .mask(
                            Image(showBackFigure
                                  ? "character-figure-back"
                                  : "character-figure-front")
                                .resizable()
                                .scaledToFit()
                        )
                    }
                    .aspectRatio(92.0 / 192.0, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    HStack(spacing: PlatonLayout.space6) {
                        Text(showBackFigure ? "BACK" : "FRONT")
                            .platonFont(PlatonType.micro, weight: .bold)
                            .tracking(PlatonType.trackingEyebrow)
                            .foregroundStyle(PlatonColor.muted)
                        Button {
                            // Patch 569 (#12): flipping the
                            // figure ticks like a selection.
                            PlatonHaptics.selection()
                            showBackFigure.toggle()
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .platonFont(PlatonType.footnote, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                                .frame(width: 26, height: 26)
                                .background(PlatonColor.surfaceSecondary)
                                .clipShape(Circle())
                                .overlay(
                                    Circle().stroke(PlatonColor.glassLine, lineWidth: 1)
                                )
                                .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel(showBackFigure ? "Show front figure and muscles" : "Show back figure and muscles")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.top, PlatonLayout.space6)
        }
        // Patch 569 (Apple handling #6): the This/Last week
        // muscle block pages by swipe, not chevrons only —
        // the whole block tracks on the shared gesture,
        // resisting past either end of the two-week range.
        // The front/back flip button is a tap and untouched.
        .platonDaySwipe(
            canMove: { direction in
                direction < 0 ? weekOffset < 1 : weekOffset > 0
            },
            onMove: { stepWeek(by: $0) }
        )
    }

    /// Patch 569 (#6): one week step for chevron and swipe
    /// alike; direction -1 is the older week (offset 1),
    /// +1 back toward this week (offset 0). One tick when
    /// the week actually changes.
    private func stepWeek(by direction: Int) {
        let next = min(1, max(0, weekOffset - direction))
        guard next != weekOffset else { return }
        PlatonHaptics.selection()
        weekOffset = next
    }
}

/// Patch 306: one muscle-coverage summary row — name, clean
/// value, bar. Over target the bar simply sits full in volt
/// with a check and the value reads e.g. "19 sets"; under
/// target it reads "6 / 10". No "19 of 10" text. Patch 710
/// (Michael, Dec 31, 2026): counts are primary-muscle sets
/// only, so they are whole numbers — no .5 secondary shares.
/// Patch 460 (Michael, Dec 22, 2026): the bar is ten
/// segments, one per set in the target, reference-style,
/// so the empty segments are the sets left for that
/// muscle at a glance.
/// Patch 464: the coverage green ramp, shared by the
/// segmented bar and the figure glow so a muscle reads
/// the same shade in both places. `depth` 0 is pale mint
/// (first sets), about 0.7 is the app volt green (the
/// 10-set target), 1 is deep green (well past target).
/// Fixed RGB rather than a dynamic token: it always sits
/// on skin or on the bar track, in both appearances.
private func coverageGreen(_ depth: Double) -> Color {
    let t = min(1, max(0, depth))
    // Pale mint -> volt -> deep green, two lerps.
    let pale = (r: 0.62, g: 0.90, b: 0.66)
    let volt = (r: 0.20, g: 0.78, b: 0.35)
    let deep = (r: 0.02, g: 0.42, b: 0.17)
    let from = t < 0.7 ? pale : volt
    let to = t < 0.7 ? volt : deep
    let f = t < 0.7 ? t / 0.7 : (t - 0.7) / 0.3
    return Color(
        red: from.r + (to.r - from.r) * f,
        green: from.g + (to.g - from.g) * f,
        blue: from.b + (to.b - from.b) * f
    )
}

/// Patch 429: one coverage glow inside the muscle figure.
private struct CoverageHeatSpot {
    var id: Int
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
    var strength: Double
    var color: Color
}

private struct MuscleCoverageRowView: View {
    var name: String
    var count: Double
    /// Patch 560: wrap at accessibility sizes (see
    /// `AnalysisSectionDisclosure`).
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var targetMet: Bool { count >= 10 }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space5) {
            HStack(spacing: PlatonLayout.space6) {
                Text(name)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.85)
                Spacer(minLength: 0)
                if targetMet {
                    Image(systemName: "checkmark.circle.fill")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.volt)
                }
                // Patch 735: "5 of 10 sets" / "12 of 10 sets
                // · 2 over" in words, never a bare fraction.
                Text(count > 10
                    ? "\(count.cleanNumber) of 10 sets · \((count - 10).cleanNumber) over"
                    : "\(count.cleanNumber) of 10 sets")
                    .platonFont(PlatonType.sub, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(targetMet ? PlatonColor.volt : PlatonColor.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            // Patch 460: ten segments, one per target set.
            // Each segment fills by clamp(count - index), so
            // over-target counts sit all-full and can never
            // overflow. Empty segments = sets left.
            HStack(spacing: PlatonLayout.space3) {
                ForEach(0..<10, id: \.self) { index in
                    let fill = min(1, max(0, count - Double(index)))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: PlatonLayout.radius5, style: .continuous)
                                .fill(PlatonColor.remainder)
                            // Patch 464: each segment is a
                            // deeper green than the one before
                            // it, and sets past the target
                            // deepen the whole bar further —
                            // the same ramp as the figure glow.
                            RoundedRectangle(cornerRadius: PlatonLayout.radius5, style: .continuous)
                                .fill(coverageGreen(
                                    0.15 + 0.55 * Double(index + 1) / 10
                                    + min(0.30, max(0, count - 10) / 10 * 0.30)
                                ))
                                .frame(width: geo.size.width * CGFloat(fill))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radius5, style: .continuous))
                    }
                    .frame(height: 16)
                }
            }
        }
        .padding(.vertical, PlatonLayout.space7)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(count.cleanNumber) sets\(targetMet ? ", target met" : " of 10, \((10 - count).cleanNumber) sets left")")
    }
}

// MARK: - Workouts destination page (F38)

/// Patch 306: collapsible summary sections instead of
/// everything expanded at once ("too much going on").
/// History and Personal Records open by default. Patch 466
/// (Michael, Dec 22, 2026): Muscle Coverage is always
/// expanded — no tap to open it.
/// Order: HISTORY, PERSONAL RECORDS, MUSCLE COVERAGE.
/// (Patch 456: Volume Trend removed at Michael's call.)
/// Each section is an AnyView boundary (stack-depth rule).
struct WorkoutsAnalysisView: View {
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    /// Patch 468: the coverage week follows Settings →
    /// Week starts on (`profile.weekStart`).
    @Query private var profiles: [Profile]
    private var weekStartDay: WeekStart { profiles.first?.weekStart ?? .monday }

    var onOpenExerciseHistory: (String, String) -> Void

    @State private var muscleWeekOffset = 0
    @State private var showBackFigure = false
    @State private var historyExpanded = true
    @State private var recordsExpanded = true

    /// Patch 466: the exact window the coverage counts,
    /// named in the section summary so "this week" is
    /// never a guess. Patch 468: the window starts on
    /// the Settings week-start day, so it reads e.g.
    /// "Mon, Dec 21 – Sun, Dec 27" or "Sun, Dec 20 – Sat,
    /// Dec 26 · target 10 sets per muscle".
    private var muscleWeekSummary: String {
        let start = muscleCoverageWeekStart(weekOffset: muscleWeekOffset, weekStartDay: weekStartDay)
        let end = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
        let label = { (date: Date) in
            date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return "\(label(start)) – \(label(end)) · target 10 sets per muscle"
    }

    private var finishedSessions: [WorkoutSession] {
        // Patch 206 (F156/F192): empty and future-dated sessions
        // feed NO analysis section.
        sessions.filter { !$0.exercises.isEmpty && $0.date.dayStart <= Date().dayStart }
    }

    private var lastCompleted: WorkoutSession? { finishedSessions.first }

    private var previousSameName: WorkoutSession? {
        guard let last = lastCompleted else { return nil }
        return finishedSessions.dropFirst().first { $0.workoutName == last.workoutName }
    }

    var body: some View {
        // Patch 399: hoist — `finishedSessions` re-filtered
        // all history on each of ~10 accesses in this body,
        // and last/previous each re-derived it again.
        let finished = finishedSessions
        let last = finished.first
        let previous = last.flatMap { last in
            finished.dropFirst().first { $0.workoutName == last.workoutName }
        }
        return VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if finished.isEmpty {
                // Patch 535: proper empty state.
                PlatonEmptyState(
                    icon: "dumbbell",
                    title: "No finished workouts yet",
                    message: "Finish a workout and your history, personal records, and muscle coverage will show up here."
                )
            } else {
                AnyView(AnalysisSectionDisclosure(
                    title: "HISTORY",
                    summary: last.map {
                        "\(finished.count) workout\(finished.count == 1 ? "" : "s") · last \($0.workoutName)"
                    } ?? "\(finished.count) workout\(finished.count == 1 ? "" : "s")",
                    isExpanded: $historyExpanded,
                    content: AnyView(VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        if let last = last {
                            AnyView(LastCompletedCardView(session: last, previousSession: previous))
                        }
                        // Patch 481 (mockup 1A): hero stays,
                        // the list starts at the next workout
                        // — the latest is not shown twice.
                        if finished.count > 1 {
                            AnyView(RecentWorkoutsListView(sessions: Array(finished.dropFirst())))
                        }
                    })
                ))
                AnyView(AnalysisSectionDisclosure(
                    title: "PERSONAL RECORDS",
                    summary: "Exercise progress chart",
                    isExpanded: $recordsExpanded,
                    content: AnyView(ExerciseProgressSectionView(
                        sessions: finished,
                        onOpenExerciseHistory: onOpenExerciseHistory
                    ))
                ))
                AnyView(AnalysisSectionDisclosure(
                    title: "MUSCLE COVERAGE",
                    summary: muscleWeekSummary,
                    isExpanded: .constant(true),
                    alwaysExpanded: true,
                    content: AnyView(MuscleFigureBlockView(
                        sessions: finished,
                        weekStartDay: weekStartDay,
                        weekOffset: $muscleWeekOffset,
                        showBackFigure: $showBackFigure
                    ))
                ))
            }
        }
        .platonPushedPage()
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
        return "\(display.cleanNumber) \(isMetric ? "kg" : "lbs")·reps"
    }

    private var matching: [WorkoutSession] {
        sessions.filter {
            $0.date.dayStart <= Date().dayStart
                && $0.exercises.contains { $0.exerciseId == exerciseId }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if matching.isEmpty {
                // Patch 535: proper empty state.
                PlatonEmptyState(
                    icon: "clock.arrow.circlepath",
                    title: "No logged sessions yet",
                    message: "Sessions where you trained this exercise will show up here."
                )
            } else {
                ForEach(matching) { session in
                    // Patch 206 (F199): duplicate entries read together.
                    let entries = session.exercises.filter { $0.exerciseId == exerciseId }
                    if !entries.isEmpty {
                        let allSets = entries.flatMap(\.sets)
                        let counting = allSets.filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }
                        let volume = counting.reduce(0) { $0 + $1.weight * Double($1.reps) }
                        PlatonCard(density: .flat, flatFill: PlatonColor.surfaceSecondary, verticalPadding: 14, horizontalPadding: 16) {
                            VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                                HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space10) {
                                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                                        Text(session.workoutName)
                                            .platonFont(PlatonType.body, weight: .semibold)
                                        Text(session.date, style: .date)
                                            .platonFont(PlatonType.footnote, weight: .medium)
                                            .foregroundStyle(PlatonColor.muted)
                                    }
                                    Spacer()
                                    Text(volumeText(volume))
                                        .platonFont(PlatonType.sub, weight: .semibold)
                                        .monospacedDigit()
                                        .foregroundStyle(PlatonColor.muted)
                                }
                                ForEach(Array(allSets.enumerated()), id: \.offset) { _, set in
                                    HStack(spacing: PlatonLayout.gapRow) {
                                        // Patch 206 (F157): set weight in
                                        // the preference unit, labelled.
                                        Text("\((isMetric ? lbsToKg(set.weight) : set.weight).cleanNumber) \(isMetric ? "kg" : "lbs") × \(set.reps)")
                                            .platonFont(PlatonType.sub, weight: .semibold)
                                            .monospacedDigit()
                                        if set.type != .working {
                                            Text(set.type.rawValue)
                                                .platonFont(PlatonType.footnote, weight: .medium)
                                                .foregroundStyle(PlatonColor.muted)
                                        }
                                        Spacer()
                                        if !set.isComplete {
                                            Text("not completed")
                                                .platonFont(PlatonType.footnote, weight: .medium)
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
