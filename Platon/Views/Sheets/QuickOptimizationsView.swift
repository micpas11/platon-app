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
    /// Rows without decision buttons (e.g. read-only rows in the
    /// Progress Reviews list) show no Confirm/Keep buttons.
    var showsDecisionButtons: Bool = true
    /// The recent block's best set for this exercise, from
    /// `qoAnalysis` (the reference `.qb` "Best:" line, L38096–
    /// L38098). Nil when the row was built without an analysis
    /// best — the view falls back to its session-wide best.
    var bestWeight: Double?
    var bestReps: Int?
    /// The variation a swap suggestion names, chosen by
    /// `qoSuggestion`'s deterministic rotation. Nil for
    /// non-swap rows. Carried so Confirm applies exactly the
    /// exercise the row text names (the reference `apply`
    /// closure captures the same alternative).
    var swapTargetId: String?

    /// Stable decision identity (Patch 31, UM-30): exercise +
    /// suggestion + change — never the fresh UUID, so a re-render
    /// cannot resurrect Confirm/Keep buttons after a decision.
    var decisionKey: String {
        "\(exerciseId)|\(suggestion)|\(String(describing: change))"
    }

    init(exerciseId: String, exerciseName: String, suggestion: String, change: OptimizationChange? = nil, showsDecisionButtons: Bool = true, bestWeight: Double? = nil, bestReps: Int? = nil, swapTargetId: String? = nil) {
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.suggestion = suggestion
        self.change = change
        self.showsDecisionButtons = showsDecisionButtons
        self.bestWeight = bestWeight
        self.bestReps = bestReps
        self.swapTargetId = swapTargetId
    }
}

/// The Quick Optimizations check-in (reference `openQO`,
/// index.html L38084–L38109). Gates at START: the Start action
/// presents this sheet first when `qoStartGate` fires, and the
/// sticky "Start workout" footer dismisses it and then starts
/// the live session (the footer renders only when
/// `onStartWorkout` is supplied — the Progress Reviews reuse
/// passes none and gets no footer). Nothing changes without
/// confirmation: each suggestion needs Confirm, or "Keep as is"
/// leaves the exercise untouched. Confirmed changes apply to
/// the saved program, so the next session of the workout
/// carries them.
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the
/// caller presents this inside its flow's single NavigationStack.
/// The chrome title is "{name} Check-in" (reference `qo-title`,
/// L38087). The `summary` and `hasSavedProgram` parameters are
/// accepted for existing call sites but no longer rendered:
/// the reference body is the kicker + `dname` header + set-notes
/// + building-data footer note, with no summary/intro/no-program
/// lines and no empty state.
struct QuickOptimizationsView: View {
    var workoutName: String
    var summary: String?
    var rows: [OptimizationRow]
    /// Whether a saved program exists for confirmed changes to
    /// apply to. Accepted for existing call sites; the
    /// no-program line is removed per the reference body, so
    /// this no longer renders anything.
    var hasSavedProgram: Bool = true
    /// Exercises still building data (fewer than 4 appearances),
    /// from `qoAnalysis`: rendered only as the footer note
    /// ("N newer exercise(s) …"), never as rows.
    var buildingCount: Int = 0
    /// Start-gate footer action: dismisses this sheet and then
    /// starts the live session. Nil when the view is reused
    /// outside the start gate (Progress Reviews), where no
    /// "Start workout" footer exists.
    var onStartWorkout: (() -> Void)? = nil
    /// Patch 279 (QA W9): returns whether the decision
    /// took effect (Confirm applied / Keep recorded).
    var onDecision: (OptimizationRow, Bool) -> Bool

