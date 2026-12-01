import Foundation
import SwiftUI
import SwiftData

/// The change a confirmed suggestion applies to the saved program
/// template. Nil on a row means advice only: Confirm records the
/// decision and changes nothing.
enum OptimizationChange: Equatable {
    case addSet
    case shiftRepRange
    case swapVariation
    case tempoPause
}

struct OptimizationRow: Identifiable {
    let id = UUID()
    let exerciseId: String
    let exerciseName: String
    let suggestion: String
    var change: OptimizationChange?
    /// Info rows (still building data) show no Confirm/Keep buttons.
    var showsDecisionButtons: Bool = true

    /// Stable decision identity (Patch 31, UM-30): exercise +
    /// suggestion + change — never the fresh UUID, so a re-render
    /// cannot resurrect Confirm/Keep buttons after a decision.
    var decisionKey: String {
        "\(exerciseId)|\(suggestion)|\(String(describing: change))"
    }

    init(exerciseId: String, exerciseName: String, suggestion: String, change: OptimizationChange? = nil, showsDecisionButtons: Bool = true) {
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.suggestion = suggestion
        self.change = change
        self.showsDecisionButtons = showsDecisionButtons
    }
}

/// Shown on every 4th completion of a workout. Nothing changes
/// without confirmation: each suggestion needs Confirm, or
/// "Keep as is" leaves the exercise untouched. Pushed page
/// (PATCH24-MENU): no own NavigationStack — the caller presents
/// this inside its flow's single NavigationStack. Confirmed changes
/// apply to the saved program, so the next session of the workout
/// carries them; with no saved program, Confirm only records the
/// decision and the sheet says so (see `hasSavedProgram`).
struct QuickOptimizationsView: View {
    var workoutName: String
    var summary: String?
    var rows: [OptimizationRow]
    /// Whether a saved program exists for confirmed changes to
    /// apply to. False renders the no-program line below, so
    /// Confirm is never read as changing anything.
    var hasSavedProgram: Bool = true
    var onDecision: (OptimizationRow, Bool) -> Void

