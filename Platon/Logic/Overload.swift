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

/// Patch 246: progression suggestion combining the rep-range
/// rule (`overloadSuggestion`) with last session's
/// post-workout feedback. Suggestion only — the caller shows
/// it as a tappable indicator; nothing auto-applies.
///
/// - Too easy: step up even inside the range (weight +
///   increment, reps reset to range top; bodyweight/other
///   +2 reps, capped at range top + 2).
/// - Too hard: step down even inside the range (weight −
///   increment floored at 0, reps at range bottom;
///   bodyweight/other −2 reps, floored at range bottom).
///   Never suggests below a weight already earned above the
///   range — above-range reps keep the plain rule.
/// - Just right / no feedback: the plain rep-range rule.
/// - Deload week: never suggests an increase; a too-hard
///   step-down still applies.
func progressionSuggestion(
    feedback: ExerciseFeedback?,
    previousReps: Int,
    repRange: ClosedRange<Int>,
    kind: EquipmentKind,
    weight: Double,
    isDeloadWeek: Bool
) -> (weight: Double, reps: Int)? {
    let increment: Double
    switch kind {
    case .machine, .barbell: increment = 5
    case .dumbbell: increment = 2.5
    case .bodyweight, .other: increment = 0
    }
    switch feedback {
    case .tooEasy where !isDeloadWeek:
        if increment > 0 {
            return (weight: weight + increment, reps: repRange.upperBound)
        }
        return (weight: weight, reps: min(previousReps + 2, repRange.upperBound + 2))
    case .tooHard where previousReps <= repRange.upperBound:
        if increment > 0 {
            let stepped = max(0, weight - increment)
            return stepped == weight && previousReps == repRange.lowerBound
                ? nil
                : (weight: stepped, reps: repRange.lowerBound)
        }
        let reps = max(repRange.lowerBound, previousReps - 2)
        return reps == previousReps ? nil : (weight: weight, reps: reps)
    default:
        guard let base = overloadSuggestion(
            previousReps: previousReps, repRange: repRange, kind: kind, weight: weight
        ) else { return nil }
        if isDeloadWeek, base.weight > weight { return nil }
        return base
    }
}

/// Equipment kind inferred from an exercise's free-text equipment
/// string, for the overload increment. Keyword matching: "smith"
/// counts as a machine (fixed bar path, plate increments). EZ-curl
/// and trap/hex bars count as barbells (Patch 143, F-23: "EZ-curl
/// bar" and "Trap bar" previously fell through to .other, so the
/// overload suggestion moved no weight at all). "trap" alone is
/// deliberately NOT matched: it appears inside "straps". Unknown
/// equipment falls back to .other (no weight increment: only the
/// rep suggestion applies).
public func equipmentKind(forEquipment equipment: String) -> EquipmentKind {
    let text = equipment.lowercased()
    if text.contains("smith") || text.contains("machine") || text.contains("selectorized")
        || text.contains("gravitron") || text.contains("pec deck") || text.contains("cable") {
        return .machine
    }
    if text.contains("dumbbell") || text.contains("kettlebell") {
        return .dumbbell
    }
    if text.contains("barbell") || text.contains("ez-bar") || text.contains("ez bar")
        || text.contains("ez-") || text.contains("landmine") || text.contains("t-bar")
        || text.contains("trap bar") || text.contains("trap-bar")
        || text.contains("hex bar") || text.contains("hex-bar") {
        return .barbell
    }
    if text.contains("bodyweight") || text.contains("none") || text.contains("mat")
        || text.contains("pull-up bar") || text.contains("parallel bars") {
        return .bodyweight
    }
    return .other
}

/// Whether an exercise is a timed hold rather than a rep-based set
/// (planks, dead hangs, carries, foam rolling). Timed holds get no
/// rep range and no overload arrows: suggesting "12 reps" for a
/// plank would be nonsense.
public func isTimedHold(name: String) -> Bool {
    let text = name.lowercased()
    return text.contains("plank") || text.contains("dead hang")
        || text.contains("carry") || text.contains("hold")
        || text.contains("foam rolling")
}

/// Patch 283 (QA W13): entry-aware form. A custom exercise
/// the user marked Timed is a timed hold whatever its name
/// says; bundled entries (no picked type) keep the name rule
/// exactly. Pure — the entry carries the type, so this file
/// still reads no store.
public func isTimedHold(entry: ExerciseEntry) -> Bool {
    // Patch 331: an explicit custom type decides alone — a
    // weight-and-reps custom named "Bar Hold" was forced
    // into timed logging by the name rule.
    if let customType = entry.customType { return customType == .timed }
    return isTimedHold(name: entry.name)
}

