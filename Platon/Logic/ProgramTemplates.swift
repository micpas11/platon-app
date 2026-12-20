import Foundation

// MARK: - Program setup wizard + generator
//
// Turns the first-run answers (training days, priority,
// emphasis, workout type, split, gym/equipment, injuries)
// into a saved TrainingProgram: named days with exercise lists, set
// counts, and researched default rep ranges. The training days ARE
// the days the user picked (Patch 24: the old availability +
// days-per-week steps are one step), and the gym preset +
// equipment checklist are one step whose ticks are the exact
// equipment selection (see `availableTags`).
// counts, and researched default rep ranges.
//
// This is a generator, not a coach: pools are curated from the
// bundled library, equipment filtering is keyword-based, and every
// fallback is reported in `notes` so the summary screen can show
// exactly what was assumed. Nothing here invents an exercise: every
// pool id must exist in exercises.json (the generator silently
// drops unknown ids, so a typo can only shrink a day, never crash).

// MARK: Answers

public enum ProgramPrioritize: String, CaseIterable, Codable {
    case balanced
    case chest
    case back
    case arms
    case shoulders
    case legs
    case glutes

    public var label: String {
        switch self {
        case .balanced: return "Grow everything equally"
        case .chest: return "Chest"
        case .back: return "Back"
        case .arms: return "Arms"
        case .shoulders: return "Shoulders"
        case .legs: return "Legs"
        case .glutes: return "Glutes"
        }
    }
}

/// Patch 265: the wizard's muscle-priority picks, granular and
/// multi-select (the wizard offers exactly these ten). EVERY pick
/// affects generation (see `generateProgram`): matching exercises
/// sort first in their day, get +1 set wherever chosen, and the
/// first day that trains the muscle gains an extra exercise for it
/// when none was already chosen there. Declaration order is the
/// wizard's chip order and the deterministic processing order.
public enum ProgramPriorityMuscle: String, CaseIterable, Codable {
    case chest
    case back
    case shoulders
    case biceps
    case triceps
    case quadriceps
    case hamstrings
    case glutes
    case calves
    case core

    public var label: String {
        switch self {
        case .chest: return "Chest"
        case .back: return "Back"
        case .shoulders: return "Shoulders"
        case .biceps: return "Biceps"
        case .triceps: return "Triceps"
        case .quadriceps: return "Quadriceps"
        case .hamstrings: return "Hamstrings"
        case .glutes: return "Glutes"
        case .calves: return "Calves"
        case .core: return "Core"
        }
    }
}

/// Patch 265: the wizard's training-type picks, multi-select
/// (exactly these five). EVERY pick affects generation (see
/// `generateProgram` for the set/rep rules and how picks combine);
/// none is decorative. Declaration order is the wizard's chip
/// order and the order the summary notes report them in.
public enum ProgramTrainingType: String, CaseIterable, Codable {
    case strength
    case buildMuscle
    case athleticPower
    case generalFitness
    case endurance

    public var label: String {
        switch self {
        case .strength: return "Strength"
        case .buildMuscle: return "Build muscle"
        case .athleticPower: return "Athletic power"
        case .generalFitness: return "General fitness"
        case .endurance: return "Endurance"
        }
    }
}

public enum ProgramEmphasis: String, CaseIterable, Codable {
    case balanced
    case upper
    case lower

    public var label: String {
        switch self {
        case .balanced: return "Upper and lower equally"
        case .upper: return "Upper body more"
        case .lower: return "Lower body more"
        }
    }
}

public enum ProgramWorkoutType: String, CaseIterable, Codable {
    case noPreference
    case fullBody
    case targeted

    public var label: String {
        switch self {
        case .noPreference: return "No preference"
        case .fullBody: return "Full body"
        case .targeted: return "Target specific muscle groups"
        }
    }
}

public enum ProgramGymType: String, CaseIterable, Codable {
    case fullGym
    case limited
    case home
    case dumbbellsOnly
    case bands
    case bodyweight
    case custom

    public var label: String {
        switch self {
        case .fullGym: return "Full gym"
        case .limited: return "Limited"
        case .home: return "Home"
        case .dumbbellsOnly: return "Dumbbells only"
        case .bands: return "Bands"
        case .bodyweight: return "Bodyweight"
        case .custom: return "Custom"
        }
    }
}

public enum InjuryPart: String, CaseIterable, Codable {
    case back
    case knee
    case shoulder
    case elbow
    case hip
    case wrist
    case ankle
    // Patch 264: the wizard always offered a Neck chip; it now
    // has a native part and real exclusions (below) instead of
    // being silently dropped in the wizard's mapping.
    case neck

    public var label: String { rawValue.capitalized }
}

/// One wizard answer set. `availableWeekdays` uses Calendar
/// numbering (1 = Sunday ... 7 = Saturday) and IS the training-day
/// set: the days the user picked in the merged "Which days do you
/// train?" step are exactly the days that get workouts. `daysPerWeek`
/// is derived from that set (clamped to the wizard's 2...6 range),
/// never a separate answer: the old days-per-week Stepper is gone
/// (Patch 24), so no caller can ask for fewer days than were picked
/// and silently truncate the selection.
public struct ProgramAnswers {
    public var availableWeekdays: Set<Int>
    public var daysPerWeek: Int { min(max(availableWeekdays.count, 2), 6) }
    public var prioritize: ProgramPrioritize
    /// Patch 265: every muscle-priority pick. When non-empty this
    /// is what generation uses; `prioritize` above is the legacy
    /// single-pick field, still honoured (mapped to its muscles)
    /// when this set is empty, so older callers keep their effect.
    public var prioritizedMuscles: Set<ProgramPriorityMuscle>
    /// Patch 265: every training-type pick. Empty (the default,
    /// for non-wizard callers) means no type adjustment — the
    /// pre-265 sets/reps. The wizard requires at least one pick.
    public var trainingTypes: Set<ProgramTrainingType>
    public var emphasis: ProgramEmphasis
    public var workoutType: ProgramWorkoutType
    public var splitId: String
    public var gymType: ProgramGymType
    public var customEquipmentTags: Set<String>
    public var injuries: Set<InjuryPart>

    public init(
        availableWeekdays: Set<Int> = [2, 3, 4, 5, 6, 7],
        // Retained ONLY for source compatibility with existing call
        // sites and tests: it is intentionally ignored (assistant-
        // chosen, Patch 24). The count is derived from
        // `availableWeekdays` above, so a stale or contradictory
        // value here can never truncate the picked days. Remove
        // this parameter (and update its call sites) in a later
        // cleanup pass; do not read it back as meaningful.
        daysPerWeek: Int = 5,
        prioritize: ProgramPrioritize = .balanced,
        prioritizedMuscles: Set<ProgramPriorityMuscle> = [],
        trainingTypes: Set<ProgramTrainingType> = [],
        emphasis: ProgramEmphasis = .balanced,
        workoutType: ProgramWorkoutType = .noPreference,
        splitId: String = "",
        gymType: ProgramGymType = .fullGym,
        customEquipmentTags: Set<String> = [],
        injuries: Set<InjuryPart> = []
    ) {
        _ = daysPerWeek
        self.availableWeekdays = availableWeekdays
        self.prioritize = prioritize
        self.prioritizedMuscles = prioritizedMuscles
        self.trainingTypes = trainingTypes
        self.emphasis = emphasis
        self.workoutType = workoutType
        self.splitId = splitId
        self.gymType = gymType
        self.customEquipmentTags = customEquipmentTags
        self.injuries = injuries
    }
}

