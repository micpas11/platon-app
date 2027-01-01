import Foundation
import SwiftData

// MARK: - Local enums owned by the data layer
// Logic enums (Sex, ActivityLevel, Goal, WeekStart, CheckInVerdict, SetType)
// are defined by the sibling Logic module and are intentionally NOT
// redefined here. UnitPreference, Meal, ActivityKind and Effort are
// data-layer enums defined here because the models own them.

/// One enum covering all three unit preferences. Each Profile field
/// defaults to the case that belongs to it.
enum UnitPreference: String, Codable, CaseIterable {
    case pounds
    case kilograms
    case inches
    case centimeters
    case miles
    case kilometers

    var label: String {
        switch self {
        case .pounds: return "lbs"
        case .kilograms: return "kg"
        case .inches: return "in"
        case .centimeters: return "cm"
        case .miles: return "mi"
        case .kilometers: return "km"
        }
    }
}

enum Meal: String, Codable, CaseIterable {
    case breakfast
    case lunch
    case dinner
    case snacks

    var label: String {
        switch self {
        case .breakfast: return "Breakfast"
        case .lunch: return "Lunch"
        case .dinner: return "Dinner"
        case .snacks: return "Snacks"
        }
    }
}

enum ActivityKind: String, Codable, CaseIterable {
    case bike
    case treadmill
    case soccer
    case otherCardio
    case fullWorkout
    case accessory

    var label: String {
        switch self {
        case .bike: return "Bike"
        case .treadmill: return "Treadmill"
        case .soccer: return "Soccer"
        case .otherCardio: return "Other cardio"
        case .fullWorkout: return "Full workout"
        case .accessory: return "Accessory workout"
        }
    }
}

enum Effort: String, Codable, CaseIterable {
    case easy
    case ideal
    case max

    var label: String {
        switch self {
        case .easy: return "Easy"
        case .ideal: return "Ideal"
        case .max: return "Max"
        }
    }
}

// MARK: - Codable value types stored as JSON Data in SwiftData models
// SwiftData has no reliable built-in support for arrays of Codable
// structs, so collections are stored as a single JSON Data field with
// encode/decode helpers, and exposed through computed accessors.

struct LoggedSet: Codable, Identifiable, Equatable {
    // Patch 331: lenient decode — synthesized Decodable ignores
    // property defaults, so a stored set written before a field
    // existed (id/effort/note/seconds) threw and the whole blob
    // read as empty. Missing keys now take the defaults.
    private enum CodingKeys: String, CodingKey {
        case id, weight, reps, type, effort, note, isComplete, seconds
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        weight = try c.decodeIfPresent(Double.self, forKey: .weight) ?? 0
        reps = try c.decodeIfPresent(Int.self, forKey: .reps) ?? 0
        type = try c.decodeIfPresent(SetType.self, forKey: .type) ?? .working
        effort = try c.decodeIfPresent(Effort.self, forKey: .effort)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        isComplete = try c.decodeIfPresent(Bool.self, forKey: .isComplete) ?? false
        seconds = try c.decodeIfPresent(TimeInterval.self, forKey: .seconds)
    }
    var id: UUID = UUID()
    var weight: Double
    var reps: Int
    var type: SetType
    var effort: Effort?
    var note: String?
    var isComplete: Bool
    /// Hold duration in seconds (Patch 185, timed holds only:
    /// Dead Hang, planks, carries — see `isTimedHold`). Nil
    /// means "no recorded time", never zero-length: old
    /// stored sessions decode without this key as nil (the
    /// synthesized decoder uses `decodeIfPresent` for
    /// defaulted properties), so no migration is needed and
    /// rep-based sets are untouched.
    var seconds: TimeInterval? = nil

    init(weight: Double = 0, reps: Int = 0, type: SetType = .working,
         effort: Effort? = nil, note: String? = nil, isComplete: Bool = false,
         seconds: TimeInterval? = nil) {
        self.weight = weight
        self.reps = reps
        self.type = type
        self.effort = effort
        self.note = note
        self.isComplete = isComplete
        self.seconds = seconds
    }
}

/// Patch 246: post-workout feedback for one exercise, given
/// on the Victory Lap wrap-up. Drives next session's
/// progression suggestion (see `progressionSuggestion` in
/// Overload.swift). Generic difficulty labels only.
enum ExerciseFeedback: String, Codable, CaseIterable {
    case tooEasy
    case justRight
    case tooHard

    var label: String {
        switch self {
        case .tooEasy: return "Too easy"
        case .justRight: return "Just right"
        case .tooHard: return "Too hard"
        }
    }
}

struct LoggedExercise: Codable, Identifiable, Equatable {
    // Patch 331: lenient decode (see LoggedSet).
    private enum CodingKeys: String, CodingKey {
        case id, exerciseId, exerciseName, sets, note, isSupersetWithNext, feedback
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        exerciseId = try c.decodeIfPresent(String.self, forKey: .exerciseId) ?? ""
        exerciseName = try c.decodeIfPresent(String.self, forKey: .exerciseName) ?? ""
        sets = try c.decodeIfPresent([LoggedSet].self, forKey: .sets) ?? []
        note = try c.decodeIfPresent(String.self, forKey: .note)
        isSupersetWithNext = try c.decodeIfPresent(Bool.self, forKey: .isSupersetWithNext) ?? false
        feedback = try c.decodeIfPresent(ExerciseFeedback.self, forKey: .feedback)
    }
    var id: UUID = UUID()
    var exerciseId: String
    var exerciseName: String
    var sets: [LoggedSet]
    var note: String?
    var isSupersetWithNext: Bool
    /// Patch 246: optional with nil default — sessions saved
    /// before this field decode as no feedback given.
    var feedback: ExerciseFeedback? = nil

    init(exerciseId: String, exerciseName: String, sets: [LoggedSet] = [],
         note: String? = nil, isSupersetWithNext: Bool = false,
         feedback: ExerciseFeedback? = nil) {
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.sets = sets
        self.note = note
        self.isSupersetWithNext = isSupersetWithNext
        self.feedback = feedback
    }
}

struct SavedMealItem: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var servingAmount: Double
    var servingUnit: String
    /// Optional nutrients and provenance, matching FoodEntry.
    /// All nil by default so snapshots saved before these fields
    /// existed still decode (optional properties decode from
    /// missing keys as nil). Snapshot/copy paths should carry
    /// them through when the source entry has them.
    var fiber: Double? = nil
    var sugar: Double? = nil
    var sodium: Double? = nil
    var cholesterol: Double? = nil
    var vitaminC: Double? = nil
    var vitaminD: Double? = nil
    var vitaminB12: Double? = nil
    var calcium: Double? = nil
    var iron: Double? = nil
    var magnesium: Double? = nil
    var potassium: Double? = nil
    var zinc: Double? = nil
    var brand: String? = nil
    var foodKey: String? = nil
    /// Grams in one listed serving, when the source entry listed
    /// it. Optional with a nil default so snapshots saved before
    /// this field existed still decode (missing key -> nil).
    var servingWeightGrams: Double? = nil
    /// Grams in ONE unit of the snapshot's `servingUnit`
    /// (Patch 93.4): the weight bridge the editor's rescale
    /// uses. `servingWeightGrams` is grams in one LISTED
    /// serving, but the snapshot's `servingAmount` is the
    /// LOGGED amount, which can differ (listed 2 tbsp / 36 g,
    /// logged 1 tbsp) — dividing the listed weight by the
    /// logged amount corrupted unit changes. This field is
    /// resolved at snapshot time from the source food, so the
    /// rescale never has to guess the listed serving. Nil for
    /// snapshots saved before this field existed: their
    /// cross-family conversions then honestly report
    /// unconvertible instead of computing from a wrong
    /// divisor, while same-family rescaling still works.
    /// Optional with a nil default, same decode rule.
    var weightPerServingUnit: Double? = nil
    /// Verified grams per household unit, carried through from
    /// the source food (Patch 93.1). Weights are per-unit and
    /// unit-independent, so they survive rescaling unchanged.
    /// Nil default so older snapshots still decode.
    var unitWeightsGrams: [String: Double]? = nil

    init(name: String, calories: Double, protein: Double, carbs: Double,
         fat: Double, servingAmount: Double, servingUnit: String,
         fiber: Double? = nil, sugar: Double? = nil, sodium: Double? = nil,
         brand: String? = nil, foodKey: String? = nil,
         servingWeightGrams: Double? = nil,
         weightPerServingUnit: Double? = nil,
         unitWeightsGrams: [String: Double]? = nil,
         cholesterol: Double? = nil, vitaminC: Double? = nil,
         vitaminD: Double? = nil, vitaminB12: Double? = nil,
         calcium: Double? = nil, iron: Double? = nil,
         magnesium: Double? = nil, potassium: Double? = nil,
         zinc: Double? = nil) {
        self.name = name
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.servingAmount = servingAmount
        self.servingUnit = servingUnit
        self.fiber = fiber
        self.sugar = sugar
        self.sodium = sodium
        self.brand = brand
        self.foodKey = foodKey
        self.servingWeightGrams = servingWeightGrams
        self.weightPerServingUnit = weightPerServingUnit
        self.unitWeightsGrams = unitWeightsGrams
        self.cholesterol = cholesterol
        self.vitaminC = vitaminC
        self.vitaminD = vitaminD
        self.vitaminB12 = vitaminB12
        self.calcium = calcium
        self.iron = iron
        self.magnesium = magnesium
        self.potassium = potassium
        self.zinc = zinc
    }

    /// Patch 350: zinc that is safe to show/log, or nil
    /// ("not listed"). The Dec 20 recipes.csv rows carry
    /// one fewer field than their header, so every
    /// ingredient's gram weight landed in `zinc_mg`
    /// (Banana 240 g read as 240 mg zinc; the recipe
    /// totalled 540 mg). A stored zinc exactly equal to
    /// the ingredient's gram weight is that column-shift
    /// signature, not a nutrient value, so it is treated
    /// as not listed everywhere it would surface —
    /// recipe facts, the logged row, and re-export —
    /// including recipes already stored on the phone.
    /// A real zinc value that happens to equal the gram
    /// weight is dropped the same way: showing nothing
    /// beats showing a made-up number.
    var listedZinc: Double? {
        guard let zinc, zinc.isFinite, zinc > 0,
              servingAmount.isFinite, servingAmount > 0 else { return zinc }
        let unit = servingUnit.lowercased()
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        var gramWeights: [Double] = []
        switch unit {
        case "g", "gr", "gm", "gram", "grams", "ml":
            gramWeights.append(servingAmount)
        case "kg":
            gramWeights.append(servingAmount * 1000)
        case "oz", "oza":
            gramWeights.append(servingAmount * 28.3495)
        case "lb", "lbs":
            gramWeights.append(servingAmount * 453.592)
        default:
            break
        }
        if let bridge = weightPerServingUnit, bridge > 0, bridge.isFinite {
            gramWeights.append(servingAmount * bridge)
        }
        if let weights = unitWeightsGrams {
            for (key, grams) in weights where grams > 0 && grams.isFinite {
                let normalized = key.lowercased()
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if normalized == unit {
                    gramWeights.append(servingAmount * grams)
                }
            }
        }
        if let stored = servingWeightGrams, stored > 0, stored.isFinite {
            // Portion grams under the current definition;
            // amount x stored covers rows imported from
            // the shifted file, where the column held the
            // per-unit weight instead.
            gramWeights.append(stored)
            gramWeights.append(servingAmount * stored)
        }
        for grams in gramWeights where grams > 0 {
            if abs(zinc - grams) <= max(0.001, grams * 0.001) {
                return nil
            }
        }
        return zinc
    }
}

struct TapeMeasurement: Codable, Identifiable {
    var id: UUID = UUID()
    var site: String
    var first: Double
    var second: Double
    var unit: String

