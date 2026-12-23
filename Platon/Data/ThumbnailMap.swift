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
/// Patch 409 (Dec 21, 2026): audit of all 746 pictures on
/// Michael's Mac vs this map — 733 wired, 13 unwired (webp
/// duplicates, character sheet, alternate frames); the Banded
/// rows showing a band loop (Bent Over Row, Bicep Curls,
/// Deadlift, Donkey Kicks) have NO character frame supplied,
/// so equipment was not overriding artwork. But a generic
/// implement picture repeated down the library reads as the
/// exercise thumbnail and looks wrong (his screenshot), so
/// the fallback is now distinctive machines/apparatus only;
/// generic band/cable/dumbbell/barbell/kettlebell/bench/plate
/// work keeps the plain glyph until its character frame lands.
/// Patch 411 (Dec 21, 2026): Simulator tap test spotted
/// bodyweight "Ab Crunch" wearing the ab-crunch-machine
/// picture. Full audit of all 46 rules over all 659 entries
/// (221 unpictured, 70 fallback rows) found 11 rows where a
/// bare movement name took a machine picture the entry's own
/// equipment tag contradicts. Those needles now require the
/// machine in the name/equipment; 59 fallback rows remain.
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
    /// exercise has no frame yet. Patch 498: a merged
    /// duplicate id resolves to the canonical exercise's
    /// artwork, and isometric/hold variants reuse their
    /// sibling's peak frame as a single hold frame in the
    /// map itself (same pose and implement; the detail card
    /// then shows one frame instead of a blank).
    public static func artwork(forExerciseId id: String) -> Artwork? {
        cachedMap[ExerciseLibrary.canonicalExerciseId(id)]
    }

    /// Peak (or single) frame filename for `id`, or `nil`.
    public static func imageName(forExerciseId id: String) -> String? {
        artwork(forExerciseId: id)?.peak
    }

    /// Patch 407: equipment-thumbnail filename for an exercise
    /// with no character frame, matched from its name +
    /// canonical equipment string, most specific machine first.
    /// `nil` = plain glyph (bodyweight/mat work and generic
    /// implements, Patch 409).
    public static func equipmentImageName(name: String, equipment: String) -> String? {
        let hay = (name + " " + equipment).lowercased()
        // Patch 409: a band exercise never takes a machine
        // picture by name overlap (Banded Single Arm Lat
        // Pulldown matched the lat-pulldown machine).
        if name.lowercased().contains("band") { return nil }
        // Patch 411: a machine picture requires the machine
        // in the name/equipment — a bare movement name
        // ("Ab Crunch", "Bicycle Crunch", "Dumbbell Lying
        // Leg Curls") must not take the machine's picture
        // when the entry's own tag says Bodyweight/Dumbbell.
        let rules: [([String], String)] = [
            (["hip thrust machine", "glute drive"], "hip-thrust-machine.webp"),
            (["donkey calf"], "donkey-calf-raise-machine.webp"),
            (["plate-loaded lateral raise", "lateral raise machine"], "plate-loaded-lateral-raise-machine.webp"),
            (["reverse pec", "reverse fly machine"], "reverse-fly-machine.webp"),
            (["pec deck", "chest fly machine"], "pec-deck.webp"),
            (["ab crunch machine"], "ab-crunch-machine.webp"),
            (["assisted pull", "gravitron", "assisted dip"], "assisted-pullup-machine.webp"),
            (["plate-loaded dip", "seated dip"], "plate-loaded-dip-machine.webp"),
            (["dip machine"], "dip-machine.webp"),
            (["dip station", "parallel bars"], "dip-station.webp"),
            (["lat pulldown machine"], "lat-pulldown-machine.webp"),
            (["leg press"], "leg-press.webp"),
            (["hack squat"], "hack-squat.webp"),
            (["leg extension machine"], "leg-extension.webp"),
            (["leg curl machine"], "leg-curl.webp"),
            (["seated calf"], "seated-calf-raise-machine.webp"),
            (["calf raise machine", "standing calf"], "standing-calf-raise-machine.webp"),
            (["chest press machine"], "chest-press-machine.webp"),
            (["shoulder press machine"], "shoulder-press-machine.webp"),
            (["seated row machine", "row machine"], "seated-row-machine.webp"),
            (["hip abduction machine", "hip adduction machine", "hip abduction/adduction machine", "abductor machine", "adductor machine"], "hip-abduction-machine.webp"),
            (["back extension"], "back-extension-machine.webp"),
            (["bicep curl machine", "arm machine"], "bicep-curl-machine.webp"),
            (["triceps extension machine", "tricep extension machine"], "tricep-extension-machine.webp"),
            (["preacher curl machine", "preacher machine"], "preacher-curl-machine.webp"),
            (["shrug machine", "plate-loaded shrug"], "shrug-machine.webp"),
            (["glute-ham", "glute ham"], "glute-ham-developer.webp"),
            (["smith"], "smith-machine.webp"),
            (["landmine"], "landmine.webp"),
            (["trap bar", "hex bar"], "trap-bar.webp"),
            // Patch 409: no generic-implement fallback (band,
            // cable, kettlebell, dumbbell, barbell, EZ bar,
            // balls, ropes, sandbag, bench, plates) — repeated
            // down the library it masquerades as the exercise
            // thumbnail. Those rows keep the plain glyph; only
            // distinctive machines/apparatus below qualify.
            (["sled"], "sled.webp"),
            (["rings"], "rings.webp"),
            (["suspension", "trx"], "suspension-trainer.webp"),
            (["bosu", "balance dome"], "bosu-ball.webp"),
            (["stability ball", "exercise ball"], "stability-ball.webp"),
            (["ab wheel"], "ab-wheel.webp"),
            (["pull-up bar", "pull up bar", "chin-up", "chin up"], "pull-up-bar.webp"),
            (["plyo box", "box jump", "step-up", "step up"], "plyo-box.webp"),
            (["treadmill"], "treadmill.webp"),
            (["elliptical"], "elliptical.webp"),
            (["stair"], "stair-climber.webp"),
            (["ski erg"], "ski-erg.webp"),
            (["rowing machine", "rower"], "rower.webp"),
            (["air bike", "assault bike"], "air-bike.webp"),
            (["exercise bike", "stationary bike"], "stationary-bike.webp"),
            (["wrist roller"], "wrist-roller.webp"),
        ]
        for (needles, file) in rules where needles.contains(where: { hay.contains($0) }) {
            return file
        }
        return nil
    }
}
