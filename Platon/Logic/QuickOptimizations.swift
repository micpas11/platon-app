import Foundation

// MARK: - Quick optimizations (plateau check)
//
// Plateau detection over workout completions. Foundation only: no
// SwiftUI, no SwiftData, no persistence, no user data.
//
// ASSUMPTIONS (flagged): the spec fixed the return shape only loosely
// ("return both lists in a struct"), so the struct name and field
// names below are this file's definitions: PlateauResult with
// `plateaued` and `buildingData`. Two further rules were not
// specified and are defined here:
// 1. "Most recent 4 completions" means the four completions with the
//    highest completionIndex values across the whole dataset, and an
//    exercise must appear in ALL FOUR of them to be plateaued. An
//    exercise with 4 or more appearances that missed a recent
//    completion is in neither list.
// 2. "Completions total" for the building-data list means the number
//    of distinct completionIndex values at which the exercise
//    appears. When the same exercise appears twice in one completion,
//    only its best (highest) 1RM for that completion is used.
// 3. Exactly 4 completions: there is no prior block, so under the
//    strict definition a plateau row could never exist at the
//    4th completion — the very moment the review sheet fires.
//    For this case ONLY, the first half (completions 1-2) is the
//    prior benchmark and the second half (3-4) is the recent
//    block, under the same rule (recent best not beating the
//    prior benchmark). This is an early signal from half the
//    data, not the full 4+4 comparison, and is labelled as such
//    in code comments here and at the call sites. With 5+
//    completions the normal prior-block rule applies unchanged.
// Both lists are returned sorted alphabetically for determinism.

/// One exercise's best set in one workout completion: the exercise
/// identifier, the best set's Epley estimated 1RM, and the index
/// identifying the completion (higher means more recent).
public typealias ExerciseBest = (exerciseId: String, bestSet1RM: Double, completionIndex: Int)

/// Plateau report: exercises whose recent best has not beaten their
/// prior best, and exercises with too little history to judge.
public struct PlateauResult: Equatable {
    public let plateaued: [String]
    public let buildingData: [String]

    public init(plateaued: [String], buildingData: [String]) {
        self.plateaued = plateaued
        self.buildingData = buildingData
    }
}

/// Plateau check over workout completions.
///
/// An exercise is plateaued when it appears in each of the most recent
/// 4 completions, has at least one value in the prior block
/// (completions before the most recent 4), and its maximum 1RM across
/// the recent 4 is less than or equal to its maximum 1RM across the
/// prior block. With exactly 4 completions in total there is no
/// prior block, so the first half (completions 1-2) serves as the
/// prior benchmark and the second half (3-4) as the recent block,
/// under the same comparison — an early signal, labelled as such
/// by callers. An exercise appearing in fewer than 4 completions in
/// total is reported in `buildingData` instead. Exercises meeting
/// neither condition appear in neither list. An exercise whose
/// recent best 1RM is 0 (bodyweight / no weighted best) is never
/// plateaued: Epley 1RM is 0 at any rep count, so 0 <= 0 would
/// flag rising reps as a plateau. No reps-based progression
/// measure is invented here — that is a user decision.
public func plateauedExercises(completions: [[ExerciseBest]]) -> PlateauResult {
    // Best 1RM per exercise per completion.
    var perExercise: [String: [Int: Double]] = [:]
    for completion in completions {
        for best in completion {
            var byIndex = perExercise[best.exerciseId, default: [:]]
            let existing = byIndex[best.completionIndex] ?? best.bestSet1RM
            byIndex[best.completionIndex] = max(existing, best.bestSet1RM)
            perExercise[best.exerciseId] = byIndex
        }
    }

    let allIndices = Set(perExercise.values.flatMap { $0.keys })
    let recentIndices = Set(allIndices.sorted().suffix(4))

    var plateaued: [String] = []
    var buildingData: [String] = []
    for (exerciseId, byIndex) in perExercise {
        if byIndex.count < 4 {
            buildingData.append(exerciseId)
            continue
        }
        // Needs a full recent block of 4 and presence in every one.
        guard recentIndices.count == 4,
              recentIndices.allSatisfy({ byIndex[$0] != nil })
        else {
            continue
        }
        let recentMax = recentIndices.compactMap { byIndex[$0] }.max() ?? 0
        // Zero-best: a 0-lb best is 0 at any rep count, so it can
        // never beat — or be distinguished from — a prior 0. Such
        // exercises are never plateaued (see the function doc).
        guard recentMax > 0 else { continue }
        let priorValues = byIndex
            .filter { !recentIndices.contains($0.key) }
            .map { $0.value }
        if let priorMax = priorValues.max() {
            if recentMax <= priorMax {
                plateaued.append(exerciseId)
            }
            continue
        }
        // Exactly 4 completions, no prior block: split-half
        // comparison (first half = prior benchmark, second half =
        // recent block). See the file header, rule 3. This is the
        // only case that reaches here with a full recent block:
        // with 5+ completions a prior value always exists.
        let ordered = byIndex.keys.sorted()
        guard ordered.count == 4, recentIndices.count == 4, Set(ordered) == recentIndices else { continue }
        let priorHalfMax = ordered.prefix(2).compactMap { byIndex[$0] }.max()
        let recentHalfMax = ordered.suffix(2).compactMap { byIndex[$0] }.max()
        if let priorHalfMax, let recentHalfMax, recentHalfMax <= priorHalfMax {
            plateaued.append(exerciseId)
        }
    }

    return PlateauResult(plateaued: plateaued.sorted(), buildingData: buildingData.sorted())
}