    init(site: String, first: Double, second: Double, unit: String) {
        self.site = site
        self.first = first
        self.second = second
        self.unit = unit
    }
}

// MARK: - JSON helpers

extension Notification.Name {
    /// Patch 265: posted (once per quarantined blob per
    /// launch) when a stored JSON blob could not be decoded
    /// and its original bytes were preserved in quarantine.
    /// `userInfo["field"]` names the affected field. The
    /// app-root banner pattern lives in PlatonApp.swift; a
    /// listener there can surface `BlobQuarantine.userMessage`
    /// exactly like the storage warning. Until that wiring
    /// lands, ExportView shows the same message, and the
    /// quarantine copies ride Export All (user-defaults.csv).
    static let platonBlobQuarantined = Notification.Name("platon.blobQuarantined")
}

/// Patch 265 (P0-2): quarantine for undecodable JSON blobs.
///
/// Before this, a corrupt or future-format blob decoded as
/// nil, every accessor read it as empty (`?? []`), and the
/// next mutation encoded that empty list over the original
/// bytes — silent, irreversible data loss. Now:
///
/// - A decode failure of non-empty bytes preserves the exact
///   original bytes in UserDefaults under
///   `platon.blobQuarantine.v1.<field>.<hash>.<byteCount>`
///   (an index key lists every quarantine key), before
///   anything can overwrite them. Empty data holds no bytes
///   to lose and is never quarantined.
/// - A computed setter may overwrite an undecodable blob
///   only after its quarantine copy is stored and verified
///   by reading it back (`prepareOverwrite`); if the copy
///   cannot be stored, the write is blocked and the primary
///   blob is left untouched. A setter whose new value fails
///   to encode (empty `Data`) is likewise blocked, so an
///   encode failure can never blank a good blob either.
/// - The user is told, in plain words (`userMessage`), via
///   the `.platonBlobQuarantined` notification and the
///   Export page notice. Nothing is deleted, ever: a
///   quarantine copy is removed by no code path here.
///
/// The field label is the accessor's owner + property (for
/// example `WorkoutSession.exercises`); the generic
/// `JSONStore.decode` path (the in-progress workout snapshot
/// in WorkoutView) labels by type name. The hash is FNV-1a
/// 64 over the bytes, so the same corrupt blob quarantines
/// once, and a different blob in the same field gets its own
/// copy. UserDefaults is the store because the copy must
/// survive even if the SwiftData store itself is the thing
/// that is unwell, and it needs no schema change.
enum BlobQuarantine {
    static let keyPrefix = "platon.blobQuarantine.v1."
    private static let indexKey = "platon.blobQuarantine.v1.index"

    /// Plain user-visible wording, shared by every surface
    /// that reports a quarantine. Nil when nothing is
    /// quarantined.
    static var userMessage: String? {
        guard !records.isEmpty else { return nil }
        return "Some saved data could not be read, so Platón kept an untouched backup copy of it before anything could overwrite it. The affected list may look empty until this is fixed. Please don't delete the app — export your data and report this."
    }

    /// Every quarantine copy currently held: its defaults
    /// key and the preserved original bytes.
    static var records: [(key: String, data: Data)] {
        let defaults = UserDefaults.standard
        return storedIndex().compactMap { key in
            defaults.data(forKey: key).map { (key: key, data: $0) }
        }
    }

    private static let lock = NSLock()
    /// Keys already handled this launch, so a render loop
    /// over a corrupt blob never re-posts or re-writes.
    private static var handledKeys: Set<String> = []

    /// Preserves `data` under its quarantine key. Returns
    /// true only when the stored copy is verified byte-equal
    /// to the original; false means the caller must not
    /// overwrite the primary blob.
    @discardableResult
    static func preserve(_ data: Data, field: String) -> Bool {
        guard !data.isEmpty else { return true }
        let baseKey = keyPrefix + sanitized(field) + "."
            + hashHex(data) + "." + String(data.count)
        lock.lock()
        let defaults = UserDefaults.standard
        // Same bytes already preserved (this launch or a
        // previous one): verified, nothing more to do.
        var key = baseKey
        var suffix = 1
        while let existing = defaults.data(forKey: key), existing != data {
            // Hash collision with different bytes: never
            // replace the earlier copy; take the next key.
            suffix += 1
            key = baseKey + "-" + String(suffix)
        }
        var verified = defaults.data(forKey: key) == data
        if !verified {
            defaults.set(data, forKey: key)
            verified = defaults.data(forKey: key) == data
        }
        var shouldAnnounce = false
        if verified {
            recordIndex(key, defaults: defaults)
            shouldAnnounce = handledKeys.insert(key).inserted
        }
        lock.unlock()
        // Posted after unlocking: an observer that re-renders
        // a surface reading the corrupt blob re-enters
        // `preserve`, which must never wait on this lock.
        if shouldAnnounce {
            NotificationCenter.default.post(
                name: .platonBlobQuarantined, object: nil,
                userInfo: ["field": field, "key": key])
        }
        return verified
    }

    /// Restores one quarantine copy from an Export All
    /// backup (user-defaults.csv `blob_quarantine` rows).
    /// An existing copy under the same key is never
    /// replaced. Returns true when the copy is held after
    /// the call, whether it was just written or already
    /// present byte-equal.
    @discardableResult
    static func restore(key: String, data: Data, defaults: UserDefaults = .standard) -> Bool {
        guard key.hasPrefix(keyPrefix), key != indexKey, !data.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        if let existing = defaults.data(forKey: key) {
            return existing == data
        }
        defaults.set(data, forKey: key)
        guard defaults.data(forKey: key) == data else { return false }
        if defaults === UserDefaults.standard {
            recordIndex(key, defaults: defaults)
        }
        return true
    }

    private static func storedIndex() -> [String] {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: indexKey),
           let keys = try? JSONDecoder().decode([String].self, from: data) {
            return keys
        }
        return []
    }

    /// Caller must hold `lock`.
    private static func recordIndex(_ key: String, defaults: UserDefaults) {
        var keys: [String] = []
        if let data = defaults.data(forKey: indexKey),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            keys = decoded
        }
        guard !keys.contains(key) else { return }
        keys.append(key)
        if let data = try? JSONEncoder().encode(keys) {
            defaults.set(data, forKey: indexKey)
        }
    }

    private static func sanitized(_ field: String) -> String {
        String(field.map { character in
            character.isLetter || character.isNumber || character == "." || character == "_"
                ? character : "_"
        })
    }

    private static func hashHex(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

enum JSONStore {
    static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        decode(type, from: data, field: String(describing: type))
    }

    /// Patch 265 (P0-2): a failed decode of non-empty bytes
    /// quarantines the original before returning nil, so the
    /// `?? []` read can never be followed by a write that
    /// destroys the only copy.
    static func decode<T: Decodable>(_ type: T.Type, from data: Data, field: String) -> T? {
        if let value = try? JSONDecoder().decode(type, from: data) {
            return value
        }
        if !data.isEmpty {
            BlobQuarantine.preserve(data, field: field)
        }
        return nil
    }

    /// Patch 265 (P0-2): gate for a computed setter about to
    /// overwrite `current` with `encoded`. The write may
    /// proceed only when the new bytes are non-empty (an
    /// encode failure must not blank a good blob) and the
    /// current bytes either decode cleanly as `type`, are
    /// empty (nothing to lose), or have a verified
    /// quarantine copy. False blocks the write entirely:
    /// the caller leaves the primary blob and its cache
    /// untouched.
    static func prepareOverwrite<T: Decodable>(
        _ type: T.Type, current: Data, encoded: Data, field: String
    ) -> Bool {
        guard !encoded.isEmpty else { return false }
        guard !current.isEmpty else { return true }
        if (try? JSONDecoder().decode(type, from: current)) != nil {
            return true
        }
        return BlobQuarantine.preserve(current, field: field)
    }
}

/// Patch 238: decoded-JSON cache for the hot model accessors
/// (`WorkoutSession.exercises`, `TrainingProgram.days` /
/// `accessoryRoutines`). Those computed getters JSON-decoded
/// the whole stored blob on EVERY access — the live workout
/// reads history sessions' `exercises` per card per render,
/// so a rest-timer tick or a keystroke re-decoded the same
/// sessions again and again.
///
/// Correctness rests on exact `Data` equality, never on
/// identity alone: an entry is keyed by (owner identity,
/// field name) and stores the exact bytes it was decoded
/// from; a hit requires the current stored bytes to equal
/// those bytes. Any write — through the computed setter
/// (which primes the cache with the value it just encoded),
/// a direct `exercisesData`/`daysData` assignment, or a
/// SwiftData refresh delivering different bytes — therefore
/// misses or re-primes, never serves stale. Address reuse
/// after an owner deallocates is likewise harmless: the
/// bytes must still match, and equal bytes decode to an
/// equal value. Returned arrays are value types, so a
/// caller mutating its copy cannot poison the cached one
/// (copy-on-write).
///
/// The cache lives OUTSIDE the @Model classes (no
/// `@Transient` stored properties, no schema surface at
/// all) and is bounded: past the cap it clears wholesale —
/// a clear only costs re-decodes, never correctness. A lock
/// guards the dictionary; decoding itself happens outside
/// the lock so a slow decode never blocks other accessors
/// (two racing decodes of the same bytes produce equal
/// values, last store wins).
private enum DecodedJSONCache {
    private struct Key: Hashable {
        let owner: ObjectIdentifier
        let field: String
    }

    private struct Entry {
        let data: Data
        let value: Any
    }

    private static let lock = NSLock()
    private static var entries: [Key: Entry] = [:]
    private static let capacity = 1024