/// Default rep range for an exercise, from the researched consensus
/// (Schoenfeld et al. 2017/2021: hypertrophy is similar across
/// ~5-30 reps near failure; the ranges below are coaching consensus
/// by stability, fatigue, and joint stress, NOT per-exercise trial
/// evidence — no trial randomises reps by exercise).
///
/// Rules, in order:
/// 1. Named exceptions with a specific consensus (deadlifts, hip
///    thrusts, raises/flyes, calves, shrugs, face pulls, Olympic
///    lifts, kettlebell swings, neck/forearms).
/// 2. Group + equipment fallbacks (barbell compounds lower, machine
///    compounds mid, isolation higher).
/// 3. Cardio, functional, and recovery entries: nil (no rep range).
///
/// Ranges are inclusive ClosedRanges. Timed holds return nil.
public func defaultRepRange(for entry: ExerciseEntry) -> ClosedRange<Int>? {
    if isTimedHold(entry: entry) { return nil }
    // Patch 312: a standard the user set on their own
    // exercise beats every consensus rule below — it is
    // their target, and every consumer (program add, live
    // subline, overload arrows) reads through here.
    if let standard = entry.standardRepRange { return standard }
    let group = entry.group
    if group == "CARDIO" || group == "FUNCTIONAL" || group == "RECOVERY" { return nil }

    let id = entry.id
    let name = entry.name.lowercased()

    // --- Named exceptions (specific consensus) ---
    if id == "conventional-barbell-deadlift" || id == "sumo-deadlift-barbell" { return 4...6 }
    if id == "rack-pull-barbell" { return 5...8 }
    if id == "romanian-deadlift" || id == "db-romanian-deadlift"
        || id == "stiff-leg-deadlift-barbell" || id == "dumbbell-stiff-leg-deadlift" { return 8...12 }
    if name.contains("hip thrust") || id == "glute-bridge-barbell-bodyweight" { return 8...12 }
    if id == "kettlebell-swing" { return 10...20 }
    if id == "push-press-barbell" { return 5...8 }
    if name.contains("power clean") { return 1...5 }
    if name.contains("lateral raise") || name.contains("front raise")
        || name.contains("reverse fly") || name.contains("pec deck")
        || name.contains("chest fly") || name.contains("fly (") || name.contains("dumbbell fly") || name.contains("crossover") { return 12...20 }
    if id == "face-pull-cable-rope" { return 12...20 }
    if name.contains("shrug") { return 8...15 }
    if name.contains("pullover") { return 10...15 }
    if name.contains("calf raise") {
        if id == "seated-calf-raise-machine" { return 12...20 }
        return 8...15
    }
    if name.contains("neck") { return 12...20 }
    if group == "FOREARMS" {
        if id == "plate-pinch-hold" { return 12...20 }
        return 12...20
    }
    if id == "pull-up-bodyweight" || id == "chin-up-bodyweight" { return 6...12 }
    if id == "barbell-wrist-curl-palms-up" || id == "reverse-barbell-wrist-curl-palms-down" { return 12...20 }

    // --- Group + equipment fallbacks ---
    let kind = equipmentKind(forEquipment: entry.equipment)
    switch group {
    case "CHEST", "BACK", "SHOULDERS":
        if name.contains("curl") || name.contains("extension") || name.contains("pushdown")
            || name.contains("kickback") || name.contains("raise") {
            return 10...20
        }
        switch kind {
        case .barbell: return 6...10
        case .dumbbell: return 8...12
        case .machine: return 8...15
        case .bodyweight: return 6...12
        case .other: return 8...12
        }
    case "QUADRICEPS":
        if name.contains("leg extension") { return 10...20 }
        switch kind {
        case .barbell: return 6...10
        case .machine: return 8...15
        case .dumbbell, .bodyweight: return 8...12
        case .other: return 8...12
        }
    case "HAMSTRINGS":
        if name.contains("leg curl") { return 10...20 }
        return 8...12
    case "GLUTES":
        if name.contains("kickback") || name.contains("abduction") || name.contains("band walk") { return 12...20 }
        return 8...12
    case "BICEPS":
        return 10...15
    case "TRICEPS":
        if id == "close-grip-barbell-bench-press" || id == "jm-press-barbell" { return 6...10 }
        return 10...20
    case "CALVES":
        return 8...15
    case "ABS / CORE":
        if name.contains("leg raise") || id == "captains-chair-leg-raise" { return 8...15 }
        if name.contains("crunch") || name.contains("woodchop") { return 10...15 }
        return 12...20
    case "LEGS":
        if id == "hip-adduction-machine" { return 10...15 }
        return 12...20
    case "NECK":
        return 12...20
    default:
        return 8...12
    }
}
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