// MARK: - Splits

public enum WorkoutKind: String {
    case push
    case pull
    case legs
    case upper
    case lower
    case fullBodyA
    case fullBodyB
    case fullBodyC
    case chest
    case back
    case shoulders
    case arms
    case glutes

    public var label: String {
        switch self {
        case .push: return "Push"
        case .pull: return "Pull"
        case .legs: return "Legs"
        case .upper: return "Upper"
        case .lower: return "Lower"
        case .fullBodyA: return "Full Body"
        case .fullBodyB: return "Full Body"
        case .fullBodyC: return "Full Body"
        case .chest: return "Chest"
        case .back: return "Back"
        case .shoulders: return "Shoulders"
        case .arms: return "Arms"
        case .glutes: return "Glutes"
        }
    }

    /// Whether the day is predominantly upper-body work (for the
    /// emphasis step's exercise counts).
    public var isUpper: Bool {
        switch self {
        case .push, .pull, .upper, .chest, .back, .shoulders, .arms: return true
        case .legs, .lower, .glutes: return false
        case .fullBodyA, .fullBodyB, .fullBodyC: return false
        }
    }
}

public struct SplitOption: Identifiable {
    public let id: String
    public let title: String
    public let shortTitle: String
    public let kinds: [WorkoutKind]
    public let recommended: Bool
}

/// Splits offered for a days-per-week count, filtered by the
/// workout-type preference. The first option in the returned
/// (filtered) list is the recommended one, so every filtered list
/// — full-body-only, targeted-only, and no-preference, for 2–6
/// days — has exactly one Recommended option.
public func splitOptions(daysPerWeek: Int, workoutType: ProgramWorkoutType) -> [SplitOption] {
    // Out-of-range day counts clamp to the wizard's 2...6 range
    // instead of silently serving 6-day splits (the old
    // `default:` branch). The merged days step already enforces
    // 2...6; this guards direct callers.
    let clampedDays = min(max(daysPerWeek, 2), 6)
    let fullBodyOnly = workoutType == .fullBody
    let targetedOnly = workoutType == .targeted
    var options: [SplitOption] = []
    switch clampedDays {
    case 2:
        if !targetedOnly {
            options.append(SplitOption(id: "fb2", title: "2-Day Full Body", shortTitle: "Full Body", kinds: [.fullBodyA, .fullBodyB], recommended: true))
        }
        if !fullBodyOnly {
            options.append(SplitOption(id: "ul2", title: "2-Day Upper/Lower", shortTitle: "Upper/Lower", kinds: [.upper, .lower], recommended: false))
        }
    case 3:
        if !targetedOnly {
            options.append(SplitOption(id: "fb3", title: "3-Day Full Body", shortTitle: "Full Body", kinds: [.fullBodyA, .fullBodyB, .fullBodyC], recommended: true))
        }
        if !fullBodyOnly {
            options.append(SplitOption(id: "ppl3", title: "3-Day Push/Pull/Legs", shortTitle: "Push/Pull/Legs", kinds: [.push, .pull, .legs], recommended: false))
            options.append(SplitOption(id: "ul3", title: "3-Day Upper/Lower + Full Body", shortTitle: "Upper/Lower", kinds: [.upper, .lower, .fullBodyA], recommended: false))
        }
    case 4:
        if !fullBodyOnly {
            options.append(SplitOption(id: "ul4", title: "4-Day Upper/Lower", shortTitle: "Upper/Lower", kinds: [.upper, .lower, .upper, .lower], recommended: true))
        }
        if !targetedOnly {
            options.append(SplitOption(id: "fb4", title: "4-Day Full Body", shortTitle: "Full Body", kinds: [.fullBodyA, .fullBodyB, .fullBodyC, .fullBodyA], recommended: false))
        }
        if !fullBodyOnly {
            options.append(SplitOption(id: "pplu4", title: "4-Day Push/Pull/Legs + Upper", shortTitle: "Push/Pull/Legs", kinds: [.push, .pull, .legs, .upper], recommended: false))
        }
    case 5:
        if !fullBodyOnly {
            options.append(SplitOption(id: "ulppl5", title: "5-Day Upper/Lower + Push/Pull/Legs", shortTitle: "UL/Push/Pull/Legs", kinds: [.upper, .lower, .push, .pull, .legs], recommended: true))
        }
        if !targetedOnly {
            options.append(SplitOption(id: "fb5", title: "5-Day Full Body", shortTitle: "Full Body", kinds: [.fullBodyA, .fullBodyB, .fullBodyC, .fullBodyA, .fullBodyB], recommended: false))
        }
        if !fullBodyOnly {
            options.append(SplitOption(id: "bro5", title: "5-Day Bro Split", shortTitle: "Bro Split", kinds: [.chest, .back, .shoulders, .arms, .legs], recommended: false))
            options.append(SplitOption(id: "ppl5", title: "5-Day Push/Pull/Legs", shortTitle: "Push/Pull/Legs", kinds: [.push, .pull, .legs, .push, .pull], recommended: false))
        }
    default: // 6
        if !fullBodyOnly {
            options.append(SplitOption(id: "ppl6", title: "6-Day Push/Pull/Legs", shortTitle: "Push/Pull/Legs", kinds: [.push, .pull, .legs, .push, .pull, .legs], recommended: true))
        }
        if !targetedOnly {
            options.append(SplitOption(id: "fb6", title: "6-Day Full Body", shortTitle: "Full Body", kinds: [.fullBodyA, .fullBodyB, .fullBodyC, .fullBodyA, .fullBodyB, .fullBodyC], recommended: false))
        }
        if !fullBodyOnly {
            options.append(SplitOption(id: "ul6", title: "6-Day Upper/Lower", shortTitle: "Upper/Lower", kinds: [.upper, .lower, .upper, .lower, .upper, .lower], recommended: false))
        }
    }
    // Mark the first option in the filtered list recommended (and
    // only that one), whatever the filter removed. The literals
    // above carry the unfiltered recommendation; recomputing here
    // keeps every filtered list honest without duplicating the
    // switch for each preference.
    return options.enumerated().map { index, option in
        SplitOption(id: option.id, title: option.title, shortTitle: option.shortTitle, kinds: option.kinds, recommended: index == 0)
    }
}