    /// Recorded sessions, read-only (fallback for the `.qb` best
    /// line only). The view never writes sessions.
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]

    @State private var decided: Set<String> = []
    /// Which way each recorded decision went (true = Confirm).
    /// The reference shows one of two distinct notes after a
    /// decision (JS `qoMarkDecided`, L38131–38133) — the note
    /// depends on the decision, so the outcome is stored
    /// alongside the decided key.
    @State private var decisionOutcomes: [String: Bool] = [:]
    @State private var failedDecisions: Set<String> = []

    /// Best counting set per exercise, over this workout's
    /// own recorded sessions only (other workout names
    /// excluded), on the Patch 678 history engine
    /// (Patch 684: canonical ids, duplicate cards merged,
    /// nothing after today, no 0-load best on a loaded
    /// lift). FALLBACK ONLY: rows built by `qoCheckIn`
    /// carry their analysis best (recent-block best, per
    /// `qoAnalysis`), which the view prefers. This
    /// fallback spans all sessions, not the recent block
    /// — FLAGGED, not silently equivalent. Keyed by
    /// canonical id, matching the rows `qoCheckIn` builds.
    private var bestSetByExercise: [String: (weight: Double, reps: Int)] {
        exerciseBestSetByExercise(
            sessions: sessions, workoutName: workoutName)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // `.pg-kicker` (L2031): faint 12/700, 0.06em
                    // tracking, uppercase; inline margin-top 18
                    // in `openQO` (L38090).
                    Text("Based on your last 4 workouts")
                        .platonEyebrow()
                        .textCase(.uppercase)
                        .padding(.top, PlatonLayout.gap)
                    // `.dname` (L900–901): 20/700, −0.02em,
                    // line-height 1.2; inline margin-top 8 in
                    // `openQO` (L38092/L38099). The count span
                    // is `.qo-count` link color (L2866).
                    // Patch 145 (F84): the "Everything is
                    // progressing" heading shows ONLY when
                    // there are no building-data rows either.
                    // `rows.isEmpty` alone is not enough: with
                    // building exercises and no exercise at 4
                    // appearances, nothing has been judged yet,
                    // so the heading says "Still building data"
                    // and the footer note below carries the
                    // count. The heading copy change is
                    // rendering only; no threshold changes.
                    if rows.isEmpty && buildingCount == 0 {
                        Text("Everything is progressing — nothing changes")
                            .platonFont(PlatonType.title2, weight: .bold)
                            .tracking(PlatonType.trackingValue)
                            .padding(.top, PlatonLayout.space8)
                        // `.set-note` (L1082): faint 14/500,
                        // line-height 1.45. Verbatim from
                        // `openQO` (L38099–L38100).
                        Text("Every exercise in this workout beat or matched its benchmark over the last 4 workouts, so your plan stays exactly as it is.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .lineSpacing(3)
                            .foregroundStyle(PlatonColor.muted)
                    } else if rows.isEmpty {
                        Text("Still building data")
                            .platonFont(PlatonType.title2, weight: .bold)
                            .tracking(PlatonType.trackingValue)
                            .padding(.top, PlatonLayout.space8)
                        Text("Your plan stays exactly as it is for now.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .lineSpacing(3)
                            .foregroundStyle(PlatonColor.muted)
                    } else {
                        (Text("\(rows.count) \(rows.count == 1 ? "exercise" : "exercises")")
                            .foregroundStyle(PlatonColor.accent)
                            + Text(" could use a little attention"))
                            .platonFont(PlatonType.title2, weight: .bold)
                            .tracking(PlatonType.trackingValue)
                            .padding(.top, PlatonLayout.space8)
                        Text("A few small tweaks should get them moving again. Review each one — nothing changes unless you confirm it.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .lineSpacing(3)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    if !rows.isEmpty {
                        // `.qo-row` margin-top 12 (L2867),
                        // collapsing with the set-note's 14pt
                        // bottom margin to 14.
                        VStack(spacing: PlatonLayout.gap) {
                            ForEach(rows) { row in
                                // `.qo-row` (W-51, VERIFIED — do
                                // not restyle): surface/line r18,
                                // 14/16 padding. Type split: `.qn`
                                // 700/16; `.qb` muted 14/500
                                // ("Best: W lbs × R", omitted when
                                // no best exists); `.qs` 600/14,
                                // 1.5 line-height, 10pt top margin.
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(row.exerciseName)
                                        .platonFont(PlatonType.body, weight: .semibold)
                                        .tracking(PlatonType.trackingRow)
                                        .foregroundStyle(PlatonColor.text)
                                    if let best = bestLine(for: row) {
                                        Text(best)
                                            .platonFont(PlatonType.sub, weight: .medium)
                                            .foregroundStyle(PlatonColor.muted)
                                            .padding(.top, PlatonLayout.space2)
                                    }
                                    Text(row.suggestion)
                                        .platonFont(PlatonType.sub, weight: .semibold)
                                        .lineSpacing(3)
                                        .padding(.top, PlatonLayout.space10)
                                    if row.showsDecisionButtons {
                                        // `.qo-btns` (W-52, VERIFIED):
                                        // gap 10, 12pt top margin;
                                        // buttons flex 1, 46pt
                                        // min-height, r99, 700/14
                                        // (Confirm = link-bg, no
                                        // border; Keep = surface-2
                                        // + line border). After a
                                        // decision the buttons stay,
                                        // DISABLED at PlatonOpacity.disabled (Patch 206)
                                        // (`.qo-btns button:disabled`,
                                        // L2875), with one of two
                                        // distinct notes below.
                                        HStack(spacing: PlatonLayout.space10) {
                                            Button("Confirm") {
                                                guard onDecision(row, true) else {
                                                    failedDecisions.insert(row.decisionKey)
                                                    return
                                                }
                                                failedDecisions.remove(row.decisionKey)
                                                decided.insert(row.decisionKey)
                                                decisionOutcomes[row.decisionKey] = true
                                                // Patch 145 (F83): record into the
                                                // canonical per-row store too, so
                                                // the decided state survives
                                                // relaunch. `onDecision` (the
                                                // start-gate caller) still owns
                                                // applying the change and the
                                                // block marker; this call only
                                                // records the outcome.
                                                recordPRDecision(workoutName: workoutName, count: completionCount, exerciseId: row.exerciseId, confirmed: true)
                                            }
                                            .platonFont(PlatonType.sub, weight: .bold)
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .background(PlatonGradient.primaryButton)
                                            .foregroundStyle(PlatonColor.buttonInk)
                                            .clipShape(Capsule())
                                            Button("Keep as is") {
                                                _ = onDecision(row, false)
                                                decided.insert(row.decisionKey)
                                                decisionOutcomes[row.decisionKey] = false
                                                // Patch 145 (F83): record into the
                                                // canonical per-row store too (see
                                                // the Confirm button above).
                                                recordPRDecision(workoutName: workoutName, count: completionCount, exerciseId: row.exerciseId, confirmed: false)
                                            }
                                            .platonFont(PlatonType.sub, weight: .bold)
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .background(PlatonColor.surfaceSecondary)
                                            .foregroundStyle(PlatonColor.text)
                                            .clipShape(Capsule())
                                            .overlay(Capsule().stroke(PlatonColor.line, lineWidth: 1))
                                        }
                                        .buttonStyle(PlatonPressOpacityStyle())
                                        // Patch 145 (F83): a row decided in an
                                        // earlier visit (persisted store)
                                        // renders decided too, not just one
                                        // decided in this visit (local state).
                                        .disabled(isRowDecided(row))
                                        .padding(.top, PlatonLayout.space12)
                                    }
                                    if failedDecisions.contains(row.decisionKey) {
                                        Text("Couldn't apply this change — it is not in your plan. The exercise may no longer be in your active program.")
                                            .platonFont(PlatonType.sub, weight: .semibold)
                                            .foregroundStyle(PlatonColor.danger)
                                            .padding(.top, PlatonLayout.space12)
                                    }
                                    if let outcome = rowOutcome(row) {
                                        // `.qo-done-note` (W-52,
                                        // VERIFIED): volt 700/14,
                                        // 12pt top margin. Wording
                                        // is the `qoMarkDecided` pair
                                        // (L38131–38133), chosen by
                                        // the recorded outcome — in
                                        // this visit or a persisted
                                        // earlier one (Patch 145).
                                        Text(outcome
                                            ? "Confirmed — this change applies starting with today's workout."
                                            : "Kept as is — your plan is unchanged.")
                                            .platonFont(PlatonType.sub, weight: .bold)
                                            .foregroundStyle(PlatonColor.volt)
                                            .padding(.top, PlatonLayout.space12)
                                    }
                                }
                                .padding(.vertical, PlatonLayout.cardPadV)
                                .padding(.horizontal, PlatonLayout.cardPadH)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PlatonColor.surface)
                                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                            }
                        }
                        .padding(.top, PlatonLayout.gap)
                    }
                    // Building-data footer note (L38104–L38106):
                    // `.set-note`, margin-top 14. Count only —
                    // building exercises are never rows.
                    if buildingCount > 0 {
                        Text("\(buildingCount)\(buildingCount == 1 ? " newer exercise is" : " newer exercises are") still building data — \(buildingCount == 1 ? "it'll" : "they'll") be part of your next check-in.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .lineSpacing(3)
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.top, PlatonLayout.gap)
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
            }
            if let onStartWorkout {
                // Sticky `.logwrap` footer (L939) + `.logbtn`
                // "Start workout" (L4819–L4820, L38136–L38138):
                // pinned bottom, 18pt top / 2pt bottom padding,
                // sheet-bg background — the Patch 71 footer
                // pattern. The closure dismisses this sheet and
                // THEN starts the live session; this view never
                // starts a session itself.
                Button("Start workout") {
                    onStartWorkout()
                }
                .platonPrimary()
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.top, PlatonLayout.space15)
                .padding(.bottom, PlatonLayout.space2)
                .background(PlatonColor.sheetBg)
            }
        }
        // Patch 31 (UH-1): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper; the chrome bar's back circle is the
        // exit (reference `qo-close`, L38139, closes without
        // starting). Title is "{name} Check-in" (L38087).
        .platonSheetTopChrome(title: "\(workoutName) Check-in")
        // Patch 733: sheet over the tab pill; the
        // pinned Start footer owns its bottom.
        .platonPresentedBottomClearanceReset()
    }

    /// Patch 145 (F83): the completion count this check-in
    /// reviews, derived from the same recorded sessions the
    /// start-gate caller counts
    /// (`sessions.filter { $0.workoutName == workoutName }.count`
    /// in WorkoutView). It keys the canonical per-row decision
    /// store (`prDecision`/`recordPRDecision` below), whose key
    /// is `name|count|ex` — the count the caller knew when it
    /// built the rows. No new parameter: the caller is outside
    /// this patch's file list, and the derivation matches it.
    private var completionCount: Int {
        sessions.filter { $0.workoutName == workoutName }.count
    }

    /// The persisted decision for one row, if it was decided in
    /// an earlier visit (Patch 145, F83). Nil when undecided.
    private func persistedDecision(for row: OptimizationRow) -> Bool? {
        prDecision(workoutName: workoutName, count: completionCount, exerciseId: row.exerciseId)
    }

    /// Whether a row renders decided: decided in this visit
    /// (local `@State`) or in an earlier visit (persisted
    /// store). Either one disables the buttons.
    private func isRowDecided(_ row: OptimizationRow) -> Bool {
        decided.contains(row.decisionKey) || persistedDecision(for: row) != nil
    }

    /// Which way a decided row went: this visit's outcome first,
    /// else the persisted one. Nil when undecided.
    private func rowOutcome(_ row: OptimizationRow) -> Bool? {
        decisionOutcomes[row.decisionKey] ?? persistedDecision(for: row)
    }

    /// The `.qb` Best line (L38096–L38098): `fmtW(bestW) + " " +
    /// wUnit() + " × " + bestR`. `fmtW` (L36875) rounds to one
    /// decimal and strips ".0" — the native `cleanNumber`. The
    /// unit is `wUnit()` ("lbs" in the lb-only native app).
    /// Prefers the row's analysis best; falls back to the
    /// session-wide best (flagged above); nil when neither
    /// exists, and the line is omitted.
    private func bestLine(for row: OptimizationRow) -> String? {
        if let bestWeight = row.bestWeight, let bestReps = row.bestReps {
            return "Best: \(bestWeight.cleanNumber) lbs × \(bestReps)"
        }
        if let best = bestSetByExercise[row.exerciseId] {
            return "Best: \(best.weight.cleanNumber) lbs × \(best.reps)"
        }
        return nil
    }
}

