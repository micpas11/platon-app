import Foundation

/// Maps an exercise id to its bundled avatar-thumbnail filename
/// (`thumbnailMap.json` → `Thumbnails/*.webp`).
///
/// The value is the copied filename as stored in the bundle, e.g.
/// `"media-generation-muse-....webp"`. Returns `nil` when the exercise
/// has no photo — callers should fall back to the placeholder artwork.
///
/// Note: the XcodeGen project must include `Platon/Resources` as a
/// resource bundle so `Bundle.main` can find `thumbnailMap.json` at runtime.
public enum ThumbnailMap {

    private static let cachedMap: [String: String] = {
        guard let url = Bundle.main.url(forResource: "thumbnailMap", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            return [:]
        }
        return map
    }()

    /// The bundled thumbnail filename for `id`, or `nil` when absent.
    public static func imageName(forExerciseId id: String) -> String? {
        cachedMap[id]
    }
}