// MARK: - Exercise pools (curated library ids)

private let pools: [WorkoutKind: [String]] = [
    .push: ["barbell-bench-press-flat", "incline-dumbbell-bench-press", "seated-dumbbell-shoulder-press", "dumbbell-lateral-raise", "rope-pushdown", "overhead-rope-triceps-extension", "chest-dip-parallel-bars", "cable-crossover-high-to-low", "machine-shoulder-press", "incline-barbell-bench-press"],
    .pull: ["pull-up-bodyweight", "bent-over-barbell-row", "wide-grip-lat-pulldown", "single-arm-dumbbell-row", "face-pull-cable-rope", "barbell-curl", "seated-cable-row-mid-upper-back-focused", "hammer-curl-dumbbell", "barbell-shrug", "straight-arm-pulldown-cable"],
    .legs: ["barbell-back-squat", "leg-press-45-degree-standard-foot-placement-machine", "seated-leg-extensions", "seated-leg-curls", "standing-calf-raise-machine", "barbell-hip-thrust", "bulgarian-split-squat-dumbbell", "walking-lunge-dumbbell"],
    .upper: ["barbell-bench-press-flat", "bent-over-barbell-row", "seated-dumbbell-shoulder-press", "wide-grip-lat-pulldown", "dumbbell-lateral-raise", "barbell-curl", "rope-pushdown", "incline-dumbbell-bench-press"],
    .lower: ["barbell-back-squat", "romanian-deadlift", "leg-press-45-degree-standard-foot-placement-machine", "seated-leg-extensions", "seated-leg-curls", "standing-calf-raise-machine", "barbell-hip-thrust"],
    .fullBodyA: ["barbell-back-squat", "barbell-bench-press-flat", "bent-over-barbell-row", "seated-dumbbell-shoulder-press", "barbell-curl", "standing-calf-raise-machine"],
    .fullBodyB: ["conventional-barbell-deadlift", "incline-dumbbell-bench-press", "wide-grip-lat-pulldown", "dumbbell-lateral-raise", "rope-pushdown", "seated-leg-curls"],
    .fullBodyC: ["bulgarian-split-squat-dumbbell", "chest-dip-parallel-bars", "single-arm-dumbbell-row", "machine-shoulder-press", "hammer-curl-dumbbell", "barbell-hip-thrust"],
    .chest: ["barbell-bench-press-flat", "incline-barbell-bench-press", "dumbbell-fly-flat-bench", "pec-deck-fly-machine", "chest-dip-parallel-bars", "push-up-bodyweight", "cable-crossover-high-to-low", "incline-dumbbell-bench-press"],
    .back: ["pull-up-bodyweight", "bent-over-barbell-row", "wide-grip-lat-pulldown", "single-arm-dumbbell-row", "seated-cable-row-mid-upper-back-focused", "barbell-shrug", "back-extension-hyperextension", "straight-arm-pulldown-cable"],
    .shoulders: ["standing-overhead-barbell-press", "seated-dumbbell-shoulder-press", "dumbbell-lateral-raise", "face-pull-cable-rope", "reverse-pec-deck-fly-machine", "upright-row-ez-bar-barbell", "arnold-press-dumbbell", "cable-lateral-raise-single-arm"],
    .arms: ["barbell-curl", "incline-dumbbell-curl", "hammer-curl-dumbbell", "rope-pushdown", "skull-crusher-lying-ez-bar-triceps-extension", "cable-curl-straight-bar", "overhead-rope-triceps-extension", "dumbbell-kickback"],
    .glutes: ["barbell-hip-thrust", "sumo-deadlift-barbell", "cable-glute-kickback", "hip-abduction-machine", "curtsy-lunge-dumbbell", "single-leg-hip-thrust", "machine-hip-thrust", "glute-bridge-barbell-bodyweight"],
]

// MARK: - Equipment tags (keyword matching over id + name + equipment)

/// Tags an exercise needs. An exercise with no tags needs no
/// equipment (bodyweight/mat) and is always available. Equipment
/// marked "optional" is never required: semicolon-separated
/// segments containing "optional" (for example the pull-up's
/// "belt/band optional") are dropped before keyword matching, so
/// optional kit never excludes an exercise from a gym that lacks
/// it. The pull-up therefore needs only the pullup tag (the bar),
/// not a band tag. Two further keyword traps are handled below:
/// "Cable machine" wording is a cable station, not a fixed
/// machine, and "t-bar" must be a standalone token (it appears
/// inside "straight-bar" and "deadlift-barbell" without meaning
/// T-bar work).
public func equipmentTags(for entry: ExerciseEntry) -> Set<String> {
    let requiredEquipment = entry.equipment
        .components(separatedBy: ";")
        .filter { !$0.lowercased().contains("optional") }
        .joined(separator: ";")
    let text = "\(entry.id) \(entry.name) \(requiredEquipment)".lowercased()
    var tags: Set<String> = []
    if text.contains("smith") { tags.insert("smith") }
    if text.contains("cable") { tags.insert("cable") }
    if text.contains("dumbbell") { tags.insert("dumbbell") }
    if text.contains("barbell") || text.contains("ez-bar") || text.contains("ez bar")
        || containsStandaloneTBar(text) || text.contains("landmine") { tags.insert("barbell") }
    // Strip the "cable machine" phrase before the machine check:
    // a cable station is not a fixed machine, and Limited gyms
    // grant `cable` but not `machine` — deriving `machine` from
    // the phrase silently removed all cable work from Limited
    // programs. Genuine machines still match via "machine"
    // itself or the selectorized/pec-deck/etc. keywords.
    let machineText = text.replacingOccurrences(of: "cable machine", with: "cable")
    if machineText.contains("machine") || machineText.contains("selectorized") || machineText.contains("gravitron")
        || machineText.contains("pec deck") || machineText.contains("ghd") || machineText.contains("ab coaster")
        || machineText.contains("captain") { tags.insert("machine") }
    if text.contains("kettlebell") { tags.insert("kettlebell") }
    if text.contains("band") { tags.insert("band") }
    if text.contains("pull-up") || text.contains("chin-up") || text.contains("parallel bars")
        || text.contains("dip station") { tags.insert("pullup") }
    if text.contains("bench") { tags.insert("bench") }
    if text.contains("plate") { tags.insert("plate") }
    if text.contains("medicine ball") { tags.insert("medball") }
    if text.contains("stability ball") || text.contains("swiss ball") { tags.insert("ball") }
    if text.contains("box") || text.contains("step") { tags.insert("box") }
    if text.contains("trx") { tags.insert("trx") }
    if text.contains("sled") { tags.insert("sled") }
    return tags
}