    static func value<T>(owner: AnyObject, field: String, data: Data,
                         decode: () -> T) -> T {
        let key = Key(owner: ObjectIdentifier(owner), field: field)
        lock.lock()
        if let entry = entries[key], entry.data == data,
           let cached = entry.value as? T {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let decoded = decode()
        store(key: key, data: data, value: decoded)
        return decoded
    }

    /// Record a value the caller already holds (the setter
    /// path), so the next getter skips decoding entirely.
    static func prime<T>(owner: AnyObject, field: String, data: Data, value: T) {
        // An empty blob means encoding failed (`JSONStore`
        // falls back to `Data()`); priming then would serve
        // a value the stored bytes do not decode to. Leave
        // the entry absent so the getter decodes honestly.
        guard !data.isEmpty else { return }
        store(key: Key(owner: ObjectIdentifier(owner), field: field),
              data: data, value: value)
    }

    private static func store(key: Key, data: Data, value: Any) {
        lock.lock()
        // Patch 399: evict a quarter only when inserting a
        // NEW key at capacity. Clearing wholesale on every
        // store past ~500 sessions thrashed the cache into
        // re-decoding everything, repeatedly.
        if entries[key] == nil, entries.count >= capacity {
            for evicted in entries.keys.prefix(capacity / 4) {
                entries.removeValue(forKey: evicted)
            }
        }
        entries[key] = Entry(data: data, value: value)
        lock.unlock()
    }
}

// MARK: - Models

@Model
final class Profile {
    var firstName: String
    var sex: Sex?
    var ageYears: Int?
    var heightInches: Double?
    var weightLbs: Double?
    var goal: Goal
    var paceLbsPerWeek: Double
    var activityLevel: ActivityLevel
    var dexaEnabled: Bool
    var dexaDate: Date?
    var mesocycleEnabled: Bool
    var mesocycleHardWeeks: Int
    var mesocycleDeloadRepsPct: Double
    var mesocycleDeloadSetsPct: Double
    var mesocycleDeloadWeightPct: Double
    /// User-set base deload length in weeks (Patch 106, F14).
    /// Defaulted so existing on-device stores migrate without
    /// a custom migration plan; 1 preserves the previous
    /// fixed 1-week deload.
    var mesocycleDeloadWeeks: Int = 1
    /// Ramp-up (Patch 268): hard weeks scale reps from
    /// `mesocycleRampStartRepsPct` in week 1 to
    /// `mesocycleRampEndRepsPct` in the final hard week.
    /// Patch 702: the settled week-1 default is 70%
    /// (45 lb x 10 usual -> 7 in week 1), ramp still OFF
    /// by default, deload reps stay 60%. The property
    /// default only seeds new profiles / migrated stores;
    /// a stored value is never rewritten here — turning
    /// the ramp on for the first time adopts 70% only
    /// when the stored 60% is the untouched old default
    /// (see `mesocycleRampStartPctOnEnable`).
    var mesocycleRampEnabled: Bool = false
    var mesocycleRampStartRepsPct: Double = 0.70
    var mesocycleRampEndRepsPct: Double = 1.0
    /// Patch 702: true once the user explicitly picks a
    /// ramp week-1 % (Settings chip or an import that
    /// carries one as a chosen value), so a chosen 60%
    /// is never mistaken for the old untouched default
    /// and bumped to 70% on a later ramp turn-on. Nil =
    /// predates Patch 702 / never picked. Optional for
    /// lightweight migration.
    var mesocycleRampStartPctUserSet: Bool? = nil
    var mesocycleStartDate: Date?
    var unitsWeight: UnitPreference
    var unitsLength: UnitPreference
    var unitsDistance: UnitPreference
    var weekStart: WeekStart
    var checkInWeekday: Int
    var healthSyncEnabled: Bool
    var cycleTrackingEnabled: Bool
    var cycleDiscreetMode: Bool
    var hydrationGoalOz: Double
    var createdAt: Date
    /// User-picked macro targets (the "Pick my own" path in profile
    /// setup). All four set together or all nil: when set, the
    /// Nutrition tab uses these instead of the computed
    /// recommendation. Added as optionals so existing on-device
    /// stores migrate without a custom migration plan.
    var customCalorieCenter: Double?
    var customProteinTop: Double?
    var customCarbsTop: Double?
    var customFatTop: Double?
    /// Patch 644: provenance of the saved split above — who
    /// wrote it (`CustomTargetsSource` raw value) and which
    /// macro rule priced it (`customMacroEngineVersionCurrent`
    /// at write time). All optional so existing stores migrate;
    /// nil = predates stamping / unknown origin, which prompts
    /// for the explicit split refresh and never auto-rewrites.
    /// The dismissal key remembers "Keep saved split" for one
    /// exact (centre, split, engine version) state.
    var customTargetsSourceRaw: String? = nil
    var customMacroEngineVersion: Int? = nil
    var customTargetsRefreshDismissedKey: String? = nil
    /// Extra deload weeks added by applying fatigue check-ins
    /// ("extend deload"). Optional so existing on-device stores
    /// migrate without a custom migration plan; nil means 0.
    var mesocycleDeloadExtensionWeeks: Int?
    /// Patch 677: when the mesocycle was turned off, so
    /// turning it back on resumes the paused week (the
    /// anchor shifts by the whole schedule weeks spent
    /// off) instead of landing wherever the calendar
    /// reached. Nil while on, and nil on profiles that
    /// were already off before Patch 677 (those resume
    /// by the old calendar rule, flagged). Optional for
    /// lightweight migration.
    var mesocyclePausedAt: Date? = nil
    /// Patch 677: JSON percentage schedule (segments of
    /// `MesocyclePercentages` by effective day), so a
    /// percentage edit preserves the current week,
    /// applies from the next mesocycle week, and never
    /// reinterprets past sessions. Nil until the first
    /// scheduled edit; the percentage fields above stay
    /// as the fallback for earlier dates and older
    /// backups. Optional for lightweight migration.
    var mesocyclePercentageScheduleRaw: String? = nil
    /// Peloton sync (Patch 29). All optional / defaulted so
    /// existing on-device stores migrate without a custom
    /// migration plan. `pelotonEnabled` is the Settings toggle
    /// (off by default); the account email and last-sync date
    /// are set by the Peloton detail page on sign-in / sync.
    /// Tokens themselves are never stored here: they live in
    /// the Keychain via PelotonKeychain.
    var pelotonEnabled: Bool = false
    var pelotonAccountEmail: String? = nil
    var pelotonLastSyncAt: Date? = nil
    /// Daily step goal (Patch 101). Defaulted so existing
    /// on-device stores migrate without a custom migration
    /// plan; 9,000 matches the reference default. Edited on
    /// the Daily Step Goal page; read by the Progress tab's
    /// Steps row and the step trend.
    var dailyStepGoal: Int = 9000
    /// Patch 275 dead-end fixes, all defaulted for migration:
    /// wizard equipment tags / injury areas (comma-joined),
    /// when `ageYears` was recorded (age increments from it),
    /// and the preferred rest duration in seconds.
    var equipmentProfileTags: String = ""
    var injuryAreasRaw: String = ""
    var ageRecordedAt: Date? = nil
    var restSecondsPreference: Int = 90
    /// Patch 703: per-exercise rest (JSON canonical
    /// exerciseId -> seconds) and per-superset-pairing
    /// rest (JSON sorted ids joined "+" -> [between,
    /// after]). Optional for lightweight migration;
    /// nil = no saved overrides, global above is the
    /// untouched-exercise default.
    var exerciseRestSecondsRaw: String? = nil
    var supersetRestSecondsRaw: String? = nil
    /// Phase transition (Patch 462), all optional/defaulted so
    /// existing stores migrate. `goalChangedAt` stamps when the
    /// current goal was accepted, so the NEXT change knows how
    /// long this phase actually ran; nil on profiles predating
    /// the patch (callers fall back to app/weigh-in history).
    /// The transition fields describe an in-progress move into
    /// maintenance: which phase it came from, when it started,
    /// and the estimated maintenance centre the 100-Cal weekly
    /// steps move toward. All three nil = no transition.
    var goalChangedAt: Date? = nil
    var transitionOriginGoalRaw: String? = nil
    var transitionStartedAt: Date? = nil
    var transitionDestinationCentre: Double? = nil

    /// Age today: recorded age plus whole years since it was
    /// recorded (profile creation as the fallback anchor for
    /// profiles predating the anchor). Nil stays nil.
    var effectiveAgeYears: Int? {
        guard let ageYears else { return nil }
        let anchor = ageRecordedAt ?? createdAt
        let years = Calendar(identifier: .gregorian)
            .dateComponents([.year], from: anchor, to: Date()).year ?? 0
        return ageYears + max(0, years)
    }