// MARK: - Patch 260: swap suggestions from last 8 weeks

/// One ranked swap candidate with plain-English reason chips.
/// Suggestions only — nothing here ever swaps by itself; the
/// user taps a row or doesn't (adoption #2, Dec 16, 2026).
struct SwapSuggestion {
    var entry: ExerciseEntry
    var score: Double
    var reasons: [String]
}

/// Ranked suggestions plus whether the exercise being swapped
/// out looks stalled over the window (the reference flow's
/// plateau framing; its math is server-side, this is ours).
struct SwapSuggestionResult {
    var suggestions: [SwapSuggestion]
    var currentStalled: Bool
    /// True when any history exists inside the 8-week window,
    /// so the sheet can honestly say the ranking used it.
    var usedHistory: Bool
    /// Patch 285: true when an equipment profile and/or
    /// injury areas shaped the ranking, so the sheet can say
    /// so instead of implying history did it all.
    var profileApplied: Bool = false
    /// Patch 285: candidates pushed to the bottom for loading
    /// a recorded injury area (still listed, warning chip —
    /// the user can still pick one; nothing auto-swaps).
    var injuryFlaggedCount: Int = 0
    /// Patch 285: candidates demoted for needing equipment
    /// outside the profile (still listed, "Needs …" chip).
    var equipmentMissingCount: Int = 0
}

/// Per-exercise performance inside the trailing 8 weeks.
private struct SwapHistoryStats {
    var sessionsInWindow = 0
    var lastDone: Date?
    var bestRecentHalf = 0.0   // best set score, last 4 weeks
    var bestPriorHalf = 0.0    // best set score, weeks 5–8
    var tooEasyCount = 0
    var tooHardCount = 0

    var isProgressing: Bool {
        bestPriorHalf > 0 && bestRecentHalf > bestPriorHalf * 1.01
    }
    var isStalled: Bool {
        sessionsInWindow >= 4 && bestPriorHalf > 0
            && bestRecentHalf <= bestPriorHalf * 1.01
    }
}