/// Whether "t-bar" appears as a standalone token in the
/// lowercased id/name/equipment text. The bare substring also
/// fires inside "straight-bar" (the preceding letter belongs to
/// "straight") and "deadlift-barbell" (inside "t-barbell"), so
/// both neighbours must be non-letters/digits (or the string
/// edges) for the match to count as T-bar work.
private func containsStandaloneTBar(_ text: String) -> Bool {
    var searchFrom = text.startIndex
    while let range = text.range(of: "t-bar", range: searchFrom..<text.endIndex) {
        let beforeChar: Character? = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
        let afterChar: Character? = range.upperBound == text.endIndex ? nil : text[range.upperBound]
        let beforeOK = beforeChar.map { !$0.isLetter && !$0.isNumber } ?? true
        let afterOK = afterChar.map { !$0.isLetter && !$0.isNumber } ?? true
        if beforeOK && afterOK { return true }
        searchFrom = range.upperBound
    }
    return false
}

/// Tags a gym type makes available. Rule (Patch 24): an explicit
/// equipment selection wins over the gym preset. The wizard keeps
/// `customTags` in sync with the checklist ticks at all times, so a
/// non-empty `customTags` is exactly what the user ticked, and
/// generation must be constrained to exactly those tags — the old
/// behaviour (non-custom gym types silently ignoring `customTags`)
/// let a restricted selection generate a full-gym program. An empty
/// `customTags` means "no explicit selection": the preset applies
/// (for `.custom`, empty means bodyweight-only, as before). The
/// wizard additionally sets `gymType` to `.custom` whenever the
/// ticks are edited, so the stored answers stay honest about which
/// of the two the selection came from.
public func availableTags(gymType: ProgramGymType, customTags: Set<String>) -> Set<String> {
    if !customTags.isEmpty { return customTags }
    switch gymType {
    case .fullGym:
        return ["smith", "cable", "dumbbell", "barbell", "machine", "kettlebell", "band", "pullup", "bench", "plate", "medball", "ball", "box", "trx", "sled"]
    case .limited:
        return ["cable", "dumbbell", "barbell", "kettlebell", "band", "pullup", "bench", "plate", "medball", "ball", "box", "trx", "sled"]
    case .home:
        return ["dumbbell", "kettlebell", "band", "pullup", "bench", "plate", "medball", "ball", "box"]
    case .dumbbellsOnly:
        return ["dumbbell", "bench", "box"]
    case .bands:
        return ["band"]
    case .bodyweight:
        return []
    case .custom:
        return customTags
    }
}

/// Checklist items for the gym/equipment step: label + the tag it
/// grants. Exactly ONE row per tag `equipmentTags()` can produce
/// (all 15), each row mapping to exactly one existing tag — no new
/// tags are invented, and no exotic equipment beyond what the
/// library can use. The old list (Patch 23) had 22 rows with
/// several labels sharing one tag (three bench rows, six machine
/// rows, two band rows) and NO rows for medball, trx, or sled, on
/// the claim that no pool exercise needs them. That claim was
/// pool-scoped and misleading: `equipmentTags()` does produce
/// those tags from real library entries (e.g. Medicine Ball Slam,
/// TRX Suspension Row, Sled Push), so a user with that kit had no
/// way to say so. Bodyweight needs no row: exercises with no tags
/// are always available. Grouping for presentation lives in the
/// wizard view only; this list is the single source of rows.
public let customEquipmentChecklist: [(label: String, tag: String)] = [
    ("Barbell", "barbell"), ("Dumbbells", "dumbbell"),
    ("Kettlebells", "kettlebell"), ("Weight plates", "plate"),
    ("Cable station", "cable"), ("Machines", "machine"),
    ("Smith machine", "smith"), ("Pull-up bar", "pullup"),
    ("Bench", "bench"), ("Plyo box / step", "box"),
    ("Resistance bands", "band"), ("Medicine ball", "medball"),
    ("Stability ball", "ball"), ("Suspension trainer (TRX)", "trx"),
    ("Sled", "sled"),
]

// MARK: - Injury exclusions

/// Id substrings excluded per injured part. Conservative on
/// purpose: an excluded exercise can be re-added by hand in the
/// day editor, and the summary lists what was left out.
private let injuryExclusions: [InjuryPart: [String]] = [
    .back: ["deadlift", "rack-pull", "bent-over", "back-extension"],
    .knee: ["squat", "lunge", "leg-press", "hack-squat", "step-up", "leg-extension"],
    .shoulder: ["overhead", "shoulder-press", "lateral-raise", "upright-row", "z-press", "landmine-press", "arnold-press", "front-raise"],
    .elbow: ["curl", "extension", "pushdown", "skull", "kickback", "jm-press"],
    .hip: ["hip-thrust", "lunge", "squat", "sumo", "curtsy"],
    .wrist: ["wrist", "farmers", "pinch", "roller"],
    .ankle: ["calf", "lunge", "step-up", "squat"],
    // Patch 264: direct neck loading only — the three library
    // neck exercises (flexion/extension/lateral flexion) carry
    // "neck" in id and name; shrugs/traps work is not excluded.
    .neck: ["neck-flexion", "neck-extension"],
]

// MARK: - Equipment / injury profile (Patch 285)

/// Stored in `Profile.equipmentProfileTags` when the user has
/// an equipment profile with NO kit (bodyweight only), so an
/// empty stored string keeps its Patch 275 meaning — no
/// profile set up, no equipment filtering — instead of
/// silently meaning bodyweight-only for every existing user.
public let equipmentProfileBodyweightOnlyTag = "bodyweight-only"

/// Parses the stored comma-joined equipment profile. Nil =
/// no profile (swap ranking ignores equipment); an empty set
/// = bodyweight-only profile; otherwise the ticked tags from
/// `customEquipmentChecklist`. Unknown tags are dropped, so a
/// stale import can never invent equipment.
public func equipmentProfileTags(fromRaw raw: String) -> Set<String>? {
    let parts = raw.split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        .filter { !$0.isEmpty }
    guard !parts.isEmpty else { return nil }
    let known = Set(customEquipmentChecklist.map(\.tag))
    return Set(parts.filter { known.contains($0) })
}

/// The stored form of an equipment profile: nil (no profile)
/// stores empty; an empty set (bodyweight only) stores the
/// sentinel above; otherwise the tags, sorted.
public func equipmentProfileRaw(tags: Set<String>?) -> String {
    guard let tags else { return "" }
    if tags.isEmpty { return equipmentProfileBodyweightOnlyTag }
    return tags.sorted().joined(separator: ",")
}

/// Injury areas in wizard order, label + part. The one list
/// Settings and the wizard wording share ("Lower back", not
/// the raw "back").
public let injuryAreaOptions: [(label: String, part: InjuryPart)] = [
    ("Lower back", .back), ("Shoulder", .shoulder),
    ("Knee", .knee), ("Elbow", .elbow), ("Wrist", .wrist),
    ("Hip", .hip), ("Ankle", .ankle), ("Neck", .neck),
]

