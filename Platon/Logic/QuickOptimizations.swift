import Foundation

// MARK: - Quick optimizations (plateau check)
//
// Rebuilt per the reference `qoAnalysis` (index.html L38022–L38050)
// and the v.118 header comment above `qoDue` (L38008–L38017):
// each exercise is judged on its OWN appearances, in chronological
// order. Fewer than 4 appearances → still building data (counted,
// not listed: the reference returns a building COUNT). With 5 or
// more appearances the benchmark is the best estimated 1RM of all
// appearances before the last 4, and the recent block is the last
// 4 appearances; plateaued iff the recent block's best does not
// beat the benchmark. With exactly 4 appearances the benchmark is
// the FIRST appearance only and the recent block is appearances
// 2–4. There is no global-last-4 presence requirement and no
// split-half comparison for exactly 4.
//
// Foundation only: no SwiftUI, no SwiftData, no persistence, no
// user data. The QO_SHOWN gate state below is the reference's
// in-memory `QO_SHOWN` object (L37880, L38018–L38021, L38086):
// process-lifetime only, reset on relaunch, exactly like the
// reference's page-lifetime store.
//
// FLAGGED DELTAS vs the reference (no guessing — each is a
// native data-model difference, recorded here, not silently
// papered over):
// 1. The reference's completion record is a dictionary keyed by
//    exercise, so a repeated exercise inside one completion can
//    hold only one best (the last write wins). The native model
//    keeps every logged exercise, so this file keeps the best
//    (highest) 1RM per exercise per completion instead. The
//    per-completion best is the same quantity either way when an
//    exercise appears once per completion, which is the normal
//    case.
// 2. The reference has no zero-best guard: a 0-lb best (bodyweight
//    work) satisfies `recent <= benchmark` (0 <= 0) and reads as
//    plateaued. The previous native implementation exempted
//    zero bests; that guard is REMOVED here so the rule matches
//    `qoAnalysis` exactly. Bodyweight-only exercises whose best
//    set is 0 lb will therefore be flagged plateaued once they
//    have 4+ appearances — a user/coordinator call if that
//    reads wrong on device.

/// One exercise's best set in one workout completion: the exercise
/// identifier, the best set's Epley estimated 1RM, that set's
/// weight and reps (the reference `.qb` "Best:" line reads them
/// from the recent block's best appearance, L38096–L38098), and
/// the index identifying the completion (higher means more
/// recent).
public typealias ExerciseBest = (exerciseId: String, bestSet1RM: Double, bestW: Double, bestR: Int, completionIndex: Int)

/// Plateau report: exercises whose recent best has not beaten their
/// prior best, and exercises with too little history to judge.
/// Both lists are in FIRST-APPEARANCE order (the order the
/// reference's `Object.keys(byEx)` iteration produces, which is
/// also the order `qoSuggestion`'s deterministic `idx % 4`
/// rotation is indexed over) — not alphabetical.
public struct PlateauResult: Equatable {
    public let plateaued: [String]
    public let buildingData: [String]

    public init(plateaued: [String], buildingData: [String]) {
        self.plateaued = plateaued
        self.buildingData = buildingData
    }
}

/// One plateaued exercise, with the best set of its recent block:
/// the weight and reps the reference `.qb` line shows
/// (`qoAnalysis`, L38043–L38045: `rb`, the recent appearance
/// with the highest `bestEpley`, first maximum kept).
public struct QOPlateauEntry: Equatable {
    public let exerciseId: String
    public let bestW: Double
    public let bestR: Int

    public init(exerciseId: String, bestW: Double, bestR: Int) {
        self.exerciseId = exerciseId
        self.bestW = bestW
        self.bestR = bestR
    }
}

/// The reference `qoAnalysis` return shape (L38046): the plateaued
/// entries in first-appearance order, plus the COUNT of exercises
/// still building data. The reference never lists the building
/// exercises — the check-in sheet shows only their count.
public struct QOAnalysis: Equatable {
    public let plateaued: [QOPlateauEntry]
    public let buildingCount: Int

    public init(plateaued: [QOPlateauEntry], buildingCount: Int) {
        self.plateaued = plateaued
        self.buildingCount = buildingCount
    }
}

