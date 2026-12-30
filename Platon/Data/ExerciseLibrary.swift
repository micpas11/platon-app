import Foundation

/// A single exercise-library entry, decoded from `exercises.json`.
///
/// Patch 448: videos removed entirely (user Dec 22) — no
/// `videoURL` / `isVerifiedVideo` fields, no video card or
/// link anywhere. Old custom-exercise JSON still carrying
/// those keys decodes fine (unknown keys are ignored).
/// `repRange` is `nil` unless the source stated a rep range.
public struct ExerciseEntry: Codable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var group: String
    public var primaryMuscles: [String]
    public var secondaryMuscles: [String]
    public var equipment: String
    public var instructions: [String]
    public var repRange: String?
    /// Patch 283 (QA W13): true only for user-created custom
    /// exercises. Optional so the bundled `exercises.json`
    /// (which has no such key) still decodes; nil = bundled.
    public var isCustom: Bool?
    /// Patch 283 (QA W13): the logging type the user picked
    /// for a custom exercise, as a `CustomExerciseType` raw
    /// value. Nil for bundled entries, whose timed/bodyweight
    /// behaviour keeps coming from the name/equipment rules.
    public var exerciseType: String?
    /// Patch 406: Free Exercise DB enrichment (public domain,
    /// Unlicense), present only on confidently name+equipment
    /// matched bundled entries; nil elsewhere and on customs.
    public var level: String?
    public var mechanic: String?
    public var force: String?
    public var category: String?
    /// Patch 406: the Free Exercise DB name when it differs
    /// from ours, so search finds the exercise by either name.
    public var aliases: [String]?

    public init(
        id: String,
        name: String,
        group: String,
        primaryMuscles: [String],
        secondaryMuscles: [String],
        equipment: String,
        instructions: [String],
        repRange: String?,
        isCustom: Bool? = nil,
        exerciseType: String? = nil,
        level: String? = nil,
        mechanic: String? = nil,
        force: String? = nil,
        category: String? = nil,
        aliases: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.equipment = equipment
        self.instructions = instructions
        self.repRange = repRange
        self.isCustom = isCustom
        self.exerciseType = exerciseType
        self.level = level
        self.mechanic = mechanic
        self.force = force
        self.category = category
        self.aliases = aliases
    }

    /// Patch 283 (QA W13): user-created, not bundled.
    public var isCustomExercise: Bool { isCustom == true }

    /// Patch 283 (QA W13): the picked logging type, when this
    /// is a custom exercise that carries one.
    public var customType: CustomExerciseType? {
        exerciseType.flatMap(CustomExerciseType.init(rawValue:))
    }

    /// Patch 312: the standard rep range the user set for a
    /// custom exercise ("8-12" in `repRange`), parsed. Nil
    /// for bundled entries (all 381 carry null), timed
    /// customs, and customs created before this patch.
    public var standardRepRange: ClosedRange<Int>? {
        guard isCustomExercise, let repRange else { return nil }
        let parts = repRange.split(separator: "-")
        guard parts.count == 2,
              let lower = Int(parts[0]), let upper = Int(parts[1]),
              (1...100).contains(lower), (1...100).contains(upper),
              lower <= upper
        else { return nil }
        return lower...upper
    }
}

/// Patch 283 (QA W13): how a custom exercise is logged.
/// `timed` routes the live workout to the timed-hold row
/// (stopwatch + seconds) even when the name carries none of
/// the bundled hold keywords; `bodyweight` is reps-first
/// (the weight field stays for added load); `weightReps` is
/// the ordinary weighted row.
public enum CustomExerciseType: String, CaseIterable, Hashable {
    case weightReps = "weight-reps"
    case bodyweight = "bodyweight"
    case timed = "timed"

    public var label: String {
        switch self {
        case .weightReps: return "Weight and reps"
        case .bodyweight: return "Bodyweight"
        case .timed: return "Timed"
        }
    }

    public var detail: String {
        switch self {
        case .weightReps: return "Log a weight and reps for each set."
        case .bodyweight: return "Log reps. Add a weight only for extra load."
        case .timed: return "Log each set as a hold, in seconds."
        }
    }
}

extension ExerciseEntry {
    /// Patch 250: canonical equipment tags. `equipment` is a
    /// comma-joined list drawn only from
    /// `ExerciseLibrary.canonicalEquipment` (58 tags, down from
    /// 246 free-text strings) so equipment profile / swap logic
    /// can match on exact tags instead of keyword-guessing.
    public var equipmentTagList: [String] {
        equipment.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
    }
}

