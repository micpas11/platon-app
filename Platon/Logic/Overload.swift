import Foundation

// MARK: - Overload
//
// Estimated 1RM (Epley), overload suggestions, working volume, and the
// best working set. Foundation only: no SwiftUI, no SwiftData, no
// persistence, no user data.
//
// Shared contract type defined in this file: SetType, plus
// EquipmentKind.
//
// ASSUMPTION (flagged): bestWorkingSet is defined here as the working
// or drop set with the highest Epley estimated 1RM, breaking ties by
// higher volume (weight x reps), then by earliest position. The spec
// only stated that it is restricted to working/drop sets, like
// workingVolume; the "best" criterion was not specified.

public enum SetType: String, Codable {
    case working
    case warmup
    case drop
    case deload
}

public enum EquipmentKind: String, Codable, CaseIterable {
    case machine
    case dumbbell
    case barbell
    case bodyweight
    case other
}

/// Epley estimated one-rep max: weight * (1 + reps / 30).
/// For reps <= 1 the estimate is the weight itself.
public func estimated1RM(weight: Double, reps: Int) -> Double {
    guard reps > 1 else { return weight }
    return weight * (1 + Double(reps) / 30)
}

/// Next-session suggestion after a set performed at `weight` for
/// `previousReps` reps against `repRange`, or nil when no change is
/// suggested.
///
/// Above the range: weight increases by the equipment increment
/// (machine/barbell 5, dumbbell 2.5, bodyweight/other 0) and reps
/// reset to the top of the range. Below the range: weight decreases
/// by the same increment (floored at 0) and reps reset to the top of
/// the range. Inside the range (inclusive of both bounds): nil for
/// every kind. For bodyweight and other kinds the increment is 0, so
/// an above/below-range suggestion keeps the weight unchanged and
/// only moves reps to the top of the range.
public func overloadSuggestion(
    previousReps: Int,
    repRange: ClosedRange<Int>,
    kind: EquipmentKind,
    weight: Double
) -> (weight: Double, reps: Int)? {
    guard !repRange.contains(previousReps) else { return nil }
    let increment: Double
    switch kind {
    case .machine, .barbell:
        increment = 5
    case .dumbbell:
        increment = 2.5
    case .bodyweight, .other:
        increment = 0
    }
    if previousReps > repRange.upperBound {
        return (weight: max(0, weight + increment), reps: repRange.upperBound)
    } else {
        return (weight: max(0, weight - increment), reps: repRange.upperBound)
    }
}

/// Working volume: the sum of weight x reps over .working and .drop
/// sets only. Warmup and deload sets are excluded.
public func workingVolume(sets: [(weight: Double, reps: Int, type: SetType)]) -> Double {
    var total = 0.0
    for set in sets {
        if set.type == .working || set.type == .drop {
            total += set.weight * Double(set.reps)
        }
    }
    return total
}

/// The best working set: the .working or .drop set with the highest
/// Epley estimated 1RM (see the file-header assumption for the tie
/// rules), or nil when there is no working or drop set. Warmup and
/// deload sets are excluded.
public func bestWorkingSet(
    sets: [(weight: Double, reps: Int, type: SetType)]
) -> (weight: Double, reps: Int)? {
    var best: (weight: Double, reps: Int)?
    var best1RM = 0.0
    var bestVolume = 0.0
    for set in sets {
        guard set.type == .working || set.type == .drop else { continue }
        let oneRM = estimated1RM(weight: set.weight, reps: set.reps)
        let volume = set.weight * Double(set.reps)
        if best == nil || oneRM > best1RM || (oneRM == best1RM && volume > bestVolume) {
            best = (weight: set.weight, reps: set.reps)
            best1RM = oneRM
            bestVolume = volume
        }
    }
    return best
}