// MARK: - Shared review computation
//
// One implementation serves both the start-gate check-in and the
// Progress Reviews list: the `qoAnalysis` plateau check over a
// workout's completions, with one suggested tweak per plateaued
// exercise, rotated deterministically by row index. Building-data
// exercises are a footer COUNT, never rows.

/// Best counting set per exercise for one completion
/// (the just-finished session's exercises, which are not
/// a stored session yet). Patch 684, on the Patch 678
/// rules: duplicate cards read together under the
/// canonical id, and only counting sets feed the best —
/// an unticked set, a warmup/deload set, or a 0-load set
/// on a loaded lift never sets a plateau baseline or
/// counts as an appearance. The best set's weight and
/// reps ride along so `qoAnalysis` can return the `.qb`
/// Best line. First-appearance order is kept (the
/// suggestion rotation is indexed over it).
private func bestsForCompletion(_ exercises: [LoggedExercise], completionIndex: Int) -> [ExerciseBest] {
    var order: [String] = []
    var setsById: [String: [LoggedSet]] = [:]
    for exercise in exercises {
        let canonicalId = ExerciseLibrary
            .canonicalExerciseId(exercise.exerciseId)
        if setsById[canonicalId] == nil {
            order.append(canonicalId)
        }
        setsById[canonicalId, default: []]
            .append(contentsOf: exercise.sets)
    }
    return order.compactMap { canonicalId in
        guard let best = exerciseBestSet(
            sets: setsById[canonicalId] ?? [],
            canonicalId: canonicalId) else { return nil }
        return (exerciseId: canonicalId, bestSet1RM: estimated1RM(weight: best.weight, reps: best.reps), bestW: best.weight, bestR: best.reps, completionIndex: completionIndex)
    }
}

