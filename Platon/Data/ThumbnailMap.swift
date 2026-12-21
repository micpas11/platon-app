import Foundation

/// Maps an exercise id to its bundled thumbnail artwork.
///
/// Patch 288 (Dec 17, 2026): Michael's own character artwork
/// (character sheet + text prompts) is the exercise-card
/// artwork. `exerciseThumbnailMap.json` ->
/// `ExerciseThumbnails/*.jpg` (512px), start/peak pairs where
/// supplied, single `-main` frame for holds.
/// Patch 407 (Dec 21, 2026): exercises with no supplied frame
/// fall back to a RepDB free-tier EQUIPMENT thumbnail
/// (`EquipmentThumbnails/*.webp`, Michael's call: use them
/// wherever useful) before the plain equipment glyph. Free
/// licence = in-app use with attribution; the credit line
/// lives under Settings -> Legal. Character frames always win.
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

    /// Patch 407: equipment-thumbnail filename for an exercise
    /// with no character frame, matched from its name +
    /// canonical equipment string, most specific machine first.
    /// `nil` = plain glyph (bodyweight/mat work with no
    /// equipment picture worth showing).
    public static func equipmentImageName(name: String, equipment: String) -> String? {
        let hay = (name + " " + equipment).lowercased()
        let rules: [([String], String)] = [
            (["hip thrust machine", "glute drive"], "hip-thrust-machine.webp"),
            (["donkey calf"], "donkey-calf-raise-machine.webp"),
            (["plate-loaded lateral raise", "lateral raise machine"], "plate-loaded-lateral-raise-machine.webp"),
            (["reverse pec", "reverse fly machine"], "reverse-fly-machine.webp"),
            (["pec deck", "chest fly machine"], "pec-deck.webp"),
            (["ab crunch", "ab machine"], "ab-crunch-machine.webp"),
            (["assisted pull", "gravitron", "assisted dip"], "assisted-pullup-machine.webp"),
            (["plate-loaded dip", "seated dip"], "plate-loaded-dip-machine.webp"),
            (["dip machine"], "dip-machine.webp"),
            (["dip station", "parallel bars"], "dip-station.webp"),
            (["lat pulldown"], "lat-pulldown-machine.webp"),
            (["leg press"], "leg-press.webp"),
            (["hack squat"], "hack-squat.webp"),
            (["leg extension"], "leg-extension.webp"),
            (["leg curl"], "leg-curl.webp"),
            (["seated calf"], "seated-calf-raise-machine.webp"),
            (["calf raise machine", "standing calf"], "standing-calf-raise-machine.webp"),
            (["chest press machine"], "chest-press-machine.webp"),
            (["shoulder press machine"], "shoulder-press-machine.webp"),
            (["seated row machine", "row machine"], "seated-row-machine.webp"),
            (["hip abduction", "hip adduction", "abductor", "adductor"], "hip-abduction-machine.webp"),
            (["back extension"], "back-extension-machine.webp"),
            (["bicep curl machine", "arm machine"], "bicep-curl-machine.webp"),
            (["triceps extension machine", "tricep extension machine"], "tricep-extension-machine.webp"),
            (["preacher"], "preacher-curl-machine.webp"),
            (["shrug machine", "plate-loaded shrug"], "shrug-machine.webp"),
            (["glute-ham", "glute ham"], "glute-ham-developer.webp"),
            (["smith"], "smith-machine.webp"),
            (["landmine"], "landmine.webp"),
            (["trap bar", "hex bar"], "trap-bar.webp"),
            (["ez bar", "ez-bar"], "ez-bar.webp"),
            // Patch 408: a named band wins over the generic
            // implement also listed (Banded Deadlift showed a
            // barbell); specific machines above still win.
            (["mini band", "loop band"], "loop-band.webp"),
            (["band"], "resistance-band.webp"),
            (["cable"], "cable.webp"),
            (["kettlebell"], "kettlebell.webp"),
            (["dumbbell"], "dumbbell.webp"),
            (["barbell"], "barbell.webp"),
            (["slam ball"], "slam-ball.webp"),
            (["wall ball"], "wall-ball.webp"),
            (["medicine ball"], "medicine-ball.webp"),
            (["battle rope"], "battle-rope.webp"),
            (["climbing rope"], "climbing-rope.webp"),
            (["jump rope"], "jump-rope.webp"),
            (["sandbag"], "sandbag.webp"),
            (["sled"], "sled.webp"),
            (["rings"], "rings.webp"),
            (["suspension", "trx"], "suspension-trainer.webp"),
            (["bosu", "balance dome"], "bosu-ball.webp"),
            (["stability ball", "exercise ball"], "stability-ball.webp"),
            (["ab wheel"], "ab-wheel.webp"),
            (["pull-up bar", "pull up bar", "chin-up", "chin up"], "pull-up-bar.webp"),
            (["incline bench"], "incline-bench.webp"),
            (["decline bench"], "decline-bench.webp"),
            (["flat bench", "bench"], "flat-bench.webp"),
            (["plyo box", "box jump", "step-up", "step up"], "plyo-box.webp"),
            (["weight plate", "plate pinch", "plate pullover"], "plates.webp"),
            (["treadmill"], "treadmill.webp"),
            (["elliptical"], "elliptical.webp"),
            (["stair"], "stair-climber.webp"),
            (["ski erg"], "ski-erg.webp"),
            (["rowing machine", "rower"], "rower.webp"),
            (["air bike", "assault bike"], "air-bike.webp"),
            (["exercise bike", "stationary bike", "bicycle", "cycling"], "stationary-bike.webp"),
            (["wrist roller"], "wrist-roller.webp"),
        ]
        for (needles, file) in rules where needles.contains(where: { hay.contains($0) }) {
            return file
        }
        return nil
    }
}
