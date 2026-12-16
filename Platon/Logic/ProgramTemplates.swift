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
        case .fullGym: return "Full Gym"
        case .limited: return "Limited"
        case .home: return "Home"
        case .dumbbellsOnly: return "Dumbbells Only"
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
            options.append(SplitOption(id: "ulppl5", title: "5-Day UL/Push/Pull/Legs", shortTitle: "UL/Push/Pull/Legs", kinds: [.upper, .lower, .push, .pull, .legs], recommended: true))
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

// MARK: - Generation

struct ProgramGeneration {
    let name: String
    let days: [ProgramDay]
    let notes: [String]
}

/// Primary-muscle keywords for the prioritize step.
private func prioritizeKeywords(_ prioritize: ProgramPrioritize) -> [String] {
    switch prioritize {
    case .balanced: return []
    case .chest: return ["pec"]
    case .back: return ["lat", "trapezius", "erector", "back"]
    case .arms: return ["biceps", "triceps", "brachii"]
    case .shoulders: return ["deltoid"]
    case .legs: return ["quadriceps", "hamstrings", "gluteus", "gastrocnemius", "soleus"]
    case .glutes: return ["gluteus"]
    }
}

func generateProgram(answers: ProgramAnswers, entries: [ExerciseEntry], split: SplitOption) -> ProgramGeneration {
    // Keep the first entry on a duplicate id instead of trapping
    // (Dictionary(uniqueKeysWithValues:) traps on duplicates).
    let byId = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let tags = availableTags(gymType: answers.gymType, customTags: answers.customEquipmentTags)
    let excludedSubstrings = answers.injuries.flatMap { injuryExclusions[$0] ?? [] }
    var notes: [String] = []

    func isInjuryExcluded(_ entry: ExerciseEntry) -> Bool {
        excludedSubstrings.contains(where: { entry.id.contains($0) || entry.name.lowercased().contains($0) })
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
        notes.append("Only \(trainingWeekdays.count) available day(s), so the program trains \(trainingWeekdays.count) day(s) a week.")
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

    let keywords = prioritizeKeywords(answers.prioritize)
    var days: [ProgramDay] = []
    for weekday in 1...7 {
        guard trainingWeekdays.contains(weekday) else {
            days.append(ProgramDay(weekday: weekday, workoutName: "", isRest: true))
            continue
        }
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
        // Prioritized muscle first.
        if !keywords.isEmpty {
            pool.sort { a, b in
                let aHit = keywords.contains { k in a.primaryMuscles.joined(separator: " ").lowercased().contains(k) }
                let bHit = keywords.contains { k in b.primaryMuscles.joined(separator: " ").lowercased().contains(k) }
                return aHit && !bHit
            }
        }
        let chosen = Array(pool.prefix(count))
        // Say honestly what happened: the equipment note appears
        // only when a chosen exercise actually needs equipment
        // outside the selection; injury exclusions were applied in
        // every branch, including the relaxed fallback.
        if chosen.contains(where: { !equipmentTags(for: $0).isSubset(of: tags) }) {
            notes.append("\(name) uses equipment outside your \(answers.gymType.label) selection — swap any exercise you can't do. Exercises that load injured areas were still left out.")
        } else if chosen.isEmpty {
            notes.append("\(name) has no exercises. Add some by hand in the day editor.")
        }
        let exercises: [ProgramExercise] = chosen.enumerated().map { index, entry in
            let range = defaultRepRange(for: entry) ?? 8...12
            let prioritized = keywords.contains { k in entry.primaryMuscles.joined(separator: " ").lowercased().contains(k) }
            return ProgramExercise(
                exerciseId: entry.id,
                sets: (index == 0 || prioritized) ? 4 : 3,
                repRangeLower: range.lowerBound,
                repRangeUpper: range.upperBound
            )
        }
        days.append(ProgramDay(weekday: weekday, workoutName: name, isRest: false, exercises: exercises))
    }

    if !answers.injuries.isEmpty {
        let parts = answers.injuries.map(\.label).sorted().joined(separator: ", ")
        notes.append("Exercises that load the \(parts) were left out. Re-add any of them in the day editor if your clinician clears it.")
    }
    if answers.prioritize != .balanced {
        notes.append("\(answers.prioritize.label) is ordered first in each workout.")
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