/// Parses stored injury areas (comma-joined wizard labels
/// from Patch 275, or raw part names from an import).
/// Unknown words are dropped.
public func injuryParts(fromRaw raw: String) -> Set<InjuryPart> {
    var parts: Set<InjuryPart> = []
    for piece in raw.split(separator: ",") {
        let word = piece.trimmingCharacters(in: .whitespaces).lowercased()
        if let option = injuryAreaOptions.first(where: { $0.label.lowercased() == word }) {
            parts.insert(option.part)
        } else if let part = InjuryPart(rawValue: word) {
            parts.insert(part)
        }
    }
    return parts
}

/// The stored form of the injury areas: wizard labels in
/// wizard order, comma-joined (the Patch 275 format).
public func injuryAreasRaw(parts: Set<InjuryPart>) -> String {
    injuryAreaOptions.filter { parts.contains($0.part) }
        .map(\.label).joined(separator: ",")
}

/// Which of the user's injured parts this exercise loads,
/// by the same conservative id/name substrings program
/// generation excludes on. Empty = no known loading. This
/// is a ranking signal for swaps, never a medical claim,
/// and it bans nothing app-wide: with no injuries recorded
/// every exercise — RDLs included — ranks as before.
public func injuryPartsLoading(_ entry: ExerciseEntry,
                               injuries: Set<InjuryPart>) -> Set<InjuryPart> {
    guard !injuries.isEmpty else { return [] }
    let name = entry.name.lowercased()
    return injuries.filter { part in
        (injuryExclusions[part] ?? []).contains { pattern in
            // Patch 331: elbow "curl"/"extension" substrings
            // also matched leg curls/extensions, hamstring
            // curls, neck/back extensions.
            if part == .elbow,
               ["leg", "hamstring", "neck", "back-extension", "hyperextension"]
                   .contains(where: { entry.id.contains($0) }) {
                return false
            }
            return entry.id.contains(pattern) || name.contains(pattern)
        }
    }
}

/// Plain label for an equipment tag ("pullup" -> "Pull-up
/// bar"), for "Needs …" swap chips.
public func equipmentLabel(forTag tag: String) -> String {
    customEquipmentChecklist.first { $0.tag == tag }?.label ?? tag
}

// MARK: - Generation

struct ProgramGeneration {
    let name: String
    let days: [ProgramDay]
    let notes: [String]
}

/// Primary-muscle keywords per priority pick (Patch 265), spelled
/// in the library's own `primaryMuscles` vocabulary ("pec major",
/// "lats", "calves", "glutes" — the old single-priority keywords
/// said "gluteus"/"gastrocnemius", which no entry carries, so a
/// legs/glutes priority silently matched nothing). Biceps includes
/// its elbow-flexor partners (hammer curls are brachialis-primary);
/// back includes traps/rhomboids/erectors; core is the abdominal
/// vocabulary plus the literal "core".
private func priorityKeywords(_ muscle: ProgramPriorityMuscle) -> [String] {
    switch muscle {
    case .chest: return ["pec"]
    case .back: return ["lats", "upper back", "traps", "rhomboids", "spinal erectors"]
    case .shoulders: return ["deltoid", "shoulders"]
    case .biceps: return ["biceps", "brachialis", "brachioradialis"]
    case .triceps: return ["triceps"]
    case .quadriceps: return ["quadriceps"]
    case .hamstrings: return ["hamstrings"]
    case .glutes: return ["glutes", "gluteus"]
    case .calves: return ["calves"]
    case .core: return ["rectus abdominis", "obliques", "transverse abdominis", "core"]
    }
}

/// The legacy single priority as granular muscles, used only when
/// no granular picks were supplied. `.legs` keeps its old reach
/// (quads, hamstrings, glutes, calves); `.arms` is both arm picks.
private func legacyPriorityMuscles(_ prioritize: ProgramPrioritize) -> Set<ProgramPriorityMuscle> {
    switch prioritize {
    case .balanced: return []
    case .chest: return [.chest]
    case .back: return [.back]
    case .arms: return [.biceps, .triceps]
    case .shoulders: return [.shoulders]
    case .legs: return [.quadriceps, .hamstrings, .glutes, .calves]
    case .glutes: return [.glutes]
    }
}

/// Day kinds a priority muscle "fits": its extra exercise lands on
/// the first training day (week order) of a fitting kind, or on
/// the first training day when the split has none (e.g. chest on a
/// legs-only week still gets its extra work, on day one). Core
/// fits every day, so it lands on the first training day.
private func priorityFittingKinds(_ muscle: ProgramPriorityMuscle) -> Set<WorkoutKind> {
    switch muscle {
    case .chest: return [.push, .upper, .chest, .fullBodyA, .fullBodyB, .fullBodyC]
    case .back: return [.pull, .upper, .back, .fullBodyA, .fullBodyB, .fullBodyC]
    case .shoulders: return [.push, .upper, .shoulders, .fullBodyA, .fullBodyB, .fullBodyC]
    case .biceps: return [.pull, .upper, .arms, .fullBodyA, .fullBodyB, .fullBodyC]
    case .triceps: return [.push, .upper, .arms, .fullBodyA, .fullBodyB, .fullBodyC]
    case .quadriceps, .hamstrings, .calves:
        return [.legs, .lower, .fullBodyA, .fullBodyB, .fullBodyC]
    case .glutes: return [.legs, .lower, .glutes, .fullBodyA, .fullBodyB, .fullBodyC]
    case .core: return Set(WorkoutKind.allCasesForPriority)
    }
}

extension WorkoutKind {
    /// Every kind, for the core priority's fits-anywhere rule.
    /// (WorkoutKind has no CaseIterable conformance to reuse.)
    fileprivate static var allCasesForPriority: [WorkoutKind] {
        [.push, .pull, .legs, .upper, .lower, .fullBodyA, .fullBodyB,
         .fullBodyC, .chest, .back, .shoulders, .arms, .glutes]
    }
}

/// Curated extra-exercise candidates per priority muscle, in
/// preference order, used when the target day's own pool holds no
/// unchosen exercise for the muscle (Core is in no pool at all).
/// Each list ends in a bodyweight (or near-bodyweight) option so
/// the extra survives tight equipment selections; every candidate
/// still passes the same equipment + injury filter as pool picks,
/// and a muscle with no surviving candidate is reported in the
/// notes instead of being silently dropped. Back, biceps, and
/// calves have no true bodyweight option in the library, so
/// their lists end at the lightest kit that trains them.
private let priorityExtraCandidates: [ProgramPriorityMuscle: [String]] = [
    .chest: ["incline-dumbbell-bench-press", "cable-crossover-high-to-low", "push-up-bodyweight"],
    .back: ["seated-cable-row-mid-upper-back-focused", "straight-arm-pulldown-cable", "trx-suspension-row"],
    .shoulders: ["dumbbell-lateral-raise", "cable-lateral-raise-single-arm", "pike-push-up"],
    .biceps: ["incline-dumbbell-curl", "cable-curl-straight-bar", "dumbbell-curl"],
    .triceps: ["overhead-rope-triceps-extension", "rope-pushdown", "diamond-push-up"],
    .quadriceps: ["seated-leg-extensions", "bulgarian-split-squat-dumbbell", "sissy-squat-bodyweight"],
    .hamstrings: ["seated-leg-curls", "romanian-deadlift", "bodyweight-sliding-hamstring-curls"],
    .glutes: ["barbell-hip-thrust", "cable-glute-kickback", "frog-pump-bodyweight"],
    .calves: ["standing-calf-raise-machine", "seated-calf-raise-machine", "single-leg-dumbbell-calf-raise"],
    .core: ["cable-crunch-kneeling", "reverse-crunch-bodyweight", "dead-bug-bodyweight"],
]