/// One appearance of one exercise: its best set in one completion.
private struct QOAppearance {
    let bestSet1RM: Double
    let bestW: Double
    let bestR: Int
    let completionIndex: Int
}

/// Group appearances by exercise, in first-appearance order, each
/// list chronological by completion index. Within one completion
/// only the best (highest) 1RM is kept — see the file-header
/// flagged delta 1.
private func qoGroupedAppearances(completions: [[ExerciseBest]]) -> [(exerciseId: String, appearances: [QOAppearance])] {
    var order: [String] = []
    var grouped: [String: [QOAppearance]] = [:]
    for completion in completions {
        for best in completion {
            if grouped[best.exerciseId] == nil {
                grouped[best.exerciseId] = []
                order.append(best.exerciseId)
            }
            grouped[best.exerciseId]?.append(
                QOAppearance(bestSet1RM: best.bestSet1RM, bestW: best.bestW, bestR: best.bestR, completionIndex: best.completionIndex)
            )
        }
    }
    return order.map { exerciseId in
        let appearances = (grouped[exerciseId] ?? []).sorted { $0.completionIndex < $1.completionIndex }
        // One best per completion: keep the highest 1RM for a
        // repeated completion index (first maximum kept on ties).
        var deduped: [QOAppearance] = []
        for appearance in appearances {
            if let last = deduped.last, last.completionIndex == appearance.completionIndex {
                if appearance.bestSet1RM > last.bestSet1RM {
                    deduped[deduped.count - 1] = appearance
                }
            } else {
                deduped.append(appearance)
            }
        }
        return (exerciseId: exerciseId, appearances: deduped)
    }
}

/// The reference plateau test for one exercise's own appearances
/// (`qoAnalysis`, L38028–L38045). Returns the recent block's best
/// appearance when plateaued, nil when improving or still
/// building. The caller distinguishes building (< 4 appearances)
/// from improving by the appearance count.
private func qoPlateauedAppearance(appearances: [QOAppearance]) -> QOAppearance? {
    guard appearances.count >= 4 else { return nil }
    let benchmark: Double
    let recent: [QOAppearance]
    if appearances.count >= 5 {
        // Benchmark = max of all-but-last-4; recent = last 4.
        benchmark = appearances.dropLast(4).map(\.bestSet1RM).max() ?? 0
        recent = Array(appearances.suffix(4))
    } else {
        // Exactly 4: benchmark = FIRST appearance only;
        // recent = appearances 2–4.
        benchmark = appearances[0].bestSet1RM
        recent = Array(appearances.dropFirst())
    }
    // Recent best: first appearance with the highest 1RM (the
    // reference keeps `recent[0]` unless a strictly greater
    // value appears, L38040–L38042).
    var best = recent[0]
    for appearance in recent where appearance.bestSet1RM > best.bestSet1RM {
        best = appearance
    }
    return best.bestSet1RM <= benchmark ? best : nil
}

/// The reference `qoAnalysis` (index.html L38022–L38050): each
/// exercise judged on its own appearances — < 4 → building
/// (counted); ≥ 5 → benchmark = max of all-but-last-4, recent =
/// last 4; exactly 4 → benchmark = first appearance, recent =
/// appearances 2–4; plateaued iff the recent best does not beat
/// the benchmark.
public func qoAnalysis(completions: [[ExerciseBest]]) -> QOAnalysis {
    var plateaued: [QOPlateauEntry] = []
    var buildingCount = 0
    for (exerciseId, appearances) in qoGroupedAppearances(completions: completions) {
        if appearances.count < 4 {
            buildingCount += 1
            continue
        }
        if let best = qoPlateauedAppearance(appearances: appearances) {
            plateaued.append(QOPlateauEntry(exerciseId: exerciseId, bestW: best.bestW, bestR: best.bestR))
        }
    }
    return QOAnalysis(plateaued: plateaued, buildingCount: buildingCount)
}

