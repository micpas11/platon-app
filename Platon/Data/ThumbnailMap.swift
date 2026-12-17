import Foundation

/// Maps an exercise id to its bundled thumbnail artwork.
///
/// Patch 288 (Dec 17, 2026): Michael's own character artwork
/// (character sheet + text prompts) is the ONLY exercise-card
/// artwork. `exerciseThumbnailMap.json` ->
/// `ExerciseThumbnails/*.jpg` (512px), start/peak pairs where
/// supplied, single `-main` frame for holds. The Patch 287
/// RepDB wiring and the legacy `Thumbnails/` artwork are wiped:
/// exercises with no supplied frame fall back to the plain
/// equipment glyph — no old art, no RepDB art, no credit line.
public enum ThumbnailMap {

    /// One start/peak pair plus the primary-muscle label shown
    /// on the detail chip. `start` is nil for single-frame
    /// holds (`-main.jpg`); the toggle then stays on one frame.
    public struct Artwork: Decodable, Equatable {
        public let start: String?
        public let peak: String
        public let muscle: String
    }

    private static let cachedMap: [String: Artwork] = {
        guard let url = Bundle.main.url(forResource: "exerciseThumbnailMap", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: Artwork].self, from: data)
        else {
            return [:]
        }
        return map
    }()

    /// Supplied start/peak artwork for `id`, or `nil` when the
    /// exercise has no frame yet (plain glyph fallback).
    public static func artwork(forExerciseId id: String) -> Artwork? {
        cachedMap[id]
    }

    /// Peak (or single) frame filename for `id`, or `nil`.
    public static func imageName(forExerciseId id: String) -> String? {
        cachedMap[id]?.peak
    }
}