    init(firstName: String = "", sex: Sex? = nil, ageYears: Int? = nil,
         heightInches: Double? = nil, weightLbs: Double? = nil,
         goal: Goal = .maintain, paceLbsPerWeek: Double = 0.5,
         activityLevel: ActivityLevel = .moderate,
         dexaEnabled: Bool = false, dexaDate: Date? = nil,
         mesocycleEnabled: Bool = false, mesocycleHardWeeks: Int = 5,
         mesocycleDeloadRepsPct: Double = 0.60,
         mesocycleDeloadSetsPct: Double = 0.67,
         mesocycleDeloadWeightPct: Double = 1.0,
         mesocycleDeloadWeeks: Int = 1,
         mesocycleRampEnabled: Bool = false,
         mesocycleRampStartRepsPct: Double = 0.70,
         mesocycleRampEndRepsPct: Double = 1.0,
         mesocycleStartDate: Date? = nil,
         unitsWeight: UnitPreference = .pounds,
         unitsLength: UnitPreference = .inches,
         unitsDistance: UnitPreference = .miles,
         weekStart: WeekStart = .monday, checkInWeekday: Int = 1,
         healthSyncEnabled: Bool = false, cycleTrackingEnabled: Bool = false,
         cycleDiscreetMode: Bool = false, hydrationGoalOz: Double = 128,
         createdAt: Date = Date(), customCalorieCenter: Double? = nil,
         customProteinTop: Double? = nil, customCarbsTop: Double? = nil,
         customFatTop: Double? = nil, customTargetsSourceRaw: String? = nil,
         customMacroEngineVersion: Int? = nil,
         customTargetsRefreshDismissedKey: String? = nil,
         mesocycleDeloadExtensionWeeks: Int? = nil,
         mesocyclePausedAt: Date? = nil,
         mesocyclePercentageScheduleRaw: String? = nil,
         pelotonEnabled: Bool = false, pelotonAccountEmail: String? = nil,
         pelotonLastSyncAt: Date? = nil, dailyStepGoal: Int = 9000,
         equipmentProfileTags: String = "", injuryAreasRaw: String = "",
         ageRecordedAt: Date? = nil, restSecondsPreference: Int = 90,
         goalChangedAt: Date? = nil, transitionOriginGoalRaw: String? = nil,
         transitionStartedAt: Date? = nil,
         transitionDestinationCentre: Double? = nil,
         mesocycleRampStartPctUserSet: Bool? = nil,
         exerciseRestSecondsRaw: String? = nil,
         supersetRestSecondsRaw: String? = nil) {
        self.firstName = firstName
        self.sex = sex
        self.ageYears = ageYears
        self.heightInches = heightInches
        self.weightLbs = weightLbs
        self.goal = goal
        self.paceLbsPerWeek = paceLbsPerWeek
        self.activityLevel = activityLevel
        self.dexaEnabled = dexaEnabled
        self.dexaDate = dexaDate
        self.mesocycleEnabled = mesocycleEnabled
        self.mesocycleHardWeeks = mesocycleHardWeeks
        self.mesocycleDeloadRepsPct = mesocycleDeloadRepsPct
        self.mesocycleDeloadSetsPct = mesocycleDeloadSetsPct
        self.mesocycleDeloadWeightPct = mesocycleDeloadWeightPct
        self.mesocycleDeloadWeeks = mesocycleDeloadWeeks
        self.mesocycleRampEnabled = mesocycleRampEnabled
        self.mesocycleRampStartRepsPct = mesocycleRampStartRepsPct
        self.mesocycleRampEndRepsPct = mesocycleRampEndRepsPct
        self.mesocycleStartDate = mesocycleStartDate
        self.unitsWeight = unitsWeight
        self.unitsLength = unitsLength
        self.unitsDistance = unitsDistance
        self.weekStart = weekStart
        self.checkInWeekday = checkInWeekday
        self.healthSyncEnabled = healthSyncEnabled
        self.cycleTrackingEnabled = cycleTrackingEnabled
        self.cycleDiscreetMode = cycleDiscreetMode
        self.hydrationGoalOz = hydrationGoalOz
        self.createdAt = createdAt
        self.customCalorieCenter = customCalorieCenter
        self.customProteinTop = customProteinTop
        self.customCarbsTop = customCarbsTop
        self.customFatTop = customFatTop
        self.customTargetsSourceRaw = customTargetsSourceRaw
        self.customMacroEngineVersion = customMacroEngineVersion
        self.customTargetsRefreshDismissedKey = customTargetsRefreshDismissedKey
        self.mesocycleDeloadExtensionWeeks = mesocycleDeloadExtensionWeeks
        self.mesocyclePausedAt = mesocyclePausedAt
        self.mesocyclePercentageScheduleRaw = mesocyclePercentageScheduleRaw
        self.pelotonEnabled = pelotonEnabled
        self.pelotonAccountEmail = pelotonAccountEmail
        self.pelotonLastSyncAt = pelotonLastSyncAt
        self.dailyStepGoal = dailyStepGoal
        self.equipmentProfileTags = equipmentProfileTags
        self.injuryAreasRaw = injuryAreasRaw
        self.ageRecordedAt = ageRecordedAt
        self.restSecondsPreference = restSecondsPreference
        self.goalChangedAt = goalChangedAt
        self.transitionOriginGoalRaw = transitionOriginGoalRaw
        self.transitionStartedAt = transitionStartedAt
        self.transitionDestinationCentre = transitionDestinationCentre
        self.mesocycleRampStartPctUserSet = mesocycleRampStartPctUserSet
        self.exerciseRestSecondsRaw = exerciseRestSecondsRaw
        self.supersetRestSecondsRaw = supersetRestSecondsRaw
    }
}

/// Patch 677: mesocycle percentage schedule + pause
/// state on the profile. Every percentage read goes
/// through `mesocyclePercentages(on:)` with the date
/// the percentage governs (workout date, session date,
/// today), so an edit scheduled for next week never
/// moves this week's target or reinterprets a past
/// session. The stored fields remain the fallback.
extension Profile {
    /// Patch 703 rest-preference maps. Corrupt raw
    /// decodes nil (distinct from empty) and is
    /// quarantined before any overwrite.
    var exerciseRestSeconds: [String: Int] {
        Self.decodeRestMap(exerciseRestSecondsRaw) ?? [:]
    }
    var supersetRestSeconds: [String: [Int]] {
        Self.decodeSupersetRestMap(supersetRestSecondsRaw) ?? [:]
    }
    static func decodeRestMap(_ raw: String?) -> [String: Int]? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [:] }
        guard let map = try? JSONDecoder().decode([String: Int].self, from: Data(raw.utf8)),
              map.values.allSatisfy({ (0...3600).contains($0) }) else { return nil }
        return map
    }
    static func decodeSupersetRestMap(_ raw: String?) -> [String: [Int]]? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [:] }
        guard let map = try? JSONDecoder().decode([String: [Int]].self, from: Data(raw.utf8)),
              map.values.allSatisfy({ $0.count == 2 && $0.allSatisfy { (0...3600).contains($0) } }) else { return nil }
        return map
    }
    private static func encodeRestMap<T: Encodable>(_ map: [String: T]) -> String? {
        guard !map.isEmpty else { return nil }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(map)).map { String(decoding: $0, as: UTF8.self) }
    }
    @discardableResult
    func saveExerciseRestSeconds(_ seconds: Int, forExerciseId id: String) -> Bool {
        if let raw = exerciseRestSecondsRaw,
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           Self.decodeRestMap(raw) == nil {
            guard BlobQuarantine.preserve(Data(raw.utf8), field: "Profile.exerciseRestSeconds") else { return false }
        }
        var map = exerciseRestSeconds
        map[ExerciseLibrary.canonicalExerciseId(id)] = min(3600, max(0, seconds))
        exerciseRestSecondsRaw = Self.encodeRestMap(map)
        return true
    }
    @discardableResult
    func saveSupersetRestSeconds(between: Int, after: Int, forPairKey key: String) -> Bool {
        if let raw = supersetRestSecondsRaw,
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           Self.decodeSupersetRestMap(raw) == nil {
            guard BlobQuarantine.preserve(Data(raw.utf8), field: "Profile.supersetRestSeconds") else { return false }
        }
        var map = supersetRestSeconds
        map[key] = [min(3600, max(0, between)), min(3600, max(0, after))]
        supersetRestSecondsRaw = Self.encodeRestMap(map)
        return true
    }

    var mesocycleFallbackPercentages: MesocyclePercentages {
        MesocyclePercentages(
            rampEnabled: mesocycleRampEnabled,
            rampStartRepsPct: mesocycleRampStartRepsPct,
            rampEndRepsPct: mesocycleRampEndRepsPct,
            deloadRepsPct: mesocycleDeloadRepsPct,
            deloadSetsPct: mesocycleDeloadSetsPct,
            deloadWeightPct: mesocycleDeloadWeightPct)
    }

    /// Decoded schedule; a corrupt raw reads as no
    /// schedule (fallback percentages) and is only
    /// overwritten through the quarantine path below.
    var mesocyclePercentageSchedule: [MesocyclePercentageSegment] {
        Platon.mesocyclePercentageSchedule(from: mesocyclePercentageScheduleRaw) ?? []
    }

    /// Patch 723: this profile's mesocycle week label for
    /// a workout date; nil while the mesocycle is off.
    /// Paused: the phase froze at the pause day, so a
    /// later date labels as the pause day's week.
    func mesocycleWeekLabel(
        on date: Date, allowPreviousCycle: Bool = false
    ) -> String? {
        guard mesocycleEnabled else { return nil }
        let effective = mesocyclePausedAt.map { min(date, $0) } ?? date
        return Platon.mesocycleWeekLabel(
            on: effective, startDate: mesocycleStartDate,
            hardWeeks: mesocycleHardWeeks,
            deloadWeeks: mesocycleDeloadWeeks,
            extraDeloadWeeks: max(0, mesocycleDeloadExtensionWeeks ?? 0),
            rampEnabled: mesocycleRampEnabled, weekStart: weekStart,
            allowPreviousCycle: allowPreviousCycle)
    }

    func mesocyclePercentages(on date: Date) -> MesocyclePercentages {
        mesocycleEffectivePercentages(
            schedule: mesocyclePercentageSchedule,
            fallback: mesocycleFallbackPercentages, on: date)
    }

    /// The percentages the Settings controls edit: the
    /// pending segment when one is scheduled, else the
    /// percentages in force today (at the pause day
    /// while paused).
    var mesocycleEditingPercentages: MesocyclePercentages {
        let reference = mesocyclePausedAt ?? Date()
        if let pending = Platon.mesocyclePendingPercentageSegment(
            schedule: mesocyclePercentageSchedule, after: reference) {
            return pending.percentages
        }
        return mesocyclePercentages(on: reference)
    }

    var mesocyclePendingPercentageSegment: MesocyclePercentageSegment? {
        Platon.mesocyclePendingPercentageSegment(
            schedule: mesocyclePercentageSchedule,
            after: mesocyclePausedAt ?? Date())
    }

    /// Records a percentage edit at its effective date
    /// (current week preserved while a cycle runs or
    /// is paused; today otherwise). An edit effective
    /// today also writes the stored fields, so older
    /// backups/readers see the same values. A corrupt
    /// stored schedule is quarantined before overwrite;
    /// if it cannot be preserved nothing is written.
    func applyMesocyclePercentageEdit(
        _ edited: MesocyclePercentages, today: Date = Date()
    ) {
        if let raw = mesocyclePercentageScheduleRaw,
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           Platon.mesocyclePercentageSchedule(from: raw) == nil {
            guard BlobQuarantine.preserve(
                Data(raw.utf8), field: "Profile.mesocyclePercentageSchedule")
            else { return }
        }
        let effectiveDate = mesocyclePercentageEffectiveDate(
            enabled: mesocycleEnabled, startDate: mesocycleStartDate,
            pausedAt: mesocyclePausedAt, today: today,
            hardWeeks: mesocycleHardWeeks,
            deloadWeeks: mesocycleDeloadWeeks,
            extraDeloadWeeks: max(0, mesocycleDeloadExtensionWeeks ?? 0),
            weekStart: weekStart)
        let schedule = mesocycleScheduleApplyingEdit(
            schedule: mesocyclePercentageSchedule,
            fallback: mesocycleFallbackPercentages,
            edited: edited, effectiveDate: effectiveDate)
        mesocyclePercentageScheduleRaw =
            encodedMesocyclePercentageSchedule(schedule)
        if mesocycleCheckInDayKey(for: effectiveDate)
            <= mesocycleCheckInDayKey(for: today) {
            mesocycleRampEnabled = edited.rampEnabled
            mesocycleRampStartRepsPct = edited.rampStartRepsPct
            mesocycleRampEndRepsPct = edited.rampEndRepsPct
            mesocycleDeloadRepsPct = edited.deloadRepsPct
            mesocycleDeloadSetsPct = edited.deloadSetsPct
            mesocycleDeloadWeightPct = edited.deloadWeightPct
        }
    }

    /// Moves pending percentage segments with the cycle
    /// (pause resume, week-start change).
    func shiftMesocyclePercentageSchedule(
        after reference: Date, byDays days: Int
    ) {
        guard days != 0, mesocyclePercentageScheduleRaw != nil else { return }
        mesocyclePercentageScheduleRaw = encodedMesocyclePercentageSchedule(
            mesocycleScheduleShiftingFutureSegments(
                schedule: mesocyclePercentageSchedule,
                after: reference, byDays: days))
    }

    /// Drops pending percentage segments (start reset /
    /// clear): they were scheduled against the old cycle.
    func clearFutureMesocyclePercentageSegments(after reference: Date = Date()) {
        guard mesocyclePercentageScheduleRaw != nil else { return }
        mesocyclePercentageScheduleRaw = encodedMesocyclePercentageSchedule(
            mesocycleScheduleClearingFutureSegments(
                schedule: mesocyclePercentageSchedule, after: reference))
    }
}

@Model
final class WeighIn {
    var date: Date
    var weightLbs: Double
    var periodStarted: Bool

    init(date: Date = Date(), weightLbs: Double, periodStarted: Bool = false) {
        self.date = date
        self.weightLbs = weightLbs
        self.periodStarted = periodStarted
    }
}

/// One day's manually logged step count (Patch 101). `date`
/// is always the day's start: the init normalises, and
/// lookups match on `isSameDay`, so one day holds at most
/// one entry — saving again upserts. HealthKit imports
/// nothing in this build; these rows are the only step data.
@Model
final class StepEntry {
    var date: Date
    var steps: Int

    init(date: Date = Date(), steps: Int = 0) {
        self.date = Calendar.current.startOfDay(for: date)
        self.steps = steps
    }
}

@Model
final class FoodEntry {
    var date: Date
    var meal: Meal
    var foodName: String
    var brand: String?
    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var fiber: Double?
    var sugar: Double?
    var sodium: Double?
    /// Micronutrients in the logged portion (Patch 99). Same
    /// canonical units as FoodItem (vitamin D/B12 in mcg).
    /// Nil means "not listed", never zero.
    var cholesterol: Double?
    var vitaminC: Double?
    var vitaminD: Double?
    var vitaminB12: Double?
    var calcium: Double?
    var iron: Double?
    var magnesium: Double?
    var potassium: Double?
    var zinc: Double?
    var servingAmount: Double
    var servingUnit: String
    var servingWeightGrams: Double?
    var isCustom: Bool
    /// The favorites key this entry was logged under (barcode, else
    /// "source:name"). Stored at save time so editing the entry
    /// later keeps the same favorite link: the edit sheet rebuilds
    /// the food without its barcode/source, which used to silently
    /// change the key and orphan the favorite. Nil on older entries:
    /// those fall back to the rebuilt key, as before.
    var foodKey: String?
    /// Patch 267: manual order within the meal (long-press
    /// drag reorder / move between meals). 0 = never ordered:
    /// those entries sort after ordered ones, by date, so new
    /// logs append at the end and pre-267 data keeps its
    /// date order untouched. A reorder renumbers the whole
    /// target meal 1...n. Default value = lightweight
    /// SwiftData migration, no schema plan needed.
    var sortOrder: Double = 0

    init(date: Date = Date(), meal: Meal, foodName: String, brand: String? = nil,
         calories: Double, protein: Double, carbs: Double, fat: Double,
         fiber: Double? = nil, sugar: Double? = nil, sodium: Double? = nil,
         servingAmount: Double, servingUnit: String,
         servingWeightGrams: Double? = nil, isCustom: Bool = false,
         foodKey: String? = nil,
         cholesterol: Double? = nil, vitaminC: Double? = nil,
         vitaminD: Double? = nil, vitaminB12: Double? = nil,
         calcium: Double? = nil, iron: Double? = nil,
         magnesium: Double? = nil, potassium: Double? = nil,
         zinc: Double? = nil) {
        self.date = date
        self.meal = meal
        self.foodName = foodName
        self.brand = brand
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
        self.sodium = sodium
        self.servingAmount = servingAmount
        self.servingUnit = servingUnit
        self.servingWeightGrams = servingWeightGrams
        self.isCustom = isCustom
        self.foodKey = foodKey
        self.cholesterol = cholesterol
        self.vitaminC = vitaminC
        self.vitaminD = vitaminD
        self.vitaminB12 = vitaminB12
        self.calcium = calcium
        self.iron = iron
        self.magnesium = magnesium
        self.potassium = potassium
        self.zinc = zinc
    }
}