/// Patch 660: exercise-specific search ranking. Exercise
/// search no longer shares food's `searchMatchRank`
/// (FoodDatabase.swift, untouched by this patch — food
/// ranking is unchanged): the shared ranks could not tell
/// "Leg Press, 45-Degree…" (the leg press) from "Leg Press
/// Calf Raise" (both name-prefix, alphabetical put the calf
/// raise first), ranked the "row" inside Crow/Throw level
/// with real rows, and let a single-character token ("leg
/// e") substring-match almost every name. Tiers, best
/// first:
///   0 exact folded name
///   1 head exact — the part before the first comma or
///     parenthesis is exactly the query ("Leg Press, 45…",
///     "Pendlay Row (barbell)")
///   2 phrase prefix — the folded name starts with the
///     whole folded query
///   3 every token is a word-prefix in the name, with a
///     consecutive bonus (subrank 0: tokens match adjacent
///     words in query order; 1: in order, not adjacent;
///     2: any order, so "press leg" still finds it)
///   4 exact-word anchored — at least one token is a whole
///     word and every token at least substring-matches
///     ("eg press" still finds Leg Press, below tier 3)
///   5 substring — every token substring-matches the name
///     ("row" finds Crow Pose / Medicine Ball Side Throw,
///     last, still findable)
///   6 haystack — every token matches the wider haystack
///     (equipment, muscles, group, aliases, …)
/// Aliases rank as alternate names in tiers 0–5 but sort
/// just behind a visible-name match of the same tier
/// (`viaAlias`), so an exact old name ("Low Incline Smith
/// Machine Press") surfaces its exercise first without ever
/// beating a real exact name. A single-character token is
/// satisfied ONLY by a word-prefix in the name or an alias
/// — never by a substring, and never by the haystack — so
/// "leg e" means a leg exercise with an e-word (Leg
/// Extension), not every name containing the letter e, and
/// "t-bar row" means a T-Bar row, not every row whose
/// muscles contain a t-word. Pure and testable without the
/// bundle; folding is the shared `foldedSearchText`, so
/// punctuation and accents fold exactly as before.
struct ExerciseSearchRank: Comparable, Equatable {
    let tier: Int
    let viaAlias: Bool
    let subrank: Int

    static func < (lhs: ExerciseSearchRank, rhs: ExerciseSearchRank) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
        if lhs.viaAlias != rhs.viaAlias { return !lhs.viaAlias }
        return lhs.subrank < rhs.subrank
    }
}

/// Patch 660: the one exercise-search haystack, shared by
/// every surface (picker, browse, swap, live-workout Add
/// through `ExerciseLibrary.search`). The pick list used to
/// search name/group/primaries only, so equipment and alias
/// words found nothing there while finding the exercise in
/// the library; now every surface searches the same fields.
func exerciseSearchHaystack(for entry: ExerciseEntry) -> String {
    ([entry.name, entry.group, entry.equipment]
        + entry.primaryMuscles + entry.secondaryMuscles
        + (entry.aliases ?? [])
        + [entry.level, entry.mechanic, entry.force, entry.category]
            .compactMap { $0 })
        .joined(separator: " ")
}

/// Patch 660: tiers 0–5 for one visible name (or one
/// alias). Nil when the name itself does not match; the
/// caller then tries the haystack tier.
private func exerciseNameSearchRank(
    name: String, query: String, tokens: [String]
) -> ExerciseSearchRank? {
    let foldedName = foldedSearchText(name)
    guard !foldedName.isEmpty else { return nil }
    if foldedName == query {
        return ExerciseSearchRank(tier: 0, viaAlias: false, subrank: 0)
    }
    // Head exact: cut the RAW name at the first comma or
    // parenthesis before folding (folding turns both into
    // spaces and the boundary would be lost).
    let headEnd = name.firstIndex(where: { $0 == "," || $0 == "(" })
        ?? name.endIndex
    let foldedHead = foldedSearchText(String(name[..<headEnd]))
    if foldedHead == query, foldedHead != foldedName {
        return ExerciseSearchRank(tier: 1, viaAlias: false, subrank: 0)
    }
    if foldedName.hasPrefix(query) {
        return ExerciseSearchRank(tier: 2, viaAlias: false, subrank: 0)
    }
    let words = foldedName.split(separator: " ").map(String.init)
    func isWordPrefix(_ token: String) -> Bool {
        words.contains { $0.hasPrefix(token) }
    }
    guard !tokens.isEmpty else {
        // Stopword-only query ("with", "a"): no tokens to
        // rank by. A single character still means
        // word-prefix only; anything longer keeps the old
        // substring fallback.
        if query.count == 1 {
            return isWordPrefix(query)
                ? ExerciseSearchRank(tier: 3, viaAlias: false, subrank: 0)
                : nil
        }
        return foldedName.contains(query)
            ? ExerciseSearchRank(tier: 5, viaAlias: false, subrank: 0)
            : nil
    }
    if tokens.allSatisfy(isWordPrefix) {
        // Consecutive bonus: the tokens match adjacent
        // words in query order ("cable row" inside "Seated
        // Cable Row"), then in-order, then any order.
        var consecutive = false
        if tokens.count <= words.count {
            for start in 0...(words.count - tokens.count) {
                if tokens.indices.allSatisfy({
                    words[start + $0].hasPrefix(tokens[$0])
                }) {
                    consecutive = true
                    break
                }
            }
        }
        if consecutive {
            return ExerciseSearchRank(tier: 3, viaAlias: false, subrank: 0)
        }
        var wordIndex = 0
        var inOrder = true
        for token in tokens {
            var found = false
            while wordIndex < words.count {
                let word = words[wordIndex]
                wordIndex += 1
                if word.hasPrefix(token) {
                    found = true
                    break
                }
            }
            if !found {
                inOrder = false
                break
            }
        }
        return ExerciseSearchRank(
            tier: 3, viaAlias: false, subrank: inOrder ? 1 : 2)
    }
    // Substring tiers. A single-character token counts
    // only as a word-prefix here too — it must never be
    // satisfied by a letter buried inside a word.
    let substringMatches = tokens.allSatisfy { token in
        token.count == 1 ? isWordPrefix(token) : foldedName.contains(token)
    }
    guard substringMatches else { return nil }
    let exactWordCount = tokens.filter { words.contains($0) }.count
    if exactWordCount > 0 {
        // Fewer exact words = larger subrank = later within
        // the tier.
        return ExerciseSearchRank(
            tier: 4, viaAlias: false,
            subrank: tokens.count - exactWordCount)
    }
    return ExerciseSearchRank(tier: 5, viaAlias: false, subrank: 0)
}