/// Generation, including the Patch 265 wiring of the wizard's
/// training-type and muscle-priority answers. The rules are
/// deterministic — same answers, same program — and every pick
/// has a visible effect, reported in `notes`:
///
/// Muscle priorities (ALL picks, processed in wizard chip order):
/// 1. Exercises primarily training a prioritized muscle sort
///    first in their day's pool (stable: pool order otherwise),
///    so they are chosen ahead of non-prioritized work.
/// 2. A chosen prioritized exercise gets +1 set (cap 6 total).
/// 3. The first day that trains the muscle (see
///    `priorityFittingKinds`) gains ONE extra exercise for it
///    when none was already chosen there — from that day's pool
///    first, then `priorityExtraCandidates`, always through the
///    equipment + injury filter. No surviving candidate is
///    reported in the notes, never silently dropped.
///
/// Training types (ALL picks combine; "main lift" = the day's
/// first exercise, "accessory" = default rep range starting at
/// 10+, "compound" = starting at 8 or below):
/// - Strength: main lift +1 set and its reps pulled into 5–8
///   territory; other compounds' rep tops capped at 8.
/// - Build muscle: accessories +1 set.
/// - Athletic power: main lift reps set to 3–6 (wins over the
///   Strength rep pull when both are picked; the Strength set
///   still applies).
/// - General fitness: one extra exercise per day (the next pool
///   pick) at 2 sets, 10–15 reps, where the pool has one left.
/// - Endurance: reps shifted up (+4 bottom, +6 top) and −1 set
///   (floor 2), except the main lift keeps its Strength/Power
///   sets and reps when either of those is also picked. The
///   General-fitness extra keeps its moderate 10–15.
/// Set bonuses stack, capped at 6 sets per exercise. With no
/// types picked (non-wizard callers) sets/reps are the pre-265
/// defaults.
func generateProgram(answers: ProgramAnswers, entries: [ExerciseEntry], split: SplitOption) -> ProgramGeneration {
    // Keep the first entry on a duplicate id instead of trapping
    // (Dictionary(uniqueKeysWithValues:) traps on duplicates).
    let byId = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let tags = availableTags(gymType: answers.gymType, customTags: answers.customEquipmentTags)
    var notes: [String] = []

    func isInjuryExcluded(_ entry: ExerciseEntry) -> Bool {
        // Patch 331: shared matcher (elbow leg-curl guard).
        !injuryPartsLoading(entry, injuries: answers.injuries).isEmpty
    }

    func usable(_ id: String) -> ExerciseEntry? {
        guard let entry = byId[id], !isInjuryExcluded(entry) else { return nil }
        let needed = equipmentTags(for: entry)
        if needed.isSubset(of: tags) { return entry }
        return nil
    }

    /// Injury-safe only: equipment filtering relaxed, injury
    /// exclusions still applied. Used only by the fallback below.
    func injurySafe(_ id: String) -> ExerciseEntry? {
        guard let entry = byId[id], !isInjuryExcluded(entry) else { return nil }
        return entry
    }

    // Patch 265: effective priorities in wizard chip order
    // (granular picks win; the legacy single pick maps across
    // only when no granular picks were supplied), and the
    // training-type set. Both drive the rules documented above.
    let prioritySet = answers.prioritizedMuscles.isEmpty
        ? legacyPriorityMuscles(answers.prioritize)
        : answers.prioritizedMuscles
    let priorities = ProgramPriorityMuscle.allCases.filter { prioritySet.contains($0) }
    let types = answers.trainingTypes

    func trains(_ entry: ExerciseEntry, _ muscle: ProgramPriorityMuscle) -> Bool {
        let primaries = entry.primaryMuscles.joined(separator: " ").lowercased()
        return priorityKeywords(muscle).contains { primaries.contains($0) }
    }
    func isPrioritized(_ entry: ExerciseEntry) -> Bool {
        priorities.contains { trains(entry, $0) }
    }

    // Training weekdays are EXACTLY the selected days, in
    // Monday-first order (Patch 24: `daysPerWeek` is derived from
    // this set, so the old `prefix(daysPerWeek)` cap is the
    // identity for every valid wizard selection of 2...6 days, not
    // a truncation). The two guards below are only for direct
    // callers outside the wizard: more than 6 selected days keep
    // the first 6 Monday-first (said honestly), and fewer than 2
    // keep the short selection (the wizard itself blocks < 2).
    let mondayFirst = answers.availableWeekdays.sorted { (($0 + 5) % 7) < (($1 + 5) % 7) }
    let trainingWeekdays: [Int]
    if mondayFirst.count > 6 {
        trainingWeekdays = Array(mondayFirst.prefix(6))
        notes.append("You selected \(mondayFirst.count) days, so the program trains the first 6 days (Monday-first) and the rest are rest days.")
    } else {
        trainingWeekdays = mondayFirst
    }
    if trainingWeekdays.count < 2 {
        notes.append("Only \(trainingWeekdays.count) available day\(trainingWeekdays.count == 1 ? "" : "s"), so the program trains \(trainingWeekdays.count) day\(trainingWeekdays.count == 1 ? "" : "s") a week.")
    }

    // An empty split has no kinds to assign: return all-rest days
    // rather than trapping on the kind-index modulo below.
    guard !split.kinds.isEmpty else {
        notes.append("This split has no workout days, so the program is all rest days.")
        return ProgramGeneration(
            name: "Beginner Phase 1: \(trainingWeekdays.count)-Day \(split.shortTitle)",
            days: blankProgram(),
            notes: notes
        )
    }

    // One training day under construction. Rest days are filled
    // in at assembly; `pool` is kept so the General-fitness extra
    // and priority extras can draw the next unchosen pick.
    struct DayBuild {
        var weekday: Int
        var name: String
        var kind: WorkoutKind
        var pool: [ExerciseEntry]
        var chosen: [ExerciseEntry]
        var generalExtraIds: Set<String> = []
    }
    var builds: [DayBuild] = []
    for weekday in trainingWeekdays {
        let kindIndex = trainingWeekdays.firstIndex(of: weekday) ?? 0
        let kind = split.kinds[kindIndex % split.kinds.count]
        // Day name: full-body kinds share the base label "Full Body"
        // and the letter is the day's occurrence among full-body days
        // in training order (A, B, C, D, ...), so 4-day Full Body
        // reads Full Body A / B / C / D — never "Full Body A B".
        // Other kinds keep the existing label + repeat-letter
        // behaviour (Push, Push B, ...).
        let name: String
        if kind == .fullBodyA || kind == .fullBodyB || kind == .fullBodyC {
            let fullBodyLetters = ["A", "B", "C", "D", "E", "F"]
            let occurrence = split.kinds.prefix(kindIndex + 1).filter {
                $0 == .fullBodyA || $0 == .fullBodyB || $0 == .fullBodyC
            }.count
            let letter = fullBodyLetters[min(max(occurrence, 1) - 1, fullBodyLetters.count - 1)]
            name = "Full Body \(letter)"
        } else {
            let sameKindCount = split.kinds.prefix(kindIndex + 1).filter { $0 == kind }.count
            name = sameKindCount > 1 ? "\(kind.label) \(["A", "B", "C"][min(sameKindCount - 1, 2)])" : kind.label
        }

        // Exercise count: 5 base; emphasis shifts upper/lower days.
        var count = 5
        if answers.emphasis == .upper { count = kind.isUpper ? 6 : 4 }
        if answers.emphasis == .lower { count = kind.isUpper ? 4 : 6 }

        var pool = (pools[kind] ?? []).compactMap { usable($0) }
        if pool.count < 3 {
            // Relaxed fallback: equipment filtering may be relaxed so
            // the day is not near-empty, but injury exclusions are
            // NEVER relaxed — an injury-excluded exercise cannot
            // appear through this branch.
            pool = (pools[kind] ?? []).compactMap { injurySafe($0) }
        }
        // Prioritized muscles first (Patch 265: every pick, not
        // just the first). Stable by construction: the pool index
        // breaks ties, so non-prioritized order is untouched.
        if !priorities.isEmpty {
            pool = pool.enumerated().sorted { a, b in
                let aHit = isPrioritized(a.element)
                let bHit = isPrioritized(b.element)
                if aHit != bHit { return aHit }
                return a.offset < b.offset
            }.map { $0.element }
        }
        builds.append(DayBuild(
            weekday: weekday, name: name, kind: kind,
            pool: pool, chosen: Array(pool.prefix(count))
        ))
    }

    // General fitness (Patch 265): one extra exercise per day —
    // the next unchosen pool pick, marked so assembly gives it
    // the moderate 2 sets / 10–15 reps. Days whose pool is
    // exhausted simply get none; the note below says which.
    var generalExtraDays = 0
    if types.contains(.generalFitness) {
        for index in builds.indices {
            let chosenIds = Set(builds[index].chosen.map(\.id))
            if let extra = builds[index].pool.first(where: { !chosenIds.contains($0.id) }) {
                builds[index].chosen.append(extra)
                builds[index].generalExtraIds.insert(extra.id)
                generalExtraDays += 1
            }
        }
    }

    // Muscle priorities (Patch 265): one extra exercise per pick
    // on the first day that trains it, when that day does not
    // already include the muscle. Candidates come from the day's
    // pool first, then the curated list — both through the same
    // equipment + injury filter (never the relaxed fallback: an
    // extra the user cannot equip is reported, not smuggled in).
    var unplacedPriorities: [ProgramPriorityMuscle] = []
    for muscle in priorities {
        let fitting = priorityFittingKinds(muscle)
        guard let target = builds.firstIndex(where: { fitting.contains($0.kind) })
            ?? builds.indices.first else {
            unplacedPriorities.append(muscle)
            continue
        }
        if builds[target].chosen.contains(where: { trains($0, muscle) }) {
            continue // already trained there; the +1 set is its extra work
        }
        let chosenIds = Set(builds[target].chosen.map(\.id))
        // The pool may be the relaxed fallback (equipment filter
        // dropped to keep the day non-empty); the extra still
        // has to fit the equipment selection.
        let fromPool = builds[target].pool.first {
            !chosenIds.contains($0.id) && trains($0, muscle)
                && equipmentTags(for: $0).isSubset(of: tags)
        }
        let fromCandidates = (priorityExtraCandidates[muscle] ?? [])
            .compactMap { usable($0) }
            .first { !chosenIds.contains($0.id) }
        if let extra = fromPool ?? fromCandidates {
            builds[target].chosen.append(extra)
        } else {
            unplacedPriorities.append(muscle)
        }
    }

    // Assembly: sets/reps per the documented Patch 265 rules.
    var days: [ProgramDay] = []
    for weekday in 1...7 {
        guard let build = builds.first(where: { $0.weekday == weekday }) else {
            days.append(ProgramDay(weekday: weekday, workoutName: "", isRest: true))
            continue
        }
        // Say honestly what happened: the equipment note appears
        // only when a chosen exercise actually needs equipment
        // outside the selection; injury exclusions were applied in
        // every branch, including the relaxed fallback.
        if build.chosen.contains(where: { !equipmentTags(for: $0).isSubset(of: tags) }) {
            notes.append("\(build.name) uses equipment outside your \(answers.gymType.label) selection — swap any exercise you can't do. Exercises that load injured areas were still left out.")
        } else if build.chosen.isEmpty {
            notes.append("\(build.name) has no exercises. Add some by hand in the day editor.")
        }
        let exercises: [ProgramExercise] = build.chosen.enumerated().map { index, entry in
            let baseRange = defaultRepRange(for: entry) ?? 8...12
            let isMain = index == 0
            let isGeneralExtra = build.generalExtraIds.contains(entry.id)
            let prioritized = isPrioritized(entry)

            // Sets: main lift 4, everything else 3 (General extra
            // 2); bonuses stack to a cap of 6; Endurance sheds one
            // (floor 2) except a Strength/Power main lift.
            var sets = isGeneralExtra ? 2 : (isMain ? 4 : 3)
            if prioritized { sets += 1 }
            if types.contains(.strength), isMain { sets += 1 }
            if types.contains(.buildMuscle), baseRange.lowerBound >= 10 { sets += 1 }
            sets = min(sets, 6)
            if types.contains(.endurance),
               !(isMain && (types.contains(.strength) || types.contains(.athleticPower))) {
                sets = max(2, sets - 1)
            }

            // Reps: Power main 3–6 wins over the Strength pull;
            // Strength caps compound tops at 8; Endurance shifts
            // everything else up; the General extra stays 10–15.
            var lower = baseRange.lowerBound
            var upper = baseRange.upperBound
            if isMain, types.contains(.athleticPower) {
                lower = 3
                upper = 6
            } else if isMain, types.contains(.strength) {
                lower = max(3, min(lower, 5))
                upper = max(lower + 1, min(max(upper, 6), 8))
            } else if types.contains(.strength), baseRange.lowerBound <= 8 {
                upper = max(lower, min(upper, 8))
            }
            if types.contains(.endurance),
               !(isMain && (types.contains(.strength) || types.contains(.athleticPower))) {
                lower = min(25, lower + 4)
                upper = min(30, max(lower + 2, upper + 6))
            }
            if isGeneralExtra {
                lower = 10
                upper = 15
            }
            return ProgramExercise(
                exerciseId: entry.id,
                sets: sets,
                repRangeLower: lower,
                repRangeUpper: upper
            )
        }
        days.append(ProgramDay(weekday: weekday, workoutName: build.name, isRest: false, exercises: exercises))
    }

    if !answers.injuries.isEmpty {
        let parts = answers.injuries.map(\.label).sorted().joined(separator: ", ")
        notes.append("Exercises that load the \(parts.lowercased()) were left out. Re-add any of them in the day editor if your clinician clears you to do them.")
    }
    // Patch 265: say exactly what each answer did, in chip order.
    if !priorities.isEmpty {
        let labels = priorities.map(\.label).joined(separator: ", ")
        notes.append("Prioritized \(labels): ordered first where they fit, +1 set on their exercises, and an extra exercise on the first day that trains each one that didn't already include it.")
    }
    for muscle in unplacedPriorities {
        notes.append("Couldn't add extra \(muscle.label.lowercased()) work with your equipment and injury limits — add an exercise by hand in the day editor if you want it.")
    }
    for type in ProgramTrainingType.allCases where types.contains(type) {
        switch type {
        case .strength:
            notes.append("Strength: each day's main lift gets +1 set and lower reps, and other heavy lifts top out at 8 reps.")
        case .buildMuscle:
            notes.append("Build muscle: accessory exercises (10+ reps) get +1 set.")
        case .athleticPower:
            notes.append("Athletic power: each day's main lift is set at 3–6 reps.")
        case .generalFitness:
            if generalExtraDays > 0 {
                notes.append("General fitness: \(generalExtraDays) day\(generalExtraDays == 1 ? "" : "s") got one extra exercise at 2 sets of 10–15.")
            } else {
                notes.append("General fitness: no day had a spare exercise to add with your equipment and injury limits.")
            }
        case .endurance:
            notes.append("Endurance: reps are shifted higher and sets trimmed by one (a Strength/Power main lift keeps its sets and reps).")
        }
    }

    // The name uses the ACTUAL selected training days, which is
    // the derived days-per-week count.
    let name = "Beginner Phase 1: \(trainingWeekdays.count)-Day \(split.shortTitle)"
    return ProgramGeneration(name: name, days: days, notes: notes)
}