@Model
final class FavoriteFood {
    var foodKey: String

    init(foodKey: String) {
        self.foodKey = foodKey
    }
}

@Model
final class CustomFood {
    var name: String
    var brand: String?
    var servingAmount: Double
    var servingUnit: String
    var servingWeightGrams: Double?
    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var fiber: Double?
    var sugar: Double?
    var sodium: Double?
    var cholesterol: Double?
    var vitaminC: Double?
    var vitaminD: Double?
    var vitaminB12: Double?
    var calcium: Double?
    var iron: Double?
    var magnesium: Double?
    var potassium: Double?
    var zinc: Double?
    var barcode: String?
    /// Patch 387: true only when the user explicitly changed
    /// nutrition/serving values in Platón. Patch 387.1: this
    /// is sufficient, not necessary, for a saved copy to win
    /// on scan — a pre-flag correction whose values differ
    /// from the catalogue also wins, because the catalogue
    /// row itself can be wrong (Snack Pack 0 vs box 5 Cal).
    var nutritionEdited: Bool = false

    init(name: String, brand: String? = nil, servingAmount: Double,
         servingUnit: String, servingWeightGrams: Double? = nil,
         calories: Double, protein: Double, carbs: Double, fat: Double,
         fiber: Double? = nil, sugar: Double? = nil, sodium: Double? = nil,
         barcode: String? = nil,
         cholesterol: Double? = nil, vitaminC: Double? = nil,
         vitaminD: Double? = nil, vitaminB12: Double? = nil,
         calcium: Double? = nil, iron: Double? = nil,
         magnesium: Double? = nil, potassium: Double? = nil,
         zinc: Double? = nil, nutritionEdited: Bool = false) {
        self.name = name
        self.brand = brand
        self.servingAmount = servingAmount
        self.servingUnit = servingUnit
        self.servingWeightGrams = servingWeightGrams
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
        self.sodium = sodium
        self.barcode = barcode
        self.cholesterol = cholesterol
        self.vitaminC = vitaminC
        self.vitaminD = vitaminD
        self.vitaminB12 = vitaminB12
        self.calcium = calcium
        self.iron = iron
        self.magnesium = magnesium
        self.potassium = potassium
        self.zinc = zinc
        self.nutritionEdited = nutritionEdited
    }
}

@Model
final class SavedMeal {
    var name: String
    var createdAt: Date
    var snapshotData: Data

    // Patch 261: decoded through DecodedJSONCache (was a fresh
    // JSON decode on every access — saved-meal rows read this
    // several times per render).
    var snapshotEntries: [SavedMealItem] {
        get {
            DecodedJSONCache.value(owner: self, field: "snapshotEntries", data: snapshotData) {
                JSONStore.decode([SavedMealItem].self, from: snapshotData, field: "SavedMeal.snapshotEntries") ?? []
            }
        }
        set {
            // Patch 265 (P0-2): never overwrite an
            // undecodable blob without a verified
            // quarantine copy (see BlobQuarantine).
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([SavedMealItem].self, current: snapshotData,
                                             encoded: encoded, field: "SavedMeal.snapshotEntries")
            else { return }
            snapshotData = encoded
            DecodedJSONCache.prime(owner: self, field: "snapshotEntries",
                                   data: snapshotData, value: newValue)
        }
    }

    init(name: String, snapshotEntries: [SavedMealItem] = [], createdAt: Date = Date()) {
        self.name = name
        self.createdAt = createdAt
        self.snapshotData = JSONStore.encode(snapshotEntries)
        DecodedJSONCache.prime(owner: self, field: "snapshotEntries",
                               data: snapshotData, value: snapshotEntries)
    }
}

@Model
final class Recipe {
    var name: String
    var servings: Int
    var totalWeightGrams: Double?
    var ingredientData: Data
    var instructionData: Data

    // Patch 261: DecodedJSONCache, like SavedMeal above.
    var ingredientItems: [SavedMealItem] {
        get {
            DecodedJSONCache.value(owner: self, field: "ingredientItems", data: ingredientData) {
                JSONStore.decode([SavedMealItem].self, from: ingredientData, field: "Recipe.ingredientItems") ?? []
            }
        }
        set {
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([SavedMealItem].self, current: ingredientData,
                                             encoded: encoded, field: "Recipe.ingredientItems")
            else { return }
            ingredientData = encoded
            DecodedJSONCache.prime(owner: self, field: "ingredientItems",
                                   data: ingredientData, value: newValue)
        }
    }

    var instructionSteps: [String] {
        get {
            DecodedJSONCache.value(owner: self, field: "instructionSteps", data: instructionData) {
                JSONStore.decode([String].self, from: instructionData, field: "Recipe.instructionSteps") ?? []
            }
        }
        set {
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([String].self, current: instructionData,
                                             encoded: encoded, field: "Recipe.instructionSteps")
            else { return }
            instructionData = encoded
            DecodedJSONCache.prime(owner: self, field: "instructionSteps",
                                   data: instructionData, value: newValue)
        }
    }

    init(name: String, servings: Int = 1, totalWeightGrams: Double? = nil,
         ingredientItems: [SavedMealItem] = [], instructionSteps: [String] = []) {
        self.name = name
        self.servings = servings
        self.totalWeightGrams = totalWeightGrams
        self.ingredientData = JSONStore.encode(ingredientItems)
        self.instructionData = JSONStore.encode(instructionSteps)
        DecodedJSONCache.prime(owner: self, field: "ingredientItems",
                               data: ingredientData, value: ingredientItems)
        DecodedJSONCache.prime(owner: self, field: "instructionSteps",
                               data: instructionData, value: instructionSteps)
    }
}

@Model
final class WorkoutSession {
    var date: Date
    var workoutName: String
    var isOutsideWorkout: Bool
    var durationMinutes: Int?
    var exercisesData: Data

    var exercises: [LoggedExercise] {
        get {
            DecodedJSONCache.value(owner: self, field: "exercises", data: exercisesData) {
                JSONStore.decode([LoggedExercise].self, from: exercisesData, field: "WorkoutSession.exercises") ?? []
            }
        }
        set {
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([LoggedExercise].self, current: exercisesData,
                                             encoded: encoded, field: "WorkoutSession.exercises")
            else { return }
            exercisesData = encoded
            DecodedJSONCache.prime(owner: self, field: "exercises",
                                   data: exercisesData, value: newValue)
        }
    }

    /// Patch 204: exerciseIds the user deliberately removed while
    /// reviewing this completed session. The Review seed
    /// (`reviewSeedExercises`) re-appends template exercises no
    /// recorded row claims — without this tombstone list, a
    /// removal made in Review resurrects on every re-entry,
    /// because the template (which must keep the exercise for
    /// future weeks) re-supplies the row. Optional with a nil
    /// default, like ActivityLog's Peloton fields: existing
    /// on-device stores migrate without a custom plan, and nil
    /// reads as "nothing removed". Only Review-mode removals
    /// write here; fresh workouts never touch it.
    var removedExerciseIdsData: Data? = nil
    /// Patch 279 (QA W1): accessory routine session.
    /// Optional/nil-default for migration; nil = main.
    var isAccessoryWorkout: Bool? = nil
    /// Patch 522: stable identity for THIS session, so two
    /// workouts with the same name on the same day (two
    /// "Push" sessions, Michael's Dec 25 call) are two
    /// records, never one overwriting the other. Before
    /// this, identity was day + name only: a fresh Finish
    /// reused the same-day same-name record, a Review
    /// snapshot matched either session, and a restore
    /// matched by position. Optional/nil-default for
    /// migration, like `isAccessoryWorkout`: existing
    /// on-device stores migrate without a custom plan and
    /// existing sessions read nil until one is assigned
    /// (new sessions get one in `init`; a legacy session
    /// gets one when it is opened in Review or matched on
    /// import — see `ensureSessionUUID`). Nil never means
    /// "same session as another nil": every comparison
    /// treats nil as unknown and falls back to the old
    /// day + name rule only where that is unambiguous.
    var sessionUUID: UUID? = nil
    /// Patch 723: mesocycle week label stamped at Finish
    /// ("Ramp Week 1" / "Peak Week" / "Deload"), so
    /// history keeps the week the workout was actually
    /// trained in even if the anchor later moves.
    /// Optional/nil-default for migration; nil = unstamped
    /// (pre-723 or no mesocycle), history then derives a
    /// bounded label or shows none.
    var mesocycleWeekLabel: String? = nil

    /// Patch 522: assign this session its stable identity
    /// if it does not have one yet (a pre-522 record), and
    /// return it. Never changes an existing identity.
    /// Callers that need the assignment durable save the
    /// context themselves.
    @discardableResult
    func ensureSessionUUID() -> UUID {
        if let sessionUUID { return sessionUUID }
        let assigned = UUID()
        sessionUUID = assigned
        return assigned
    }

    var removedExerciseIds: [String] {
        get {
            guard let data = removedExerciseIdsData else { return [] }
            return DecodedJSONCache.value(owner: self, field: "removedExerciseIds", data: data) {
                JSONStore.decode([String].self, from: data, field: "WorkoutSession.removedExerciseIds") ?? []
            }
        }
        set {
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([String].self, current: removedExerciseIdsData ?? Data(),
                                             encoded: encoded, field: "WorkoutSession.removedExerciseIds")
            else { return }
            removedExerciseIdsData = encoded
            if let data = removedExerciseIdsData {
                DecodedJSONCache.prime(owner: self, field: "removedExerciseIds",
                                       data: data, value: newValue)
            }
        }
    }

    init(date: Date = Date(), workoutName: String, isOutsideWorkout: Bool = false,
         durationMinutes: Int? = nil, exercises: [LoggedExercise] = [],
         removedExerciseIds: [String] = [], isAccessoryWorkout: Bool? = nil,
         sessionUUID: UUID? = nil, mesocycleWeekLabel: String? = nil) {
        self.date = date
        self.workoutName = workoutName
        self.isOutsideWorkout = isOutsideWorkout
        self.isAccessoryWorkout = isAccessoryWorkout
        // Patch 522: every NEW session is born with its
        // stable identity. Import passes the backup's
        // `session_id` so a restore keeps the identity it
        // exported; nil (a fresh finish, an old backup)
        // mints a new one. Existing stored sessions are
        // untouched by this — they keep reading nil until
        // `ensureSessionUUID` assigns one.
        self.sessionUUID = sessionUUID ?? UUID()
        self.mesocycleWeekLabel = mesocycleWeekLabel
        self.durationMinutes = durationMinutes
        self.exercisesData = JSONStore.encode(exercises)
        // Patch 206 (F213): CSV import restores Patch 204
        // tombstones through here. Empty stays nil (nil reads
        // as "nothing removed"), so fresh sessions are stored
        // exactly as before this parameter existed.
        self.removedExerciseIdsData = removedExerciseIds.isEmpty
            ? nil : JSONStore.encode(removedExerciseIds)
        // Patch 238: the value is already in hand — prime so
        // the first `exercises` read skips the decode.
        DecodedJSONCache.prime(owner: self, field: "exercises",
                               data: exercisesData, value: exercises)
    }

    /// Working volume, matching Logic's workingVolume: working and
    /// drop sets only, and only sets actually completed
    /// (`isComplete`). Warmup and deload sets are excluded, and an
    /// unticked set counts for nothing even if it has weight/reps.
    var workingVolume: Double {
        let allSets: [LoggedSet] = exercises.flatMap { $0.sets }
        let counting = allSets.filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
        return counting.reduce(0) { $0 + $1.weight * Double($1.reps) }
    }
}