/// Patch 660: the best rank for one exercise — name and
/// aliases in tiers 0–5, then the haystack in tier 6.
/// `tokens` is `descriptionTokens(query)` (folded,
/// stopwords dropped), computed once by the caller.
func exerciseSearchRank(
    name: String, aliases: [String], haystack: String,
    query: String, tokens: [String]
) -> ExerciseSearchRank? {
    let foldedQuery = foldedSearchText(query)
    guard !foldedQuery.isEmpty else { return nil }
    var best: ExerciseSearchRank?
    func consider(_ rank: ExerciseSearchRank?) {
        guard let rank else { return }
        if let current = best, current <= rank { return }
        best = rank
    }
    consider(exerciseNameSearchRank(
        name: name, query: foldedQuery, tokens: tokens))
    for alias in aliases {
        if let rank = exerciseNameSearchRank(
            name: alias, query: foldedQuery, tokens: tokens) {
            consider(ExerciseSearchRank(
                tier: rank.tier, viaAlias: true, subrank: rank.subrank))
        }
    }
    // Tier 6: every token in the wider haystack. A
    // single-character token is the exception — it must
    // word-prefix-match the name or an alias (already
    // checked above for the name tiers), never the
    // haystack, or "leg e" floods back in through
    // equipment/muscle words.
    let haystackMatches: Bool
    if tokens.isEmpty {
        haystackMatches = foldedQuery.count > 1
            && foldedSearchText(haystack).contains(foldedQuery)
    } else {
        var visibleWords: [String] = []
        if tokens.contains(where: { $0.count == 1 }) {
            visibleWords = ([name] + aliases).flatMap {
                foldedSearchText($0).split(separator: " ").map(String.init)
            }
        }
        let foldedHaystack = foldedSearchText(haystack)
        haystackMatches = tokens.allSatisfy { token in
            token.count == 1
                ? visibleWords.contains { $0.hasPrefix(token) }
                : foldedHaystack.contains(token)
        }
    }
    if haystackMatches {
        consider(ExerciseSearchRank(tier: 6, viaAlias: false, subrank: 0))
    }
    return best
}

/// Patch 660: ranked exercise search over given candidates,
/// best rank first. Within one rank the user's custom
/// exercises lead (a custom the user made should not sit
/// below bundled namesakes of the same rank), then
/// alphabetical — the boost never crosses a rank, so a
/// bundled exact name still beats a custom substring
/// match. NO result cap: the pick list's old 40-cap
/// silently cut real matches ("row" has more than 40,
/// T-Bar Row among the cut) with nothing saying the list
/// was incomplete; every list that shows these results is
/// a LazyVStack, so the full ranked list costs no more to
/// render than the capped one. An empty query returns []
/// (callers own their no-query list).
func rankedExerciseEntries(
    _ candidates: [(entry: ExerciseEntry, haystack: String)],
    query: String
) -> [ExerciseEntry] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let tokens = descriptionTokens(trimmed)
    var ranked: [(entry: ExerciseEntry, rank: ExerciseSearchRank)] = []
    ranked.reserveCapacity(candidates.count)
    for candidate in candidates {
        if let rank = exerciseSearchRank(
            name: candidate.entry.name,
            aliases: candidate.entry.aliases ?? [],
            haystack: candidate.haystack,
            query: trimmed, tokens: tokens) {
            ranked.append((entry: candidate.entry, rank: rank))
        }
    }
    ranked.sort {
        if $0.rank != $1.rank { return $0.rank < $1.rank }
        if $0.entry.isCustomExercise != $1.entry.isCustomExercise {
            return $0.entry.isCustomExercise
        }
        return $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name)
            == .orderedAscending
    }
    return ranked.map(\.entry)
}

/// Access to the bundled exercise library (`exercises.json`).
///
/// Note: the XcodeGen project must include `Platon/Resources` as a
/// resource bundle so `Bundle.main` can find `exercises.json` at runtime.
public enum ExerciseLibrary {

    /// Patch 440 (Dec 22, 2026): thumbnail batch brought ring,
    /// sandbag and rope-climb entries; "Climbing rope",
    /// "Gymnastic rings" and "Sandbag" join the equipment list
    /// (55 -> 58 tags).
    /// Patch 250 canonical vocabularies (audit Dec 15, 2026):
    /// every bundled entry's equipment tags and muscle names
    /// come from these fixed lists — 58 equipment tags (was 246
    /// free-text strings) and 35 muscle names (was 150). New
    /// library entries must use these spellings; the unit test
    /// enforces it against the bundled JSON.
    public static let canonicalEquipment: Set<String> = [
        "Ab machine",
        "Ab mat",
        "Ab wheel",
        "Arm machine",
        "Assisted pull-up/dip machine",
        "Back extension bench",
        "Barbell",
        "Battle ropes",
        "Bodyweight",
        "Box",
        "Cable machine",
        "Calf raise machine",
        "Captain's chair",
        "Cardio machine",
        "Climbing rope",
        "Chest press machine",
        "Decline bench",
        "Dip machine",
        "Dip station",
        "Dumbbell",
        "EZ bar",
        "Exercise bike",
        "Flat bench",
        "Foam roller",
        "Glute-ham developer",
        "Gymnastic rings",
        "Hack squat machine",
        "Hip abduction/adduction machine",
        "Hip thrust machine",
        "Incline bench",
        "Jump rope",
        "Kettlebell",
        "Landmine",
        "Lat pulldown machine",
        "Leg curl machine",
        "Leg extension machine",
        "Leg press machine",
        "Mat",
        "Medicine ball",
        "Mini band",
        "Pec deck machine",
        "Preacher bench",
        "Pull-up bar",
        "Resistance band",
        "Row machine",
        "Sandbag",
        "Rowing machine",
        "Shoulder press machine",
        "Sled",
        "Smith machine",
        "Squat rack",
        "Stability ball",
        "Suspension trainer",
        "Towel",
        "Trap bar",
        "Treadmill",
        "Upright bench",
        "Weight plate",
    ]
    public static let canonicalMuscles: Set<String> = [
        "adductors",
        "anterior deltoid",
        "biceps",
        "brachialis",
        "brachioradialis",
        "calves",
        "circulation",
        "coordination",
        "core",
        "flexibility",
        "forearms",
        "glutes",
        "gluteus medius",
        "grip",
        "hamstrings",
        "hip flexors",
        "lateral deltoid",
        "lats",
        "neck extensors",
        "neck flexors",
        "obliques",
        "pec major",
        "posterior deltoid",
        "quadriceps",
        "rectus abdominis",
        "rhomboids",
        "rotator cuff",
        "serratus",
        "shoulders",
        "spinal erectors",
        "transverse abdominis",
        "traps",
        "triceps",
        "upper back",
        "— (recovery/mobility, not a strength exercise)",
    ]