/// An empty 7-day program for "Build program from scratch": every
/// day rest, ready for the user to add workouts.
func blankProgram() -> [ProgramDay] {
    (1...7).map { ProgramDay(weekday: $0, workoutName: "", isRest: true) }
}

// MARK: - Patch 286: workout calendar export (pure logic)
//
// Expands the active program's weekly schedule into dated events
// and renders them as an .ics file. Foundation only — the
// EventKit write and the share sheet live in SettingsView, and
// both run only from an explicit tap (never silent).

public struct CalendarScheduleDay: Equatable {
    public var weekday: Int          // Calendar numbering 1 = Sunday
    public var workoutName: String
    public var isRest: Bool
    public var detailLines: [String]

    public init(weekday: Int, workoutName: String, isRest: Bool,
                detailLines: [String] = []) {
        self.weekday = weekday
        self.workoutName = workoutName
        self.isRest = isRest
        self.detailLines = detailLines
    }
}

public struct CalendarWorkoutEvent: Equatable {
    public var title: String
    public var start: Date
    public var end: Date
    public var notes: String

    public init(title: String, start: Date, end: Date, notes: String) {
        self.title = title
        self.start = start
        self.end = end
        self.notes = notes
    }
}

/// Dated events for the next `weeks` weeks at `hour:minute`,
/// `durationMinutes` long. Rest days and events already past are
/// skipped. `now` is injectable for tests.
public func calendarWorkoutEvents(
    days: [CalendarScheduleDay], programName: String, weeks: Int,
    hour: Int, minute: Int, durationMinutes: Int,
    now: Date = Date(), calendar: Calendar = .current
) -> [CalendarWorkoutEvent] {
    guard weeks > 0, durationMinutes > 0 else { return [] }
    let training = days.filter { !$0.isRest && !$0.workoutName.isEmpty }
    guard !training.isEmpty else { return [] }
    var events: [CalendarWorkoutEvent] = []
    let today = calendar.startOfDay(for: now)
    for offset in 0..<(weeks * 7) {
        guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
        let weekday = calendar.component(.weekday, from: day)
        guard let scheduleDay = training.first(where: { $0.weekday == weekday }),
              let start = calendar.date(bySettingHour: hour, minute: minute,
                                        second: 0, of: day),
              start > now,
              let end = calendar.date(byAdding: .minute, value: durationMinutes, to: start)
        else { continue }
        var notes = "Platón — \(programName)"
        if !scheduleDay.detailLines.isEmpty {
            notes += "\n" + scheduleDay.detailLines.joined(separator: "\n")
        }
        events.append(CalendarWorkoutEvent(
            title: scheduleDay.workoutName, start: start, end: end, notes: notes))
    }
    return events
}