@Model
final class ActivityLog {
    var date: Date
    var kind: ActivityKind
    var customText: String?
    var durationMinutes: Double?
    var calories: Double?
    var distance: Double?
    var distanceUnit: String
    var avgWatts: Double?
    var avgSpeed: Double?
    var incline: Double?
    var avgHR: Double?
    var note: String?
    /// Peloton provenance (Patch 29). All optional with nil
    /// defaults so existing on-device stores migrate without a
    /// custom migration plan. `source` is e.g. "Peloton" for
    /// imported rides; `pelotonWorkoutId` is the Peloton workout
    /// id used to skip rides already imported. The remaining
    /// fields carry the Peloton summary extremes the manual
    /// log does not capture. `resistance` mirrors
    /// `avgResistance`: the Peloton detail page passes a single
    /// `resistance:` value, and the init below keeps the two in
    /// sync when only one is supplied.
    var source: String? = nil
    var pelotonWorkoutId: String? = nil
    var maxWatts: Double? = nil
    /// Average cadence, as Peloton reports it. Added by the
    /// Patch 29 coordinator reconciliation: PelotonImportedRide
    /// carries avgCadence, and ActivityLog previously had only
    /// maxCadence, so the average would have been dropped on
    /// import. Nil means not reported.
    var avgCadence: Double? = nil
    var maxCadence: Double? = nil
    var maxHR: Double? = nil
    var avgResistance: Double? = nil
    var resistance: Double? = nil
    var maxResistance: Double? = nil
    var totalWorkKJ: Double? = nil

    init(date: Date = Date(), kind: ActivityKind, customText: String? = nil,
         durationMinutes: Double? = nil, calories: Double? = nil,
         distance: Double? = nil, distanceUnit: String = "mi",
         avgWatts: Double? = nil, avgSpeed: Double? = nil,
         incline: Double? = nil, avgHR: Double? = nil, note: String? = nil,
         source: String? = nil, pelotonWorkoutId: String? = nil,
         maxWatts: Double? = nil, avgCadence: Double? = nil, maxCadence: Double? = nil,
         maxHR: Double? = nil, avgResistance: Double? = nil,
         resistance: Double? = nil, maxResistance: Double? = nil,
         totalWorkKJ: Double? = nil) {
        self.date = date
        self.kind = kind
        self.customText = customText
        self.durationMinutes = durationMinutes
        self.calories = calories
        self.distance = distance
        self.distanceUnit = distanceUnit
        self.avgWatts = avgWatts
        self.avgSpeed = avgSpeed
        self.incline = incline
        self.avgHR = avgHR
        self.note = note
        self.source = source
        self.pelotonWorkoutId = pelotonWorkoutId
        self.maxWatts = maxWatts
        self.avgCadence = avgCadence
        self.maxCadence = maxCadence
        self.maxHR = maxHR
        // Keep the two resistance spellings in sync: whichever
        // one the caller supplied fills both.
        self.avgResistance = avgResistance ?? resistance
        self.resistance = resistance ?? avgResistance
        self.maxResistance = maxResistance
        self.totalWorkKJ = totalWorkKJ
    }

    var displayLabel: String {
        // Peloton imports (SH-3): a bike or other-cardio log
        // from Peloton shows its class title/instructor plus
        // its stored metrics, so two rides are
        // distinguishable on the Workout tab. The "Peloton
        // ride" fallback lives here, at display time only:
        // a blank title is stored as nil, never as an
        // invented label (SN-2c).
        if source == "Peloton", (kind == .bike || kind == .otherCardio) {
            let trimmed = customText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let base = trimmed.isEmpty ? "Peloton ride" : trimmed
            if let metrics = pelotonMetricsSummary, !metrics.isEmpty {
                return "\(base) (\(metrics))"
            }
            return base
        }
        if kind == .otherCardio, let customText, !customText.isEmpty {
            return customText
        }
        return kind.label
    }

    /// The stored Peloton metrics as one compact summary, or
    /// nil when this is not a Peloton log or no Peloton
    /// metric was reported. Averages are preferred; a maximum
    /// stands in only when its average was not reported.
    /// Speed, distance, duration, and calories are not
    /// repeated here — the label carries watts, cadence,
    /// resistance, heart rate, and total work only (Patch
    /// 155, G4: resistance was the one stored Peloton metric
    /// family with no on-screen surface). Resistance is
    /// unitless, so it carries no unit label.
    var pelotonMetricsSummary: String? {
        guard source == "Peloton" else { return nil }
        var parts: [String] = []
        if let watts = avgWatts ?? maxWatts {
            parts.append("\(Self.formatMetricValue(watts)) W \(avgWatts != nil ? "avg" : "max")")
        }
        if let cadence = avgCadence ?? maxCadence {
            parts.append("\(Self.formatMetricValue(cadence)) rpm \(avgCadence != nil ? "avg" : "max")")
        }
        if let resistance = avgResistance ?? maxResistance {
            parts.append("\(Self.formatMetricValue(resistance)) resistance \(avgResistance != nil ? "avg" : "max")")
        }
        if let heartRate = avgHR ?? maxHR {
            parts.append("\(Self.formatMetricValue(heartRate)) bpm \(avgHR != nil ? "avg" : "max")")
        }
        if let totalWork = totalWorkKJ {
            parts.append("\(Self.formatMetricValue(totalWork)) kJ")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private static func formatMetricValue(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            // Patch 264: `Int(value)` traps on a huge stored
            // metric (import/sync garbage); `cappedInt` clamps.
            return String(cappedInt(value))
        }
        return String(format: "%.1f", value)
    }
}

@Model
final class HydrationEntry {
    var date: Date
    var drinkName: String
    var amountOz: Double
    var isCustomDrink: Bool
    /// Patch 545: manual order within the day (long-press
    /// drag reorder), same rule as FoodEntry.sortOrder
    /// (Patch 267). 0 = never ordered: sorts after ordered
    /// entries by date, so new logs append and pre-545
    /// data keeps log-time order. A reorder renumbers the
    /// whole day 1...n. The log `date` itself never
    /// changes — times travel with the drink (Michael,
    /// Dec 26, 2026). Default = lightweight migration.
    var sortOrder: Double = 0

    init(date: Date = Date(), drinkName: String, amountOz: Double, isCustomDrink: Bool = false) {
        self.date = date
        self.drinkName = drinkName
        self.amountOz = amountOz
        self.isCustomDrink = isCustomDrink
    }
}

@Model
final class CustomDrink {
    var name: String
    var defaultAmountOz: Double
    /// Optional brand (Patch 91.1): shown in place of "Custom"
    /// wherever the drink's kind renders. Additive optional
    /// property, so existing rows read nil with no migration
    /// code (SwiftData lightweight migration; see the fix log
    /// for the standing in-memory-fallback risk).
    var brand: String?

    init(name: String, defaultAmountOz: Double, brand: String? = nil) {
        self.name = name
        self.defaultAmountOz = defaultAmountOz
        self.brand = brand
    }
}

@Model
final class CycleState {
    var periodStartsData: Data
    var averageCycleLengthDays: Int?

    // Patch 261: DecodedJSONCache (Dashboard/Progress read
    // this on every render pass).
    var periodStarts: [Date] {
        get {
            DecodedJSONCache.value(owner: self, field: "periodStarts", data: periodStartsData) {
                JSONStore.decode([Date].self, from: periodStartsData, field: "CycleState.periodStarts") ?? []
            }
        }
        set {
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([Date].self, current: periodStartsData,
                                             encoded: encoded, field: "CycleState.periodStarts")
            else { return }
            periodStartsData = encoded
            DecodedJSONCache.prime(owner: self, field: "periodStarts",
                                   data: periodStartsData, value: newValue)
            if newValue.count >= 2 {
                let sorted = newValue.sorted()
                // Day math via Calendar.dateComponents, not raw
                // /86400 interval division: a DST day is not 86400
                // seconds, and the rounded average would drift.
                let calendar = Calendar(identifier: .gregorian)
                var gaps: [Int] = []
                for index in 1..<sorted.count {
                    let from = calendar.startOfDay(for: sorted[index - 1])
                    let to = calendar.startOfDay(for: sorted[index])
                    if let days = calendar.dateComponents([.day], from: from, to: to).day {
                        gaps.append(days)
                    }
                }
                if !gaps.isEmpty {
                    averageCycleLengthDays = Int((Double(gaps.reduce(0, +)) / Double(gaps.count)).rounded())
                }
            } else {
                // Patch 206 (F197): fewer than two starts have
                // no average; never leave a stale one behind.
                averageCycleLengthDays = nil
            }
        }
    }

    init(periodStarts: [Date] = [], averageCycleLengthDays: Int? = nil) {
        self.periodStartsData = JSONStore.encode(periodStarts)
        self.averageCycleLengthDays = averageCycleLengthDays
        DecodedJSONCache.prime(owner: self, field: "periodStarts",
                               data: periodStartsData, value: periodStarts)
    }
}

@Model
final class ProgressPhotoSet {
    var date: Date
    var photoFilenamesData: Data
    var tapeData: Data
    /// Body-fat estimate stored on the entry (Patch 102): the
    /// Visual-slider value or the Measurements (Navy) estimate,
    /// whole percent. Optional so existing on-device stores
    /// migrate without a custom migration plan; nil means the
    /// entry predates estimates (or none was recorded).
    var bodyFatPct: Double?
    /// Patch 275: Front/Side/Back slot per photo filename
    /// (comma-joined slot names aligned with photoFilenames;
    /// empty = legacy order). Defaulted for migration.
    var photoSlotsRaw: String = ""

    // Patch 261: DecodedJSONCache, like SavedMeal above.
    var photoFilenames: [String] {
        get {
            DecodedJSONCache.value(owner: self, field: "photoFilenames", data: photoFilenamesData) {
                JSONStore.decode([String].self, from: photoFilenamesData, field: "ProgressPhotoSet.photoFilenames") ?? []
            }
        }
        set {
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([String].self, current: photoFilenamesData,
                                             encoded: encoded, field: "ProgressPhotoSet.photoFilenames")
            else { return }
            photoFilenamesData = encoded
            DecodedJSONCache.prime(owner: self, field: "photoFilenames",
                                   data: photoFilenamesData, value: newValue)
        }
    }

    var tapeMeasurements: [TapeMeasurement] {
        get {
            DecodedJSONCache.value(owner: self, field: "tapeMeasurements", data: tapeData) {
                JSONStore.decode([TapeMeasurement].self, from: tapeData, field: "ProgressPhotoSet.tapeMeasurements") ?? []
            }
        }
        set {
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([TapeMeasurement].self, current: tapeData,
                                             encoded: encoded, field: "ProgressPhotoSet.tapeMeasurements")
            else { return }
            tapeData = encoded
            DecodedJSONCache.prime(owner: self, field: "tapeMeasurements",
                                   data: tapeData, value: newValue)
        }
    }

    init(date: Date = Date(), photoFilenames: [String] = [],
         tapeMeasurements: [TapeMeasurement] = [],
         bodyFatPct: Double? = nil, photoSlotsRaw: String = "") {
        self.date = date
        self.photoFilenamesData = JSONStore.encode(photoFilenames)
        self.tapeData = JSONStore.encode(tapeMeasurements)
        self.bodyFatPct = bodyFatPct
        self.photoSlotsRaw = photoSlotsRaw
        DecodedJSONCache.prime(owner: self, field: "photoFilenames",
                               data: photoFilenamesData, value: photoFilenames)
        DecodedJSONCache.prime(owner: self, field: "tapeMeasurements",
                               data: tapeData, value: tapeMeasurements)
    }
}

@Model
final class CheckInRecord {
    var weekStartDate: Date
    var verdict: String
    var appliedCalorieChange: Int?
    /// Evidence snapshot frozen at record time (Patch 255, rec
    /// 6): the compared week trends, rate vs target, weighted
    /// intake, and suggested step as shown in the flow, so a
    /// past check-in can be audited without recomputing from
    /// today's data. Optional so records stored before Patch
    /// 255 migrate without a custom migration plan; nil means
    /// no snapshot was captured.
    var evidenceSnapshot: String?