/// Patch 684: per-completion bests for the recorded
/// sessions, read through the Patch 678 history engine
/// instead of each session's raw cards — canonical ids
/// (a merged duplicate's appearances belong to the
/// canonical lift, not a separate building-data count),
/// duplicate cards in one session one appearance,
/// future sessions not history yet, counting sets only.
/// Completion index stays the position in
/// `priorSessions` (oldest first, per the callers), so
/// chronological order and the last-4 block are
/// unchanged for ordinary history.
private func bestsForSessions(_ priorSessions: [WorkoutSession]) -> [[ExerciseBest]] {
    var order: [String] = []
    for session in priorSessions {
        for exercise in session.exercises {
            let canonicalId = ExerciseLibrary
                .canonicalExerciseId(exercise.exerciseId)
            if !order.contains(canonicalId) {
                order.append(canonicalId)
            }
        }
    }
    var completions: [[ExerciseBest]] = priorSessions.map { _ in [] }
    for canonicalId in order {
        let entries = exerciseHistoryEntries(
            sessions: priorSessions, exerciseId: canonicalId,
            throughDay: exerciseHistoryCutoffDay(contextDay: Date()))
        for entry in entries {
            guard let index = priorSessions.firstIndex(where: {
                $0.persistentModelID == entry.sessionId
            }), let best = exerciseBestSet(
                sets: entry.logged.sets, canonicalId: canonicalId)
            else { continue }
            completions[index].append(
                (exerciseId: canonicalId, bestSet1RM: estimated1RM(weight: best.weight, reps: best.reps), bestW: best.weight, bestR: best.reps, completionIndex: index))
        }
    }
    // First-appearance order within each completion, as
    // the raw card order produced before: `qoAnalysis`
    // groups in the order completions present exercises.
    for index in completions.indices {
        completions[index].sort {
            (order.firstIndex(of: $0.exerciseId) ?? 0)
                < (order.firstIndex(of: $1.exerciseId) ?? 0)
        }
    }
    return completions
}