/// Plateau check over workout completions, in the `PlateauResult`
/// shape existing callers use. Same rule as `qoAnalysis` above;
/// the building list carries the exercise ids (first-appearance
/// order) where `qoAnalysis` carries only their count.
public func plateauedExercises(completions: [[ExerciseBest]]) -> PlateauResult {
    var plateaued: [String] = []
    var buildingData: [String] = []
    for (exerciseId, appearances) in qoGroupedAppearances(completions: completions) {
        if appearances.count < 4 {
            buildingData.append(exerciseId)
            continue
        }
        if qoPlateauedAppearance(appearances: appearances) != nil {
            plateaued.append(exerciseId)
        }
    }
    return PlateauResult(plateaued: plateaued, buildingData: buildingData)
}

// MARK: - Start-gate state (reference `QO_SHOWN`, L37880/L38018/L38086)
//
// The reference gate lives at START (`woStartBtn`, L36751–36758):
// `qoDue(name)` is `n > 0 && n % 4 === 0 && QO_SHOWN[name] !== n`
// where `n` is the completion count, and `openQO` records
// `QO_SHOWN[d.name] = woCompletions(d.name).length` the moment the
// check-in opens — before any decision. Closing the check-in
// without starting therefore does NOT re-show it at the next
// Start until the count changes (the next block of 4). These
// helpers mirror that exactly. Call them from the main thread
// only; the store is process-lifetime, like the reference's
// page-lifetime object, and is intentionally NOT persisted:
// relaunching re-arms the gate, as reloading the reference page
// does — for a block that has NOT been consumed. Patch 187
// (F126) is the one deliberate deviation from the reference
// gate: `qoDue` ALSO consults the persisted review-consumed
// markers (UserDefaults, `reviewBlockKey` / `isReviewConsumed`
// in QuickOptimizationsView.swift) — the SAME state the
// Progress Reviews list consults. A consumed block must not
// re-fire after relaunch and re-apply its changes (e.g. a
// second +1 set), even though the in-memory shown store has
// forgotten it was shown. The shown store itself is unchanged:
// a shown-but-undecided block still re-arms on relaunch, and
// the markers are never written here — only read. Cadence
// rules are unchanged (Patch 161 owns those decisions).

private var qoShownCounts: [String: Int] = [:]

private func qoShownKey(workoutName: String) -> String {
    workoutName.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The reference `qoDue` (L38018–L38021): a check-in is due when
/// the workout has a positive multiple-of-4 completion count that
/// has not already been shown at this count. Patch 187 (F126)
/// adds the native consumption condition: a block already
/// consumed (see `isReviewConsumed`, the same check the
/// Progress Reviews list uses) is never due again at this
/// count, however many relaunches have reset the in-memory
/// shown store. "Keep as is" does not consume a block — only
/// an applied Confirm marks it consumed — so a kept block
/// stays due exactly as before.
public func qoDue(workoutName: String, completionCount: Int) -> Bool {
    completionCount > 0 && completionCount % 4 == 0 && qoShownCounts[qoShownKey(workoutName: workoutName)] != completionCount
        && !isReviewConsumed(workoutName: workoutName, count: completionCount)
}

/// Records that the check-in for this completion count has been
/// shown, exactly as `openQO` records `QO_SHOWN` (L38086). Call
/// it at the moment the check-in is presented, not when the user
/// taps Start Workout.
public func markQOShown(workoutName: String, completionCount: Int) {
    qoShownCounts[qoShownKey(workoutName: workoutName)] = completionCount
}

/// Check-and-mark in one call: returns true exactly when the
/// check-in must be presented, and records it shown. Call this
/// ONLY at the moment the Start action is about to present the
/// check-in sheet — a speculative call would arm the gate
/// without showing the sheet. Prefer this over separate
/// `qoDue` + `markQOShown` calls at the Start action so the
/// check and the mark cannot drift apart. A consumed block
/// returns false here (Patch 187, F126) without marking
/// anything shown: the shown marker is irrelevant for a
/// block that can never fire again at this count.
public func qoStartGate(workoutName: String, completionCount: Int) -> Bool {
    guard qoDue(workoutName: workoutName, completionCount: completionCount) else { return false }
    markQOShown(workoutName: workoutName, completionCount: completionCount)
    return true
}