    init(weekStartDate: Date, verdict: String, appliedCalorieChange: Int? = nil, evidenceSnapshot: String? = nil) {
        self.weekStartDate = weekStartDate
        self.verdict = verdict
        self.appliedCalorieChange = appliedCalorieChange
        self.evidenceSnapshot = evidenceSnapshot
    }
}

// MARK: - Training programs
//
// A program is a saved week of workouts: which days train, what each
// workout is called, and which exercises (with set counts and rep
// ranges) belong to it. The Workout tab reads the ACTIVE program;
// Quick Optimization confirmations apply to it, so the next session
// of that workout carries the change. Days and accessory routines
// are JSON Data, following the SavedMeal/Recipe pattern in this
// file, so the model stays one @Model type.

/// One exercise inside a program day: the library id plus the
/// template set count and rep range. `note` carries applied
/// suggestions that are not a set/range change (for example a
/// tempo-pause cue from a Quick Optimization).
struct ProgramExercise: Codable, Identifiable, Hashable {
    // Patch 331: lenient decode (see LoggedSet) — program days
    // stored before the superset/day-only flags decode with
    // them off instead of the whole program reading empty.
    private enum CodingKeys: String, CodingKey {
        case id, exerciseId, sets, repRangeLower, repRangeUpper, note, isSupersetWithNext, isDayOnly
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        exerciseId = try c.decodeIfPresent(String.self, forKey: .exerciseId) ?? ""
        sets = try c.decodeIfPresent(Int.self, forKey: .sets) ?? 0
        repRangeLower = try c.decodeIfPresent(Int.self, forKey: .repRangeLower) ?? 0
        repRangeUpper = try c.decodeIfPresent(Int.self, forKey: .repRangeUpper) ?? 0
        note = try c.decodeIfPresent(String.self, forKey: .note)
        isSupersetWithNext = try c.decodeIfPresent(Bool.self, forKey: .isSupersetWithNext) ?? false
        isDayOnly = try c.decodeIfPresent(Bool.self, forKey: .isDayOnly) ?? false
    }
    var id: UUID = UUID()
    var exerciseId: String
    var sets: Int
    var repRangeLower: Int
    var repRangeUpper: Int
    var note: String?
    /// Forward superset link (Patch 99.6): the same chain-link
    /// model as `LoggedExercise.isSupersetWithNext` — this
    /// exercise shares a card with the next one while true.
    /// Declaration-level default so program days stored before
    /// 99.6 decode with the link off.
    var isSupersetWithNext: Bool = false
    /// Day-only addition (Patch 99.11): true when this row was
    /// added to one DATE via the preview `+` (never the
    /// repeating template). Day-only rows live in the
    /// `DayPlanAddition` store, are merged into the day's plan
    /// at build, and are filtered OUT by `savePlanEdits`, so
    /// they never leak into the program template. Declaration
    /// default so program days stored before 99.11 decode
    /// with the flag off. Last init parameter, so existing
    /// construction sites keep their label order.
    var isDayOnly: Bool = false

    init(exerciseId: String, sets: Int, repRangeLower: Int, repRangeUpper: Int, note: String? = nil, isSupersetWithNext: Bool = false, isDayOnly: Bool = false) {
        self.exerciseId = exerciseId
        self.sets = sets
        self.repRangeLower = repRangeLower
        self.repRangeUpper = repRangeUpper
        self.note = note
        self.isSupersetWithNext = isSupersetWithNext
        self.isDayOnly = isDayOnly
    }
}

/// One exercise added to a single DATE (Patch 99.11): the
/// preview `+` adds to the day being viewed only, never the
/// repeating weekday template. The row is keyed by date (day
/// start) + `rowId`, and carries the same set/range/link
/// fields as a `ProgramExercise`, so the day's plan rebuilds
/// identically from the store. `orderIndex` keeps the
/// insertion order within the day.
@Model
final class DayPlanAddition {
    var date: Date
    var rowId: UUID
    var exerciseId: String
    var sets: Int
    var repRangeLower: Int
    var repRangeUpper: Int
    var note: String?
    var isSupersetWithNext: Bool
    var orderIndex: Int
    /// Patch 269: this row's position in the day's FULL plan
    /// (template rows included), written by the schedule's
    /// day-only sync so a day-only exercise dragged between
    /// template exercises rebuilds in that spot instead of
    /// snapping back after the template. Optional with a nil
    /// default — existing stores migrate lightweight, and
    /// nil reads as the old rule (append after the template
    /// in `orderIndex` order), which is what the +New
    /// builder and saved-workout pick still write. Last init
    /// parameter, so existing construction sites keep their
    /// label order.
    var planIndex: Int? = nil

    init(date: Date, rowId: UUID = UUID(), exerciseId: String, sets: Int, repRangeLower: Int, repRangeUpper: Int, note: String? = nil, isSupersetWithNext: Bool = false, orderIndex: Int = 0, planIndex: Int? = nil) {
        self.date = date
        self.rowId = rowId
        self.exerciseId = exerciseId
        self.sets = sets
        self.repRangeLower = repRangeLower
        self.repRangeUpper = repRangeUpper
        self.note = note
        self.isSupersetWithNext = isSupersetWithNext
        self.orderIndex = orderIndex
        self.planIndex = planIndex
    }
}

/// One day of a program. `weekday` uses Calendar numbering
/// (1 = Sunday ... 7 = Saturday). A rest day has isRest true and
/// an empty exercise list.
struct ProgramDay: Codable, Identifiable, Hashable {
    // Patch 331: lenient decode (see LoggedSet).
    private enum CodingKeys: String, CodingKey {
        case id, weekday, workoutName, isRest, exercises
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        weekday = try c.decodeIfPresent(Int.self, forKey: .weekday) ?? 1
        workoutName = try c.decodeIfPresent(String.self, forKey: .workoutName) ?? ""
        isRest = try c.decodeIfPresent(Bool.self, forKey: .isRest) ?? false
        exercises = try c.decodeIfPresent([ProgramExercise].self, forKey: .exercises) ?? []
    }
    var id: UUID = UUID()
    var weekday: Int
    var workoutName: String
    var isRest: Bool
    var exercises: [ProgramExercise]

    init(weekday: Int, workoutName: String, isRest: Bool, exercises: [ProgramExercise] = []) {
        self.weekday = weekday
        self.workoutName = workoutName
        self.isRest = isRest
        self.exercises = exercises
    }
}

/// An optional accessory routine: a named mini-workout that lives
/// on the program but outside the weekly schedule.
struct AccessoryRoutine: Codable, Identifiable, Hashable {
    // Patch 331: lenient decode (see LoggedSet).
    private enum CodingKeys: String, CodingKey { case id, name, exercises }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        exercises = try c.decodeIfPresent([ProgramExercise].self, forKey: .exercises) ?? []
    }
    var id: UUID = UUID()
    var name: String
    var exercises: [ProgramExercise]

    init(name: String, exercises: [ProgramExercise] = []) {
        self.name = name
        self.exercises = exercises
    }
}

@Model
final class TrainingProgram {
    var name: String
    var isCustom: Bool
    var isActive: Bool
    var createdAt: Date
    var daysData: Data
    var accessoryData: Data

    var days: [ProgramDay] {
        get {
            DecodedJSONCache.value(owner: self, field: "days", data: daysData) {
                JSONStore.decode([ProgramDay].self, from: daysData, field: "TrainingProgram.days") ?? []
            }
        }
        set {
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([ProgramDay].self, current: daysData,
                                             encoded: encoded, field: "TrainingProgram.days")
            else { return }
            daysData = encoded
            DecodedJSONCache.prime(owner: self, field: "days",
                                   data: daysData, value: newValue)
        }
    }

    var accessoryRoutines: [AccessoryRoutine] {
        get {
            DecodedJSONCache.value(owner: self, field: "accessoryRoutines", data: accessoryData) {
                JSONStore.decode([AccessoryRoutine].self, from: accessoryData, field: "TrainingProgram.accessoryRoutines") ?? []
            }
        }
        set {
            let encoded = JSONStore.encode(newValue)
            guard JSONStore.prepareOverwrite([AccessoryRoutine].self, current: accessoryData,
                                             encoded: encoded, field: "TrainingProgram.accessoryRoutines")
            else { return }
            accessoryData = encoded
            DecodedJSONCache.prime(owner: self, field: "accessoryRoutines",
                                   data: accessoryData, value: newValue)
        }
    }

    init(name: String, isCustom: Bool, isActive: Bool = false,
         createdAt: Date = Date(), days: [ProgramDay] = [],
         accessoryRoutines: [AccessoryRoutine] = []) {
        self.name = name
        self.isCustom = isCustom
        self.isActive = isActive
        self.createdAt = createdAt
        self.daysData = JSONStore.encode(days)
        self.accessoryData = JSONStore.encode(accessoryRoutines)
        // Patch 238: prime both caches with the values in
        // hand (see `WorkoutSession.init`).
        DecodedJSONCache.prime(owner: self, field: "days",
                               data: daysData, value: days)
        DecodedJSONCache.prime(owner: self, field: "accessoryRoutines",
                               data: accessoryData, value: accessoryRoutines)
    }

    /// The day assigned to a Calendar weekday, if the program has one.
    func day(forWeekday weekday: Int) -> ProgramDay? {
        days.first { $0.weekday == weekday }
    }
}

/// Patch 648: program guardrail — the read-only facts the
/// Programs list shows before Activate is tapped, plus the
/// single-active writers. Nothing here repairs stored data:
/// a name/count mismatch is reported, never renamed; two
/// programs marked Active stay marked until the user
/// activates (or deletes) one, which is the moment the
/// invariant is re-established by their own action.
enum ProgramGuardrail {
    /// One Mon–Sun strip cell.
    struct WeekEntry: Equatable {
        /// Calendar weekday (1 = Sunday … 7 = Saturday).
        let weekday: Int
        /// "Mon" … "Sun".
        let weekdayLabel: String
        /// The stored workout's name, "Rest", "Workout"
        /// (training day with no name), or "—" (no stored
        /// day for that weekday).
        let dayLabel: String
        /// Stored rest day (or a missing Sunday, which the
        /// schedule also renders as Rest).
        let isRest: Bool
    }

    /// Monday-first Calendar weekdays with their labels.
    private static let mondayFirst: [(weekday: Int, label: String)] = [
        (2, "Mon"), (3, "Tue"), (4, "Wed"), (5, "Thu"),
        (6, "Fri"), (7, "Sat"), (1, "Sun"),
    ]

    /// The week exactly as the schedule renders it: first
    /// stored entry per weekday wins (`day(forWeekday:)`
    /// semantics, so a duplicated weekday cannot make the
    /// strip promise a day the schedule shadows). A rest
    /// day reads "Rest" even when a name/exercises are
    /// stored hidden under the flag (Patch 264) — the
    /// strip shows the week that will actually run.
    static func weekEntries(days: [ProgramDay]) -> [WeekEntry] {
        mondayFirst.map { slot in
            guard let day = days.first(where: { $0.weekday == slot.weekday }) else {
                // No stored day: Sunday falls back to Rest in
                // the schedule; any other weekday is honestly
                // blank, never invented as Rest.
                return WeekEntry(
                    weekday: slot.weekday, weekdayLabel: slot.label,
                    dayLabel: slot.weekday == 1 ? "Rest" : "—",
                    isRest: slot.weekday == 1)
            }
            if day.isRest {
                return WeekEntry(
                    weekday: slot.weekday, weekdayLabel: slot.label,
                    dayLabel: "Rest", isRest: true)
            }
            let name = day.workoutName.trimmingCharacters(in: .whitespaces)
            return WeekEntry(
                weekday: slot.weekday, weekdayLabel: slot.label,
                dayLabel: name.isEmpty ? "Workout" : name, isRest: false)
        }
    }