/// The start-gate / review computation: plateaued rows plus the
/// building-data count, per `qoAnalysis` (L38022+) and
/// `qoSuggestion` (L38052+). `priorSessions` must be OLDEST
/// FIRST (the callers' `dedupedPriorSessions` and the Progress
/// Reviews list both sort ascending); the completion index is
/// the position in that array, so chronological order is what
/// makes "last 4 appearances" mean anything. `currentExercises`
/// is the session just finished (empty when reviewing from the
/// list or at the start gate). `program` supplies the template
/// for tweak suggestions when one is saved. `weekday` is the
/// Calendar weekday of the session(s) under review when known,
/// so template matching can follow the program day for that
/// weekday instead of the workout name alone (names get renamed;
/// weekdays do not).
func qoCheckIn(
    workoutName: String,
    priorSessions: [WorkoutSession],
    currentExercises: [LoggedExercise],
    program: TrainingProgram?,
    weekday: Int? = nil
) -> (rows: [OptimizationRow], buildingCount: Int) {
    var completions: [[ExerciseBest]] = bestsForSessions(priorSessions)
    if !currentExercises.isEmpty {
        completions.append(bestsForCompletion(currentExercises, completionIndex: priorSessions.count))
    }
    let analysis = qoAnalysis(completions: completions)
    let library = ExerciseLibrary.loadAll()
    var rows: [OptimizationRow] = []
    // The row index is the suggestion rotation index: the
    // reference indexes `qoSuggestion` over the plateaued array
    // order (first-appearance order from `qoAnalysis`).
    for (index, entry) in analysis.plateaued.enumerated() {
        // Patch 684: rows carry canonical ids; resolve the
        // name through `entry(forId:)` so a removed (but
        // history-safe) exercise still names itself
        // instead of showing its raw id.
        let name = ExerciseLibrary.entry(forId: entry.exerciseId)?.name ?? entry.exerciseId
        let suggestion = optimizationSuggestion(for: entry.exerciseId, rowIndex: index, workoutName: workoutName, program: program, weekday: weekday, library: library)
        rows.append(OptimizationRow(
            exerciseId: entry.exerciseId, exerciseName: name,
            suggestion: suggestion.text, change: suggestion.change,
            bestWeight: entry.bestW, bestReps: entry.bestR,
            swapTargetId: suggestion.swapTargetId
        ))
    }
    return (rows, analysis.buildingCount)
}

/// Review rows for a workout, in the shape existing callers
/// (Progress Reviews, the finish-time review path) consume.
/// Delegates to `qoCheckIn`; the building count is dropped here
/// because the tuple shape is fixed for those callers — the
/// start-gate callers use `qoCheckIn` directly and render the
/// footer note. `summary` is ALWAYS nil now: the improving-count
/// and "Early signal:" framings the old implementation built
/// here have no reference counterpart (the reference sheet
/// body is the kicker + header + set-notes + building note),
/// and the view no longer renders a summary.
func plateauReviewRows(
    workoutName: String,
    priorSessions: [WorkoutSession],
    currentExercises: [LoggedExercise],
    program: TrainingProgram?,
    weekday: Int? = nil
) -> (summary: String?, rows: [OptimizationRow], buildingCount: Int) {
    let checkIn = qoCheckIn(workoutName: workoutName, priorSessions: priorSessions, currentExercises: currentExercises, program: program, weekday: weekday)
    return (summary: nil, rows: checkIn.rows, buildingCount: checkIn.buildingCount)
}