/// Ranks swap candidates for `current`. Candidates arrive
/// pre-tiered by muscle match (0 exact primary, 1 shared
/// parent muscle, 2 same group — the browser's tiers) with
/// their shared-secondary score; this layers canonical
/// equipment overlap (Patch 250 tags) and the user's last
/// 8 weeks on top: logged frequency, progression (best set
/// score last 4 weeks vs the 4 before), Patch 246 feedback,
/// recency, and freshness (not done in 6+ weeks ranks as a
/// fresh variation). History outside 8 weeks only feeds the
/// "not done in X wks" chip. Deterministic: score desc,
/// name A–Z on ties.
///
/// Patch 285 (equipment profile + injury-aware swaps): when
/// `equipmentProfileTags` is non-nil, candidates the profile
/// can actually do rank up ("Your equipment" / "No equipment
/// needed") and candidates needing kit outside it rank down
/// with a "Needs …" chip — demoted, never hidden, because
/// the user may be somewhere else today. Candidates loading
/// a recorded injury area sink below everything else with a
/// "Loads your …" warning chip; they stay tappable and
/// nothing ever swaps by itself. No profile and no injuries
/// = the Patch 260 ranking, unchanged (RDLs and everything
/// else rank on muscle/history alone).
func swapSuggestions(
    current: ExerciseEntry,
    candidates: [(entry: ExerciseEntry, tier: Int, secondaryScore: Int)],
    history: [(date: Date, exercises: [LoggedExercise])],
    now: Date = Date(),
    equipmentProfileTags: Set<String>? = nil,
    injuries: Set<InjuryPart> = []
) -> SwapSuggestionResult {
    let windowStart = now.addingTimeInterval(-56 * 24 * 3600)
    let halfStart = now.addingTimeInterval(-28 * 24 * 3600)
    var stats: [String: SwapHistoryStats] = [:]
    var usedHistory = false
    for session in history where session.date <= now {
        for logged in session.exercises {
            let completed = logged.sets.filter {
                $0.isComplete && ($0.type == .working || $0.type == .drop)
            }
            guard !completed.isEmpty else { continue }
            var entry = stats[logged.exerciseId] ?? SwapHistoryStats()
            if entry.lastDone == nil || session.date > entry.lastDone! {
                entry.lastDone = session.date
            }
            if session.date >= windowStart {
                usedHistory = true
                entry.sessionsInWindow += 1
                // Bodyweight sets score by reps; loaded sets by
                // estimated 1RM. Never mixed for one exercise in
                // practice, and only compared within itself.
                let best = completed.map {
                    $0.weight > 0 ? estimated1RM(weight: $0.weight, reps: $0.reps)
                                  : Double($0.reps)
                }.max() ?? 0
                if session.date >= halfStart {
                    entry.bestRecentHalf = max(entry.bestRecentHalf, best)
                } else {
                    entry.bestPriorHalf = max(entry.bestPriorHalf, best)
                }
                switch logged.feedback {
                case .tooEasy: entry.tooEasyCount += 1
                case .tooHard: entry.tooHardCount += 1
                case .justRight, nil: break
                }
            }
            stats[logged.exerciseId] = entry
        }
    }

    let currentTags = Set(current.equipmentTagList)
    var injuryFlaggedCount = 0
    var equipmentMissingCount = 0
    let suggestions = candidates.map { candidate -> SwapSuggestion in
        let entry = candidate.entry
        let stat = stats[entry.id] ?? SwapHistoryStats()
        var score: Double
        switch candidate.tier {
        case 0: score = 100
        case 1: score = 70
        default: score = 35
        }
        score += Double(candidate.secondaryScore) * 4

        let sharedTags = currentTags.intersection(entry.equipmentTagList)
        score += min(Double(sharedTags.count) * 12, 24)

        score += Double(min(stat.sessionsInWindow, 8)) * 3
        if stat.isProgressing { score += 18 }
        score += min(Double(stat.tooEasyCount) * 4, 8)
        score -= min(Double(stat.tooHardCount) * 6, 12)

        var weeksSinceDone: Int?
        if let lastDone = stat.lastDone {
            let days = now.timeIntervalSince(lastDone) / 86400
            if days <= 14 { score += 6 } else if days <= 56 { score += 3 }
            weeksSinceDone = Int(days / 7)
            if let weeks = weeksSinceDone, weeks >= 6 { score += 10 }
        } else {
            score += 8
        }

        // Patch 285: profile signals lead the chips, so the
        // warning/equipment reason is never the one cut by
        // the 3-chip cap.
        var reasons: [String] = []
        let injuryHits = injuryPartsLoading(entry, injuries: injuries)
        if !injuryHits.isEmpty {
            // Below every non-flagged candidate, whatever its
            // tier/history score: a swap suggestion must not
            // lead with work that loads the injured area.
            score -= 1000
            injuryFlaggedCount += 1
            let label = injuryAreaOptions
                .first { injuryHits.contains($0.part) }?.label ?? "injured area"
            reasons.append("Loads your \(label.lowercased())")
        }
        var profileChip: String? = nil
        if let profileTags = equipmentProfileTags {
            let needed = equipmentTags(for: entry)
            let missing = needed.subtracting(profileTags)
            if missing.isEmpty {
                score += 35
                profileChip = needed.isEmpty
                    ? "No equipment needed" : "Your equipment"
            } else {
                score -= 120
                equipmentMissingCount += 1
                let names = missing.sorted()
                    .map { equipmentLabel(forTag: $0).lowercased().replacingOccurrences(of: "trx", with: "TRX") }
                profileChip = "Needs " + names.prefix(2).joined(separator: " + ")
            }
            if let profileChip { reasons.append(profileChip) }
        }
        if stat.isProgressing { reasons.append("Progressing") }
        if profileChip == nil, !sharedTags.isEmpty {
            reasons.append("Same equipment")
        }
        if stat.sessionsInWindow >= 3 {
            reasons.append("\(stat.sessionsInWindow)× in 8 weeks")
        }
        if let weeks = weeksSinceDone, weeks >= 6 {
            reasons.append("Not done in \(weeks) weeks")
        } else if stat.lastDone == nil {
            reasons.append("New to you")
        }
        if stat.tooEasyCount >= 2 { reasons.append("Felt too easy") }
        if candidate.tier == 0 { reasons.append("Same muscle") }

        return SwapSuggestion(entry: entry, score: score,
                              reasons: Array(reasons.prefix(3)))
    }.sorted {
        if $0.score != $1.score { return $0.score > $1.score }
        return $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending
    }

    return SwapSuggestionResult(
        suggestions: suggestions,
        currentStalled: stats[current.id]?.isStalled ?? false,
        usedHistory: usedHistory,
        profileApplied: equipmentProfileTags != nil || !injuries.isEmpty,
        injuryFlaggedCount: injuryFlaggedCount,
        equipmentMissingCount: equipmentMissingCount
    )
}