    /// Recorded sessions, read-only (W-51 `.qb` best line).
    /// The view never writes sessions.
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]

    @State private var decided: Set<String> = []
    /// Which way each recorded decision went (true = Confirm).
    /// The reference shows one of two distinct notes after a
    /// decision (JS `qoMarkDecided`, L38131–38133) — the note
    /// depends on the decision, so the outcome is stored
    /// alongside the decided key.
    @State private var decisionOutcomes: [String: Bool] = [:]

    /// Best completed working/drop set per exercise, over this
    /// workout's own recorded sessions only (other workout
    /// names excluded). Ranked by estimated 1RM, matching the
    /// PR/comparison pairing elsewhere.
    private var bestSetByExercise: [String: (weight: Double, reps: Int)] {
        var bests: [String: (weight: Double, reps: Int, oneRM: Double)] = [:]
        for session in sessions where session.workoutName == workoutName {
            for exercise in session.exercises {
                for set in exercise.sets where set.isComplete && (set.type == .working || set.type == .drop) {
                    let value = estimated1RM(weight: set.weight, reps: set.reps)
                    if value > (bests[exercise.exerciseId]?.oneRM ?? 0) {
                        bests[exercise.exerciseId] = (set.weight, set.reps, value)
                    }
                }
            }
        }
        return bests.mapValues { (weight: $0.weight, reps: $0.reps) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                if let summary {
                    Text(summary)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                }
                Text("Suggestions for \(workoutName). Nothing changes unless you confirm it.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                if !hasSavedProgram {
                    Text("No program is saved, so confirming a suggestion changes nothing — it only records your decision.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }

            if rows.isEmpty {
                PlatonEmptyState(message: "No optimizations to suggest right now.", systemImage: "checkmark.circle")
            } else {
                ForEach(rows) { row in
                    // `.qo-row` (W-51): surface/line r18, 14/16
                    // padding, margin-top 12 (the parent stack's
                    // gap). Local geometry — NOT `PlatonCard`,
                    // so the shared card never stacks onto it.
                    // Type split: `.qn` 700/16; `.qb` muted
                    // 14/500 ("Best: W lb × R", omitted when no
                    // completed best exists — building-data
                    // rows); `.qs` 600/14, 1.5 line-height,
                    // 10pt top margin. The summary/intro texts
                    // above are unchanged.
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.exerciseName)
                            .font(.system(size: PlatonType.body, weight: .bold))
                        if let best = bestSetByExercise[row.exerciseId] {
                            Text("Best: \(best.weight.cleanNumber) lb × \(best.reps)")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.top, 2)
                        }
                        Text(row.suggestion)
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .lineSpacing(3)
                            .padding(.top, 10)
                        if row.showsDecisionButtons {
                            // `.qo-btns` (W-52): gap 10, 12pt top
                            // margin; buttons flex 1, 46pt
                            // min-height, r99, 700/14 (Confirm =
                            // link-bg, no border; Keep = surface-2
                            // + line border). DISTINCT local
                            // styles — no shared button
                            // composition, so no 52pt/700
                            // stacking. After a decision the
                            // buttons stay, DISABLED at opacity
                            // 0.55 (`.qo-btns button:disabled`,
                            // L2875), with one of two distinct
                            // notes below — never removed, never
                            // the single generic note.
                            HStack(spacing: 10) {
                                Button("Confirm") {
                                    onDecision(row, true)
                                    decided.insert(row.decisionKey)
                                    decisionOutcomes[row.decisionKey] = true
                                }
                                .font(.system(size: PlatonType.sub, weight: .bold))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(PlatonGradient.primaryButton)
                                .foregroundStyle(PlatonColor.buttonInk)
                                .clipShape(Capsule())
                                Button("Keep as is") {
                                    onDecision(row, false)
                                    decided.insert(row.decisionKey)
                                    decisionOutcomes[row.decisionKey] = false
                                }
                                .font(.system(size: PlatonType.sub, weight: .bold))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(PlatonColor.surfaceSecondary)
                                .foregroundStyle(PlatonColor.text)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(PlatonColor.line, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(decided.contains(row.decisionKey))
                            .opacity(decided.contains(row.decisionKey) ? 0.55 : 1)
                            .padding(.top, 12)
                        }
                        if decided.contains(row.decisionKey) {
                            // `.qo-done-note` (W-52): volt 700/14,
                            // 12pt top margin. Wording is the
                            // `qoMarkDecided` pair (L38131–38133),
                            // chosen by the recorded outcome.
                            Text(decisionOutcomes[row.decisionKey] == true
                                ? "Confirmed — this change applies from today's workout."
                                : "Kept as is — your plan is unchanged.")
                                .font(.system(size: PlatonType.sub, weight: .bold))
                                .foregroundStyle(PlatonColor.volt)
                                .padding(.top, 12)
                        }
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(PlatonColor.line, lineWidth: 1))
                }
            }

        }
        .padding(PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Patch 31 (UH-1): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper; the Done toolbar item is removed
        // (UM-22) — this is a pushed page, so the chrome bar's
        // back circle is the exit.
        .platonSheetTopChrome(title: "Quick optimizations")
    }
}

// MARK: - Shared review computation
//
// One implementation serves both the automatic review (after a 4th
// completion, from the live workout) and the Progress Reviews list:
// the Logic plateau check over a workout's completions, with one
// suggested tweak per plateaued exercise and info rows for
// exercises still building data.

/// Best working/drop 1RM per exercise for one completion.
/// Only COMPLETED sets feed the best: `bestWorkingSet`'s tuple has
/// no completeness field, so unticked sets are filtered out here,
/// at the call site, before the call. An unticked set never sets
/// a plateau baseline.
private func bestsForCompletion(_ exercises: [LoggedExercise], completionIndex: Int) -> [ExerciseBest] {
    exercises.compactMap { exercise in
        let completed = exercise.sets.filter(\.isComplete)
        guard let best = bestWorkingSet(sets: completed.map { (weight: $0.weight, reps: $0.reps, type: $0.type) }) else { return nil }
        return (exerciseId: exercise.exerciseId, bestSet1RM: estimated1RM(weight: best.weight, reps: best.reps), completionIndex: completionIndex)
    }
}

/// Review rows + summary for a workout. `priorSessions` are the
/// recorded sessions of this workout name, oldest first, excluding
/// any session under review. `currentExercises` is the session just
/// finished (empty when reviewing from the list). `program` supplies
/// the template for tweak suggestions when one is saved. `weekday`
/// is the Calendar weekday of the session(s) under review when
/// known, so template matching can follow the program day for that
/// weekday instead of the workout name alone (names get renamed;
/// weekdays do not). Callers without a weekday get name matching.
func plateauReviewRows(
    workoutName: String,
    priorSessions: [WorkoutSession],
    currentExercises: [LoggedExercise],
    program: TrainingProgram?,
    weekday: Int? = nil
) -> (summary: String?, rows: [OptimizationRow]) {
    var completions: [[ExerciseBest]] = priorSessions.enumerated().map { index, session in
        bestsForCompletion(session.exercises, completionIndex: index)
    }
    if !currentExercises.isEmpty {
        completions.append(bestsForCompletion(currentExercises, completionIndex: priorSessions.count))
    }
    let result = plateauedExercises(completions: completions)
    let library = ExerciseLibrary.loadAll()
    var rows: [OptimizationRow] = []
    for exerciseId in result.plateaued {
        let name = library.first { $0.id == exerciseId }?.name ?? exerciseId
        let (text, change) = optimizationSuggestion(for: exerciseId, workoutName: workoutName, program: program, weekday: weekday)
        rows.append(OptimizationRow(exerciseId: exerciseId, exerciseName: name, suggestion: text, change: change))
    }
    // Building-data counts use RECENT completions only (the last 4
    // completions, matching the plateau definition), not the exercise's
    // all-time total: an exercise absent recently must not read as
    // "6 of the last 10".
    let recentIndices = Set((0..<completions.count).suffix(4))
    let recentWindow = min(4, completions.count)
    for exerciseId in result.buildingData {
        let name = library.first { $0.id == exerciseId }?.name ?? exerciseId
        let count = Set(completions.flatMap { $0 }.filter { $0.exerciseId == exerciseId && recentIndices.contains($0.completionIndex) }.map(\.completionIndex)).count
        rows.append(OptimizationRow(
            exerciseId: exerciseId, exerciseName: name,
            suggestion: "Still building data — logged in \(count) of the last \(recentWindow) completions. No change suggested yet.",
            change: nil, showsDecisionButtons: false
        ))
    }

    var summary: String?
    if completions.count >= 4 {
        // "Improving" counts ONLY exercises whose recent best
        // actually beat the prior benchmark, under the same block
        // rule as the plateau check (including the exactly-4
        // split-half case). Exercises in neither list — e.g. ones
        // missing a recent completion — are not improving.
        let allIds = Set(completions.flatMap { $0 }.map(\.exerciseId))
        let improving = allIds.filter { recentBestBeatsPriorBenchmark(exerciseId: $0, completions: completions) }.count
        if improving == 0 && result.plateaued.isEmpty {
            summary = nil
        } else if result.plateaued.isEmpty {
            summary = "\(improving) exercise\(improving == 1 ? " is" : "s are") clearly improving. No changes needed."
        } else {
            summary = "\(improving) exercise\(improving == 1 ? " is" : "s are") clearly improving. \(result.plateaued.count) could use a little attention."
        }
        // Exactly 4 completions: the verdict is the split-half
        // early signal (first half = benchmark, second half =
        // recent), so label it as such in the UI text rather
        // than presenting it as a full-block comparison.
        if completions.count == 4, let text = summary {
            summary = "Early signal: " + text
        }
    }
    return (summary, rows)
}

/// Whether an exercise's recent best beat its prior benchmark,
/// mirroring `plateauedExercises` exactly: the recent block is
/// the four highest completion indices across ALL exercises
/// (the global union), the exercise must appear in all four,
/// the prior block is everything before them when one exists,
/// otherwise the exactly-4 split-half comparison (first half =
/// benchmark, second half = recent). Anything else is not
/// "clearly improving" — in particular an exercise with four
/// appearances of its own that missed recent completions is
/// not improving under the plateau rule, and must not be
/// counted here. (The union is built from bests only, exactly
/// as in `plateauedExercises`: a completion with no completed
/// working/drop bests contributes no index to either.)
private func recentBestBeatsPriorBenchmark(exerciseId: String, completions: [[ExerciseBest]]) -> Bool {
    var byIndex: [Int: Double] = [:]
    for completion in completions {
        for best in completion where best.exerciseId == exerciseId {
            byIndex[best.completionIndex] = max(byIndex[best.completionIndex] ?? best.bestSet1RM, best.bestSet1RM)
        }
    }
    guard byIndex.count >= 4 else { return false }
    let allIndices = Set(completions.flatMap { $0 }.map(\.completionIndex))
    let recentIndices = Set(allIndices.sorted().suffix(4))
    guard recentIndices.count == 4, recentIndices.allSatisfy({ byIndex[$0] != nil }) else { return false }
    let recentMax = recentIndices.compactMap { byIndex[$0] }.max() ?? 0
    let priorValues = byIndex.filter { !recentIndices.contains($0.key) }.map { $0.value }
    if let priorMax = priorValues.max() {
        return recentMax > priorMax
    }
    // Exactly 4 completions: split-half benchmark.
    let ordered = byIndex.keys.sorted()
    guard ordered.count == 4, Set(ordered) == recentIndices else { return false }
    let priorHalfMax = ordered.prefix(2).compactMap { byIndex[$0] }.max() ?? 0
    let recentHalfMax = ordered.suffix(2).compactMap { byIndex[$0] }.max() ?? 0
    return recentHalfMax > priorHalfMax
}

/// Template exercise for a suggestion, matched by program-day
/// WEEKDAY first (derived from session dates when the caller
/// knows it), falling back to the workout NAME. Renaming a day
/// in the week editor orphans name matches; the weekday survives
/// a rename. Returns nil when no day/exercise matches.
private func templateExercise(for exerciseId: String, workoutName: String, program: TrainingProgram?, weekday: Int?) -> ProgramExercise? {
    guard let program else { return nil }
    if let weekday,
       let day = program.days.first(where: { $0.weekday == weekday }),
       let match = day.exercises.first(where: { $0.exerciseId == exerciseId }) {
        return match
    }
    return program.days
        .first { $0.workoutName == workoutName }?
        .exercises.first { $0.exerciseId == exerciseId }
}

/// One suggested tweak for a plateaued exercise, from the program
/// template when one exists: add a set while the template is under
/// 5 sets, shift the rep range down (heavier) when the range is
/// wide enough, a tempo pause for narrow ranges at 5+ sets, else a
/// variation swap when one exists for the same muscle. When a
/// program exists but no template matches (renamed day, no
/// weekday fallback), the row says so visibly instead of the
/// Confirm silently changing nothing.
func optimizationSuggestion(for exerciseId: String, workoutName: String, program: TrainingProgram?, weekday: Int? = nil) -> (String, OptimizationChange) {
    // No saved program: the suggestion is advice only. Say so in
    // the row itself (the sheet's no-program line says so too),
    // instead of promising a template change that Confirm
    // cannot make.
    if program == nil {
        return ("Add a set next time. No program is saved, so confirming only records your decision and changes nothing.", .addSet)
    }
    let template = templateExercise(for: exerciseId, workoutName: workoutName, program: program, weekday: weekday)
    if program != nil, template == nil {
        return ("No matching program template for this workout — the day may have been renamed. Confirm only records the decision; nothing will change.", .addSet)
    }
    if let template, template.sets < 5 {
        return ("Add a set — \(template.sets) sets becomes \(template.sets + 1) next time.", .addSet)
    }
    if let template, template.repRangeUpper - template.repRangeLower >= 4 {
        return ("Shift the rep range down to \(max(3, template.repRangeLower - 2))–\(max(3, template.repRangeUpper - 2)) and go heavier.", .shiftRepRange)
    }
    if let template, template.sets >= 5 {
        return ("Add a 2-second pause at the hardest point of each rep.", .tempoPause)
    }
    let library = ExerciseLibrary.loadAll()
    if let current = library.first(where: { $0.id == exerciseId }),
       alternativeExercise(for: current) != nil {
        return ("Swap the variation — try a different \(current.primaryMuscles.first ?? "movement") exercise next time.", .swapVariation)
    }
    return ("Add a set next time.", .addSet)
}

/// A different library exercise sharing the first primary muscle,
/// preferring the same equipment kind.
func alternativeExercise(for current: ExerciseEntry) -> String? {
    let library = ExerciseLibrary.loadAll()
    let muscle = current.primaryMuscles.first?.lowercased() ?? ""
    let kind = equipmentKind(forEquipment: current.equipment)
    let sameMuscle = library.filter {
        $0.id != current.id && $0.primaryMuscles.joined(separator: " ").lowercased().contains(muscle)
    }
    return (sameMuscle.first { equipmentKind(forEquipment: $0.equipment) == kind } ?? sameMuscle.first)?.id
}

/// Applies a confirmed suggestion to the saved program template
/// for the workout, so the next session carries the change. With
/// no saved program (or no matching day/exercise) it changes
/// nothing: Confirm only records the decision, and the row text
/// says so when a program exists but no template matches. Day
/// matching is weekday-first (see `templateExercise`), falling
/// back to the workout name. Add-a-set never pushes a template
/// past 5 sets, and a tempo pause APPENDS to an existing note
/// instead of overwriting it (re-confirming never stacks the
/// same cue twice). Returns whether a change was actually
/// applied, so callers mark a review block consumed only when
/// something changed: a no-match Confirm must not consume the
/// block. A variation swap carries the new exercise's default
/// rep range (when it has one), instead of keeping the old
/// exercise's range on the new variation.
@discardableResult
func applyOptimizationChange(_ change: OptimizationChange, row: OptimizationRow, workoutName: String, program: TrainingProgram?, context: ModelContext, weekday: Int? = nil) -> Bool {
    guard let program else { return false }
    var days = program.days
    var dayIndex: Int?
    if let weekday {
        dayIndex = days.firstIndex { $0.weekday == weekday && $0.exercises.contains { $0.exerciseId == row.exerciseId } }
    }
    if dayIndex == nil {
        dayIndex = days.firstIndex { $0.workoutName == workoutName && $0.exercises.contains { $0.exerciseId == row.exerciseId } }
    }
    if dayIndex == nil {
        dayIndex = days.firstIndex { $0.workoutName == workoutName }
    }
    guard let dayIndex,
          let exerciseIndex = days[dayIndex].exercises.firstIndex(where: { $0.exerciseId == row.exerciseId })
    else { return false }
    let before = days[dayIndex].exercises[exerciseIndex]
    switch change {
    case .addSet:
        days[dayIndex].exercises[exerciseIndex].sets = min(5, days[dayIndex].exercises[exerciseIndex].sets + 1)
    case .shiftRepRange:
        days[dayIndex].exercises[exerciseIndex].repRangeLower = max(3, days[dayIndex].exercises[exerciseIndex].repRangeLower - 2)
        days[dayIndex].exercises[exerciseIndex].repRangeUpper = max(
            days[dayIndex].exercises[exerciseIndex].repRangeLower,
            days[dayIndex].exercises[exerciseIndex].repRangeUpper - 2
        )
    case .swapVariation:
        if let current = ExerciseLibrary.loadAll().first(where: { $0.id == row.exerciseId }),
           let alternative = alternativeExercise(for: current) {
            days[dayIndex].exercises[exerciseIndex].exerciseId = alternative
            if let replacement = ExerciseLibrary.loadAll().first(where: { $0.id == alternative }),
               let range = defaultRepRange(for: replacement) {
                days[dayIndex].exercises[exerciseIndex].repRangeLower = range.lowerBound
                days[dayIndex].exercises[exerciseIndex].repRangeUpper = range.upperBound
            }
        }
    case .tempoPause:
        let cue = "Add a 2-second pause at the hardest point of each rep."
        let existing = days[dayIndex].exercises[exerciseIndex].note ?? ""
        if existing.isEmpty {
            days[dayIndex].exercises[exerciseIndex].note = cue
        } else if !existing.contains(cue) {
            days[dayIndex].exercises[exerciseIndex].note = existing + " " + cue
        }
    }
    // Nothing changed (at the add-set cap, no variation found, no
    // rep range for the replacement, cue already present, or a
    // shift that floors to the same range): do not save, and
    // report not-applied so the block stays unconsumed.
    guard days[dayIndex].exercises[exerciseIndex] != before else { return false }
    program.days = days
    try? context.save()
    return true
}

// MARK: - Review-consumed markers (C-5 seam)
//
// Shared by the live-workout review flow (this file) and the
// Progress Reviews list (ProgramViews, another worker's file):
// a review block is one workout name at one completion count
// (every 4th completion). Once a block's decisions have been
// applied, the block is consumed and must not be re-confirmable.
// Backed by the standard UserDefaults store — the same store
// @AppStorage reads and writes — because @AppStorage cannot back
// free functions; the key namespace is `platon.reviewConsumed…`
// either way. These helpers only record/check; the callers decide
// when a block counts as consumed.
//
// Known limitation (flagged, not redesigned): the key is global
// by workout name + count — it carries no program identity and
// survives program/session deletion, so a same-named workout in
// a different program (or after a fresh start) can read as
// already reviewed. Renaming a workout defeats the marker the
// other way. Per-row consumption is likewise impossible under
// this scheme: the first applied Confirm consumes the whole
// block. Any per-program/per-row scheme needs a key change.

private let reviewConsumedDefaultsKey = "platon.reviewConsumedBlockKeys"

/// Stable key for one review block: workout name + completion count.
public func reviewBlockKey(workoutName: String, count: Int) -> String {
    "\(workoutName.trimmingCharacters(in: .whitespacesAndNewlines))#\(count)"
}

/// Whether this review block has already been consumed.
public func isReviewConsumed(workoutName: String, count: Int) -> Bool {
    let key = reviewBlockKey(workoutName: workoutName, count: count)
    let stored = UserDefaults.standard.stringArray(forKey: reviewConsumedDefaultsKey) ?? []
    return stored.contains(key)
}

/// Marks this review block consumed. Idempotent: marking twice
/// stores the key once.
public func markReviewConsumed(workoutName: String, count: Int) {
    let key = reviewBlockKey(workoutName: workoutName, count: count)
    var stored = UserDefaults.standard.stringArray(forKey: reviewConsumedDefaultsKey) ?? []
    if !stored.contains(key) {
        stored.append(key)
        UserDefaults.standard.set(stored, forKey: reviewConsumedDefaultsKey)
    }
}