/// RFC 5545 text escaping for SUMMARY/DESCRIPTION values.
public func icsEscaped(_ text: String) -> String {
    text.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: ";", with: "\\;")
        .replacingOccurrences(of: ",", with: "\\,")
        .replacingOccurrences(of: "\r\n", with: "\\n")
        .replacingOccurrences(of: "\n", with: "\\n")
}

/// A complete .ics calendar. Times are UTC (Z-suffixed) so the
/// file lands at the right local time wherever it is imported.
public func icsCalendar(events: [CalendarWorkoutEvent], stamp: Date = Date()) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
    var lines = ["BEGIN:VCALENDAR", "VERSION:2.0",
                 "PRODID:-//Platon//Workout Calendar//EN", "CALSCALE:GREGORIAN"]
    for (index, event) in events.enumerated() {
        lines += [
            "BEGIN:VEVENT",
            "UID:platon-workout-\(Int(event.start.timeIntervalSince1970))-\(index)@platon.app",
            "DTSTAMP:\(formatter.string(from: stamp))",
            "DTSTART:\(formatter.string(from: event.start))",
            "DTEND:\(formatter.string(from: event.end))",
            "SUMMARY:\(icsEscaped(event.title))",
            "DESCRIPTION:\(icsEscaped(event.notes))",
            "END:VEVENT",
        ]
    }
    lines.append("END:VCALENDAR")
    return lines.joined(separator: "\r\n") + "\r\n"
}