/// Template exercise for a suggestion, matched by program-day
/// WEEKDAY first (derived from session dates when the caller
/// knows it), falling back to the workout NAME. Renaming a day
/// in the week editor orphans name matches; the weekday survives
/// a rename. Returns nil when no day/exercise matches.
private func templateExercise(for exerciseId: String, workoutName: String, program: TrainingProgram?, weekday: Int?) -> ProgramExercise? {
    guard let program else { return nil }
    // Patch 684: rows carry canonical ids; a program row
    // still carrying a merged duplicate id is the same
    // lift and must match, or the suggestion falls back
    // and Confirm applies nothing.
    let canonicalId = ExerciseLibrary.canonicalExerciseId(exerciseId)
    func matches(_ programExercise: ProgramExercise) -> Bool {
        ExerciseLibrary.canonicalExerciseId(programExercise.exerciseId)
            == canonicalId
    }
    if let weekday,
       let day = program.days.first(where: { $0.weekday == weekday }),
       let match = day.exercises.first(where: matches) {
        return match
    }
    return program.days
        .first { $0.workoutName == workoutName }?
        .exercises.first(where: matches)
}

/// One suggested tweak for a plateaued exercise, per the
/// reference `qoSuggestion` (index.html L38052–L38079). The
/// kind rotates DETERMINISTICALLY by row index (`idx % 4`:
/// addset / range / swap / tempo), with the reference's
/// fallbacks in order: range without a template item falls back
/// to addset; addset without a template item falls back to
/// tempo; swap without a same-muscle alternative falls back to
/// tempo. A swap names the alternative exercise. All four
/// texts are verbatim from the reference; the native template
/// carries the rep range as parsed ints, so the reference's
/// `parseRange(item.reps)` guard reduces to template presence.
///
/// The swap's "same muscle" test is the reference's exact
/// `EXERCISES[id].m === ex.m` (display muscle). The native
/// library has NO display-muscle field — FLAGGED GAP — so the
/// `group` code is used as the proxy (case-insensitive
/// equality): the reference `m` values ("Chest", "Hamstrings",
/// …) are the display forms of the native group codes
/// ("CHEST", "HAMSTRINGS", …), while the granular
/// `primaryMuscles` free text fragments variations of one
/// movement (bench-press primaries differ per variation) and
/// would wrongly exclude close variations.
func optimizationSuggestion(for exerciseId: String, rowIndex: Int, workoutName: String, program: TrainingProgram?, weekday: Int? = nil, library: [ExerciseEntry]? = nil) -> (text: String, change: OptimizationChange, swapTargetId: String?) {
    let entries = library ?? ExerciseLibrary.loadAll()
    let template = templateExercise(for: exerciseId, workoutName: workoutName, program: program, weekday: weekday)
    let current = entries.first { $0.id == exerciseId }
    let rotationIndex = max(0, rowIndex)
    var kind = ["addset", "range", "swap", "tempo"][rotationIndex % 4]
    if kind == "range", template == nil { kind = "addset" }
    if kind == "addset", template == nil { kind = "tempo" }
    if kind == "swap" {
        let alts = swapAlternatives(for: current, library: entries)
        if alts.isEmpty {
            kind = "tempo"
        } else {
            // Deterministic pick over the id-sorted
            // alternatives (reference: `alts[idx % alts.length]`,
            // L38064 — `alts` is `Object.keys(...).sort()`).
            let alt = alts[rotationIndex % alts.count]
            return ("Swap to \(alt.name) — a close variation for the same muscle, to give the movement a fresh stimulus.", .swapVariation, alt.id)
        }
    }
    if kind == "addset", let template {
        return ("Add a set — go from \(template.sets) to \(template.sets + 1) sets for more weekly volume for this movement.", .addSet, nil)
    }
    if kind == "range", let template {
        let lo = template.repRangeLower
        let hi = template.repRangeUpper
        let nLo = max(3, lo - 2)
        let nHi = max(nLo + 1, hi - 2)
        return ("Shift the rep range from \(lo)–\(hi) to \(nLo)–\(nHi) and lift heavier for a few weeks.", .shiftRepRange, nil)
    }
    return ("Add a 2-second pause at the hardest point of every rep — same weight, harder reps.", .tempoPause, nil)
}

/// Same-display-muscle alternatives for a swap, id-sorted
/// (reference L38062–L38064). See the `m`-vs-`group` proxy
/// note on `optimizationSuggestion`.
private func swapAlternatives(for current: ExerciseEntry?, library: [ExerciseEntry]) -> [ExerciseEntry] {
    guard let current else { return [] }
    return library
        .filter { $0.id != current.id && $0.group.lowercased() == current.group.lowercased() }
        .sorted { $0.id < $1.id }
}

