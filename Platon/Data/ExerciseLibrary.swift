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

/// Access to the bundled exercise library (`exercises.json`).
///
/// Note: the XcodeGen project must include `Platon/Resources` as a
/// resource bundle so `Bundle.main` can find `exercises.json` at runtime.
public enum ExerciseLibrary {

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

    /// Case-insensitive search over name, equipment, and primary /
    /// secondary muscles. An empty query returns everything,
    /// alphabetical by name. No result cap: the library is small
    /// (359 entries, measured Dec 13, 2026) and a cap silently hid exercises with no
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