    private static let cachedEntries: [ExerciseEntry] = {
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let lenient = try? JSONDecoder().decode([LenientExerciseEntry].self, from: data)
        else {
            return []
        }
        return lenient.compactMap(\.entry)
    }()

    /// Same tolerance as FoodDatabase's lenient decode: one malformed
    /// entry must never empty the whole library.
    private struct LenientExerciseEntry: Decodable {
        let entry: ExerciseEntry?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            entry = try? container.decode(ExerciseEntry.self)
        }
    }

    /// All exercises, bundled file order first, then the
    /// user's custom exercises (Patch 283, QA W13) in creation
    /// order. Every consumer reads through here — picker,
    /// program day lists, preview, swap, detail — so a custom
    /// exercise resolves by id and name everywhere with no
    /// per-surface wiring. Returns the customs alone if the
    /// bundle resource is missing — never crashes.
    /// Patch 377: combined array + id index + alphabetical
    /// search rows cached against `customVersion` (bumped on
    /// every custom write/reload). `loadAll()` used to allocate
    /// a fresh 381-entry array on every call — per thumbnail
    /// row in body — and callers linear-scanned it for an id.
    private static var combinedCache: (version: Int, entries: [ExerciseEntry], byId: [String: ExerciseEntry], alphabetical: [(entry: ExerciseEntry, haystack: String)])?

    private static func combined() -> (entries: [ExerciseEntry], byId: [String: ExerciseEntry], alphabetical: [(entry: ExerciseEntry, haystack: String)]) {
        let version = customVersion
        customLock.lock()
        defer { customLock.unlock() }
        if let combinedCache, combinedCache.version == version {
            return (combinedCache.entries, combinedCache.byId, combinedCache.alphabetical)
        }
        let allEntries = cachedEntries + customEntriesLocked()
        // Patch 510: removed (unpictured) exercises leave the
        // listed library but stay in `byId` for history.
        let entries = allEntries.filter { !removedExerciseIds.contains($0.id) }
        var byId: [String: ExerciseEntry] = [:]
        byId.reserveCapacity(allEntries.count)
        for entry in allEntries where byId[entry.id] == nil { byId[entry.id] = entry }
        let alphabetical = entries
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { entry in
                // Patch 660: the one shared haystack (now
                // including the group, as the picker always
                // searched), so this search and the browser
                // rank over identical fields.
                (entry: entry, haystack: exerciseSearchHaystack(for: entry))
            }
        combinedCache = (version, entries, byId, alphabetical)
        return (entries, byId, alphabetical)
    }

    public static func loadAll() -> [ExerciseEntry] {
        combined().entries
    }

    /// Patch 498: duplicate entries merged into one canonical
    /// exercise (same movement and implement, different
    /// wording only — Michael, Dec 23: "I don't want
    /// repetitive exercises, same exercise worded differently
    /// counts as a new exercise"). The merged ids stay
    /// resolvable here so logged history, programs and
    /// day-only rows that reference them keep working; the
    /// library, search and pickers list the canonical entry
    /// once, with the old name kept as a search alias.
    /// Variants that differ by implement, angle or focus
    /// (Preacher Curl EZ-bar vs barbell, Bulgarian Split
    /// Squat glute vs quad focused) are real variants and
    /// stay separate.
    public static let mergedExerciseIds: [String: String] = [
        "ez-bar-lying-tricep-extension": "skull-crusher-lying-ez-bar-triceps-extension",
        "russian-twist-medicine-ball-dumbbell": "russian-twist",
        "side-lying-leg-raise": "side-lying-hip-abduction",
        "side-lying-hip-raise": "side-lying-hip-abduction",
        // Patch 512: repointed from walking-lunge-dumbbell,
        // which Patch 510 removed (unpictured) — a merge
        // target must be a listed, pictured exercise, or
        // the merged history resolves to an exercise that
        // cannot be picked or shown live. Walking Lunge
        // (bodyweight) is the listed walking lunge.
        "walking-lunges-quad-focused": "walking-lunge",
        // Patch 510: duplicate of the pictured Smith incline
        // press (bench ~30 degrees in its instructions).
        "low-incline-smith-machine-press": "smith-machine-incline-bench-press",
        // Patch 684: the same duplicate one implement over.
        // Low Incline Barbell Press matched the pictured
        // Incline Barbell Bench Press on group, primary and
        // secondary muscles, and equipment, and the
        // canonical instructions already set the bench
        // ~30 degrees ("keep incline low") — same movement,
        // different wording, a Patch 498 merge. The
        // dumbbell pair stays separate (canonical bench
        // 30-45 degrees: a real angle variant) and the
        // cable press has no pictured cable counterpart;
        // both stay removed-but-resolvable for history.
        "low-incline-barbell-press": "incline-barbell-bench-press",
    ]

    /// Patch 510 (Dec 24, 2026): the 125 exercises with no
    /// character card, removed from the library, search,
    /// pickers and count so every listed row carries the
    /// uniform character card (Michael: mixed card types are
    /// sloppy; "we need to remove them"). History-safe like
    /// Patch 498: the entries stay in `exercises.json` and
    /// `entry(forId:)` still resolves them, so logged
    /// sessions, programs and day-only rows referencing a
    /// removed id keep their name, muscles and detail
    /// instead of blanking or showing the raw id. Re-adding
    /// one later is deleting its line here once its picture
    /// is wired. The 126th unpictured entry, Low Incline
    /// Smith Machine Press, was a duplicate of the pictured
    /// Smith Machine Incline Bench Press (its instructions
    /// already set the bench ~30 degrees) and merged into
    /// it above instead. Since then: Patch 620 revived one
    /// pictured, Patch 684 merged Low Incline Barbell
    /// Press above — 123 ids remain in this set, 750
    /// listed, every listed row pictured.
    public static let removedExerciseIds: Set<String> = [
        "3-point-dumbbell-row",
        "ab-coaster",
        "ab-mat-crunch",
        "ab-mat-reverse-crunches",
        "aerobic-step-30-minute-express-circuit-step-station",
        "agility-ladder-drills",
        "arc-trainer",
        "assisted-lat-pulldown-crunch",
        "banded-bent-over-row",
        "banded-bicep-curls",
        "banded-deadlift",
        "banded-donkey-kicks",
        "banded-face-pulls",
        "banded-goblet-squat",
        "banded-kneeling-one-arm-row",
        "banded-kneeling-rear-delt-row",
        "banded-lateral-raises",
        "banded-single-arm-lat-pulldown",
        "banded-single-arm-overhead-extensions",
        "banded-split-squat-glute-focused",
        "banded-split-squat-quad-focused",
        "banded-standing-reverse-flyes",
        "banded-standing-underhand-fly",
        "banded-straight-arm-pulldown",
        "banded-tricep-pushdown",
        "barbell-back-squat-progression",
        "barbell-hip-thrust-progression",
        "bayesian-curl-cable",
        "belt-squat-machine",
        "bench-reverse-hyperextensions",
        "bicycle-crunch-bodyweight",
        "bodyweight-assisted-single-leg-lunge",
        "bodyweight-bicycle-kicks",
        "bodyweight-butterfly-kicks",
        "bodyweight-compressions",
        "bodyweight-leg-extension-isometric",
        "bodyweight-pushdown-isometric",
        "bodyweight-sliding-hamstring-curls",
        "bodyweight-sliding-reverse-lunges",
        "cable-crossover-high-to-low",
        "cable-internal-rotation",
        "cable-shrugs",
        "cable-woodchop-high-to-low",
        "chest-supported-dumbbell-rear-delt-row",
        "chest-to-bar-pull-ups",
        "chest-to-wall-handstand",
        "cross-cable-tricep-extensions",
        "cuban-press",
        "curtsy-lunge-dumbbell",
        "decline-dumbbell-press",
        "dumbbell-curl",
        "dumbbell-curl-isometric",
        "dumbbell-lying-leg-curls",
        "dumbbell-single-arm-rear-delt-row",
        "dumbbell-stiff-leg-deadlift",
        "fixed-barbell-curl-straight-fixed-bar",
        "foam-rolling-self-myofascial-release",
        "forearm-push-ups",
        "front-foot-elevated-reverse-lunges",
        "garhammer-hold",
        "garhammer-raise",
        "glute-focused-step-downs",
        "half-kneeling-cable-row",
        "half-kneeling-landmine-press",
        "heel-elevated-goblet-squat",
        "heel-elevated-split-squat",
        "high-pulls",
        "incline-dumbbell-overhead-extensions",
        "incline-hammer-preacher-curl",
        "indoor-cycle-spin-bike-matrix",
        "kneeling-cable-crunch-facing-away",
        "kneeling-lat-pulldowns",
        "kneeling-one-arm-lat-pulldown",
        "landmine-reverse-lunge",
        "landmine-row",
        "landmine-squat",
        "lat-pulldown-cable-crunch-facing-away",
        "lat-pulldown-cable-crunch-facing-machine",
        "lateral-neck-flexion-plate-dumbbell",
        "lean-in-lateral-raise",
        "low-incline-cable-press",
        "low-incline-dumbbell-press",
        "lu-raises",
        "lying-dumbbell-curls",
        "meadows-row",
        "neutral-grip-dumbbell-press",
        "overhead-rope-triceps-extension",
        "pendulum-squat",
        "plate-loaded-incline-press",
        "plate-loaded-supine-bench-press",
        "prone-arm-circles",
        "quad-focused-leg-press",
        "rear-delt-cable-row",
        "recumbent-stationary-bike",
        "recumbent-stepper",
        "reverse-barbell-wrist-curl-palms-down",
        "reverse-curls-cables",
        "rkc-plank",
        "seated-leg-press-selectorized",
        "seated-mid-chest-cable-fly",
        "seated-neutral-grip-dumbbell-shoulder-press",
        "serratus-punch",
        "single-arm-cable-row-standing",
        "single-arm-overhead-rope-extensions",
        "single-leg-dumbbell-calf-raise",
        "stability-ball-crunch",
        "standing-cable-crunch-facing-away",
        "standing-underhand-dumbbell-fly",
        "t-raise",
        "tibialis-raise",
        "toes-elevated-smith-machine-calf-raises",
        "towel-curl-isometric",
        "trx-push-up",
        "unassisted-lat-pulldown-crunch",
        "upper-body-ergometer-arm-bike",
        "walking-lunge-dumbbell",
        "weakpoint-pause-bench-press",
        "weighted-crunches",
        "weighted-neck-extension-plate-lying",
        "weighted-neck-flexion-plate-lying",
        "wrist-extension-dumbbell",
        "wrist-extensions-cables",
        "y-raise",
    ]

    /// Canonical id for `id`: itself, unless Patch 498 merged
    /// it into another exercise.
    public static func canonicalExerciseId(_ id: String) -> String {
        mergedExerciseIds[id] ?? id
    }

    /// Patch 377: O(1) first-match lookup (same result as
    /// `loadAll().first { $0.id == id }`, customs included).
    /// Patch 498: a merged duplicate id resolves to its
    /// canonical entry, so history never blanks.
    public static func entry(forId id: String) -> ExerciseEntry? {
        combined().byId[canonicalExerciseId(id)]
    }

    // MARK: - Custom exercises (Patch 283, QA W13)

    /// UserDefaults key for the custom-exercise store: a JSON
    /// array of `ExerciseEntry`, on-device only, like the
    /// other small user stores (`platon.prDecisions`, custom
    /// food units). A SwiftData model was rejected for this
    /// patch: `loadAll()` is read synchronously from surfaces
    /// with no model context, and a model the library cannot
    /// see would leave program/preview name lookups showing
    /// the raw custom id. Export All does not carry this key
    /// yet — flagged as a follow-up, not silently assumed.
    public static let customExercisesDefaultsKey = "platon.customExercises.v1"

    /// Guards the cache + version below; `loadAll()` is read
    /// from view bodies and logic helpers alike.
    private static let customLock = NSLock()
    private static var cachedCustomEntries: [ExerciseEntry]?
    private static var customVersionValue = 0

    /// Bumped on every custom create, so long-lived caches
    /// keyed on the library (the live workout's id lookup)
    /// can tell their snapshot is stale.
    public static var customVersion: Int {
        customLock.lock()
        defer { customLock.unlock() }
        return customVersionValue
    }

    /// The user's custom exercises, creation order. Decoded
    /// once and cached; a corrupt blob reads as empty rather
    /// than crashing the library (the blob itself is left in
    /// place — never overwritten on a failed decode; a create
    /// after corruption starts from the readable entries).
    public static func customEntries() -> [ExerciseEntry] {
        customLock.lock()
        defer { customLock.unlock() }
        return customEntriesLocked()
    }

    /// Caller must hold `customLock` (Patch 377: lets
    /// `combined()` build under one lock acquisition).
    private static func customEntriesLocked() -> [ExerciseEntry] {
        if let cachedCustomEntries { return cachedCustomEntries }
        let decoded = decodeCustomEntries(from: .standard)
        cachedCustomEntries = decoded
        return decoded
    }

    /// Patch 331: drop the cache after an outside write to the
    /// store (CSV import writes UserDefaults directly). Without
    /// this, imported customs stay invisible until relaunch and
    /// the next create/update/delete writes the stale cached
    /// list back over them, deleting them for good.
    public static func reloadCustomEntries() {
        customLock.lock()
        defer { customLock.unlock() }
        cachedCustomEntries = nil
        customVersionValue += 1
    }

    private static func decodeCustomEntries(from defaults: UserDefaults) -> [ExerciseEntry] {
        guard let data = defaults.data(forKey: customExercisesDefaultsKey),
              let decoded = try? JSONDecoder().decode([ExerciseEntry].self, from: data)
        else { return [] }
        // Only well-formed customs ride along: a hand-edited or
        // half-written row must not strand the picker.
        return decoded.filter { $0.isCustomExercise && !$0.name.isEmpty }
    }

    /// Why a create was refused. The form shows these plainly;
    /// nothing is saved on any of them.
    public enum CustomExerciseError: Error, Equatable {
        case emptyName
        case duplicateName(String)
        case invalidMuscle
        case invalidEquipment
        case invalidRepRange
        case saveFailed
    }

    /// Name comparison key: trimmed, inner whitespace
    /// collapsed, case- and diacritic-folded, so "  bench
    /// PRESS " and "Bench Press" are the same exercise.
    public static func normalizedExerciseName(_ name: String) -> String {
        name.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The bundled or custom exercise already carrying this
    /// name, if any — the form's live duplicate check and the
    /// create guard share this one rule.
    public static func existingExercise(
        named name: String,
        excludingId: String? = nil,
        defaults: UserDefaults = .standard
    ) -> ExerciseEntry? {
        let key = normalizedExerciseName(name)
        guard !key.isEmpty else { return nil }
        let customs = defaults === UserDefaults.standard
            ? customEntries() : decodeCustomEntries(from: defaults)
        // Patch 510: a removed name is free to reuse as a
        // custom exercise; it is no longer in the library.
        return (cachedEntries.filter { !removedExerciseIds.contains($0.id) } + customs).first {
            $0.id != excludingId && normalizedExerciseName($0.name) == key
        }
    }

    /// Primary muscles the create form offers: the canonical
    /// strength muscles, alphabetical. The non-muscle
    /// canonical tags (circulation / coordination /
    /// flexibility and the recovery sentinel) are excluded —
    /// a custom strength exercise needs a real primary, and
    /// the group/bucket derivation below keys off it.
    public static let customExerciseMuscles: [String] = canonicalMuscles
        .filter { !["circulation", "coordination", "flexibility",
                    "— (recovery/mobility, not a strength exercise)"].contains($0) }
        .sorted()

    /// Equipment the create form offers: every canonical tag,
    /// alphabetical.
    public static let customExerciseEquipment: [String] = canonicalEquipment.sorted()

    /// Library group for a canonical primary muscle, so the
    /// custom entry lands in the same Muscle bucket, swap
    /// tier, and rep-range fallback as a bundled entry for
    /// that muscle. Mirrors `muscleBucketLabels` in
    /// WorkoutView; an unmapped muscle falls back to
    /// FUNCTIONAL (reachable in All/search, no bucket claim).
    public static func group(forPrimaryMuscle muscle: String) -> String {
        switch muscle {
        case "pec major", "serratus": return "CHEST"
        case "anterior deltoid", "lateral deltoid", "posterior deltoid",
             "rotator cuff", "shoulders": return "SHOULDERS"
        case "biceps", "brachialis", "brachioradialis": return "BICEPS"
        case "triceps": return "TRICEPS"
        case "forearms", "grip": return "FOREARMS"
        case "lats", "rhomboids", "spinal erectors", "upper back": return "BACK"
        case "traps": return "BACK"
        case "glutes", "gluteus medius": return "GLUTES"
        case "quadriceps": return "QUADRICEPS"
        case "adductors": return "LEGS"
        case "hamstrings": return "HAMSTRINGS"
        case "calves": return "CALVES"
        case "rectus abdominis", "obliques", "transverse abdominis",
             "core", "hip flexors": return "ABS / CORE"
        case "neck flexors", "neck extensors": return "NECK"
        default: return "FUNCTIONAL"
        }
    }

    /// Patch 312: stored form of the user's standard rep
    /// range, or nil when there is none to store. Timed
    /// exercises never carry one; a range outside 1–100 or
    /// upside down is refused (`invalidRepRange`), never
    /// silently corrected.
    private static func storedRepRange(
        _ range: ClosedRange<Int>?,
        type: CustomExerciseType
    ) -> Result<String?, CustomExerciseError> {
        guard type != .timed, let range else { return .success(nil) }
        guard (1...100).contains(range.lowerBound),
              (1...100).contains(range.upperBound)
        else { return .failure(.invalidRepRange) }
        return .success("\(range.lowerBound)-\(range.upperBound)")
    }

    /// Creates and persists a custom exercise. Name required;
    /// a name any bundled or custom exercise already carries
    /// is refused (`duplicateName`), never silently merged.
    /// Muscle and equipment must be canonical spellings. The
    /// id is `custom-<slug>-<8 hex>` so it can never collide
    /// with a bundled id or a punctuation-variant custom, and
    /// the thumbnail lookup simply finds no artwork and falls
    /// back to the equipment glyph. No instructions are
    /// invented: they stay empty and the detail says so.
    @discardableResult
    public static func createCustomExercise(
        name: String,
        primaryMuscle: String,
        equipment: String,
        type: CustomExerciseType,
        repRange: ClosedRange<Int>? = nil,
        defaults: UserDefaults = .standard
    ) -> Result<ExerciseEntry, CustomExerciseError> {
        let trimmed = name.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !trimmed.isEmpty else { return .failure(.emptyName) }
        guard canonicalMuscles.contains(primaryMuscle) else {
            return .failure(.invalidMuscle)
        }
        guard canonicalEquipment.contains(equipment) else {
            return .failure(.invalidEquipment)
        }
        if let existing = existingExercise(named: trimmed, defaults: defaults) {
            return .failure(.duplicateName(existing.name))
        }
        let storedRange: String?
        switch storedRepRange(repRange, type: type) {
        case .success(let value): storedRange = value
        case .failure(let error): return .failure(error)
        }
        let slug = normalizedExerciseName(trimmed)
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { result, character in
                if character != "-" || result.last != "-" {
                    result.append(character)
                }
            }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let suffix = UUID().uuidString.lowercased().prefix(8)
        let entry = ExerciseEntry(
            id: "custom-\(slug.isEmpty ? "exercise" : slug)-\(suffix)",
            name: trimmed,
            group: group(forPrimaryMuscle: primaryMuscle),
            primaryMuscles: [primaryMuscle],
            secondaryMuscles: [],
            equipment: equipment,
            instructions: [],
            repRange: storedRange,
            isCustom: true,
            exerciseType: type.rawValue
        )
        let existing = defaults === UserDefaults.standard
            ? customEntries() : decodeCustomEntries(from: defaults)
        let updated = existing + [entry]
        guard let data = try? JSONEncoder().encode(updated) else {
            return .failure(.saveFailed)
        }
        defaults.set(data, forKey: customExercisesDefaultsKey)
        if defaults === UserDefaults.standard {
            customLock.lock()
            cachedCustomEntries = updated
            customVersionValue += 1
            customLock.unlock()
        }
        return .success(entry)
    }

    /// Patch 295: edit a custom exercise in place. The id
    /// never changes, so programs, day-only rows, accessory
    /// routines, and recorded history that reference it keep
    /// resolving — a typo fix is not a new exercise. Same
    /// validation as create; the duplicate check excludes
    /// the exercise itself. Bundled entries are refused
    /// (`saveFailed`): only customs live in this store.
    @discardableResult
    public static func updateCustomExercise(
        id: String,
        name: String,
        primaryMuscle: String,
        equipment: String,
        type: CustomExerciseType,
        repRange: ClosedRange<Int>? = nil,
        defaults: UserDefaults = .standard
    ) -> Result<ExerciseEntry, CustomExerciseError> {
        let trimmed = name.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !trimmed.isEmpty else { return .failure(.emptyName) }
        guard canonicalMuscles.contains(primaryMuscle) else {
            return .failure(.invalidMuscle)
        }
        guard canonicalEquipment.contains(equipment) else {
            return .failure(.invalidEquipment)
        }
        if let existing = existingExercise(named: trimmed, excludingId: id, defaults: defaults) {
            return .failure(.duplicateName(existing.name))
        }
        var customs = defaults === UserDefaults.standard
            ? customEntries() : decodeCustomEntries(from: defaults)
        guard let index = customs.firstIndex(where: { $0.id == id }) else {
            return .failure(.saveFailed)
        }
        customs[index].name = trimmed
        customs[index].group = group(forPrimaryMuscle: primaryMuscle)
        customs[index].primaryMuscles = [primaryMuscle]
        let storedRange: String?
        switch storedRepRange(repRange, type: type) {
        case .success(let value): storedRange = value
        case .failure(let error): return .failure(error)
        }
        customs[index].equipment = equipment
        customs[index].exerciseType = type.rawValue
        customs[index].repRange = storedRange
        guard let data = try? JSONEncoder().encode(customs) else {
            return .failure(.saveFailed)
        }
        defaults.set(data, forKey: customExercisesDefaultsKey)
        if defaults === UserDefaults.standard {
            customLock.lock()
            cachedCustomEntries = customs
            customVersionValue += 1
            customLock.unlock()
        }
        return .success(customs[index])
    }

    /// Patch 295: delete a custom exercise from the library
    /// store. Recorded sessions keep their stored exercise
    /// name (history is untouched); program/day rows that
    /// referenced the id simply stop resolving to a library
    /// entry — the delete confirmation says so plainly.
    /// False when no custom carries the id (bundled entries
    /// can never be deleted here).
    @discardableResult
    public static func deleteCustomExercise(
        id: String,
        defaults: UserDefaults = .standard
    ) -> Bool {
        var customs = defaults === UserDefaults.standard
            ? customEntries() : decodeCustomEntries(from: defaults)
        guard customs.contains(where: { $0.id == id }) else { return false }
        customs.removeAll { $0.id == id }
        guard let data = try? JSONEncoder().encode(customs) else { return false }
        defaults.set(data, forKey: customExercisesDefaultsKey)
        if defaults === UserDefaults.standard {
            customLock.lock()
            cachedCustomEntries = customs
            customVersionValue += 1
            customLock.unlock()
        }
        return true
    }

    /// Patch 261: entry count WITHOUT the full Codable
    /// decode. The Workout root's library card read
    /// `loadAll().count` in body, so the first Workout render
    /// paid the whole exercises.json decode (381 entries with
    /// instructions/muscles) just to print a number. This
    /// counts top-level objects carrying every required
    /// `ExerciseEntry` key via JSONSerialization (key
    /// presence, not field types — verified equal to the
    /// decoded count, 381, on the bundled file Dec 16) — no
    /// per-entry Swift
    /// values are built. Computed once, lazily, on first read;
    /// `loadAll` remains the source of truth for the entries
    /// themselves. Patch 283 (QA W13): the library card count
    /// includes custom exercises, so this is the bundled
    /// count plus the custom count (the custom store is a
    /// handful of rows, cached after first decode).
    /// Patch 527: the count uses the SAME filter as the
    /// listed library (`combined()` drops removed ids), so
    /// the card number can never disagree with the rows
    /// listed. Bundled listed = 750 (874 in exercises.json
    /// minus the 124 remaining Patch 510 removed ids —
    /// Patch 620 re-added the lat-focused seated cable row
    /// once its start/peak pictures were wired, verified in
    /// code and data); a 751st on the card is the user's
    /// own custom exercise, which IS listed and searched
    /// like any other row — not a phantom entry.
    public static var count: Int {
        bundledCount
            + customEntries().filter { !removedExerciseIds.contains($0.id) }.count
    }

    private static let bundledCount: Int = {
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let objects = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            return 0
        }
        let requiredKeys = ["id", "name", "group", "primaryMuscles",
                            "secondaryMuscles", "equipment",
                            "instructions"]
        return objects.filter { object in
            requiredKeys.allSatisfy { object[$0] != nil }
                && !removedExerciseIds.contains(object["id"] as? String ?? "")
        }.count
    }()

    /// Case-insensitive search over name, group, equipment,
    /// primary / secondary muscles, and aliases. An empty
    /// query returns everything, alphabetical by name. No
    /// result cap: a cap silently hid exercises with no
    /// indication that the list was incomplete. Patch 283
    /// (QA W13): custom exercises search alongside the
    /// bundled library, same ranking. Patch 660: the
    /// exercise-specific ranker (`rankedExerciseEntries`),
    /// shared with the picker/browse/swap browser — this
    /// search is the live-workout Add list, so Add now
    /// ranks exactly like every other exercise search.
    public static func search(_ query: String) -> [ExerciseEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Patch 377: alphabetical order + haystacks cached
        // against customVersion instead of re-sorting and
        // re-joining on every keystroke/body pass.
        let alphabetical = combined().alphabetical
        guard !trimmed.isEmpty else {
            return alphabetical.map(\.entry)
        }
        return rankedExerciseEntries(alphabetical, query: trimmed)
    }
}