    /// "Mon Push · Tue Pull A · … · Sun Rest" — the
    /// Activate confirmation names the whole week.
    static func weekSummary(days: [ProgramDay]) -> String {
        weekEntries(days: days)
            .map { "\($0.weekdayLabel) \($0.dayLabel)" }
            .joined(separator: " · ")
    }

    /// Training days as the schedule sees them: distinct
    /// weekdays, first entry wins. A duplicated weekday
    /// entry no longer inflates the card's count past the
    /// week the strip shows.
    static func trainingDayCount(days: [ProgramDay]) -> Int {
        weekEntries(days: days).filter { !$0.isRest && $0.dayLabel != "—" }.count
    }

    /// The "N" in a name like "Push Pull Lower (6-Day)",
    /// "6 Day Split", or "6-Days". Nil when the name makes
    /// no day-count claim ("Day 6", "16-Day" — a two-digit
    /// number is not a days-per-week claim, and its second
    /// digit must not match on its own).
    static func nameDayCount(name: String) -> Int? {
        let chars = Array(name.lowercased())
        for index in chars.indices {
            guard let digit = chars[index].wholeNumberValue,
                  (1...7).contains(digit) else { continue }
            // Not the tail of a longer number ("16-Day").
            if index > 0, chars[index - 1].isNumber { continue }
            var cursor = index + 1
            // One optional separator: "6-Day", "6 Day", "6Day".
            if cursor < chars.count, chars[cursor] == "-" || chars[cursor] == " " {
                cursor += 1
            }
            guard Array(chars[cursor...].prefix(3)) == ["d", "a", "y"] else { continue }
            // "6 Daylight" is not a claim; "6-Day" / "6 Days" are.
            let after = cursor + 3
            if after < chars.count, chars[after].isLetter, chars[after] != "s" {
                continue
            }
            return digit
        }
        return nil
    }

    /// Quiet information line when the name's day count
    /// disagrees with the stored week. Information only —
    /// the name is the user's text and is never rewritten.
    static func mismatchMessage(name: String, days: [ProgramDay]) -> String? {
        guard let claimed = nameDayCount(name: name) else { return nil }
        let actual = trainingDayCount(days: days)
        guard claimed != actual else { return nil }
        return "Name says \(claimed)-Day, this program has \(actual) training day\(actual == 1 ? "" : "s")."
    }

    /// The one writer for "this program, and only this
    /// program, is active". Every activation path (card
    /// Activate, wizard Start, delete-promotion) goes
    /// through here so the invariant has one spelling.
    static func makeSoleActive(_ target: TrainingProgram, among programs: [TrainingProgram]) {
        for program in programs {
            program.isActive = program === target
        }
        target.isActive = true
    }

    /// Undo for Activate: restore the exact prior flags —
    /// including "none active" or a pre-existing multiple-
    /// active state. Undo returns the user's data to what
    /// it was; it is not a repair pass.
    static func restoreActiveFlags(_ activeIDs: Set<ObjectIdentifier>, among programs: [TrainingProgram]) {
        for program in programs {
            program.isActive = activeIDs.contains(ObjectIdentifier(program))
        }
    }
}

/// One DEXA scan result (Patch 100): the core, regional,
/// indices, fat-distribution, and bone markers from a single
/// scan, stored as reported — never computed in-app. Every
/// marker except `date` and `weightLbs` is optional: nil means
/// "not entered", never zero and never invented. No date of
/// birth or location is ever stored on this model. All-new
/// stored properties are optional except `date`/`weightLbs`,
/// so existing on-device stores migrate without a custom
/// migration plan.
@Model
final class DEXAResult {
    var date: Date
    var weightLbs: Double
    var bodyFatPct: Double?
    var fatMassLbs: Double?
    var leanMassLbs: Double?
    var visceralFatLbs: Double?
    var armsFatPct: Double?
    var armsFatLbs: Double?
    var armsFatLeftLbs: Double?
    var armsFatRightLbs: Double?
    var armsLeanPct: Double?
    var armsLeanLbs: Double?
    var armsLeanLeftLbs: Double?
    var armsLeanRightLbs: Double?
    var trunkFatPct: Double?
    var trunkFatLbs: Double?
    var trunkFatLeftLbs: Double?
    var trunkFatRightLbs: Double?
    var trunkLeanPct: Double?
    var trunkLeanLbs: Double?
    var trunkLeanLeftLbs: Double?
    var trunkLeanRightLbs: Double?
    var legsFatPct: Double?
    var legsFatLbs: Double?
    var legsFatLeftLbs: Double?
    var legsFatRightLbs: Double?
    var legsLeanPct: Double?
    var legsLeanLbs: Double?
    var legsLeanLeftLbs: Double?
    var legsLeanRightLbs: Double?
    var almi: Double?
    var ffmi: Double?
    var agRatio: Double?
    var androidFatPct: Double?
    var gynoidFatPct: Double?
    var boneMineralLbs: Double?
    var tScore: Double?
    var zScore: Double?
    var totalBMD: Double?
    var totalBMDPercentile: Double?
    var trunkBMD: Double?
    var trunkBMDPercentile: Double?
    var headBMD: Double?
    var headBMDPercentile: Double?
    var armsBMD: Double?
    var armsBMDPercentile: Double?
    var legsBMD: Double?
    var legsBMDPercentile: Double?
    var ribsBMD: Double?
    var ribsBMDPercentile: Double?
    var spineBMD: Double?
    var spineBMDPercentile: Double?
    var pelvisBMD: Double?
    var pelvisBMDPercentile: Double?
    /// Patch 327: the user's own note for this scan — how
    /// they prepped, what the day was like. Optional like
    /// every marker: nil means no note, and existing stores
    /// migrate without a custom plan.
    var notes: String?

    init(date: Date = Date(), weightLbs: Double, bodyFatPct: Double? = nil,
         fatMassLbs: Double? = nil, leanMassLbs: Double? = nil,
         visceralFatLbs: Double? = nil, armsFatPct: Double? = nil,
         armsFatLbs: Double? = nil, armsFatLeftLbs: Double? = nil,
         armsFatRightLbs: Double? = nil, armsLeanPct: Double? = nil,
         armsLeanLbs: Double? = nil, armsLeanLeftLbs: Double? = nil,
         armsLeanRightLbs: Double? = nil, trunkFatPct: Double? = nil,
         trunkFatLbs: Double? = nil, trunkFatLeftLbs: Double? = nil,
         trunkFatRightLbs: Double? = nil, trunkLeanPct: Double? = nil,
         trunkLeanLbs: Double? = nil, trunkLeanLeftLbs: Double? = nil,
         trunkLeanRightLbs: Double? = nil, legsFatPct: Double? = nil,
         legsFatLbs: Double? = nil, legsFatLeftLbs: Double? = nil,
         legsFatRightLbs: Double? = nil, legsLeanPct: Double? = nil,
         legsLeanLbs: Double? = nil, legsLeanLeftLbs: Double? = nil,
         legsLeanRightLbs: Double? = nil, almi: Double? = nil,
         ffmi: Double? = nil, agRatio: Double? = nil,
         androidFatPct: Double? = nil, gynoidFatPct: Double? = nil,
         boneMineralLbs: Double? = nil, tScore: Double? = nil,
         zScore: Double? = nil, totalBMD: Double? = nil,
         totalBMDPercentile: Double? = nil, trunkBMD: Double? = nil,
         trunkBMDPercentile: Double? = nil, headBMD: Double? = nil,
         headBMDPercentile: Double? = nil, armsBMD: Double? = nil,
         armsBMDPercentile: Double? = nil, legsBMD: Double? = nil,
         legsBMDPercentile: Double? = nil, ribsBMD: Double? = nil,
         ribsBMDPercentile: Double? = nil, spineBMD: Double? = nil,
         spineBMDPercentile: Double? = nil, pelvisBMD: Double? = nil,
         pelvisBMDPercentile: Double? = nil,
         notes: String? = nil) {
        self.date = date
        self.weightLbs = weightLbs
        self.bodyFatPct = bodyFatPct
        self.fatMassLbs = fatMassLbs
        self.leanMassLbs = leanMassLbs
        self.visceralFatLbs = visceralFatLbs
        self.armsFatPct = armsFatPct
        self.armsFatLbs = armsFatLbs
        self.armsFatLeftLbs = armsFatLeftLbs
        self.armsFatRightLbs = armsFatRightLbs
        self.armsLeanPct = armsLeanPct
        self.armsLeanLbs = armsLeanLbs
        self.armsLeanLeftLbs = armsLeanLeftLbs
        self.armsLeanRightLbs = armsLeanRightLbs
        self.trunkFatPct = trunkFatPct
        self.trunkFatLbs = trunkFatLbs
        self.trunkFatLeftLbs = trunkFatLeftLbs
        self.trunkFatRightLbs = trunkFatRightLbs
        self.trunkLeanPct = trunkLeanPct
        self.trunkLeanLbs = trunkLeanLbs
        self.trunkLeanLeftLbs = trunkLeanLeftLbs
        self.trunkLeanRightLbs = trunkLeanRightLbs
        self.legsFatPct = legsFatPct
        self.legsFatLbs = legsFatLbs
        self.legsFatLeftLbs = legsFatLeftLbs
        self.legsFatRightLbs = legsFatRightLbs
        self.legsLeanPct = legsLeanPct
        self.legsLeanLbs = legsLeanLbs
        self.legsLeanLeftLbs = legsLeanLeftLbs
        self.legsLeanRightLbs = legsLeanRightLbs
        self.almi = almi
        self.ffmi = ffmi
        self.agRatio = agRatio
        self.androidFatPct = androidFatPct
        self.gynoidFatPct = gynoidFatPct
        self.boneMineralLbs = boneMineralLbs
        self.tScore = tScore
        self.zScore = zScore
        self.totalBMD = totalBMD
        self.totalBMDPercentile = totalBMDPercentile
        self.trunkBMD = trunkBMD
        self.trunkBMDPercentile = trunkBMDPercentile
        self.headBMD = headBMD
        self.headBMDPercentile = headBMDPercentile
        self.armsBMD = armsBMD
        self.armsBMDPercentile = armsBMDPercentile
        self.legsBMD = legsBMD
        self.legsBMDPercentile = legsBMDPercentile
        self.ribsBMD = ribsBMD
        self.ribsBMDPercentile = ribsBMDPercentile
        self.spineBMD = spineBMD
        self.spineBMDPercentile = spineBMDPercentile
        self.pelvisBMD = pelvisBMD
        self.pelvisBMDPercentile = pelvisBMDPercentile
        self.notes = notes
    }
}

/// One workout name for a single DATE (Patch 100): the
/// date-keyed name store for day-only schedule adds. Adding a
/// workout from the schedule lands on that date only and never
/// touches the repeating template, which owns the weekday
/// name; this store carries the day's name instead, following
/// the `DayPlanAddition` pattern.
@Model
final class DayPlanName {
    var date: Date
    var name: String
    /// Patch 529: date-scoped assignment override (drag
    /// reorder, this week only). When `replacesTemplate` is
    /// true this record IS the date's whole assignment: the
    /// name here, `isRestOverride` for rest, and the date's
    /// `DayPlanAddition` rows as its exercises — the
    /// repeating weekday template is ignored for this date
    /// and never written by a reorder. Both optional with
    /// nil defaults: existing stores migrate lightweight and
    /// nil reads as the legacy day-only name (name wins,
    /// template exercises merge underneath).
    var isRestOverride: Bool? = nil
    var replacesTemplate: Bool? = nil

    init(date: Date, name: String, isRestOverride: Bool? = nil, replacesTemplate: Bool? = nil) {
        self.date = date
        self.name = name
        self.isRestOverride = isRestOverride
        self.replacesTemplate = replacesTemplate
    }
}
