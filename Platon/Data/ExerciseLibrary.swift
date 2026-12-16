import Foundation

/// A single exercise-library entry, decoded from `exercises.json`.
///
/// `videoURL` is `nil` whenever the research sources had no confident
/// video (UNVERIFIED / blank URL) — a URL is never invented.
/// `isVerifiedVideo` is `true` only when the source marked the video
/// Verified; embed-sourced, search-verified, overview/ranking, and
/// fallback videos are included with `isVerifiedVideo == false`.
/// `repRange` is `nil` unless the source stated a rep range.
public struct ExerciseEntry: Codable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var group: String
    public var primaryMuscles: [String]
    public var secondaryMuscles: [String]
    public var equipment: String
    public var instructions: [String]
    public var videoURL: String?
    public var isVerifiedVideo: Bool
    public var repRange: String?

    public init(
        id: String,
        name: String,
        group: String,
        primaryMuscles: [String],
        secondaryMuscles: [String],
        equipment: String,
        instructions: [String],
        videoURL: String?,
        isVerifiedVideo: Bool,
        repRange: String?
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.equipment = equipment
        self.instructions = instructions
        self.videoURL = videoURL
        self.isVerifiedVideo = isVerifiedVideo
        self.repRange = repRange
    }
}

extension ExerciseEntry {
    /// Patch 250: canonical equipment tags. `equipment` is a
    /// comma-joined list drawn only from
    /// `ExerciseLibrary.canonicalEquipment` (55 tags, down from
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

    /// Patch 250 canonical vocabularies (audit Dec 15, 2026):
    /// every bundled entry's equipment tags and muscle names
    /// come from these fixed lists — 55 equipment tags (was 246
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

    /// All bundled exercises, in file order. Returns `[]` if the bundle
    /// resource is missing or undecodable — never crashes.
    public static func loadAll() -> [ExerciseEntry] {
        cachedEntries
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
    /// themselves.
    public static let count: Int = {
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let objects = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            return 0
        }
        let requiredKeys = ["id", "name", "group", "primaryMuscles",
                            "secondaryMuscles", "equipment",
                            "instructions", "isVerifiedVideo"]
        return objects.filter { object in
            requiredKeys.allSatisfy { object[$0] != nil }
        }.count
    }()

    /// Case-insensitive search over name, equipment, and primary /
    /// secondary muscles. An empty query returns everything,
    /// alphabetical by name. No result cap: the library is small
    /// (381 entries, Patch 250) and a cap silently hid exercises with no
    /// indication that the list was incomplete.
    public static func search(_ query: String) -> [ExerciseEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = cachedEntries.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        guard !trimmed.isEmpty else {
            return sorted
        }
        // Patch 99: token ranking shared with food search
        // (`searchMatchRank`) — every query word must appear
        // somewhere in the name/equipment/muscles, in any order,
        // so "barbell squat" finds "Barbell Back Squat". Ranked
        // best-first, alphabetical within a rank; no cap.
        let tokens = descriptionTokens(trimmed)
        var ranked: [(entry: ExerciseEntry, rank: Int)] = []
        ranked.reserveCapacity(sorted.count)
        for entry in sorted {
            let haystack = ([entry.name, entry.equipment] + entry.primaryMuscles + entry.secondaryMuscles)
                .joined(separator: " ")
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