/// A different library exercise sharing the current exercise's
/// display muscle (group proxy — see `optimizationSuggestion`).
/// Fallback only, for applies whose row carries no
/// `swapTargetId`: returns the FIRST id-sorted alternative.
/// The suggestion-time pick (`alts[idx % count]`) is the
/// authoritative one; this fallback exists so a row built
/// without it still swaps to a close variation instead of
/// changing nothing.
func alternativeExercise(for current: ExerciseEntry) -> String? {
    swapAlternatives(for: current, library: ExerciseLibrary.loadAll()).first?.id
}

/// Applies a confirmed suggestion to the saved program template
/// for the workout, so the next session carries the change. With
/// no saved program (or no matching day/exercise) it changes
/// nothing: Confirm only records the decision. Day matching is
/// weekday-first (see `templateExercise`), falling back to the
/// workout name. The apply closures mirror the reference
/// `qoSuggestion` applies (L38066–L38078): add-a-set is an
/// UNcapped `+= 1` (the previous 5-set cap was native-only and
/// is removed); the range shift floors at 3 with
/// `nHi = max(nLo + 1, hi − 2)`; a swap changes ONLY the
/// exercise id (the previous default-rep-range carry had no
/// reference counterpart and is removed); a tempo pause writes
/// an exercise NOTE. Returns whether a change was actually
/// applied, so callers mark a review block consumed only when
/// something changed: a no-match Confirm must not consume the
/// block.
///
/// FLAGGED STORAGE DIFFERENCE (tempo): the reference appends a
/// dated note to the exercise's notes history (`exNotes(...).
/// unshift(...)`, L38076–L38078), which surfaces in the live
/// card's NOTES block and the notes history. The native model
/// has one template `note` field per program exercise, so the
/// cue is written there (appended once, never stacked) with
/// the reference's verbatim note text. A notes-history write
/// would need a native notes store the template does not have.
@discardableResult
func applyOptimizationChange(_ change: OptimizationChange, row: OptimizationRow, workoutName: String, program: TrainingProgram?, context: ModelContext, weekday: Int? = nil) -> Bool {
    guard let program else { return false }
    var days = program.days
    // Patch 684: canonical matching, as in
    // `templateExercise` — the row id is canonical, the
    // program row may still carry the merged duplicate.
    let canonicalId = ExerciseLibrary.canonicalExerciseId(row.exerciseId)
    func matches(_ programExercise: ProgramExercise) -> Bool {
        ExerciseLibrary.canonicalExerciseId(programExercise.exerciseId)
            == canonicalId
    }
    var dayIndex: Int?
    if let weekday {
        dayIndex = days.firstIndex { $0.weekday == weekday && $0.exercises.contains(where: matches) }
    }
    if dayIndex == nil {
        dayIndex = days.firstIndex { $0.workoutName == workoutName && $0.exercises.contains(where: matches) }
    }
    if dayIndex == nil {
        dayIndex = days.firstIndex { $0.workoutName == workoutName }
    }
    guard let dayIndex,
          let exerciseIndex = days[dayIndex].exercises.firstIndex(where: matches)
    else { return false }
    let before = days[dayIndex].exercises[exerciseIndex]
    switch change {
    case .addSet:
        days[dayIndex].exercises[exerciseIndex].sets += 1
    case .shiftRepRange:
        let newLower = max(3, before.repRangeLower - 2)
        days[dayIndex].exercises[exerciseIndex].repRangeLower = newLower
        days[dayIndex].exercises[exerciseIndex].repRangeUpper = max(newLower + 1, before.repRangeUpper - 2)
    case .swapVariation:
        if let current = ExerciseLibrary.entry(forId: row.exerciseId) {
            // Patch 331: never swap into an exercise already
            // on the day (duplicate template rows).
            let onDay = Set(days[dayIndex].exercises.map(\.exerciseId))
            let alternative = [row.swapTargetId, alternativeExercise(for: current)]
                .compactMap { $0 }
                .first { !onDay.contains($0) }
            if let alternative {
                days[dayIndex].exercises[exerciseIndex].exerciseId = alternative
            }
        }
    case .tempoPause:
        let cue = "Quick Optimization: 2-second pause at the hardest point of every rep."
        let existing = days[dayIndex].exercises[exerciseIndex].note ?? ""
        if existing.isEmpty {
            days[dayIndex].exercises[exerciseIndex].note = cue
        } else if !existing.contains(cue) {
            days[dayIndex].exercises[exerciseIndex].note = existing + " " + cue
        }
    }
    // Nothing changed (no variation found, cue already present,
    // or a shift that floors to the same range): do not save,
    // and report not-applied so the block stays unconsumed.
    guard days[dayIndex].exercises[exerciseIndex] != before else { return false }
    program.days = days
    return context.platonSaveChecked()
}

