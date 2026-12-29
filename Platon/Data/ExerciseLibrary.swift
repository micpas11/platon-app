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
                (entry: entry,
                 haystack: ([entry.name, entry.equipment] + entry.primaryMuscles + entry.secondaryMuscles + (entry.aliases ?? []) + [entry.level, entry.mechanic, entry.force, entry.category].compactMap { $0 }).joined(separator: " "))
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
    /// it above instead.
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
        "low-incline-barbell-press",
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

    /// Case-insensitive search over name, equipment, and primary /
    /// secondary muscles. An empty query returns everything,
    /// alphabetical by name. No result cap: the library is small
    /// (381 entries, Patch 250) and a cap silently hid exercises with no
    /// indication that the list was incomplete. Patch 283
    /// (QA W13): custom exercises search alongside the
    /// bundled library, same ranking.
    public static func search(_ query: String) -> [ExerciseEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Patch 377: alphabetical order + haystacks cached
        // against customVersion instead of re-sorting and
        // re-joining on every keystroke/body pass.
        let alphabetical = combined().alphabetical
        guard !trimmed.isEmpty else {
            return alphabetical.map(\.entry)
        }
        // Patch 99: token ranking shared with food search
        // (`searchMatchRank`) — every query word must appear
        // somewhere in the name/equipment/muscles, in any order,
        // so "barbell squat" finds "Barbell Back Squat". Ranked
        // best-first, alphabetical within a rank; no cap.
        let tokens = descriptionTokens(trimmed)
        var ranked: [(entry: ExerciseEntry, rank: Int)] = []
        ranked.reserveCapacity(alphabetical.count)
        for (entry, haystack) in alphabetical {
            if let rank = searchMatchRank(name: entry.name, haystack: haystack, query: trimmed, tokens: tokens) {
                ranked.append((entry: entry, rank: rank))
            }
        }
        ranked.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending
        }
        return ranked.map(\.entry)
    }
}