// MARK: - Per-row decisions (reference `PR_DECISIONS`, L42692/L43359/L43384/L43389)
//
// The reference records each Progress Reviews decision in a
// map keyed `name|count|ex` (workout name, completion count at
// render time, exercise id) with value "confirmed" or "kept",
// and decided rows render their done-note from it. These
// helpers mirror that store exactly (same key shape, same
// values).
//
// RECONCILIATION (Patch 145, F83) — which store is canonical,
// after reading both call sites and the conflicting comments:
//
// * CANONICAL: this `prDecisions` store. The comment that used
//   to sit here said "NOT YET WIRED: no caller records or reads
//   these yet" — that was stale. ProgramViews (`decide` /
//   `reviewQoRow`) already recorded into it and read from it
//   before this patch; the start-gate view (this file) did not,
//   keeping decisions only in its local `decided` /
//   `decisionOutcomes` `@State` and never reading `prDecision`.
//   Patch 145 wires the start-gate view in too: its buttons
//   record here, and its rendering ORs the persisted outcome
//   with the local state. Both surfaces now read and write the
//   same store under the same key.
// * PERSISTENCE: unlike the reference's page-lifetime object,
//   this store is backed by UserDefaults (key below, same
//   standard store the block markers use), because the native
//   defect was relaunch: an in-memory-only store made consumed
//   blocks reopen with neither buttons nor a decided note.
//   Every `recordPRDecision` writes the whole map back, so a
//   decision recorded in either surface survives relaunch and
//   renders decided in both. This changes state persistence
//   only — no review cadence or gate rule changes (Patch 161
//   owns those decisions).
// * NOT a decision store: the start-gate shown-marker
//   (`qoShownCounts` in QuickOptimizations.swift) only records
//   that a check-in was shown at a count, is intentionally NOT
//   persisted, and is never consulted for decisions. The gate
//   re-arming on relaunch does not erase decisions, because
//   decisions live here, not there.
// * The local `@State` dicts (`decided` / `decisionOutcomes`
//   here; `decidedOutcomes` in ProgramViews) remain as
//   in-visit render mirrors that drive re-renders; they are
//   not a second source of truth across launches.
// * Do not remove the block markers below: they gate the
//   Progress Reviews Ready/Reviewed lists, which this store
//   does not.

private let prDecisionsDefaultsKey = "platon.prDecisions"

/// Patch 516: the persisted per-row decisions are read
/// from UserDefaults on every access, never cached in a
/// load-once global. A backup import (Patch 514) merges
/// imported decisions straight into defaults; the old
/// global never saw them until relaunch, and the next
/// `recordPRDecision` wrote the stale map back over the
/// import. Only string values are kept; `prDecision`
/// treats anything other than "confirmed"/"kept" as
/// undecided.
private func storedPRDecisions() -> [String: String] {
    guard let stored = UserDefaults.standard.dictionary(forKey: prDecisionsDefaultsKey) else { return [:] }
    var loaded: [String: String] = [:]
    for (key, value) in stored {
        if let outcome = value as? String { loaded[key] = outcome }
    }
    return loaded
}

/// Per-row decision key: `name|count|ex`, exactly as the
/// reference builds it (L43358: `name + "|" + cnt + "|" +
/// p.ex`). The workout name is trimmed, matching the native
/// block-key convention.
public func qoDecisionKey(workoutName: String, count: Int, exerciseId: String) -> String {
    "\(workoutName.trimmingCharacters(in: .whitespacesAndNewlines))|\(count)|\(exerciseId)"
}

/// The recorded decision for one row, if any: true = confirmed,
/// false = kept, nil = undecided.
public func prDecision(workoutName: String, count: Int, exerciseId: String) -> Bool? {
    switch storedPRDecisions()[qoDecisionKey(workoutName: workoutName, count: count, exerciseId: exerciseId)] {
    case "confirmed": return true
    case "kept": return false
    default: return nil
    }
}

/// Records one row's decision under its `name|count|ex` key,
/// and persists the whole store to UserDefaults (Patch 145,
/// F83) so the decided state survives relaunch.
/// Idempotent per key: re-recording overwrites with the latest
/// outcome, mirroring the reference's plain assignment.
public func recordPRDecision(workoutName: String, count: Int, exerciseId: String, confirmed: Bool) {
    // Patch 516: merge over what is stored right now, so
    // decisions an import just landed are never dropped
    // by writing back a stale in-memory map.
    var decisions = storedPRDecisions()
    decisions[qoDecisionKey(workoutName: workoutName, count: count, exerciseId: exerciseId)] = confirmed ? "confirmed" : "kept"
    UserDefaults.standard.set(decisions, forKey: prDecisionsDefaultsKey)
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
