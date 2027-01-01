import Foundation
import SQLite3
import SwiftData

/// A single food entry, from the bundled database (`foods.sqlite`).
///
/// The bundled database has no `id` field: `id` is derived on decode —
/// the barcode when present, otherwise `"name|brand"`.
/// `servingWeightGrams` is the weight in grams of one serving when the
/// source could determine it (Patch 115 harvest: 413,400 of 500,000
/// bundled rows carry it); `nil` means the source listed no serving
/// weight, never a guess.
public struct FoodItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var brand: String?
    public var serving: Double
    public var servingUnit: String
    public var calories: Double
    public var protein: Double
    /// Optional like fiber/sugar/sodium: some bundled entries have
    /// null carbs/fat (their source did not list them). Nil
    /// means "not listed", never zero.
    public var carbs: Double?
    public var fat: Double?
    public var fiber: Double?
    public var sugar: Double?
    public var sodium: Double?
    /// Micronutrients per listed serving (Patch 99). All optional:
    /// nil means "not listed", never zero. Canonical units:
    /// cholesterol/calcium/iron/magnesium/potassium/zinc/vitamin C
    /// in milligrams, vitamin D and vitamin B12 in micrograms
    /// (vitamin D displays in IU, converted ×40 at display time).
    /// The bundled database carries these (Patch 115); live-lookup
    /// and custom foods may carry them too.
    public var cholesterol: Double?
    public var vitaminC: Double?
    public var vitaminD: Double?
    public var vitaminB12: Double?
    public var calcium: Double?
    public var iron: Double?
    public var magnesium: Double?
    public var potassium: Double?
    public var zinc: Double?
    public var barcode: String?
    public var source: String
    public var servingWeightGrams: Double?
    /// Verified grams in one unit of a named household unit, keyed
    /// by the unit as written in the serving (e.g. `"tbsp": 16` —
    /// one tablespoon of THIS food weighs 16 g). Patch 93.1: the
    /// only verified source is the product's own Open Food Facts
    /// record matched by barcode (its `serving_size`, e.g.
    /// "2 Tbsp (32g)"), or a manufacturer label. Never guessed,
    /// never borrowed from another product, never a generic
    /// density table: peanut-butter serving weights vary by
    /// product (32 g vs 33 g vs 36 g for 2 tbsp). Nil/absent
    /// means no verified weight, and the unit is not offered
    /// for conversion. Optional with a nil default so entries
    /// saved before this field existed still decode.
    public var unitWeightsGrams: [String: Double]?

    public init(
        id: String,
        name: String,
        brand: String?,
        serving: Double,
        servingUnit: String,
        calories: Double,
        protein: Double,
        carbs: Double?,
        fat: Double?,
        fiber: Double?,
        sugar: Double?,
        sodium: Double?,
        barcode: String?,
        source: String,
        servingWeightGrams: Double?,
        unitWeightsGrams: [String: Double]? = nil,
        cholesterol: Double? = nil,
        vitaminC: Double? = nil,
        vitaminD: Double? = nil,
        vitaminB12: Double? = nil,
        calcium: Double? = nil,
        iron: Double? = nil,
        magnesium: Double? = nil,
        potassium: Double? = nil,
        zinc: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.serving = serving
        self.servingUnit = servingUnit
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
        self.sodium = sodium
        self.barcode = barcode
        self.source = source
        self.servingWeightGrams = servingWeightGrams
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

    /// Convenience initialiser that derives `id` the same way decoding does.
    public init(
        name: String,
        brand: String?,
        serving: Double,
        servingUnit: String,
        calories: Double,
        protein: Double,
        carbs: Double?,
        fat: Double?,
        fiber: Double?,
        sugar: Double?,
        sodium: Double?,
        barcode: String?,
        source: String,
        servingWeightGrams: Double?,
        unitWeightsGrams: [String: Double]? = nil,
        cholesterol: Double? = nil,
        vitaminC: Double? = nil,
        vitaminD: Double? = nil,
        vitaminB12: Double? = nil,
        calcium: Double? = nil,
        iron: Double? = nil,
        magnesium: Double? = nil,
        potassium: Double? = nil,
        zinc: Double? = nil
    ) {
        let derivedID: String
        if let barcode, !barcode.isEmpty {
            derivedID = barcode
        } else {
            derivedID = "\(name)|\(brand ?? "")"
        }
        self.init(
            id: derivedID,
            name: name,
            brand: brand,
            serving: serving,
            servingUnit: servingUnit,
            calories: calories,
            protein: protein,
            carbs: carbs,
            fat: fat,
            fiber: fiber,
            sugar: sugar,
            sodium: sodium,
            barcode: barcode,
            source: source,
            servingWeightGrams: servingWeightGrams,
            unitWeightsGrams: unitWeightsGrams,
            cholesterol: cholesterol,
            vitaminC: vitaminC,
            vitaminD: vitaminD,
            vitaminB12: vitaminB12,
            calcium: calcium,
            iron: iron,
            magnesium: magnesium,
            potassium: potassium,
            zinc: zinc
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case brand
        case serving
        case servingUnit
        case calories
        case protein
        case carbs
        case fat
        case fiber
        case sugar
        case sodium
        case cholesterol
        case vitaminC
        case vitaminD
        case vitaminB12
        case calcium
        case iron
        case magnesium
        case potassium
        case zinc
        case barcode
        case source
        case servingWeightGrams
        case unitWeightsGrams
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name)
        let brand = try container.decodeIfPresent(String.self, forKey: .brand)
        let serving = try container.decode(Double.self, forKey: .serving)
        let servingUnit = try container.decode(String.self, forKey: .servingUnit)
        let calories = try container.decode(Double.self, forKey: .calories)
        let protein = try container.decode(Double.self, forKey: .protein)
        let carbs = try container.decodeIfPresent(Double.self, forKey: .carbs)
        let fat = try container.decodeIfPresent(Double.self, forKey: .fat)
        let fiber = try container.decodeIfPresent(Double.self, forKey: .fiber)
        let sugar = try container.decodeIfPresent(Double.self, forKey: .sugar)
        let sodium = try container.decodeIfPresent(Double.self, forKey: .sodium)
        let cholesterol = try container.decodeIfPresent(Double.self, forKey: .cholesterol)
        let vitaminC = try container.decodeIfPresent(Double.self, forKey: .vitaminC)
        let vitaminD = try container.decodeIfPresent(Double.self, forKey: .vitaminD)
        let vitaminB12 = try container.decodeIfPresent(Double.self, forKey: .vitaminB12)
        let calcium = try container.decodeIfPresent(Double.self, forKey: .calcium)
        let iron = try container.decodeIfPresent(Double.self, forKey: .iron)
        let magnesium = try container.decodeIfPresent(Double.self, forKey: .magnesium)
        let potassium = try container.decodeIfPresent(Double.self, forKey: .potassium)
        let zinc = try container.decodeIfPresent(Double.self, forKey: .zinc)
        let barcode = try container.decodeIfPresent(String.self, forKey: .barcode)
        let source = try container.decode(String.self, forKey: .source)
        let servingWeightGrams = try container.decodeIfPresent(Double.self, forKey: .servingWeightGrams)
        let unitWeightsGrams = try container.decodeIfPresent([String: Double].self, forKey: .unitWeightsGrams)
        // `id` is derived, never trusted from the file: barcode wins, else "name|brand".
        let derivedID: String
        if let barcode, !barcode.isEmpty {
            derivedID = barcode
        } else {
            derivedID = "\(name)|\(brand ?? "")"
        }
        self.init(
            id: derivedID,
            name: name,
            brand: brand,
            serving: serving,
            servingUnit: servingUnit,
            calories: calories,
            protein: protein,
            carbs: carbs,
            fat: fat,
            fiber: fiber,
            sugar: sugar,
            sodium: sodium,
            barcode: barcode,
            source: source,
            servingWeightGrams: servingWeightGrams,
            unitWeightsGrams: unitWeightsGrams,
            cholesterol: cholesterol,
            vitaminC: vitaminC,
            vitaminD: vitaminD,
            vitaminB12: vitaminB12,
            calcium: calcium,
            iron: iron,
            magnesium: magnesium,
            potassium: potassium,
            zinc: zinc
        )
    }

    /// The key favorites are stored under: barcode when present,
    /// else "source:name" — the same formula AddFoodView uses when
    /// it records a favorite. (This is NOT `id`: `id` is the barcode
    /// or "name|brand", so comparing favorite keys to `id` silently
    /// never matched barcode-less foods.) Patch 206 (F180):
    /// barcodes are canonicalized (GTIN padding-insensitive, so a
    /// scanned code and the catalogue row share one key for
    /// favorites, custom units, last-used, and boost), and a
    /// branded custom food keys as "Custom food:<name>|<brand>"
    /// so same-name customs stop sharing records. Legacy keys
    /// stay readable via `foodKeysAreEquivalent`.
    public var foodKey: String {
        if let barcode, !barcode.isEmpty { return canonicalFoodKey(barcode) }
        if source == "Custom food",
           let brand = brand?.trimmingCharacters(in: .whitespacesAndNewlines), !brand.isEmpty {
            return "Custom food:\(name)|\(brand)"
        }
        return "\(source):\(name)"
    }

    // Restored: the audit's foodKey edit overwrote this header,
    // orphaning the encode body below (build-breaking).
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(brand, forKey: .brand)
        try container.encode(serving, forKey: .serving)
        try container.encode(servingUnit, forKey: .servingUnit)
        try container.encode(calories, forKey: .calories)
        try container.encode(protein, forKey: .protein)
        try container.encodeIfPresent(carbs, forKey: .carbs)
        try container.encodeIfPresent(fat, forKey: .fat)
        try container.encodeIfPresent(fiber, forKey: .fiber)
        try container.encodeIfPresent(sugar, forKey: .sugar)
        try container.encodeIfPresent(sodium, forKey: .sodium)
        try container.encodeIfPresent(cholesterol, forKey: .cholesterol)
        try container.encodeIfPresent(vitaminC, forKey: .vitaminC)
        try container.encodeIfPresent(vitaminD, forKey: .vitaminD)
        try container.encodeIfPresent(vitaminB12, forKey: .vitaminB12)
        try container.encodeIfPresent(calcium, forKey: .calcium)
        try container.encodeIfPresent(iron, forKey: .iron)
        try container.encodeIfPresent(magnesium, forKey: .magnesium)
        try container.encodeIfPresent(potassium, forKey: .potassium)
        try container.encodeIfPresent(zinc, forKey: .zinc)
        try container.encodeIfPresent(barcode, forKey: .barcode)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(servingWeightGrams, forKey: .servingWeightGrams)
        try container.encodeIfPresent(unitWeightsGrams, forKey: .unitWeightsGrams)
    }
}

/// Access to the bundled food database (`foods.sqlite`, Patch 115).
///
/// The database is a single SQLite file in the bundle: FTS5/trigram
/// indexes over pre-folded search columns (see the Patch 115 companion
/// for the schema and the ranking mapping). It is opened READ-ONLY,
/// once, behind a lock: `FoodDatabase` is static/shared, and one
/// `sqlite3` connection must never be used from two threads at once.
/// If the resource is missing, unopenable, or the wrong schema
/// version, every function returns empty results, never a crash.
/// The SQLite catalogue is the only bundled food source (the old
/// JSON catalogues were deleted in Patch 206).
///
/// Note: the XcodeGen project must include `Platon/Resources` as a
/// resource bundle so `Bundle.main` can find `foods.sqlite` at runtime
/// (explicit `project.yml` entry; regeneration required).
/// Patch 419 (speed list #2): exact-name index sidecar.
/// `foods` has no (name) or (source, name) index, so every
/// exact resolution was a 500,000-row scan (Patch 399
/// memoized repeats, but first resolutions still scanned).
/// Rebuilding foods.sqlite with both indexes adds ~48 MB
/// to a 221 MB LFS file. Instead this 12 MB sidecar ships
/// two sorted (FNV-1a-64 hash, rowid) arrays — by name and
/// by source+name — generated from the shipped catalogue.
/// Lookup binary-searches the hash, then verifies the
/// fetched row's name/source exactly, so a hash collision
/// can only cost an extra row fetch, never a wrong food.
/// Missing/corrupt sidecar falls back to the old scans.
enum ExactFoodIndex {
    private static let data: Data? = {
        guard let url = Bundle.main.url(
            forResource: "food-exact-index", withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count >= 8 else { return nil }
        let nameCount = data.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
        }
        let keyCount = data.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
        }
        guard data.count == 8 + (Int(nameCount) + Int(keyCount)) * 12
        else { return nil }
        return data
    }()

    static var isAvailable: Bool { data != nil }

    private static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }

    /// Candidate rowids for a hash, ascending (entries sort
    /// by hash then rowid), or nil when the sidecar is
    /// unavailable. Empty means: definitely no such row.
    private static func candidates(
        hash: UInt64, section: Int
    ) -> [Int64]? {
        guard let data else { return nil }
        return data.withUnsafeBytes { raw in
            let nameCount = Int(raw.loadUnaligned(
                fromByteOffset: 0, as: UInt32.self))
            let keyCount = Int(raw.loadUnaligned(
                fromByteOffset: 4, as: UInt32.self))
            let count = section == 0 ? nameCount : keyCount
            let base = 8 + (section == 0 ? 0 : nameCount * 12)
            func entryHash(_ index: Int) -> UInt64 {
                raw.loadUnaligned(
                    fromByteOffset: base + index * 12, as: UInt64.self)
            }
            var low = 0
            var high = count
            while low < high {
                let mid = (low + high) / 2
                if entryHash(mid) < hash { low = mid + 1 } else { high = mid }
            }
            var rowids: [Int64] = []
            var index = low
            while index < count, entryHash(index) == hash {
                rowids.append(Int64(raw.loadUnaligned(
                    fromByteOffset: base + index * 12 + 8,
                    as: UInt32.self)))
                index += 1
            }
            return rowids
        }
    }

    static func nameCandidates(_ name: String) -> [Int64]? {
        candidates(hash: fnv1a(name), section: 0)
    }

    static func sourceNameCandidates(
        source: String, name: String
    ) -> [Int64]? {
        candidates(hash: fnv1a(source + "\u{01}" + name), section: 1)
    }
}

public enum FoodDatabase {

    /// The bundled database is usable: resource present, opened
    /// read-only, schema version 1, FTS5 indexes queryable.
    public static var isDatabaseAvailable: Bool {
        BundledSQLiteStore.isAvailable
    }

    /// Column list for every food-row SELECT, in the fixed order
    /// `foodItem(from:)` maps by index. `search_name`/`search_brand`
    /// ride along so ranking can sort on the same folded text SQL
    /// tiered on, without re-folding. `rowid` is last: it is the
    /// bundle (seq) order the old file order used to be.
    private static let foodColumns = "name, brand, serving, servingUnit, calories, protein, carbs, fat, fiber, sugar, sodium, cholesterol, vitaminC, vitaminD, vitaminB12, calcium, iron, magnesium, potassium, zinc, barcode, source, servingWeightGrams, unitWeightsGrams, search_name, search_brand, rowid"

    /// Patch 399: exact-name / foodKey resolutions, memoized.
    /// `name` and `source` carry no index in the shipped
    /// database, so every exact resolution is a 500,000-row
    /// scan — and Recents/paired/recipe paths re-resolve the
    /// same keys on every browse computation. The catalogue
    /// is immutable for the process lifetime, so a resolution
    /// (including a miss) never changes; caching it is exact.
    /// Both caches are only touched inside
    /// `BundledSQLiteStore.withDatabase`, whose lock
    /// serializes access. Bounded: past the cap they clear
    /// wholesale, which only costs re-scans.
    private static var exactNameCache: [String: (rowid: Int64, item: FoodItem)] = [:]
    private static var exactNameMisses: Set<String> = []
    private static var foodKeyCache: [String: FoodItem] = [:]
    private static var foodKeyMisses: Set<String> = []
    private static let exactCacheCap = 1024

    private static func trimExactCachesIfNeeded() {
        if exactNameCache.count + exactNameMisses.count > exactCacheCap {
            exactNameCache.removeAll()
            exactNameMisses.removeAll()
        }
        if foodKeyCache.count + foodKeyMisses.count > exactCacheCap {
            foodKeyCache.removeAll()
            foodKeyMisses.removeAll()
        }
    }

    /// Maps one result row to a `FoodItem`. Column order is
    /// `foodColumns` order (0-based): 0 name, 1 brand, 2 serving,
    /// 3 servingUnit, 4 calories, 5 protein, 6 carbs, 7 fat,
    /// 8 fiber, 9 sugar, 10 sodium, 11 cholesterol, 12 vitaminC,
    /// 13 vitaminD, 14 vitaminB12, 15 calcium, 16 iron,
    /// 17 magnesium, 18 potassium, 19 zinc, 20 barcode, 21 source,
    /// 22 servingWeightGrams, 23 unitWeightsGrams (JSON text),
    /// 24 search_name, 25 search_brand, 26 rowid (ignored here).
    /// `id` is derived by the convenience initialiser exactly as
    /// decoding derived it (barcode, else "name|brand").
    /// NULL numerics stay nil (never zero-filled), matching the
    /// old lenient decode; calories/protein/serving are never NULL
    /// in the shipped database (verified at build time), and a NULL
    /// there would read as 0.0, the live-lookup convention.
    /// Patch 417: barcode reconciliation overlay. The shipped
    /// catalogue carried 9,400 rows whose calories and macros
    /// disagreed beyond the cross-check tolerance (Snack Pack:
    /// catalogue 0 Cal, box 5) and 17,180 more whose macro mass
    /// exceeded the serving weight — per-100 g values stored on
    /// a gram serving, so a scan logged multiples of the box.
    /// Every such row was re-derived from the original Open
    /// Food Facts dump: serving vs per-100 g basis, kcal vs kJ
    /// energy (the kcal field truncates small values to 0; kJ
    /// keeps them), fiber/polyol/alcohol-adjusted macro energy.
    /// 22,827 rows carry a correction here; rows whose source
    /// values are garbage on every basis were left alone, so
    /// the live cross-check still protects those scans. The
    /// overlay is a compact JSON resource (barcode -> changed
    /// fields only, null = unchanged, field order below)
    /// instead of a 221 MB database re-ship; the next harvest
    /// folds it into foods.sqlite and this file goes away.
    /// Field order: calories, protein, carbs, fat, fiber,
    /// sugar, sodium, cholesterol, vitaminC, vitaminD,
    /// vitaminB12, calcium, iron, magnesium, potassium, zinc,
    /// trusted (1 = polyol/alcohol energy explains the listed
    /// calories; never live-cross-check this row).
    private static let reconciliationOverlay: [String: [Double?]] = {
        guard let url = Bundle.main.url(
                forResource: "barcode-reconciliation", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(
                [String: [Double?]].self, from: data) else {
            return [:]
        }
        return decoded
    }()

    /// Patch 544: the overlay must never replace a label that
    /// already explains itself. High-fiber / low-carb labels
    /// (Sola Cinnamon & Raisin Bagels: listed 119.85 Cal,
    /// 14 P / 37 C / 3 F / 29 fiber) price fiber at ~0 Cal/g,
    /// so listed calories agree with protein + net carbs +
    /// fat (115). The Patch 417 re-derivation priced fiber
    /// at 2 Cal/g and rewrote the row to 173 — the search
    /// row (last logged portion) read 120 while Item log /
    /// Add food logged 173 for the same 85 g (Dec 26, 2026
    /// video). When the listed calories already agree with
    /// the fiber-zero macro energy AND the overlay value is
    /// exactly that energy plus 2 Cal/g of fiber, the listed
    /// (box) value wins and the calorie correction is
    /// skipped; every other overlay field still applies.
    /// Narrow by construction: 177 of 22,827 overlay rows.
    public static func overlayCaloriesOverrideListedLabel(
        listedCalories: Double, overlayCalories: Double,
        protein: Double, carbs: Double?, fat: Double?,
        fiber: Double?
    ) -> Bool {
        guard let carbs, let fat, let fiber, fiber >= 5,
              listedCalories > 0, overlayCalories > listedCalories + 20
        else { return false }
        let fiberGrams = min(fiber, carbs)
        let labelEnergy = 4 * protein + 4 * max(carbs - fiber, 0) + 9 * fat
        let fiberPricedEnergy = labelEnergy + 2 * fiberGrams
        return abs(labelEnergy - listedCalories) <= max(25, 0.25 * listedCalories)
            && abs(fiberPricedEnergy - overlayCalories) <= max(15, 0.1 * overlayCalories)
    }

    /// Patch 417: true when the reconciliation overlay marks
    /// this barcode's listed calories as explained by polyol
    /// or alcohol energy the macro columns cannot show.
    public static func barcodeNutritionTrusted(_ barcode: String?) -> Bool {
        guard let barcode,
              let entry = reconciliationOverlay[barcode],
              entry.count > 16 else { return false }
        return entry[16] == 1
    }

    private static func foodItem(from statement: OpaquePointer) -> FoodItem {
        var item = FoodItem(
            name: sqliteColumnText(statement, 0) ?? "",
            brand: sqliteColumnText(statement, 1),
            serving: sqlite3_column_double(statement, 2),
            servingUnit: sqliteColumnText(statement, 3) ?? "",
            calories: sqlite3_column_double(statement, 4),
            protein: sqlite3_column_double(statement, 5),
            carbs: sqliteColumnDouble(statement, 6),
            fat: sqliteColumnDouble(statement, 7),
            fiber: sqliteColumnDouble(statement, 8),
            sugar: sqliteColumnDouble(statement, 9),
            sodium: sqliteColumnDouble(statement, 10),
            barcode: sqliteColumnText(statement, 20),
            source: sqliteColumnText(statement, 21) ?? "",
            servingWeightGrams: sqliteColumnDouble(statement, 22),
            unitWeightsGrams: unitWeights(from: sqliteColumnText(statement, 23)),
            cholesterol: sqliteColumnDouble(statement, 11),
            vitaminC: sqliteColumnDouble(statement, 12),
            vitaminD: sqliteColumnDouble(statement, 13),
            vitaminB12: sqliteColumnDouble(statement, 14),
            calcium: sqliteColumnDouble(statement, 15),
            iron: sqliteColumnDouble(statement, 16),
            magnesium: sqliteColumnDouble(statement, 17),
            potassium: sqliteColumnDouble(statement, 18),
            zinc: sqliteColumnDouble(statement, 19)
        )
        if let barcode = item.barcode,
           let entry = reconciliationOverlay[barcode] {
            func field(_ index: Int) -> Double? {
                index < entry.count ? entry[index] : nil
            }
            // Patch 544: skip only the calorie field when it
            // is the fiber-priced rewrite of a self-consistent
            // label (see overlayCaloriesOverrideListedLabel);
            // macros below are the overlay-effective values.
            if let value = field(0),
               !overlayCaloriesOverrideListedLabel(
                   listedCalories: item.calories, overlayCalories: value,
                   protein: field(1) ?? item.protein,
                   carbs: field(2) ?? item.carbs,
                   fat: field(3) ?? item.fat,
                   fiber: field(4) ?? item.fiber) {
                item.calories = value
            }
            if let value = field(1) { item.protein = value }
            if let value = field(2) { item.carbs = value }
            if let value = field(3) { item.fat = value }
            if let value = field(4) { item.fiber = value }
            if let value = field(5) { item.sugar = value }
            if let value = field(6) { item.sodium = value }
            if let value = field(7) { item.cholesterol = value }
            if let value = field(8) { item.vitaminC = value }
            if let value = field(9) { item.vitaminD = value }
            if let value = field(10) { item.vitaminB12 = value }
            if let value = field(11) { item.calcium = value }
            if let value = field(12) { item.iron = value }
            if let value = field(13) { item.magnesium = value }
            if let value = field(14) { item.potassium = value }
            if let value = field(15) { item.zinc = value }
        }
        return item
    }

    /// Parses the stored `unitWeightsGrams` JSON text. A malformed
    /// value reads as nil (no verified weights), never a crash.
    /// Patch 377: shared decoder (callers run under the
    /// single database lock); was a fresh JSONDecoder per row.
    private static let unitWeightsDecoder = JSONDecoder()

    private static func unitWeights(from json: String?) -> [String: Double]? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? unitWeightsDecoder.decode([String: Double].self, from: data)
    }

    /// Ranked food search (capped at 100 results).
    ///
    /// - Empty query: favorites first (bundle order), then
    ///   often-logged names in the order given, then everything
    ///   else in bundle order.
    /// - Non-empty query: FTS5 tiers over the folded search
    ///   columns — exact folded name, folded-name prefix, every
    ///   query token in the folded name, every token in
    ///   name+brand, then the trigram/fuzzy tier — filling the
    ///   100 slots in tier order. Within a tier: favorites
    ///   first, then often-logged order, then alphabetical on the
    ///   folded name — exactly `rankSearchIndex`'s ordering.
    ///   Matching is token-based (word order does not matter)
    ///   and folded, so "chicken breast grilled" finds "Grilled
    ///   Chicken Breast" and "cafe" finds "Café".
    /// - `boost`: recency/frequency boost (Patch 117): an
    ///   optional log-count map, foodKey → times logged. Within
    ///   a tier, favorites stay pinned first; boosted rows then
    ///   sort by log count, highest first, before the
    ///   often-logged order. `oftenLogged` entries are foodKeys
    ///   in most-logged order (Patch 206, W2-12 — promotion by
    ///   key, never by shared name). Nil (or a map that misses a row)
    ///   means no boost for that row, and the pre-117 ordering
    ///   is exactly preserved.
    public static func search(
        _ query: String,
        favorites: Set<String>,
        oftenLogged: [String],
        boost: [String: Int]? = nil,
        shouldCancel: (@Sendable () -> Bool)? = nil
    ) -> [FoodItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return emptyQueryResults(favorites: favorites, oftenLogged: oftenLogged)
        }
        let folded = foldedSearchText(trimmed)
        guard !folded.isEmpty else { return [] }
        let tokens = foldedQueryTokens(folded)
        return BundledSQLiteStore.withDatabase { db in
            tieredFoodSearch(db: db, foldedQuery: folded, tokens: tokens, favorites: favorites, oftenLogged: oftenLogged, boost: boost, shouldCancel: shouldCancel)
        } ?? []
    }

    /// Empty-query ordering, without scanning the catalogue:
    /// favorites (barcode IN query, bundle order), often-logged
    /// names (one IN query, first-per-name), then the rest in
    /// bundle order excluding already-listed rowids. Capped at
    /// 100, deduped by `id`, exactly as the old in-memory path.
    private static func emptyQueryResults(favorites: Set<String>, oftenLogged: [String]) -> [FoodItem] {
        BundledSQLiteStore.withDatabase { db in
            var seenRowIDs = Set<Int64>()
            var seenIDs = Set<String>()
            var ordered: [FoodItem] = []
            // Favorites first, in bundle (rowid) order across both
            // key forms — exactly the old in-memory scan, which
            // walked the catalogue once and picked every stored
            // foodKey. Barcode keys match on the GTIN-normalised
            // form (`barcode_norm`), the `lookupBarcode`
            // equivalence — a favorite stored under one padding
            // lifts the row stored under another. `source:name`
            // keys match source + name. The two batches merge in
            // rowid order so a barcode favorite never jumps ahead
            // of an earlier `source:name` favorite.
            var favoriteRows: [(rowid: Int64, item: FoodItem)] = []
            let favoriteBarcodes = favorites.filter { !$0.contains(":") }.map { normalizedBarcode($0) }.filter { !$0.isEmpty }
            if !favoriteBarcodes.isEmpty {
                let placeholders = favoriteBarcodes.map { _ in "?" }.joined(separator: ",")
                let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE barcode_norm IN (\(placeholders)) ORDER BY rowid", bind: { statement in
                    for (offset, barcode) in favoriteBarcodes.enumerated() {
                        sqliteBindText(statement, Int32(offset + 1), barcode)
                    }
                }, map: { statement in
                    (rowid: sqlite3_column_int64(statement, 26), item: foodItem(from: statement))
                })
                favoriteRows.append(contentsOf: rows)
            }
            let favoriteNameKeys = favorites.filter { $0.contains(":") }
            if !favoriteNameKeys.isEmpty {
                let pairs: [(source: String, name: String)] = favoriteNameKeys.compactMap { key in
                    let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { return nil }
                    return (source: parts[0], name: parts[1])
                }
                if !pairs.isEmpty, ExactFoodIndex.isAvailable {
                    // Patch 419: every matching row per pair
                    // via the sidecar (favorites list all
                    // duplicates, as the scan did).
                    for pair in pairs {
                        guard let candidates =
                            ExactFoodIndex.sourceNameCandidates(
                                source: pair.source, name: pair.name)
                        else { continue }
                        for rowid in candidates {
                            if let row = foodRowLocked(db: db, rowid: rowid),
                               row.item.source == pair.source,
                               row.item.name == pair.name {
                                favoriteRows.append(row)
                            }
                        }
                    }
                } else if !pairs.isEmpty {
                    let conditions = pairs.map { _ in "(source = ? AND name = ?)" }.joined(separator: " OR ")
                    let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE \(conditions) ORDER BY rowid", bind: { statement in
                        var index: Int32 = 1
                        for pair in pairs {
                            sqliteBindText(statement, index, pair.source)
                            sqliteBindText(statement, index + 1, pair.name)
                            index += 2
                        }
                    }, map: { statement in
                        (rowid: sqlite3_column_int64(statement, 26), item: foodItem(from: statement))
                    })
                    favoriteRows.append(contentsOf: rows)
                }
            }
            favoriteRows.sort { $0.rowid < $1.rowid }
            for (rowid, item) in favoriteRows where seenIDs.insert(item.id).inserted {
                seenRowIDs.insert(rowid)
                ordered.append(item)
            }
            // Patch 206 (W2-12): often-logged entries are
            // foodKeys, resolved exactly (barcode padding-
            // insensitive, else source:name) — never first-per-
            // name. A legacy name entry still resolves by name.
            let byName = itemsByNamesLocked(db: db, names: oftenLogged)
            for entry in oftenLogged {
                let resolved: FoodItem?
                if entry.contains(":") || entry.allSatisfy({ $0.isNumber }) {
                    resolved = lookupByFoodKeyLocked(db: db, key: entry)
                } else {
                    resolved = byName[entry]?.item
                }
                if let item = resolved, seenIDs.insert(item.id).inserted {
                    ordered.append(item)
                }
            }
            if ordered.count < 100 {
                let remaining = 100 - ordered.count
                let excludedRowIDs = seenRowIDs.sorted()
                let exclusion = excludedRowIDs.isEmpty ? "" : "WHERE rowid NOT IN (\(excludedRowIDs.map { _ in "?" }.joined(separator: ","))) "
                let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods \(exclusion)ORDER BY rowid LIMIT ?", bind: { statement in
                    var index: Int32 = 1
                    for rowid in excludedRowIDs {
                        sqliteBindInt64(statement, index, rowid)
                        index += 1
                    }
                    sqliteBindInt64(statement, index, Int64(remaining))
                }, map: { statement in
                    (rowid: sqlite3_column_int64(statement, 26), item: foodItem(from: statement))
                })
                for (_, item) in rows where seenIDs.insert(item.id).inserted {
                    ordered.append(item)
                }
            }
            return Array(ordered.prefix(100))
        } ?? []
    }

    /// The first bundled food whose barcode matches `code`, or
    /// `nil`. Comparison is on the GTIN-normalised form (see
    /// `normalizedBarcode`), via the indexed `barcode_norm`
    /// column — the same semantics as the old two-sided strip
    /// (the build verified `barcode_norm` equals
    /// `normalizedBarcode(barcode)` on all 500,000 rows).
    public static func lookupBarcode(_ code: String) -> FoodItem? {
        BundledSQLiteStore.withDatabase { db in
            lookupBarcodeLocked(db: db, code: code)
        }
    }

    private static func lookupBarcodeLocked(db: OpaquePointer, code: String) -> FoodItem? {
        // Patch 240: an 8-digit UPC-E scan (e.g. 04992903 from
        // the Dec 14, 2026 device console) is the zero-suppressed
        // form of a 12-digit UPC-A; the bundled rows carry the
        // long form, so try the expansion when the literal code
        // misses. EAN-8 codes are tried literally first and only
        // expand when they parse as UPC-E (number system 0/1).
        for candidate in barcodeLookupVariants(code) {
            let wanted = normalizedBarcode(candidate)
            guard !wanted.isEmpty else { continue }
            let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE barcode_norm = ? ORDER BY rowid LIMIT 1", bind: { sqliteBindText($0, 1, wanted) }, map: { foodItem(from: $0) })
            if let row = rows.first { return row }
        }
        return nil
    }

    /// The code as scanned, plus its UPC-E expansion when it
    /// is an 8-digit UPC-E (number system 0 or 1, six compressed
    /// digits, check digit). Pure, unit-testable.
    public static func barcodeLookupVariants(_ code: String) -> [String] {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let expanded = expandedUPCE(trimmed), expanded != trimmed else {
            return [trimmed]
        }
        return [trimmed, expanded]
    }

    /// UPC-E (8 digits) expanded to UPC-A (12 digits), or nil
    /// when the input is not UPC-E shaped. Zero-suppression
    /// rules keyed on the sixth compressed digit.
    public static func expandedUPCE(_ code: String) -> String? {
        let digits = Array(code)
        guard digits.count == 8, digits.allSatisfy(\.isNumber),
              digits[0] == "0" || digits[0] == "1" else { return nil }
        let ns = digits[0]
        let d = Array(digits[1...6])
        let check = digits[7]
        let manufacturer: [Character]
        let product: [Character]
        switch d[5] {
        case "0", "1", "2":
            manufacturer = [d[0], d[1], d[5], "0", "0"]
            product = ["0", "0", d[2], d[3], d[4]]
        case "3":
            manufacturer = [d[0], d[1], d[2], "0", "0"]
            product = ["0", "0", "0", d[3], d[4]]
        case "4":
            manufacturer = [d[0], d[1], d[2], d[3], "0"]
            product = ["0", "0", "0", "0", d[4]]
        default:
            manufacturer = [d[0], d[1], d[2], d[3], d[4]]
            product = ["0", "0", "0", "0", d[5]]
        }
        return String([ns] + manufacturer + product + [check])
    }

    /// A barcode in comparable form: surrounding whitespace
    /// removed and leading `0` padding stripped (GTINs are
    /// zero-padded to a fixed width; the significant digits
    /// are the suffix). An all-zero / empty input normalises
    /// to `""` and never matches. Pure, unit-tested.
    public static func normalizedBarcode(_ code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        var stripped = trimmed
        while stripped.hasPrefix("0") { stripped.removeFirst() }
        return stripped
    }

    /// Patch 419: one row by rowid (primary-key fetch).
    private static func foodRowLocked(
        db: OpaquePointer, rowid: Int64
    ) -> (rowid: Int64, item: FoodItem)? {
        sqliteQuery(
            db,
            sql: "SELECT \(foodColumns) FROM foods WHERE rowid = ?",
            bind: { sqlite3_bind_int64($0, 1, rowid) },
            map: { statement in
                (rowid: sqlite3_column_int64(statement, 26),
                 item: foodItem(from: statement))
            }
        ).first
    }

    /// Patch 419: first exact-name row via the sidecar
    /// index. Outer nil = index unavailable (caller falls
    /// back to the scan); inner nil = definitely no match.
    /// Candidates ascend by rowid, so the first verified
    /// match is the bundle-order first the scan returned.
    private static func firstIndexedNameLocked(
        db: OpaquePointer, name: String
    ) -> (rowid: Int64, item: FoodItem)?? {
        guard let candidates = ExactFoodIndex.nameCandidates(name)
        else { return nil }
        for rowid in candidates {
            if let row = foodRowLocked(db: db, rowid: rowid),
               row.item.name == name {
                return .some(row)
            }
        }
        return .some(nil)
    }

    /// Patch 419: first exact source+name row via the
    /// sidecar index; same nil convention as above.
    private static func firstIndexedSourceNameLocked(
        db: OpaquePointer, source: String, name: String
    ) -> (rowid: Int64, item: FoodItem)?? {
        guard let candidates = ExactFoodIndex.sourceNameCandidates(
            source: source, name: name)
        else { return nil }
        for rowid in candidates {
            if let row = foodRowLocked(db: db, rowid: rowid),
               row.item.source == source, row.item.name == name {
                return .some(row)
            }
        }
        return .some(nil)
    }

    /// The bundled entry a stored `foodKey` points at, or nil.
    /// A foodKey is a barcode when the food had one, else
    /// `"source:name"` (see `FoodItem.foodKey`). Used on the
    /// edit path (Patch 93.1, G1) to recover the catalog
    /// record's verified `unitWeightsGrams`. A barcode key
    /// matches the same product exactly; a source:name key
    /// matches source and name exactly. Custom and live-lookup
    /// foods that match no bundled record return nil — honestly
    /// weightless. Purged keys (no surviving row) return nil.
    public static func lookupByFoodKey(_ key: String) -> FoodItem? {
        BundledSQLiteStore.withDatabase { db in
            lookupByFoodKeyLocked(db: db, key: key)
        }
    }

    private static func lookupByFoodKeyLocked(db: OpaquePointer, key: String) -> FoodItem? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Patch 399: memoized (see exactNameCache). Barcode
        // keys are indexed and cheap, but caching them too
        // keeps one rule for every key form.
        if let cached = foodKeyCache[trimmed] { return cached }
        if foodKeyMisses.contains(trimmed) { return nil }
        let resolved = lookupByFoodKeyUncached(db: db, trimmedKey: trimmed)
        if let resolved {
            foodKeyCache[trimmed] = resolved
        } else {
            foodKeyMisses.insert(trimmed)
        }
        trimExactCachesIfNeeded()
        return resolved
    }

    private static func lookupByFoodKeyUncached(db: OpaquePointer, trimmedKey trimmed: String) -> FoodItem? {
        if let byBarcode = lookupBarcodeLocked(db: db, code: trimmed) { return byBarcode }
        let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        // Patch 206 (F180): a brand-form custom key resolves by
        // its name part like the legacy key did (no bundled row
        // carries the Custom food source, so this stays nil
        // there; the strip keeps the shape honest).
        let name = parts[1].split(separator: "|", maxSplits: 1).map(String.init).first ?? parts[1]
        // Patch 419: sidecar index first; scan is fallback.
        if let indexed = firstIndexedSourceNameLocked(
            db: db, source: parts[0], name: name) {
            return indexed?.item
        }
        let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE source = ? AND name = ? ORDER BY rowid LIMIT 1", bind: { statement in
            sqliteBindText(statement, 1, parts[0])
            sqliteBindText(statement, 2, name)
        }, map: { foodItem(from: $0) })
        return rows.first
    }

    /// The rewritten `source:name` key for a stored favorite key
    /// whose name part matches no bundled row exactly but folds
    /// to one (Patch 115 harvest normalization turned "Café"
    /// into "Cafe" in the database, while a favorite starred
    /// under the old JSON catalogue still carries the old
    /// spelling). Nil when no bundled row folds to the name:
    /// the key is then kept as-is by the migration (a custom or
    /// live-lookup food the database cannot adjudicate), never
    /// dropped on this evidence. Best effort: a name of only
    /// short tokens yields no FTS phrase hit and returns nil,
    /// the safe fallback. "Custom food" keys are never
    /// rewritten — no bundled row carries that source, so the
    /// query could not match one, but the guard states the
    /// invariant instead of relying on it.
    static func foldedFoodKey(for key: String) -> String? {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] != "Custom food" else { return nil }
        let folded = foldedSearchText(parts[1])
        guard !folded.isEmpty else { return nil }
        return BundledSQLiteStore.withDatabase { db in
            let rows = sqliteQuery(db, sql: "SELECT name FROM foods WHERE source = ? AND rowid IN (SELECT rowid FROM foods_fts WHERE foods_fts MATCH ?) ORDER BY rowid LIMIT 20", bind: { statement in
                sqliteBindText(statement, 1, parts[0])
                sqliteBindText(statement, 2, ftsPhraseMatch(column: "search_name", foldedQuery: folded))
            }, map: { sqliteColumnText($0, 0) })
            for name in rows.compactMap({ $0 }) where foldedSearchText(name) == folded {
                return "\(parts[0]):\(name)"
            }
            return nil
        }
    }

    /// First bundled row per name, in bundle (rowid) order, for
    /// the given names. One IN query, no full scan. Used by the
    /// Recents/paired paths, which resolve names, not the whole
    /// catalogue.
    public static func lookupItemsByNames(_ names: [String]) -> [String: FoodItem] {
        BundledSQLiteStore.withDatabase { db in
            Dictionary(
                itemsByNamesLocked(db: db, names: names).map { ($0.key, $0.value.item) },
                uniquingKeysWith: { first, _ in first }
            )
        } ?? [:]
    }

    private static func itemsByNamesLocked(db: OpaquePointer, names: [String]) -> [String: (rowid: Int64, item: FoodItem)] {
        let distinct = Array(Set(names))
        guard !distinct.isEmpty else { return [:] }
        // Patch 399: serve known names from the exact cache;
        // only unresolved names pay the scan, and the scan
        // returns first-per-name rows only (`MIN(rowid)`
        // grouped) instead of every duplicate match — the
        // top name alone has 287 rows.
        var byName: [String: (rowid: Int64, item: FoodItem)] = [:]
        var unresolved: [String] = []
        for name in distinct {
            if let cached = exactNameCache[name] {
                byName[name] = cached
            } else if !exactNameMisses.contains(name) {
                unresolved.append(name)
            }
        }
        guard !unresolved.isEmpty else { return byName }
        // Patch 419: sidecar index per name; the IN scan
        // below is only the missing-sidecar fallback.
        if ExactFoodIndex.isAvailable {
            for name in unresolved {
                if let indexed = firstIndexedNameLocked(db: db, name: name),
                   let row = indexed {
                    byName[name] = row
                    exactNameCache[name] = row
                } else {
                    exactNameMisses.insert(name)
                }
            }
            trimExactCachesIfNeeded()
            return byName
        }
        let placeholders = unresolved.map { _ in "?" }.joined(separator: ",")
        let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE rowid IN (SELECT MIN(rowid) FROM foods WHERE name IN (\(placeholders)) GROUP BY name) ORDER BY rowid", bind: { statement in
            for (offset, name) in unresolved.enumerated() {
                sqliteBindText(statement, Int32(offset + 1), name)
            }
        }, map: { statement in
            (name: sqliteColumnText(statement, 0) ?? "", rowid: sqlite3_column_int64(statement, 26), item: foodItem(from: statement))
        })
        for row in rows where byName[row.name] == nil {
            byName[row.name] = (rowid: row.rowid, item: row.item)
            exactNameCache[row.name] = (rowid: row.rowid, item: row.item)
        }
        for name in unresolved where byName[name] == nil {
            exactNameMisses.insert(name)
        }
        trimExactCachesIfNeeded()
        return byName
    }

    /// Patch 399: batch form of `lookupByFoodKey` — one
    /// scan resolves every `source:name` key (first row per
    /// pair), barcode keys stay on the index, and every
    /// result lands in the foodKey cache. Recents used to
    /// pay one 500,000-row scan per recent entry.
    public static func lookupItemsByFoodKeys(_ keys: [String]) -> [String: FoodItem] {
        BundledSQLiteStore.withDatabase { db in
            var resolved: [String: FoodItem] = [:]
            var pairs: [(key: String, source: String, name: String)] = []
            for key in Set(keys) {
                let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if let cached = foodKeyCache[trimmed] {
                    resolved[key] = cached
                    continue
                }
                if foodKeyMisses.contains(trimmed) { continue }
                if let byBarcode = lookupBarcodeLocked(db: db, code: trimmed) {
                    foodKeyCache[trimmed] = byBarcode
                    resolved[key] = byBarcode
                    continue
                }
                let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2 else {
                    foodKeyMisses.insert(trimmed)
                    continue
                }
                let name = parts[1].split(separator: "|", maxSplits: 1).map(String.init).first ?? parts[1]
                pairs.append((key: key, source: parts[0], name: name))
            }
            if !pairs.isEmpty, ExactFoodIndex.isAvailable {
                // Patch 419: sidecar index per pair.
                for pair in pairs {
                    let trimmedKey = pair.key.trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    if let indexed = firstIndexedSourceNameLocked(
                        db: db, source: pair.source, name: pair.name),
                       let row = indexed {
                        foodKeyCache[trimmedKey] = row.item
                        resolved[pair.key] = row.item
                    } else {
                        foodKeyMisses.insert(trimmedKey)
                    }
                }
            } else if !pairs.isEmpty {
                let conditions = pairs.map { _ in "(source = ? AND name = ?)" }.joined(separator: " OR ")
                let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE rowid IN (SELECT MIN(rowid) FROM foods WHERE \(conditions) GROUP BY source, name) ORDER BY rowid", bind: { statement in
                    var index: Int32 = 1
                    for pair in pairs {
                        sqliteBindText(statement, index, pair.source)
                        sqliteBindText(statement, index + 1, pair.name)
                        index += 2
                    }
                }, map: { statement in
                    (rowid: sqlite3_column_int64(statement, 26), item: foodItem(from: statement))
                })
                // Key rows back to their (source, name) pair
                // through the item itself: source + name is
                // exactly what the query matched on.
                var itemBySourceName: [String: FoodItem] = [:]
                for row in rows {
                    itemBySourceName["\(row.item.source):\(row.item.name)"] = row.item
                }
                for pair in pairs {
                    if let item = itemBySourceName["\(pair.source):\(pair.name)"] {
                        foodKeyCache[pair.key.trimmingCharacters(in: .whitespacesAndNewlines)] = item
                        resolved[pair.key] = item
                    } else {
                        foodKeyMisses.insert(pair.key.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
            trimExactCachesIfNeeded()
            return resolved
        } ?? [:]
    }

    /// Bundled resolutions for a set of history keys (paired-foods
    /// path): barcode resolutions first (indexed), then
    /// name-part resolutions (one IN query). Mirrors the old
    /// array-scan resolution order (barcode, then name) without
    /// loading the catalogue.
    public static func lookupItemsByKeys(_ keys: [String]) -> [FoodItem] {
        BundledSQLiteStore.withDatabase { db in
            lookupItemsByKeysLocked(db: db, keys: keys)
        } ?? []
    }

    private static func lookupItemsByKeysLocked(db: OpaquePointer, keys: [String]) -> [FoodItem] {
        var ordered: [FoodItem] = []
        var seenIDs = Set<String>()
        for key in keys where !key.contains(":") {
            if let item = lookupBarcodeLocked(db: db, code: key), seenIDs.insert(item.id).inserted {
                ordered.append(item)
            }
        }
        let nameParts = keys.map { key -> String in
            if let colon = key.firstIndex(of: ":") { return String(key[key.index(after: colon)...]) }
            return key
        }
        let byName = itemsByNamesLocked(db: db, names: nameParts)
        for name in nameParts {
            if let item = byName[name]?.item, seenIDs.insert(item.id).inserted {
                ordered.append(item)
            }
        }
        return ordered
    }

    /// Token search over the bundled database (Describe flow):
    /// every word of the query must appear in the food's name or
    /// brand, in any order. FTS5 + the short-token LIKE fallback
    /// (see `tieredFoodSearch`), ordered exactly as
    /// `tokenMatchingItems` ordered it: favorites first, then
    /// generics, then often-logged order, then alphabetical.
    /// `boost` is the recency/frequency hook (see `search`):
    /// log-count map, applied after favorites, before the
    /// generic tier. Callers that pass none keep the pre-117
    /// order exactly.
    public static func searchByTokens(
        _ query: String,
        favorites: Set<String>,
        oftenLogged: [String],
        boost: [String: Int]? = nil
    ) -> [FoodItem] {
        let folded = foldedSearchText(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let tokens = foldedQueryTokens(folded)
        guard !tokens.isEmpty else { return [] }
        return BundledSQLiteStore.withDatabase { db in
            // Patch 261: promotion terms once per search.
            let qualifiedPromotion = qualifiedPromotionTerms(favorites: favorites, oftenLogged: oftenLogged, boost: boost)
            // Patch 377: built lazily — since Patch 363 the
            // LIKE flavour is only used for short tokens.
            var unqualifiedCache: (terms: [String], binds: [TierFetchOrderBind])?
            func unqualifiedPromotion() -> (terms: [String], binds: [TierFetchOrderBind]) {
                if let unqualifiedCache { return unqualifiedCache }
                let built = unqualifiedPromotionTerms(favorites: favorites, oftenLogged: oftenLogged, boost: boost)
                unqualifiedCache = built
                return built
            }
            // Patch 206 (F185): capped fetches, promotion-ordered
            // like tiered search. The uncapped form materialized
            // every all-token match (18k+ rows for one broad
            // word) on the caller's actor before the 100 cap.
            var rows = fetchFoodTierFTS(
                db: db,
                match: ftsAndMatch(column: nil, tokens: tokens),
                cap: cappedFTSFetch(
                    promotion: qualifiedPromotion,
                    keepFirstSQL: tokens.map { _ in "(foods.search_name || ' ' || foods.search_brand) LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                    keepFirstBinds: tokens.map { "%" + likeEscaped($0) + "%" }
                )
            )
            // Patch 363: LIKE is a full-catalogue scan and
            // only earns its place for tokens under 3 scalars,
            // which the trigram FTS cannot see. With every
            // token at 3+, FTS and LIKE return the identical
            // set (verified on the shipped database), so the
            // scan is skipped.
            if tokens.contains(where: { $0.unicodeScalars.count < 3 }) {
                rows += fetchFoodTierLIKE(
                    db: db,
                    whereClause: tokens.map { _ in "(search_name || ' ' || search_brand) LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                    patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                    promotion: unqualifiedPromotion()
                )
            }
            var seen = Set<Int64>()
            var matched: [LightFoodRow] = []
            for row in rows where seen.insert(row.rowid).inserted {
                let haystack = row.searchName + " " + row.searchBrand
                if tokens.allSatisfy({ haystack.contains($0) }) { matched.append(row) }
            }
            guard !matched.isEmpty else { return [] }
            let oftenIndex: [String: Int] = Dictionary(
                oftenLogged.enumerated().map { ($0.element, $0.offset) },
                uniquingKeysWith: { first, _ in first }
            )
            // N-P3-4: GTIN-normalised favorite membership,
            // computed once per search call.
            let normalizedFavorites = normalizedFavoriteBarcodes(from: favorites)
            let canonicalBoostMap = canonicalBoost(boost)
            // Patch 139 (F97): sort the LIGHT rows with exactly
            // the comparator below — it reads only light
            // columns (foodKey from barcode/source/name, brand,
            // name) — and materialize full rows, including the
            // `unitWeightsGrams` JSON parse, only for the
            // displayed 100. Patch 206 (F185): the fetches are
            // now capped and promotion-ordered (favorites/boost/
            // often-logged first), so a broad description no
            // longer materializes its whole match set; rows that
            // can reach the displayed 100 sort to the front of
            // the fetch. Flagged: the candidate set is bounded
            // where it was exhaustive.
            // Patch 261: decorate-sort — ranking keys computed
            // ONCE per row. The comparator previously rebuilt
            // both foodKeys, favorite membership, boost/often
            // lookups, and the generic-brand trim/lowercase on
            // EVERY comparison. Patch 680: plain generic exact
            // after favorites (Patch 258 preserved), ahead of
            // branded exact rows and boost; identical-display
            // rows dedupe after the sort, best twin kept.
            struct Decorated {
                let row: LightFoodRow
                let isFavorite: Bool
                let boost: Int
                let often: Int
                let isExact: Bool
                let isGeneric: Bool
            }
            let decorated = matched.map { row -> Decorated in
                let key = foodKeyForRow(barcode: row.barcode, source: row.source, name: row.name)
                return Decorated(
                    row: row,
                    isFavorite: isFavoriteKey(key, favorites: favorites, normalizedFavoriteBarcodes: normalizedFavorites),
                    boost: canonicalBoostMap[key] ?? 0,
                    often: oftenIndex[key] ?? oftenIndex[row.name] ?? Int.max,
                    isExact: row.searchName == folded,
                    isGeneric: isGenericBrand(row.brand)
                )
            }
            let ordered = decorated.sorted { a, b in
                if a.isFavorite != b.isFavorite { return a.isFavorite }
                if a.isFavorite && b.isFavorite {
                    if a.boost != b.boost { return a.boost > b.boost }
                    if a.often != b.often { return a.often < b.often }
                }
                let aPlain = a.isExact && a.isGeneric
                let bPlain = b.isExact && b.isGeneric
                if aPlain != bPlain { return aPlain }
                if a.isExact != b.isExact { return a.isExact }
                if a.boost != b.boost { return a.boost > b.boost }
                if a.isGeneric != b.isGeneric { return a.isGeneric }
                if a.often != b.often { return a.often < b.often }
                return a.row.name.localizedCaseInsensitiveCompare(b.row.name) == .orderedAscending
            }.map(\.row)
            let deduped = dedupedByDisplayKey(ordered) { row in
                foodDisplayDedupeKey(name: row.name, brand: row.brand, serving: row.serving, servingUnit: row.servingUnit, calories: row.calories, protein: row.protein)
            }
            return fetchFoodItems(db: db, rowids: deduped.prefix(100).map(\.rowid))
        } ?? []
    }
}

/// Diacritic- and case-folded text for search matching, so
/// "cafe" finds "Café" and "YOGURT" finds "yogurt". Folding is
/// done once per string (at index build time / query time), never
/// per item per keystroke.
func normalizedSearchText(_ text: String) -> String {
    text.folding(options: .diacriticInsensitive, locale: nil).lowercased()
}

/// Whether a food counts as generic for search ranking. The marker
/// is the one the data actually carries: generic rows carry brand
/// "Generic". The comparison is
/// trimmed and case-insensitive so a " generic " variant would still
/// match. A missing or blank brand (possible only for constructed
/// items — custom foods and live-lookup items, whose brand is
/// optional) means the food is unbranded, and is treated the same
/// way. The `source` field carries no generic flag and is not used.
func isGenericFood(_ item: FoodItem) -> Bool {
    isGenericBrand(item.brand)
}

/// The generic test on a bare brand value: the brand half of
/// `isGenericFood`, shared with the light-row sort in
/// `searchByTokens` (Patch 139) so the two cannot drift.
func isGenericBrand(_ brand: String?) -> Bool {
    guard let brand = brand?.trimmingCharacters(in: .whitespacesAndNewlines), !brand.isEmpty else {
        return true
    }
    return brand.lowercased() == "generic"
}

/// Patch 680: the plain generic exact-name row — folded
/// name exactly the query AND no real brand (blank or
/// "Generic"). Typing "water" / "coffee" / "chicken
/// breast" means the plain thing; branded exact-name rows
/// (168 exact "Water" drinks, 99 of them unbranded
/// duplicates; 227 "Chicken breast" foods) buried it by
/// bundle order / boost. This row ranks first within the
/// strong matches, AFTER favorites (Patch 258 preserved:
/// a starred strong match still leads), ahead of branded
/// exact rows and ahead of log-count boost.
func isPlainGenericExact(foldedName: String, foldedQuery: String, brand: String?) -> Bool {
    !foldedQuery.isEmpty && foldedName == foldedQuery && isGenericBrand(brand)
}

/// Patch 721: branded exact-name wall diversification.
/// Some plain food words have NO plain generic exact row
/// in the catalogue at all — "chicken" has 35 exact rows
/// and every one is branded, "rice" 27/27, "shrimp"
/// 57/57 (checked against the bundled database Jan 1,
/// 2027) — so Patch 680's plain-generic-exact rule can
/// never fire for them and the exact-name pin fills the
/// whole first screen (for "chicken", plain "Chicken
/// breast" sat past row 500: 35 exact + 541 alphabetical
/// prefix rows ahead of it, outside the 100 cap). The
/// data gap is real and enrichment is still owed; this
/// is the ranking-side mitigation, bounded so the
/// settled rules survive:
///
/// - Single-word queries only. A multi-word query
///   ("chicken breast", "Burger King Whopper") is
///   specific intent: the exact pin is untouched.
/// - Only when NO plain generic exact row exists in the
///   strong matches (otherwise Patch 680 already tops
///   the list) AND more than `wallThreshold` branded
///   exact rows crowd the strong group. A short wall
///   (banana 9, potato 8) is left exactly as before.
/// - Favorites are never moved and never count toward
///   the cap (Patch 258: starred strong matches lead);
///   weak/fuzzy rows never count and are never lifted
///   (strong before fuzzy, Patch 217).
/// - After the first `brandedExactCap` branded exact
///   rows, up to `plainInsertLimit` plain generic
///   prefix rows ("chicken breast", "chicken tenders",
///   "chicken broth") are interleaved, one per distinct
///   name, in the caller's priority order; every other
///   row keeps its ranked position, and no row is
///   removed — the rest of the wall resumes right after
///   the inserts. The engine picks candidates by
///   catalogue name frequency (how many rows carry that
///   exact name — the common form of the food); the
///   view-layer merge re-applies the same interleave in
///   origin order so customs/fatsecret blending cannot
///   rebuild the wall.
enum ExactWallDiversification {
    static let brandedExactCap = 5
    static let wallThreshold = 10
    static let plainInsertLimit = 3
}

func exactWallDiversifiedOrder<Element>(
    _ items: [Element],
    foldedQuery: String,
    foldedName: (Element) -> String,
    brand: (Element) -> String?,
    isFavorite: (Element) -> Bool,
    isWeak: (Element) -> Bool,
    plainCandidateIndices: [Int]
) -> [Element] {
    guard !foldedQuery.isEmpty, !foldedQuery.contains(" ") else { return items }
    func isPlainExact(_ item: Element) -> Bool {
        !isWeak(item) && isPlainGenericExact(
            foldedName: foldedName(item), foldedQuery: foldedQuery, brand: brand(item))
    }
    func isBrandedExact(_ item: Element) -> Bool {
        !isWeak(item) && !isFavorite(item)
            && foldedName(item) == foldedQuery && !isGenericBrand(brand(item))
    }
    guard !items.contains(where: isPlainExact),
          items.filter(isBrandedExact).count > ExactWallDiversification.wallThreshold
    else { return items }
    // Plain generic prefix candidates, one per distinct
    // folded name, in the caller's priority order.
    var seenNames = Set<String>()
    var candidateIndices: [Int] = []
    for index in plainCandidateIndices {
        guard items.indices.contains(index) else { continue }
        let item = items[index]
        let name = foldedName(item)
        guard !isWeak(item), !isFavorite(item), isGenericBrand(brand(item)),
              name.hasPrefix(foldedQuery + " "),
              seenNames.insert(name).inserted
        else { continue }
        candidateIndices.append(index)
        if candidateIndices.count == ExactWallDiversification.plainInsertLimit { break }
    }
    guard !candidateIndices.isEmpty else { return items }
    let candidateSet = Set(candidateIndices)
    var diversified: [Element] = []
    diversified.reserveCapacity(items.count)
    var brandedExactSeen = 0
    var inserted = false
    for (index, item) in items.enumerated() where !candidateSet.contains(index) {
        diversified.append(item)
        if isBrandedExact(item) {
            brandedExactSeen += 1
            if brandedExactSeen == ExactWallDiversification.brandedExactCap, !inserted {
                diversified.append(contentsOf: candidateIndices.map { items[$0] })
                inserted = true
            }
        }
    }
    // The threshold guard guarantees the cap is reached;
    // if a future caller breaks that, keep every row.
    if !inserted {
        diversified.append(contentsOf: candidateIndices.map { items[$0] })
    }
    return diversified
}

/// Patch 680: identical-display dedupe key for a food row.
/// Display is what the search row actually shows — name,
/// brand subline, whole Cal / P, serving amount + unit —
/// folded, so "Water" / "water" and "Café" / "Cafe"
/// collapse, while a row differing in any shown value
/// (brand, serving, calories) is a different row and
/// stays. Dedupe always runs AFTER ranking, keeping the
/// best-ranked twin (favorite / boosted / plain first).
func foodDisplayDedupeKey(name: String, brand: String?, serving: Double, servingUnit: String, calories: Double, protein: Double) -> String {
    [foldedSearchText(name), foldedSearchText(brand ?? ""),
     String(serving), foldedSearchText(servingUnit),
     String(calories.rounded()), String(protein.rounded())]
        .joined(separator: "|")
}

/// Patch 680: identical-display dedupe key for a drink
/// row — name, brand, category (the subtitle shows brand
/// and category), default ounces — folded, as above.
func drinkDisplayDedupeKey(name: String, brand: String?, category: String?, amountOz: Double) -> String {
    [foldedSearchText(name), foldedSearchText(brand ?? ""),
     foldedSearchText(category ?? ""), String(amountOz)]
        .joined(separator: "|")
}

/// Patch 680: first occurrence per display key, order
/// otherwise untouched. Callers rank first, so the kept
/// twin is the best-ranked one.
func dedupedByDisplayKey<Element>(_ items: [Element], key: (Element) -> String) -> [Element] {
    var seen = Set<String>()
    return items.filter { seen.insert(key($0)).inserted }
}

/// One food item with its precomputed folded search text. Built
/// for a candidate list (`rankSearchIndex`, tests) so matching
/// runs `contains` over stored strings only.
struct IndexedFood {
    let item: FoodItem
    /// Folded + lowercased name.
    let name: String
    /// Folded + lowercased brand ("" when the brand is nil).
    let brand: String
    /// `"\(name) \(brand)"`, for all-tokens-in-name-or-brand checks.
    let haystack: String

    init(item: FoodItem) {
        self.item = item
        // Patch 206 (W2-15): bundled fold, matching
        // `descriptionTokens`.
        self.name = foldedSearchText(item.name)
        self.brand = foldedSearchText(item.brand ?? "")
        self.haystack = "\(name) \(brand)"
    }
}

/// Shared token-match ranking (Patch 99): one rule for food and
/// exercise search, so a query finds its target however the words
/// are ordered ("barbell squat" finds "Barbell Back Squat").
/// Ranks mirror `rankSearchIndex` exactly — the two must stay in
/// sync: 0 exact folded name, 1 folded-name prefix, 2 every token
/// in the folded name, 3 every token in the folded haystack, 4 the
/// whole folded query as a substring of name or haystack (the
/// stopword-only fallback). Nil when nothing matches.
/// `rankSearchIndex` keeps its own pre-folded fast path over the
/// 23k-entry index and does NOT call this (re-folding per entry
/// per keystroke would defeat the precomputation); this helper
/// serves the small exercise lists, where folding cost is trivial.
/// Pure and testable without the bundle.
func searchMatchRank(name: String, haystack: String, query: String, tokens: [String]) -> Int? {
    // Patch 206 (W2-15): bundled fold throughout, matching
    // `descriptionTokens` (exercise search shares this rank).
    let q = foldedSearchText(query)
    guard !q.isEmpty else { return nil }
    let foldedName = foldedSearchText(name)
    let foldedHaystack = foldedSearchText(haystack)
    if foldedName == q { return 0 }
    if foldedName.hasPrefix(q) { return 1 }
    if !tokens.isEmpty, tokens.allSatisfy({ foldedName.contains($0) }) { return 2 }
    if !tokens.isEmpty, tokens.allSatisfy({ foldedHaystack.contains($0) }) { return 3 }
    if foldedName.contains(q) || foldedHaystack.contains(q) { return 4 }
    return nil
}

/// Ranked matches over a prebuilt index (capped at 100).
///
/// Ranks: exact name, then name starts-with, then every query
/// token in the name, then every token in name+brand, then the
/// whole query as a substring of name or brand (the stopword-only
/// fallback: tokenization drops stopwords, so a query of only
/// stopwords still matches "with" names the old way). Token
/// matching means word order does not matter: "chicken breast
/// grilled" finds "Grilled Chicken Breast".
///
/// Within a rank: favorites first, then often-logged order, then
/// alphabetical on the folded name with plain `<` — the names are
/// already folded, so no locale-aware comparator runs per
/// comparison (the old `localizedCaseInsensitiveCompare` sort
/// over 1,500+ matches was the main-thread cost). An empty query
/// returns []: `hasPrefix("")`/`contains("")` are true for every
/// string, so the guard is load-bearing, not cosmetic.
/// Pure over the given index (no bundle access) so it is testable
/// without the database; the production search (`FoodDatabase.search`)
/// tiers in SQL and sorts with the same comparator shape.
func rankSearchIndex(_ index: [IndexedFood], query: String, favorites: Set<String>, oftenLogged: [String]) -> [FoodItem] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let q = foldedSearchText(trimmed)
    guard !q.isEmpty else { return [] }
    let tokens = descriptionTokens(trimmed)
    let oftenIndex: [String: Int] = Dictionary(
        oftenLogged.enumerated().map { ($0.element, $0.offset) },
        uniquingKeysWith: { first, _ in first }
    )
    struct Ranked {
        let item: FoodItem
        let rank: Int
        let sortName: String
        let favorite: Bool
        let plainGenericExact: Bool
        let often: Int
    }
    var ranked: [Ranked] = []
    ranked.reserveCapacity(index.count)
    for entry in index {
        let rank: Int
        if entry.name == q {
            rank = 0
        } else if entry.name.hasPrefix(q) {
            rank = 1
        } else if !tokens.isEmpty, tokens.allSatisfy({ entry.name.contains($0) }) {
            rank = 2
        } else if !tokens.isEmpty, tokens.allSatisfy({ entry.haystack.contains($0) }) {
            rank = 3
        } else if entry.name.contains(q) || entry.brand.contains(q) {
            rank = 4
        } else {
            continue
        }
        ranked.append(Ranked(
            item: entry.item,
            rank: rank,
            sortName: entry.name,
            favorite: favorites.contains(entry.item.foodKey),
            plainGenericExact: isPlainGenericExact(foldedName: entry.name, foldedQuery: q, brand: entry.item.brand),
            often: oftenIndex[entry.item.foodKey] ?? oftenIndex[entry.item.name] ?? Int.max
        ))
    }
    ranked.sort {
        if $0.rank != $1.rank { return $0.rank < $1.rank }
        if $0.favorite != $1.favorite { return $0.favorite }
        // Patch 680: plain generic exact tops its rank
        // after favorites, ahead of branded exact rows.
        if $0.plainGenericExact != $1.plainGenericExact { return $0.plainGenericExact }
        if $0.often != $1.often { return $0.often < $1.often }
        return $0.sortName < $1.sortName
    }
    // Patch 680: identical-display rows show once.
    let deduped = dedupedByDisplayKey(ranked.map(\.item)) { item in
        foodDisplayDedupeKey(name: item.name, brand: item.brand, serving: item.serving, servingUnit: item.servingUnit, calories: item.calories, protein: item.protein)
    }
    return Array(deduped.prefix(100))
}

/// Words of a free-text food description, for token matching:
/// lowercased, split on non-alphanumerics, with small joining
/// words dropped (they carry no food meaning and would make an
/// all-words match fail on "chicken with rice"). Assistant-chosen
/// stopword set, flagged: and, or, with, the, a, an, of, for.
/// An "or" query ("chicken or beef") is therefore read as "both
/// words", not as either/or — the Describe copy states the
/// all-words rule so the behaviour is not misread.
func descriptionTokens(_ query: String) -> [String] {
    let stopwords: Set<String> = ["and", "or", "with", "the", "a", "an", "of", "for"]
    // Patch 206 (W2-15): the bundled fold (ß→ss, ø→o, æ→ae…),
    // not diacritic-only folding, so custom-food matching and
    // Describe tokens fold exactly like catalogue search.
    return foldedSearchText(query)
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty && !stopwords.contains($0) }
}

/// Whether every token appears (as a substring) in the food's
/// name or brand. Substring matching, so "egg" finds "Eggs" and
/// "grilled" finds "Grilled" regardless of word order.
func matchesDescriptionTokens(name: String, brand: String?, tokens: [String]) -> Bool {
    guard !tokens.isEmpty else { return false }
    let haystack = foldedSearchText("\(name) \(brand ?? "")")
    return tokens.allSatisfy { haystack.contains($0) }
}

/// Items matching all description tokens, ordered by the user's
/// search ranking: favorites first, then generics, then
/// everything else; within a tier, often-logged (in the order
/// given), then alphabetical by name.
/// Pure over the given items (no bundle access) so it is testable
/// without the database; the production Describe search
/// (`FoodDatabase.searchByTokens`) tiers in SQL and sorts with
/// the same comparator.
func tokenMatchingItems(_ items: [FoodItem], query: String, favorites: Set<String>, oftenLogged: [String]) -> [FoodItem] {
    let tokens = descriptionTokens(query)
    guard !tokens.isEmpty else { return [] }
    let oftenIndex: [String: Int] = Dictionary(
        oftenLogged.enumerated().map { ($0.element, $0.offset) },
        uniquingKeysWith: { first, _ in first }
    )
    let matched = items.filter { matchesDescriptionTokens(name: $0.name, brand: $0.brand, tokens: tokens) }
    let foldedQuery = foldedSearchText(query.trimmingCharacters(in: .whitespacesAndNewlines))
    let sorted = matched.sorted {
        let aFav = favorites.contains($0.foodKey)
        let bFav = favorites.contains($1.foodKey)
        if aFav != bFav { return aFav }
        // Patch 680: plain generic exact after favorites,
        // ahead of the generic tier and branded exact rows.
        let aPlain = isPlainGenericExact(foldedName: foldedSearchText($0.name), foldedQuery: foldedQuery, brand: $0.brand)
        let bPlain = isPlainGenericExact(foldedName: foldedSearchText($1.name), foldedQuery: foldedQuery, brand: $1.brand)
        if aPlain != bPlain { return aPlain }
        let aGeneric = isGenericFood($0)
        let bGeneric = isGenericFood($1)
        if aGeneric != bGeneric { return aGeneric }
        // Patch 206 (W2-12): often-logged entries are foodKeys;
        // the name lookup remains only for legacy/test callers
        // that still pass names.
        let aOften = oftenIndex[$0.foodKey] ?? oftenIndex[$0.name] ?? Int.max
        let bOften = oftenIndex[$1.foodKey] ?? oftenIndex[$1.name] ?? Int.max
        if aOften != bOften { return aOften < bOften }
        return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
    }
    // Patch 680: identical-display rows show once.
    return Array(dedupedByDisplayKey(sorted) { item in
        foodDisplayDedupeKey(name: item.name, brand: item.brand, serving: item.serving, servingUnit: item.servingUnit, calories: item.calories, protein: item.protein)
    }.prefix(100))
}

// MARK: - Tiered FTS5 search (Patch 115)

/// One light catalogue row for tier collection: the folded search
/// columns the tier filters read, plus the sort inputs (barcode for
/// the favorite check, name for often-logged order). Full rows are
/// fetched only for the rows that survive tiering (see
/// `fetchFoodItems`), so a broad query never maps 500,000
/// `unitWeightsGrams` JSON values to find its top 100.
private struct LightFoodRow {
    let rowid: Int64
    let searchName: String
    let searchBrand: String
    let brand: String?
    let barcode: String?
    let source: String
    let name: String
    /// Patch 680: shown serving + Cal/P ride the light row
    /// so identical-display dedupe can run on the ranked
    /// light rows, before full rows are fetched.
    let serving: Double
    let servingUnit: String
    let calories: Double
    let protein: Double
    /// FTS5 bm25 rank, only for fuzzy-tier rows (lower is better).
    var rank: Double = 0
}

/// The favorite key for a catalogue row: barcode when non-empty,
/// else "source:name" — exactly `FoodItem.foodKey`, canonical
/// barcode included (Patch 206, F180; whitespace-only barcodes
/// count as present here, matching that formula verbatim).
private func foodKeyForRow(barcode: String?, source: String, name: String) -> String {
    if let barcode, !barcode.isEmpty { return canonicalFoodKey(barcode) }
    return "\(source):\(name)"
}

/// Barcode favorite keys in GTIN-normalised form (N-P3-4, Patch
/// 137): a favorite stored under one zero-padding lifts the row
/// stored under another. All-zero/whitespace-only keys normalise
/// to `""` and are dropped, never bound (an empty normalised
/// form must never match).
private func normalizedFavoriteBarcodes(from favorites: Set<String>) -> Set<String> {
    Set(favorites.filter { !$0.contains(":") }.map { FoodDatabase.normalizedBarcode($0) }.filter { !$0.isEmpty })
}

/// Favorite membership for one key (N-P3-4, Patch 137): exact
/// membership first, so every currently-matching favorite still
/// matches; GTIN-normalised membership added, so a favorite
/// stored under one padding lifts the row stored under another.
/// `source:name` keys match exactly only — normalisation applies
/// to bare barcodes, never to a name part.
private func isFavoriteKey(_ key: String, favorites: Set<String>, normalizedFavoriteBarcodes: Set<String>) -> Bool {
    if favorites.contains(key) { return true }
    guard !key.contains(":") else { return false }
    let normalized = FoodDatabase.normalizedBarcode(key)
    return !normalized.isEmpty && normalizedFavoriteBarcodes.contains(normalized)
}

/// Patch 206 (F180): the CANONICAL food key. A bare numeric
/// barcode loses its leading zeros (GTIN padding: the scanned
/// "0024126018312" and the catalogue's "24126018312" are one
/// food, and custom units / last-used / boost / favorites must
/// follow it across both spellings — before 206 only favorites
/// normalized). Everything else passes through verbatim:
/// "source:name", the custom brand form
/// "Custom food:<name>|<brand>", and non-numeric barcodes
/// (including whitespace-only, matching `FoodItem.foodKey`).
func canonicalFoodKey(_ key: String) -> String {
    let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.contains(":"),
          trimmed.allSatisfy({ $0.isNumber }) else { return key }
    let normalized = FoodDatabase.normalizedBarcode(trimmed)
    return normalized.isEmpty ? key : normalized
}

/// The legacy custom-food key (pre-206): name only, no brand.
/// Two same-name custom foods shared it; it stays READABLE
/// forever so stored units/favorites under it are never
/// orphaned, but new writes use the brand form when a brand
/// exists.
func legacyCustomFoodKey(name: String) -> String { "Custom food:\(name)" }

/// The legacy name-only key a brand-form custom key falls back
/// to, or nil for any other key shape.
func legacyCustomName(of key: String) -> String? {
    let prefix = "Custom food:"
    guard key.hasPrefix(prefix), let bar = key.lastIndex(of: "|") else { return nil }
    return String(key[..<bar])
}

/// Whether two stored keys name the same food (Patch 206,
/// F180): exact, canonical-equal (barcode padding), or a
/// legacy custom name-only key against its brand form. Used
/// for favorite membership and store lookups so nothing
/// written before 206 stops matching.
func foodKeysAreEquivalent(_ lhs: String, _ rhs: String) -> Bool {
    if lhs == rhs { return true }
    if canonicalFoodKey(lhs) == canonicalFoodKey(rhs) { return true }
    return legacyCustomName(of: lhs) == rhs || legacyCustomName(of: rhs) == lhs
}

/// Stored keys equivalent to `foodKey`, best first (Patch 206,
/// F180): exact, then canonical, then the legacy custom form,
/// then any other equivalent spelling sorted for determinism.
/// Read paths merge in this order; nothing is deleted on read.
func equivalentStoredKeys(for foodKey: String, in storedKeys: some Collection<String>) -> [String] {
    let canonical = canonicalFoodKey(foodKey)
    let legacy = legacyCustomName(of: foodKey)
    return storedKeys
        .filter { foodKeysAreEquivalent($0, foodKey) }
        .sorted { a, b in
            func rank(_ key: String) -> Int {
                if key == foodKey { return 0 }
                if key == canonical { return 1 }
                if key == legacy { return 2 }
                return 3
            }
            let (ra, rb) = (rank(a), rank(b))
            return ra != rb ? ra < rb : a < b
        }
}

/// Boost map with keys canonicalized and counts merged
/// (Patch 206, F180): entries logged under either barcode
/// padding boost the one catalogue row.
func canonicalBoost(_ boost: [String: Int]?) -> [String: Int] {
    guard let boost else { return [:] }
    var merged: [String: Int] = [:]
    for (key, count) in boost {
        merged[canonicalFoodKey(key), default: 0] += count
    }
    return merged
}

extension FoodDatabase {

    /// Light-column list for tier fetches, in `lightFoodRow(from:)`
    /// order: 0 rowid, 1 search_name, 2 search_brand, 3 brand,
    /// 4 barcode, 5 source, 6 name, 7 serving, 8 servingUnit,
    /// 9 calories, 10 protein (Patch 680 display fields).
    private static let lightFoodColumns = "rowid, search_name, search_brand, brand, barcode, source, name, serving, servingUnit, calories, protein"

    private static func lightFoodRow(from statement: OpaquePointer) -> LightFoodRow? {
        LightFoodRow(
            rowid: sqlite3_column_int64(statement, 0),
            searchName: sqliteColumnText(statement, 1) ?? "",
            searchBrand: sqliteColumnText(statement, 2) ?? "",
            brand: sqliteColumnText(statement, 3),
            barcode: sqliteColumnText(statement, 4),
            source: sqliteColumnText(statement, 5) ?? "",
            name: sqliteColumnText(statement, 6) ?? "",
            serving: sqlite3_column_double(statement, 7),
            servingUnit: sqliteColumnText(statement, 8) ?? "",
            calories: sqlite3_column_double(statement, 9),
            protein: sqlite3_column_double(statement, 10)
        )
    }

    private static func lightFoodRowWithRank(from statement: OpaquePointer) -> LightFoodRow? {
        guard var row = lightFoodRow(from: statement) else { return nil }
        row.rank = sqlite3_column_double(statement, 11)
        return row
    }

    /// Patch 139 (N-P3-2): FTS tier fetches are bounded at the same
    /// 5,000 rows as the LIKE side (`fetchFoodTierLIKE`). A broad
    /// query's FTS tiers return tens of thousands of light rows
    /// today (measured on the widened database: 21,325 rows for
    /// one "chocolate" tier; 99,469 light rows for the whole
    /// search), all gathered and sorted to fill 100 slots.
    private static let tierFetchLimit = 5000

    /// One bound value in a capped FTS fetch's ORDER BY: text binds
    /// in placeholder order, counts as integers.
    private enum TierFetchOrderBind {
        case text(String)
        case int(Int64)
    }

    /// The ORDER BY of a capped FTS tier fetch (Patch 139): the
    /// fragments, in order, plus the values bound after the MATCH
    /// text, in placeholder order. The LIMIT is `tierFetchLimit`.
    private struct CappedFTSFetch {
        let orderBy: String
        let binds: [TierFetchOrderBind]
    }

    /// Builds the capped-fetch ordering for one tiered-search tier
    /// (Patch 139, N-P3-2). The order is the merged sort's
    /// promotion order — favorites (exact foodKey, then the
    /// GTIN-normalised barcode form), log-count boost highest
    /// first, often-logged membership — then the tier's keep
    /// predicate first (`keepFirstSQL`, the SQL form of the
    /// `keep` check the caller applies in Swift), then folded
    /// name, then rowid. A row that can reach the merged top 100
    /// therefore ranks near the top of its tier's fetch: every
    /// row ahead of it in this order either precedes it in the
    /// merged sort or fails the keep check, and the keep rows
    /// ahead of it in folded-name order are the ones the merged
    /// sort puts ahead of it. The cap truncates only rows that
    /// cannot reach the top 100 (measured: the worst top-100 row
    /// ranks 206th in its tier's fetch across the probe, broad,
    /// typo, gibberish, boost-sim, and adversarial-boost sets —
    /// see the companion). The rowid tail keeps the fetch order
    /// deterministic and equal to the uncapped order for rows
    /// tied on every earlier term, so the merged sort's sequence
    /// tiebreak is unchanged.
    /// The promotion ORDER BY terms shared by every bounded
    /// fetch (Patch 206, W2-11): favorites (exact foodKey, then
    /// GTIN-normalised barcode), log-count boost highest first
    /// (canonical keys), often-logged membership by foodKey
    /// (Patch 206, W2-12; a legacy name entry still matches by
    /// name). Before 206 the fuzzy fetch ordered by rank alone
    /// and the LIKE fetch by barcode-favorite/name/rowid, so a
    /// favorited or most-logged row beyond the cap never
    /// reached the merged sort — the user's own foods could be
    /// truncated away. `keyExpression`/`barcodeNormExpression`/
    /// `nameExpression` let the FTS joins (qualified) and the
    /// LIKE fetch (unqualified) share one builder.
    private static func promotionOrderTerms(
        favorites: Set<String>,
        oftenLogged: [String],
        boost: [String: Int]?,
        keyExpression: String,
        barcodeNormExpression: String,
        barcodeExpression: String,
        nameExpression: String
    ) -> (terms: [String], binds: [TierFetchOrderBind]) {
        var orderTerms: [String] = []
        var binds: [TierFetchOrderBind] = []
        // Patch 261: each set sorted ONCE (was twice per build,
        // and the build ran per tier fetch — see callers, which
        // now build terms once per search).
        let sortedFavorites = favorites.sorted()
        let sortedNormalized = normalizedFavoriteBarcodes(from: favorites).sorted()
        if !sortedFavorites.isEmpty || !sortedNormalized.isEmpty {
            var conditions: [String] = []
            if !sortedFavorites.isEmpty {
                conditions.append("\(keyExpression) IN (\(sortedFavorites.map { _ in "?" }.joined(separator: ",")))")
                binds += sortedFavorites.map { TierFetchOrderBind.text($0) }
            }
            if !sortedNormalized.isEmpty {
                conditions.append("\(barcodeExpression) <> '' AND \(barcodeNormExpression) IN (\(sortedNormalized.map { _ in "?" }.joined(separator: ",")))")
                binds += sortedNormalized.map { TierFetchOrderBind.text($0) }
            }
            orderTerms.append("CASE WHEN (\(conditions.joined(separator: " OR "))) THEN 0 ELSE 1 END")
        }
        let canonicalBoostMap = canonicalBoost(boost)
        if !canonicalBoostMap.isEmpty {
            // Patch 261: boost CASE capped to the top 200
            // entries by count (key-ascending tiebreak). The
            // CASE is evaluated per candidate row in SQL and
            // its text/binds grew with the whole log history.
            // Rows beyond the top 200 lose only the SQL
            // fetch-cap promotion; the Swift merged sort still
            // boosts them at full strength if fetched.
            let topBoost = canonicalBoostMap
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(200)
            var whens: [String] = []
            for (key, count) in topBoost {
                whens.append("WHEN ? THEN ?")
                binds.append(TierFetchOrderBind.text(key))
                binds.append(TierFetchOrderBind.int(Int64(count)))
            }
            // Canonical boost keys match the row's normalised
            // barcode or its source:name key (Patch 206, F180).
            // Patch 210: the outer CASE keyword is load-bearing —
            // without it the term is a syntax error, every tier
            // fetch fails at prepare, and local food search
            // returns empty for any user with log history (the
            // boost map is non-empty). Proven against the real
            // database Dec 13, 2026 (user video: live results
            // only, local catalogue silent since Patch 206).
            orderTerms.append("(CASE (CASE WHEN \(barcodeExpression) <> '' THEN \(barcodeNormExpression) ELSE \(keyExpression) END) \(whens.joined(separator: " ")) ELSE 0 END) DESC")
        }
        if !oftenLogged.isEmpty {
            let placeholders = oftenLogged.map { _ in "?" }.joined(separator: ",")
            orderTerms.append("CASE WHEN \(keyExpression) IN (\(placeholders)) OR (\(barcodeExpression) <> '' AND \(barcodeNormExpression) IN (\(placeholders))) OR \(nameExpression) IN (\(placeholders)) THEN 0 ELSE 1 END")
            binds += oftenLogged.map { TierFetchOrderBind.text($0) }
            binds += oftenLogged.map { TierFetchOrderBind.text(canonicalFoodKey($0)) }
            binds += oftenLogged.map { TierFetchOrderBind.text($0) }
        }
        return (orderTerms, binds)
    }

    /// Patch 261: promotion terms built ONCE per search, in
    /// the two expression flavours the fetches need (FTS joins
    /// qualify with `foods.`; the LIKE fetch is unqualified).
    /// Before, every tier fetch rebuilt them — sorting
    /// favorites, canonicalizing the whole boost map, and
    /// emitting its CASE — up to ~8 times per search.
    private static func qualifiedPromotionTerms(
        favorites: Set<String>, oftenLogged: [String], boost: [String: Int]?
    ) -> (terms: [String], binds: [TierFetchOrderBind]) {
        promotionOrderTerms(
            favorites: favorites, oftenLogged: oftenLogged, boost: boost,
            keyExpression: "CASE WHEN foods.barcode <> '' THEN foods.barcode ELSE foods.source || ':' || foods.name END",
            barcodeNormExpression: "foods.barcode_norm",
            barcodeExpression: "foods.barcode",
            nameExpression: "foods.name"
        )
    }

    private static func unqualifiedPromotionTerms(
        favorites: Set<String>, oftenLogged: [String], boost: [String: Int]?
    ) -> (terms: [String], binds: [TierFetchOrderBind]) {
        promotionOrderTerms(
            favorites: favorites, oftenLogged: oftenLogged, boost: boost,
            keyExpression: "CASE WHEN barcode <> '' THEN barcode ELSE source || ':' || name END",
            barcodeNormExpression: "barcode_norm",
            barcodeExpression: "barcode",
            nameExpression: "name"
        )
    }

    private static func cappedFTSFetch(
        promotion: (terms: [String], binds: [TierFetchOrderBind]),
        keepFirstSQL: String,
        keepFirstBinds: [String]
    ) -> CappedFTSFetch {
        var (orderTerms, binds) = promotion
        orderTerms.append("CASE WHEN \(keepFirstSQL) THEN 0 ELSE 1 END")
        binds += keepFirstBinds.map { TierFetchOrderBind.text($0) }
        orderTerms.append("foods.search_name")
        orderTerms.append("foods.rowid")
        return CappedFTSFetch(orderBy: orderTerms.joined(separator: ", "), binds: binds)
    }

    /// One FTS5 tier fetch (light rows). Uncapped when `cap` is
    /// nil. Every production caller passes a cap (Patch 139,
    /// N-P3-2; Describe joined in Patch 206, F185): the ORDER BY
    /// puts promotion + keep-passing rows first, so the LIMIT
    /// truncates only rows that cannot reach the top 100.
    private static func fetchFoodTierFTS(
        db: OpaquePointer,
        match: String,
        cap: CappedFTSFetch? = nil
    ) -> [LightFoodRow] {
        var sql = "SELECT foods.rowid, foods.search_name, foods.search_brand, foods.brand, foods.barcode, foods.source, foods.name, foods.serving, foods.servingUnit, foods.calories, foods.protein FROM foods JOIN foods_fts ON foods.rowid = foods_fts.rowid WHERE foods_fts MATCH ?"
        if let cap {
            sql += " ORDER BY \(cap.orderBy) LIMIT \(tierFetchLimit)"
        }
        return sqliteQuery(db, sql: sql, bind: { statement in
            sqliteBindText(statement, 1, match)
            guard let cap else { return }
            var index: Int32 = 2
            for bind in cap.binds {
                switch bind {
                case .text(let value):
                    sqliteBindText(statement, index, value)
                case .int(let value):
                    sqliteBindInt64(statement, index, value)
                }
                index += 1
            }
        }, map: { lightFoodRow(from: $0) })
    }

    /// One LIKE tier fetch (light rows). LIKE is the fallback that
    /// keeps short tokens working: FTS5's trigram tokenizer
    /// returns nothing for bare tokens under 3 characters
    /// (verified against the real database — "7", "up", "a"
    /// match nothing via MATCH, while the phrase "7 up" does),
    /// and LIKE is substring-exact, matching the old ranking
    /// semantics. Bounded (5,000 rows) because a one-character
    /// LIKE pattern can match most of the catalogue; Patch 206
    /// (W2-11) orders the bound by the full promotion order —
    /// favorites (exact key incl. `source:name`, plus the
    /// GTIN-normalised barcode), boost, often-logged by key —
    /// where before only barcode favorites and often NAMES
    /// preceded rowid, so the user's own foods could be cut.
    private static func fetchFoodTierLIKE(
        db: OpaquePointer,
        whereClause: String,
        patterns: [String],
        promotion: (terms: [String], binds: [TierFetchOrderBind])
    ) -> [LightFoodRow] {
        var (orderTerms, binds) = promotion
        orderTerms.append("rowid")
        let sql = "SELECT \(lightFoodColumns) FROM foods WHERE \(whereClause) ORDER BY \(orderTerms.joined(separator: ", ")) LIMIT 5000"
        return sqliteQuery(db, sql: sql, bind: { statement in
            var index: Int32 = 1
            for pattern in patterns {
                sqliteBindText(statement, index, pattern)
                index += 1
            }
            for bind in binds {
                switch bind {
                case .text(let value): sqliteBindText(statement, index, value)
                case .int(let value): sqliteBindInt64(statement, index, value)
                }
                index += 1
            }
        }, map: { lightFoodRow(from: $0) })
    }

    /// Fuzzy-tier fetch: trigram-OR MATCH, capped (the fuzzy
    /// tier is recall-heavy by construction — the probe query
    /// returns 9,612 rows — so the cap is load-bearing). Patch
    /// 206 (W2-11): the cap orders by promotion first
    /// (favorites/boost/often-logged), then FTS5 rank, where
    /// before rank alone decided and a favorited typo match
    /// beyond the cap never reached the merged sort.
    private static func fetchFoodTierFuzzy(
        db: OpaquePointer,
        match: String,
        limit: Int,
        promotion: (terms: [String], binds: [TierFetchOrderBind])
    ) -> [LightFoodRow] {
        // Patch 206 (W2-11): promotion before rank at the cap.
        let (terms, binds) = promotion
        let orderBy = (terms + ["foods_fts.rank"]).joined(separator: ", ")
        let sql = "SELECT foods.rowid, foods.search_name, foods.search_brand, foods.brand, foods.barcode, foods.source, foods.name, foods.serving, foods.servingUnit, foods.calories, foods.protein, foods_fts.rank FROM foods JOIN foods_fts ON foods.rowid = foods_fts.rowid WHERE foods_fts MATCH ? ORDER BY \(orderBy) LIMIT ?"
        return sqliteQuery(db, sql: sql, bind: { statement in
            sqliteBindText(statement, 1, match)
            var index: Int32 = 2
            for bind in binds {
                switch bind {
                case .text(let value): sqliteBindText(statement, index, value)
                case .int(let value): sqliteBindInt64(statement, index, value)
                }
                index += 1
            }
            sqliteBindInt64(statement, index, Int64(limit))
        }, map: { lightFoodRowWithRank(from: $0) })
    }

    /// Full rows for the given rowids, in the order given by the
    /// caller (the IN query itself is unordered). Chunked: SQLite
    /// caps bound variables per statement, and a token search can
    /// match thousands of rowids.
    private static func fetchFoodItems(db: OpaquePointer, rowids: [Int64]) -> [FoodItem] {
        var byRowID: [Int64: FoodItem] = [:]
        for chunk in chunkedRowIDs(rowids, into: 500) {
            let placeholders = chunk.map { _ in "?" }.joined(separator: ",")
            let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE rowid IN (\(placeholders))", bind: { statement in
                for (offset, rowid) in chunk.enumerated() {
                    sqliteBindInt64(statement, Int32(offset + 1), rowid)
                }
            }, map: { statement in
                (rowid: sqlite3_column_int64(statement, 26), item: foodItem(from: statement))
            })
            for (rowid, item) in rows { byRowID[rowid] = item }
        }
        return rowids.compactMap { byRowID[$0] }
    }

    /// The tiered search itself (Patch 137, P49 §5A/§5B). All
    /// tiers are fetched and every fresh row — first tier wins
    /// on dedupe — is ordered by ONE merged sort: favorites,
    /// then log-count boost (Patch 117), then often-logged
    /// order, then tier, then the within-tier key
    /// (alphabetical folded name; the fuzzy tier uses the
    /// local-IDF coverage score + FTS rank, see below). The
    /// user's own history therefore outranks tier order: a
    /// favorited tier-2 row surfaces ahead of an exact tier-0
    /// row. With no favorites, boost, or history the key reduces
    /// to (tier, within-tier key); equivalence to the pre-137
    /// order is unmeasured. The 100-result cap applies once, to
    /// the merged order. FTS narrows, Swift decides: every
    /// tier's candidates are re-checked against the folded
    /// columns in Swift, so tokenizer quirks can neither
    /// invent nor lose a tier-0–3 match — the LIKE fallback
    /// additionally covers the short-token rows FTS cannot see
    /// at all.
    private static func tieredFoodSearch(
        db: OpaquePointer,
        foldedQuery: String,
        tokens: [String],
        favorites: Set<String>,
        oftenLogged: [String],
        boost: [String: Int]?,
        shouldCancel: (@Sendable () -> Bool)? = nil
    ) -> [FoodItem] {
        // Patch 363: a search the user has typed past stops
        // between tiers instead of running to completion
        // behind the single database lock, queueing the
        // current query behind stale ones (Dec 20 video:
        // "cream of whea" waited on every prefix of itself).
        func cancelled() -> Bool { shouldCancel?() ?? false }
        // Patch 363: with every token at 3+ scalars the
        // trigram FTS tiers return exactly the LIKE sets
        // (verified on the shipped database), so the LIKE
        // full-catalogue scans run only when a short token
        // needs them.
        let needsLikeFallback = tokens.contains { $0.unicodeScalars.count < 3 }
        let oftenIndex: [String: Int] = Dictionary(
            oftenLogged.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let canonicalBoostMap = canonicalBoost(boost)
        // N-P3-4: GTIN-normalised favorite membership, computed
        // once per search call alongside `favoriteBarcodes`.
        let normalizedFavorites = normalizedFavoriteBarcodes(from: favorites)
        // Patch 261: promotion terms once per search (were
        // rebuilt by every tier fetch below).
        let qualifiedPromotion = qualifiedPromotionTerms(favorites: favorites, oftenLogged: oftenLogged, boost: boost)
        // Patch 377: lazy LIKE flavour (see searchByTokens).
        var unqualifiedCache: (terms: [String], binds: [TierFetchOrderBind])?
        func unqualifiedPromotion() -> (terms: [String], binds: [TierFetchOrderBind]) {
            if let unqualifiedCache { return unqualifiedCache }
            let built = unqualifiedPromotionTerms(favorites: favorites, oftenLogged: oftenLogged, boost: boost)
            unqualifiedCache = built
            return built
        }
        var seen = Set<Int64>()
        // Every fresh row, tagged with its first tier (dedupe:
        // earliest tier wins) and its gather sequence. The final
        // tiebreak is the sequence, so the order is fully
        // deterministic and full ties keep fetch order.
        var gathered: [(sequence: Int, tier: Int, row: LightFoodRow)] = []
        var nextSequence = 0

        func gather(_ rows: [LightFoodRow], keep: (LightFoodRow) -> Bool, tier: Int) {
            for row in rows where keep(row) && seen.insert(row.rowid).inserted {
                gathered.append((sequence: nextSequence, tier: tier, row: row))
                nextSequence += 1
            }
        }

        // Tier 0: exact folded name.
        gather(
            fetchFoodTierFTS(
                db: db,
                match: ftsPhraseMatch(column: "search_name", foldedQuery: foldedQuery),
                cap: cappedFTSFetch(promotion: qualifiedPromotion, keepFirstSQL: "foods.search_name = ?", keepFirstBinds: [foldedQuery])
            ),
            keep: { $0.searchName == foldedQuery },
            tier: 0
        )
        // Tier 1: folded-name prefix. FTS prefix + LIKE prefix
        // (the LIKE side covers short first tokens, which the
        // FTS prefix cannot see).
        if let firstToken = foldedQuery.split(separator: " ").first.map(String.init), !firstToken.isEmpty {
            // Patch 363: phrase-prefix MATCH narrows to the
            // whole typed prefix instead of every row starting
            // with the first token ("cream" alone fetched
            // 16,869 candidates for "cream of whea"); the
            // Swift keep check stays the exact prefix test.
            // Short first tokens keep the old fetch + LIKE.
            let phrasePrefix = firstToken.unicodeScalars.count >= 3
            var rows = fetchFoodTierFTS(
                db: db,
                match: phrasePrefix
                    ? ftsPhrasePrefixMatch(column: "search_name", foldedQuery: foldedQuery)
                    : ftsPrefixMatch(column: "search_name", token: firstToken),
                cap: cappedFTSFetch(promotion: qualifiedPromotion, keepFirstSQL: "foods.search_name LIKE ? ESCAPE '\\'", keepFirstBinds: [likeEscaped(foldedQuery) + "%"])
            )
            if !phrasePrefix {
                rows += fetchFoodTierLIKE(
                    db: db,
                    whereClause: "search_name LIKE ? ESCAPE '\\'",
                    patterns: [likeEscaped(foldedQuery) + "%"],
                    promotion: unqualifiedPromotion()
                )
            }
            gather(rows, keep: { $0.searchName.hasPrefix(foldedQuery) }, tier: 1)
        }
        if cancelled() { return [] }
        // Tier 2: every query token in the folded name.
        if !tokens.isEmpty {
            var rows = fetchFoodTierFTS(
                db: db,
                match: ftsAndMatch(column: "search_name", tokens: tokens),
                cap: cappedFTSFetch(promotion: qualifiedPromotion, keepFirstSQL: tokens.map { _ in "foods.search_name LIKE ? ESCAPE '\\'" }.joined(separator: " AND "), keepFirstBinds: tokens.map { "%" + likeEscaped($0) + "%" })
            )
            if needsLikeFallback {
                rows += fetchFoodTierLIKE(
                    db: db,
                    whereClause: tokens.map { _ in "search_name LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                    patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                    promotion: unqualifiedPromotion()
                )
            }
            gather(rows, keep: { row in tokens.allSatisfy { row.searchName.contains($0) } }, tier: 2)
        }
        // Tier 3: every query token in name + brand.
        if !tokens.isEmpty {
            var rows = fetchFoodTierFTS(
                db: db,
                match: ftsAndMatch(column: nil, tokens: tokens),
                cap: cappedFTSFetch(promotion: qualifiedPromotion, keepFirstSQL: tokens.map { _ in "(foods.search_name || ' ' || foods.search_brand) LIKE ? ESCAPE '\\'" }.joined(separator: " AND "), keepFirstBinds: tokens.map { "%" + likeEscaped($0) + "%" })
            )
            if needsLikeFallback {
                rows += fetchFoodTierLIKE(
                    db: db,
                    whereClause: tokens.map { _ in "(search_name || ' ' || search_brand) LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                    patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                    promotion: unqualifiedPromotion()
                )
            }
            gather(rows, keep: { row in
                let haystack = row.searchName + " " + row.searchBrand
                return tokens.allSatisfy { haystack.contains($0) }
            }, tier: 3)
        }
        // Tier 4: trigram/fuzzy, floor-gated; or, for a
        // stopword-only query (no tokens — the old substring
        // fallback), the whole folded query as a substring of
        // name or brand. Patch 128.2: the fuzzy fetch is
        // floor-gated — a candidate must share enough trigrams
        // with the name+brand haystack (see `meetsFuzzyFloor`),
        // so gibberish no longer returns weak trigram matches.
        // Patch 137: the fetch is trigram-OR (see
        // `ftsTrigramMatch`), so partial-coverage best answers
        // are fetched; ordering is the local-IDF score below.
        if cancelled() { return [] }
        // Patch 363: weak (fuzzy) rows sort after every
        // strong row, so once the strong tiers fill the
        // 100-result cap the fuzzy fetch cannot change the
        // displayed list — skip it.
        if !tokens.isEmpty, gathered.count < 100, let fuzzy = ftsTrigramMatch(tokens: tokens) {
            gather(
                fetchFoodTierFuzzy(db: db, match: fuzzy, limit: 1000, promotion: qualifiedPromotion),
                keep: { meetsFuzzyFloor(tokens: tokens, haystack: $0.searchName + " " + $0.searchBrand) },
                tier: 4
            )
        } else if tokens.isEmpty {
            let rows = fetchFoodTierLIKE(
                db: db,
                whereClause: "search_name LIKE ? ESCAPE '\\' OR search_brand LIKE ? ESCAPE '\\'",
                patterns: ["%" + likeEscaped(foldedQuery) + "%", "%" + likeEscaped(foldedQuery) + "%"],
                promotion: unqualifiedPromotion()
            )
            gather(rows, keep: { $0.searchName.contains(foldedQuery) || $0.searchBrand.contains(foldedQuery) }, tier: 4)
        }

        // Fuzzy-tier local-IDF coverage scores (P49 §5B), over
        // the floor-kept fetched tier-4 rows only: df counts
        // rows whose name+brand haystack contains the token as a
        // substring; N is the fetched set's size. A row's score
        // sums ln(N/df) over the tokens substring-present in its
        // haystack, so the rarest token counts most. The
        // stopword-only fallback gathers no scores (no tokens)
        // and keeps the folded-name tail below.
        var fuzzyScores: [Int64: Double] = [:]
        if !tokens.isEmpty {
            let tier4Rows = gathered.filter { $0.tier == 4 }.map(\.row)
            if !tier4Rows.isEmpty {
                let haystacks = tier4Rows.map { $0.searchName + " " + $0.searchBrand }
                let total = Double(haystacks.count)
                var idf: [String: Double] = [:]
                for token in tokens {
                    let df = haystacks.reduce(0) { $0 + ($1.contains(token) ? 1 : 0) }
                    idf[token] = log(total / Double(max(1, df)))
                }
                for (row, haystack) in zip(tier4Rows, haystacks) {
                    fuzzyScores[row.rowid] = tokens.reduce(0.0) { $0 + (haystack.contains($1) ? idf[$1, default: 0] : 0) }
                }
            }
        }

        // One merged sort (P49 §5A): exact-name pin, favorites,
        // boost, often-logged, tier, within-tier key. The view
        // layer must not re-sort this order (F71 — see
        // `orderSearchResults`). Patch 215 (user, Dec 13, 2026):
        // a tier-0 row — folded name exactly the query — pinned
        // above favorites/boost until Patch 258 (starred
        // strong matches lead; exact leads non-favorites).
        // Typing a food's full name is
        // unambiguous intent; everything below the pin keeps
        // the Dec 11 order (his foods first, then match tier),
        // so generic repeat searches still lead with his usual.
        // Patch 261: decorate-sort — ranking keys ONCE per
        // gathered row (comparator rebuilt foodKeys, favorite
        // membership, and boost/often lookups per comparison,
        // over up to ~20k gathered rows). Order: strong
        // before fuzzy (Patch 217), favorites within group,
        // most-logged among favorites, plain generic exact
        // (Patch 680 — top of the strong group after
        // favorites, ahead of branded exact rows and boost;
        // Patch 258 starred-first preserved), exact pin,
        // boost, often, tier, fuzzy score/rank or folded
        // name, sequence. Identical-display rows dedupe
        // after the sort, best-ranked twin kept.
        struct Decorated {
            let sequence: Int
            let tier: Int
            let row: LightFoodRow
            let isFavorite: Bool
            let boost: Int
            let often: Int
            let fuzzyScore: Double?
        }
        let decorated = gathered.map { item -> Decorated in
            let key = foodKeyForRow(barcode: item.row.barcode, source: item.row.source, name: item.row.name)
            return Decorated(
                sequence: item.sequence,
                tier: item.tier,
                row: item.row,
                isFavorite: isFavoriteKey(key, favorites: favorites, normalizedFavoriteBarcodes: normalizedFavorites),
                boost: canonicalBoostMap[key] ?? 0,
                often: oftenIndex[key] ?? oftenIndex[item.row.name] ?? Int.max,
                fuzzyScore: fuzzyScores[item.row.rowid]
            )
        }
        let ordered = decorated.sorted { a, b in
            let aWeak = a.tier == 4
            let bWeak = b.tier == 4
            if aWeak != bWeak { return bWeak }
            if a.isFavorite != b.isFavorite { return a.isFavorite }
            if a.isFavorite && b.isFavorite {
                if a.boost != b.boost { return a.boost > b.boost }
                if a.often != b.often { return a.often < b.often }
            }
            let aPlain = a.tier == 0 && isGenericBrand(a.row.brand)
            let bPlain = b.tier == 0 && isGenericBrand(b.row.brand)
            if aPlain != bPlain { return aPlain }
            let aExact = a.tier == 0
            let bExact = b.tier == 0
            if aExact != bExact { return aExact }
            if a.boost != b.boost { return a.boost > b.boost }
            if a.often != b.often { return a.often < b.often }
            if a.tier != b.tier { return a.tier < b.tier }
            if a.tier == 4, let aScore = a.fuzzyScore, let bScore = b.fuzzyScore {
                if aScore != bScore { return aScore > bScore }
                if a.row.rank != b.row.rank { return a.row.rank < b.row.rank }
            } else if a.row.searchName != b.row.searchName {
                return a.row.searchName < b.row.searchName
            }
            return a.sequence < b.sequence
        }
        guard !ordered.isEmpty else { return [] }
        // Patch 721: branded exact-name wall diversification
        // (see `exactWallDiversifiedOrder`). Candidate
        // priority is catalogue name frequency over the
        // gathered strong prefix rows — "chicken breast"
        // (227 rows) is the common form of the food,
        // "chicken alfredo …" long names are not — then,
        // within one name, the user's boost/often order,
        // then a weight-unit serving (g/oz, a known weight)
        // ahead of slices/pieces, then ranked position.
        // Frequency counts gathered rows only: tier fetches
        // are capped (Patch 139), so a name deep in the
        // alphabet can be undercounted on very broad
        // queries; the interleave stays bounded either way.
        var prefixNameFrequency: [String: Int] = [:]
        if !foldedQuery.contains(" ") {
            for item in gathered where item.tier < 4
                && item.row.searchName.hasPrefix(foldedQuery + " ") {
                prefixNameFrequency[item.row.searchName, default: 0] += 1
            }
        }
        let plainCandidateIndices = foldedQuery.contains(" ") ? [] : ordered.enumerated()
            .filter { _, item in
                item.tier < 4 && !item.isFavorite
                    && isGenericBrand(item.row.brand)
                    && item.row.searchName.hasPrefix(foldedQuery + " ")
            }
            .sorted { a, b in
                let aFrequency = prefixNameFrequency[a.element.row.searchName] ?? 0
                let bFrequency = prefixNameFrequency[b.element.row.searchName] ?? 0
                if aFrequency != bFrequency { return aFrequency > bFrequency }
                if a.element.boost != b.element.boost { return a.element.boost > b.element.boost }
                if a.element.often != b.element.often { return a.element.often < b.element.often }
                let weightUnits: Set<String> = ["g", "gram", "grams", "oz", "ounce", "ounces"]
                let aWeight = weightUnits.contains(a.element.row.servingUnit.lowercased())
                let bWeight = weightUnits.contains(b.element.row.servingUnit.lowercased())
                if aWeight != bWeight { return aWeight }
                return a.offset < b.offset
            }
            .map(\.offset)
        let diversified = exactWallDiversifiedOrder(
            ordered,
            foldedQuery: foldedQuery,
            foldedName: { $0.row.searchName },
            brand: { $0.row.brand },
            isFavorite: { $0.isFavorite },
            isWeak: { $0.tier == 4 },
            plainCandidateIndices: plainCandidateIndices
        )
        // Patch 680: identical-display rows show once; the
        // cap fills from deeper rows instead of duplicates.
        let deduped = dedupedByDisplayKey(diversified) { item in
            foodDisplayDedupeKey(name: item.row.name, brand: item.row.brand, serving: item.row.serving, servingUnit: item.row.servingUnit, calories: item.row.calories, protein: item.row.protein)
        }
        return fetchFoodItems(db: db, rowids: deduped.prefix(100).map(\.row.rowid))
    }
}

/// Consecutive chunks of at most `size` rowids.
private func chunkedRowIDs(_ rowids: [Int64], into size: Int) -> [[Int64]] {
    guard size > 0 else { return [] }
    var chunks: [[Int64]] = []
    var index = rowids.startIndex
    while index < rowids.endIndex {
        let next = rowids.index(index, offsetBy: size, limitedBy: rowids.endIndex) ?? rowids.endIndex
        chunks.append(Array(rowids[index..<next]))
        index = next
    }
    return chunks
}

// MARK: - Bundled SQLite store (Patch 115)

/// The single read-only connection to `foods.sqlite`, shared by the
/// food and drink catalogues. One connection, one lock: `sqlite3`
/// connections must never be used concurrently, and the catalogue
/// APIs are static/shared. The lock is recursive so internal
/// composition (a public lookup calling a locked helper) cannot
/// deadlock; all access is still serialized on one thread at a
/// time. The connection is opened lazily and kept for the process
/// lifetime; a failed open (missing resource, wrong schema
/// version, unusable FTS5) is remembered, and every catalogue
/// function then behaves as if the resource were missing.
private enum BundledSQLiteStore {
    private static let lock = NSRecursiveLock()
    private static var handle: OpaquePointer?
    private static var unavailable = false

    static var isAvailable: Bool {
        withDatabase { _ in true } ?? false
    }

    static func withDatabase<T>(_ body: (OpaquePointer) -> T?) -> T? {
        lock.lock()
        defer { lock.unlock() }
        guard let db = openLocked() else { return nil }
        return body(db)
    }

    private static func openLocked() -> OpaquePointer? {
        if let handle { return handle }
        guard !unavailable else { return nil }
        guard let url = Bundle.main.url(forResource: "foods", withExtension: "sqlite") else {
            unavailable = true
            return nil
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            unavailable = true
            return nil
        }
        // Schema version must be 1 (the `meta` table is the build's
        // own provenance record; a database without it is not this
        // database).
        let versionOK: Bool = {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key = 'schema_version'", -1, &statement, nil) == SQLITE_OK, let statement else { return false }
            defer { sqlite3_finalize(statement) }
            guard sqlite3_step(statement) == SQLITE_ROW else { return false }
            return sqliteColumnText(statement, 0) == "1"
        }()
        // FTS5 must be usable: the search tiers are MATCH queries,
        // and a build without the FTS5 module would fail every
        // one at prepare time. Probing once here keeps the
        // failure mode "empty results", never a per-query error.
        let ftsOK: Bool = {
            for table in ["foods_fts", "drinks_fts"] {
                var statement: OpaquePointer?
                let sql = "SELECT rowid FROM \(table) WHERE \(table) MATCH 'probe' LIMIT 0"
                guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
                sqlite3_finalize(statement)
            }
            return true
        }()
        guard versionOK, ftsOK else {
            sqlite3_close(db)
            unavailable = true
            return nil
        }
        // Patch 399: read-only catalogue tuning. mmap lets
        // the OS page the 212 MB bundle file in on demand
        // instead of copying pages through SQLite's small
        // default cache; a 64 MB page cache keeps the FTS
        // and barcode indexes resident across searches.
        // Failures are ignored — defaults still work.
        for pragma in [
            "PRAGMA mmap_size = 268435456",
            "PRAGMA cache_size = -65536",
            "PRAGMA temp_store = MEMORY",
        ] {
            sqlite3_exec(db, pragma, nil, nil, nil)
        }
        handle = db
        return db
    }
}

/// SQLITE_TRANSIENT for bound text: SQLite copies the bytes, so
/// the Swift string need not outlive the bind call.
private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Runs one read-only query, binding parameters and mapping rows.
/// A prepare failure yields no rows (the missing-resource
/// behaviour); a step error ends the scan. The statement is
/// always finalized.
private func sqliteQuery<T>(
    _ db: OpaquePointer,
    sql: String,
    bind: (OpaquePointer) -> Void,
    map: (OpaquePointer) -> T?
) -> [T] {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
    defer { sqlite3_finalize(statement) }
    bind(statement)
    var rows: [T] = []
    while sqlite3_step(statement) == SQLITE_ROW {
        if let row = map(statement) { rows.append(row) }
    }
    return rows
}

private func sqliteBindText(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
    sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
}

private func sqliteBindInt64(_ statement: OpaquePointer, _ index: Int32, _ value: Int64) {
    sqlite3_bind_int64(statement, index, value)
}

/// A TEXT column, or nil for SQL NULL (and for a NULL pointer).
private func sqliteColumnText(_ statement: OpaquePointer, _ column: Int32) -> String? {
    guard sqlite3_column_type(statement, column) != SQLITE_NULL,
          let bytes = sqlite3_column_text(statement, column) else { return nil }
    return bytes.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
}

/// A REAL column, or nil for SQL NULL (never zero-filled).
private func sqliteColumnDouble(_ statement: OpaquePointer, _ column: Int32) -> Double? {
    guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
    return sqlite3_column_double(statement, column)
}

// MARK: - Query folding (Patch 115)

/// Letters with no NFKD decomposition, mapped to plain ASCII —
/// the explicit map from `db-harvest/normalize.py` (`_EXPLICIT_MAP`),
/// copied entry for entry. Swift's `.diacriticInsensitive` folding
/// does not fold these (Ø/ß/æ/œ survive it), and the stored
/// search columns were folded with this map, so queries must use
/// it too or "Økologisk" can never find "Okologisk".
private let asciiFoldReplacements: [UInt32: String] = [
    0x00D8: "O", 0x00F8: "o", 0x00DF: "ss", 0x1E9E: "SS",
    0x00C6: "AE", 0x00E6: "ae", 0x0152: "OE", 0x0153: "oe",
    0x0141: "L", 0x0142: "l", 0x0110: "D", 0x0111: "d",
    0x0126: "H", 0x0127: "h", 0x0166: "T", 0x0167: "t",
    0x00DE: "TH", 0x00FE: "th", 0x00D0: "D", 0x00F0: "d",
    0x012E: "I", 0x012F: "i", 0x014B: "n", 0x014A: "N", 0x00B5: "u",
]

/// Plain typeable ASCII: the Swift port of
/// `db-harvest/normalize.py::normalize_ascii` — explicit map,
/// NFKD + combining-mark strip, non-ASCII dropped, whitespace
/// collapsed and trimmed, with the verbatim fallback for
/// non-Latin scripts. Case and punctuation are PRESERVED: this
/// is the display-text rule (F25), used for live-lookup names
/// and brands. The search fold (`foldedSearchText`) builds on
/// it by lowercasing and turning punctuation into spaces.
///
/// The existing `normalizedSearchText` (folding + lowercasing
/// only) is NOT sufficient for either fold: it has no explicit
/// Ø/ß/æ/œ map. It stays in use for the in-memory paths
/// (`searchMatchRank`, custom-food matching) and must not be
/// substituted for these functions on SQL paths, or vice versa.
func asciiNormalizedText(_ text: String) -> String {
    // 1. Explicit map, per scalar, before decomposition.
    var mappedScalars: [Unicode.Scalar] = []
    mappedScalars.reserveCapacity(text.unicodeScalars.count)
    for scalar in text.unicodeScalars {
        if let replacement = asciiFoldReplacements[scalar.value] {
            mappedScalars.append(contentsOf: replacement.unicodeScalars)
        } else {
            mappedScalars.append(scalar)
        }
    }
    var mapped = ""
    mapped.unicodeScalars.append(contentsOf: mappedScalars)
    // 2. NFKD decomposition, strip combining marks, drop
    // non-ASCII. (Python: NFKD + `unicodedata.combining` strip +
    // ASCII-encode-ignore; the combining-class check is the same
    // rule — class 0, `.notReordered`, keeps the scalar.)
    let decomposed = mapped.decomposedStringWithCompatibilityMapping
    var kept: [Unicode.Scalar] = []
    kept.reserveCapacity(decomposed.unicodeScalars.count)
    for scalar in decomposed.unicodeScalars where scalar.properties.canonicalCombiningClass == .notReordered {
        if scalar.value < 128 { kept.append(scalar) }
    }
    var ascii = ""
    ascii.unicodeScalars.append(contentsOf: kept)
    let collapsed = ascii.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    // 3. Verbatim fallback: a non-blank input that strips to
    // nothing (a name in a script with no Latin representation,
    // e.g. Cyrillic-only) keeps its original (mapped) text,
    // whitespace-collapsed — exactly `normalize_ascii`'s fallback.
    if collapsed.isEmpty, !mapped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return mapped.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    return collapsed
}

/// Folded search text: the Swift port of `fold_search` in
/// `db-harvest/build_final_db.py` (which itself is
/// `normalize.py::normalize_ascii`, then lowercase, then
/// punctuation-to-spaces, then whitespace collapse). The stored
/// `search_name`/`search_brand`/`search_category` columns were
/// built by exactly this function, so applying it to queries is
/// what makes "café", "CAFÉ", and "cafe" all match "Cafe".
func foldedSearchText(_ text: String) -> String {
    // Steps 1–3 of `fold_search` are `normalize_ascii` above;
    // the search fold then lowercases, turns punctuation into
    // spaces, and collapses whitespace.
    let normalized = asciiNormalizedText(text)
    let lowered = normalized.lowercased()
    var spaced = ""
    spaced.reserveCapacity(lowered.unicodeScalars.count)
    for scalar in lowered.unicodeScalars {
        if CharacterSet.alphanumerics.contains(scalar) || CharacterSet.whitespaces.contains(scalar) {
            spaced.unicodeScalars.append(scalar)
        } else {
            spaced.append(" ")
        }
    }
    return spaced.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}

/// Query tokens for the FTS tiers: the folded query split on
/// whitespace, with the same stopword set `descriptionTokens`
/// drops (small joining words carry no food meaning). Kept
/// separate from `descriptionTokens` because the two folds
/// differ: this one must match the stored columns.
private func foldedQueryTokens(_ foldedQuery: String) -> [String] {
    let stopwords: Set<String> = ["and", "or", "with", "the", "a", "an", "of", "for"]
    return foldedQuery.split(separator: " ").map(String.init).filter { !$0.isEmpty && !stopwords.contains($0) }
}

/// All 3-scalar grams of one token, for the trigram/fuzzy tier.
/// Tokens under 3 scalars yield no grams (FTS5's trigram
/// tokenizer likewise returns nothing for them bare — the LIKE
/// fallback covers those rows). Mirrors the probe construction
/// in the build report (probe d2).
private func trigrams(of token: String) -> [String] {
    let scalars = Array(token.unicodeScalars)
    guard scalars.count >= 3 else { return [] }
    var grams: [String] = []
    grams.reserveCapacity(scalars.count - 2)
    for start in 0...(scalars.count - 3) {
        var gram = ""
        gram.unicodeScalars.append(contentsOf: scalars[start..<(start + 3)])
        grams.append(gram)
    }
    return grams
}

// MARK: - FTS5 MATCH construction (Patch 115)

/// Phrase match on one FTS column: `search_name:"chicken breast"`.
/// The folded query cannot contain a double quote (punctuation
/// folds to spaces); the replacement is belt-and-braces so a
/// quote can never break out of the phrase.
private func ftsPhraseMatch(column: String, foldedQuery: String) -> String {
    let escaped = foldedQuery.replacingOccurrences(of: "\"", with: " ")
    return "\(column):\"\(escaped)\""
}

/// Prefix match on one FTS column: `search_name:chick*`.
private func ftsPrefixMatch(column: String, token: String) -> String {
    "\(column):\(token)*"
}

/// Phrase-prefix match on one FTS column (Patch 363):
/// `search_name:"cream of whea"*` — every row whose folded
/// name starts with the whole typed prefix, instead of the
/// first token alone. Verified a superset of the exact
/// LIKE-prefix set on the shipped database; callers keep
/// their exact Swift prefix check.
private func ftsPhrasePrefixMatch(column: String, foldedQuery: String) -> String {
    let escaped = foldedQuery.replacingOccurrences(of: "\"", with: " ")
    return "\(column):\"\(escaped)\"*"
}

/// Every token, as quoted terms ANDed together, optionally
/// scoped to one FTS column. Quoting keeps operator words
/// ("not") literal. Unscoped (`column == nil`) searches every
/// FTS column of the table.
private func ftsAndMatch(column: String?, tokens: [String]) -> String {
    tokens.map { token in
        let escaped = token.replacingOccurrences(of: "\"", with: " ")
        if let column { return "\(column):\"\(escaped)\"" }
        return "\"\(escaped)\""
    }.joined(separator: " AND ")
}

/// Trigram/fuzzy MATCH (Patch 137, P49 §5B): per token, its
/// trigrams ORed; tokens ORed — `("chi" OR "hik" ...) OR ("bre"
/// OR ...)`. A row matching ANY token's trigrams is fetched (the
/// rank cap + the floor keep decide what survives); the old AND
/// across tokens excluded partial-coverage best answers entirely
/// (X1 "biscoff creamy butter spread" never fetched "Biscoff
/// Spread"). Nil when no token yields trigrams (all tokens under
/// 3 scalars): the fuzzy tier is then skipped, and the LIKE
/// fallbacks cover those rows. Tokens with no trigrams are
/// skipped, not fatal: a short token contributes nothing to the
/// fetch while longer tokens still do.
private func ftsTrigramMatch(tokens: [String]) -> String? {
    var groups: [String] = []
    for token in tokens {
        let grams = trigrams(of: token)
        guard !grams.isEmpty else { continue }
        groups.append("(" + grams.map { "\"\($0)\"" }.joined(separator: " OR ") + ")")
    }
    guard !groups.isEmpty else { return nil }
    return groups.joined(separator: " OR ")
}

/// Fuzzy-tier floor (Patch 128.2): a tier-4 candidate survives
/// only if at least one query token shares enough trigrams with
/// the folded haystack (name + brand, plus category for drinks):
/// at least 40% of the token's distinct trigrams, and at least
/// 2. The trigram-OR MATCH alone admits any single shared
/// trigram, so a long gibberish query matched thousands of rows
/// on 1–3 stray grams (measured Dec 10, 2026: the user's
/// 30-character gibberish returned 1,000 drink rows; the floor
/// returns 0, while all 39 probe queries and the typo battery
/// keep their results — see the Patch 128.2 companion for the
/// table). Tokens with no trigrams (under 3 scalars) never
/// reach here: `ftsTrigramMatch` returns nil for them and the
/// tier is skipped, so the `continue` is belt-and-braces.
private func meetsFuzzyFloor(tokens: [String], haystack: String) -> Bool {
    let haystackGrams = Set(trigrams(of: haystack))
    for token in tokens {
        let tokenGrams = Set(trigrams(of: token))
        guard !tokenGrams.isEmpty else { continue }
        let needed = max(2, Int((Double(tokenGrams.count) * 0.4).rounded(.up)))
        if tokenGrams.intersection(haystackGrams).count >= needed { return true }
    }
    return false
}

/// Escapes LIKE pattern metacharacters (`%`, `_`, `\`) so a
/// folded token can never act as a wildcard. (Folded text
/// cannot contain them — punctuation folds to spaces — but the
/// escape costs nothing and keeps the invariant explicit.)
private func likeEscaped(_ text: String) -> String {
    var out = ""
    out.reserveCapacity(text.count)
    for ch in text {
        if ch == "%" || ch == "_" || ch == "\\" { out.append("\\") }
        out.append(ch)
    }
    return out
}

// MARK: - Drink catalogue (Patch 115)

/// The bundled drink catalogue, from the same SQLite database as
/// the foods (`drinks` table + `drinks_fts` trigram index). Same
/// engine, same fold, same tiered ranking as the food search;
/// bundled-only — drinks have no live lookup of any kind. Rows
/// are the tuple shape the picker consumes. The SQLite
/// catalogue is the only bundled drink source (the old JSON
/// catalogues were deleted in Patch 206).
enum DrinkCatalog {

    /// One catalogue row, in the picker's tuple shape. `rowid`
    /// is the stable row identity (Patch 130.1): name + brand is
    /// NOT unique — 8,420 shipped rows share a (name, brand)
    /// pair — so row identity can never key on name + brand.
    typealias Row = (rowid: Int64, name: String, amountOz: Double, category: String?, brand: String?, foldedName: String)

    /// All bundled drinks, in bundle (rowid) order. Returns `[]`
    /// if the database is unavailable; the caller falls back to
    /// the ten hard-coded reference drinks.
    static func loadAllDrinks() -> [Row] {
        BundledSQLiteStore.withDatabase { db in
            sqliteQuery(
                db,
                sql: "SELECT name, brand, category, defaultAmountOz, unit, search_name, rowid FROM drinks ORDER BY rowid",
                bind: { _ in },
                map: { drinkRow(from: $0, rowidColumn: 6, foldedColumn: 5) }
            )
        } ?? []
    }

    /// Maps one drink row, applying the catalogue rules: unit
    /// must be ounces, name
    /// non-empty, default amount positive; brand whitespace-trimmed
    /// and blank-to-nil; category passed through untrimmed and
    /// un-normalized. A row failing the rules maps to nil (the
    /// shipped database satisfies them by construction).
    /// `rowidColumn` is the rowid's column index in the caller's
    /// SELECT: 5 for `loadAllDrinks`, 8 for the tiered fetches
    /// (`drinkColumns`). The rowid rides the row so the picker
    /// can key rows on it (Patch 130.1).
    private static func drinkRow(from statement: OpaquePointer, rowidColumn: Int32, foldedColumn: Int32) -> Row? {
        let name = sqliteColumnText(statement, 0) ?? ""
        let brandRaw = sqliteColumnText(statement, 1)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let brand = (brandRaw?.isEmpty == true) ? nil : brandRaw
        let category = sqliteColumnText(statement, 2)
        let amount = sqlite3_column_double(statement, 3)
        let unit = sqliteColumnText(statement, 4) ?? ""
        guard unit.lowercased() == "oz", !name.isEmpty, amount > 0 else { return nil }
        // Patch 419 (speed list #4): the stored search_name
        // IS the Swift fold for ASCII names (verified on all
        // 128,934 ASCII rows of the shipped catalogue), so
        // loading the snapshot no longer folds 130k names.
        // Non-ASCII names (1,224 rows) keep the Swift fold:
        // the harvest fold and `foldedSearchText` differ
        // there (Thai/Cyrillic), and favorite matching must
        // not change for those rows.
        let foldedName = name.utf8.allSatisfy { $0 < 128 }
            ? (sqliteColumnText(statement, foldedColumn) ?? foldedSearchText(name))
            : foldedSearchText(name)
        return (rowid: sqlite3_column_int64(statement, rowidColumn), name: name, amountOz: amount, category: category, brand: brand, foldedName: foldedName)
    }

    /// Ranked drink search, in the same shape as `FoodDatabase.search`:
    /// query + favorites, tiered ranking, folded queries. Empty
    /// query returns every drink in bundle order (the picker
    /// re-sorts favorites first, as it always has). Non-empty
    /// queries are NOT capped at 100: the picker is lazy and
    /// today's behaviour shows every match for a broad query;
    /// capping would silently hide scrollable matches. The
    /// fuzzy tier is the only bounded fetch (rank-capped, as for
    /// foods). Within a tier: favorites first, then bundle
    /// (rowid) order — the picker's offset order, not
    /// alphabetical. `boost` is the recency/frequency hook
    /// (see `FoodDatabase.search`): log-count map keyed by
    /// drink name, applied after favorites, before bundle
    /// order. Callers that pass none keep the pre-117 order.
    static func searchDrinks(_ query: String, favorites: Set<String>, boost: [String: Int]? = nil, shouldCancel: (@Sendable () -> Bool)? = nil) -> [Row] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return loadAllDrinks() }
        let folded = foldedSearchText(trimmed)
        guard !folded.isEmpty else { return [] }
        let tokens = foldedQueryTokens(folded)
        return BundledSQLiteStore.withDatabase { db in
            tieredDrinkSearch(db: db, foldedQuery: folded, tokens: tokens, favorites: favorites, boost: boost, shouldCancel: shouldCancel)
        } ?? []
    }

    /// One tiered drink row: display columns plus the folded
    /// search columns and the fuzzy rank.
    private struct LightDrinkRow {
        let rowid: Int64
        let searchName: String
        let searchBrand: String
        let searchCategory: String
        let row: Row
        var rank: Double = 0
    }

    private static func lightDrinkRow(from statement: OpaquePointer) -> LightDrinkRow? {
        guard let row = drinkRow(from: statement, rowidColumn: 8, foldedColumn: 5) else { return nil }
        // Column order: 0 name, 1 brand, 2 category,
        // 3 defaultAmountOz, 4 unit, 5 search_name,
        // 6 search_brand, 7 search_category, 8 rowid.
        return LightDrinkRow(
            rowid: row.rowid,
            searchName: sqliteColumnText(statement, 5) ?? "",
            searchBrand: sqliteColumnText(statement, 6) ?? "",
            searchCategory: sqliteColumnText(statement, 7) ?? "",
            row: row
        )
    }

    private static func lightDrinkRowWithRank(from statement: OpaquePointer) -> LightDrinkRow? {
        guard var light = lightDrinkRow(from: statement) else { return nil }
        light.rank = sqlite3_column_double(statement, 9)
        return light
    }

    // Fully qualified: the FTS JOIN also exposes search_name /
    // search_brand / search_category, so bare names would be
    // ambiguous.
    private static let drinkColumns = "drinks.name, drinks.brand, drinks.category, drinks.defaultAmountOz, drinks.unit, drinks.search_name, drinks.search_brand, drinks.search_category, drinks.rowid"

    /// Patch 261: drink FTS tier fetch is now bounded like
    /// every other tier fetch (was the one uncapped fetch: a
    /// broad token materialized every match in the 120k-drink
    /// catalogue). Promotion terms first (favorites/boost
    /// cannot be truncated away), then the tier's keep
    /// predicate, then rowid — the drinks' within-tier key —
    /// LIMIT 5000, matching the drink LIKE bound. Flagged:
    /// a broad query's candidate set is bounded where it was
    /// exhaustive; the merged sort and its order are
    /// unchanged for every fetched row.
    private static func fetchDrinkTierFTS(
        db: OpaquePointer,
        match: String,
        promotion: (terms: [String], binds: [(text: String?, int: Int64?)]),
        keepFirstSQL: String,
        keepFirstBinds: [String]
    ) -> [LightDrinkRow] {
        var orderTerms = promotion.terms
        orderTerms.append("CASE WHEN \(keepFirstSQL) THEN 0 ELSE 1 END")
        orderTerms.append("drinks.rowid")
        let sql = "SELECT \(drinkColumns) FROM drinks JOIN drinks_fts ON drinks.rowid = drinks_fts.rowid WHERE drinks_fts MATCH ? ORDER BY \(orderTerms.joined(separator: ", ")) LIMIT 5000"
        return sqliteQuery(db, sql: sql, bind: { statement in
            sqliteBindText(statement, 1, match)
            var index: Int32 = 2
            for bind in promotion.binds {
                if let text = bind.text { sqliteBindText(statement, index, text) }
                if let int = bind.int { sqliteBindInt64(statement, index, int) }
                index += 1
            }
            for value in keepFirstBinds {
                sqliteBindText(statement, index, value)
                index += 1
            }
        }, map: { lightDrinkRow(from: $0) })
    }

    /// Promotion ORDER BY terms for the bounded drink fetches
    /// (Patch 206, W2-11, drinks mirror): favorites by name,
    /// then log-count boost by name highest first, so the cap
    /// cannot truncate the user's own drinks. `nameExpression`
    /// is qualified for the FTS join, bare for LIKE.
    private static func drinkPromotionTerms(
        favoriteNames: Set<String>,
        boost: [String: Int]?,
        nameExpression: String
    ) -> (terms: [String], binds: [(text: String?, int: Int64?)]) {
        var terms: [String] = []
        var binds: [(text: String?, int: Int64?)] = []
        // Patch 261: sorted once; boost CASE capped top 200
        // (same rationale as promotionOrderTerms).
        let sortedFavorites = favoriteNames.sorted()
        if !sortedFavorites.isEmpty {
            terms.append("CASE WHEN \(nameExpression) IN (\(sortedFavorites.map { _ in "?" }.joined(separator: ","))) THEN 0 ELSE 1 END")
            binds += sortedFavorites.map { (text: $0, int: nil) }
        }
        if let boost, !boost.isEmpty {
            let topBoost = boost
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(200)
            var whens: [String] = []
            for (key, count) in topBoost {
                whens.append("WHEN ? THEN ?")
                binds.append((text: key, int: nil))
                binds.append((text: nil, int: Int64(count)))
            }
            terms.append("(CASE \(nameExpression) \(whens.joined(separator: " ")) ELSE 0 END) DESC")
        }
        return (terms, binds)
    }

    private static func fetchDrinkTierLIKE(
        db: OpaquePointer,
        whereClause: String,
        patterns: [String],
        promotion: (terms: [String], binds: [(text: String?, int: Int64?)])
    ) -> [LightDrinkRow] {
        // Bounded like the food LIKE fallback (5,000 rows,
        // promotion first): a one-character pattern can match
        // most of the catalogue.
        var (terms, binds) = promotion
        terms.append("rowid")
        let sql = "SELECT \(drinkColumns) FROM drinks WHERE \(whereClause) ORDER BY \(terms.joined(separator: ", ")) LIMIT 5000"
        return sqliteQuery(db, sql: sql, bind: { statement in
            var index: Int32 = 1
            for pattern in patterns {
                sqliteBindText(statement, index, pattern)
                index += 1
            }
            for bind in binds {
                if let text = bind.text { sqliteBindText(statement, index, text) }
                if let int = bind.int { sqliteBindInt64(statement, index, int) }
                index += 1
            }
        }, map: { lightDrinkRow(from: $0) })
    }

    private static func fetchDrinkTierFuzzy(
        db: OpaquePointer,
        match: String,
        limit: Int,
        promotion: (terms: [String], binds: [(text: String?, int: Int64?)])
    ) -> [LightDrinkRow] {
        // Patch 206 (W2-11): promotion before rank at the cap.
        let (terms, binds) = promotion
        let orderBy = (terms + ["drinks_fts.rank"]).joined(separator: ", ")
        let sql = "SELECT \(drinkColumns), drinks_fts.rank FROM drinks JOIN drinks_fts ON drinks.rowid = drinks_fts.rowid WHERE drinks_fts MATCH ? ORDER BY \(orderBy) LIMIT ?"
        return sqliteQuery(db, sql: sql, bind: { statement in
            sqliteBindText(statement, 1, match)
            var index: Int32 = 2
            for bind in binds {
                if let text = bind.text { sqliteBindText(statement, index, text) }
                if let int = bind.int { sqliteBindInt64(statement, index, int) }
                index += 1
            }
            sqliteBindInt64(statement, index, Int64(limit))
        }, map: { lightDrinkRowWithRank(from: $0) })
    }

    private static func tieredDrinkSearch(
        db: OpaquePointer,
        foldedQuery: String,
        tokens: [String],
        favorites: Set<String>,
        boost: [String: Int]?,
        shouldCancel: (@Sendable () -> Bool)? = nil
    ) -> [Row] {
        // Patch 377: mirror Patch 363 food-search cancellation
        // — a typed-past drink search stops between tiers
        // instead of holding the database lock to completion.
        func cancelled() -> Bool { shouldCancel?() ?? false }
        // Patch 137, P49 §5A/§5B, drinks parity: the same merged
        // sort as foods — favorites (by drink NAME, as today),
        // then log-count boost by name, then tier, then the
        // within-tier key (bundle rowid; the fuzzy tier uses the
        // local-IDF coverage score + FTS rank, haystack adds the
        // category). The list stays uncapped (the picker is
        // lazy), and there is no often-logged key for drinks.
        // Cold drink order in tiers 0–3 is unchanged: (tier,
        // rowid). N-P3-4 does not apply to drinks (no barcodes).
        // Patch 261: promotion terms once per search, both
        // flavours (qualified for FTS joins, bare for LIKE).
        let qualifiedPromotion = drinkPromotionTerms(favoriteNames: favorites, boost: boost, nameExpression: "drinks.name")
        // Patch 377: lazy LIKE flavour (see searchByTokens).
        var unqualifiedCache: (terms: [String], binds: [(text: String?, int: Int64?)])?
        func unqualifiedPromotion() -> (terms: [String], binds: [(text: String?, int: Int64?)]) {
            if let unqualifiedCache { return unqualifiedCache }
            let built = drinkPromotionTerms(favoriteNames: favorites, boost: boost, nameExpression: "name")
            unqualifiedCache = built
            return built
        }
        var seen = Set<Int64>()
        var gathered: [(sequence: Int, tier: Int, row: LightDrinkRow)] = []
        var nextSequence = 0

        func gather(_ rows: [LightDrinkRow], keep: (LightDrinkRow) -> Bool, tier: Int) {
            for row in rows where keep(row) && seen.insert(row.rowid).inserted {
                gathered.append((sequence: nextSequence, tier: tier, row: row))
                nextSequence += 1
            }
        }

        // Tier 0: exact folded name.
        gather(
            fetchDrinkTierFTS(db: db, match: ftsPhraseMatch(column: "search_name", foldedQuery: foldedQuery), promotion: qualifiedPromotion, keepFirstSQL: "drinks.search_name = ?", keepFirstBinds: [foldedQuery]),
            keep: { $0.searchName == foldedQuery },
            tier: 0
        )
        // Tier 1: folded-name prefix (FTS prefix + LIKE prefix
        // for short first tokens).
        if let firstToken = foldedQuery.split(separator: " ").first.map(String.init), !firstToken.isEmpty {
            // Patch 363: phrase-prefix + LIKE only for short
            // first tokens, as in tieredFoodSearch.
            let phrasePrefix = firstToken.unicodeScalars.count >= 3
            var rows = fetchDrinkTierFTS(db: db, match: phrasePrefix ? ftsPhrasePrefixMatch(column: "search_name", foldedQuery: foldedQuery) : ftsPrefixMatch(column: "search_name", token: firstToken), promotion: qualifiedPromotion, keepFirstSQL: "drinks.search_name LIKE ? ESCAPE '\\'", keepFirstBinds: [likeEscaped(foldedQuery) + "%"])
            if !phrasePrefix {
                rows += fetchDrinkTierLIKE(
                    db: db,
                    whereClause: "search_name LIKE ? ESCAPE '\\'",
                    patterns: [likeEscaped(foldedQuery) + "%"],
                    promotion: unqualifiedPromotion()
                )
            }
            gather(rows, keep: { $0.searchName.hasPrefix(foldedQuery) }, tier: 1)
        }
        if cancelled() { return [] }
        // Tier 2: every query token in the folded name.
        if !tokens.isEmpty {
            var rows = fetchDrinkTierFTS(db: db, match: ftsAndMatch(column: "search_name", tokens: tokens), promotion: qualifiedPromotion, keepFirstSQL: tokens.map { _ in "drinks.search_name LIKE ? ESCAPE '\\'" }.joined(separator: " AND "), keepFirstBinds: tokens.map { "%" + likeEscaped($0) + "%" })
            // Patch 363: LIKE scan only for short tokens (see foods).
            if tokens.contains(where: { $0.unicodeScalars.count < 3 }) {
                rows += fetchDrinkTierLIKE(
                    db: db,
                    whereClause: tokens.map { _ in "search_name LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                    patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                    promotion: unqualifiedPromotion()
                )
            }
            gather(rows, keep: { row in tokens.allSatisfy { row.searchName.contains($0) } }, tier: 2)
        }
        // Tier 3: every query token in name + brand + category
        // (the picker's old haystack: name + kind + brand +
        // category, folded).
        if !tokens.isEmpty {
            var rows = fetchDrinkTierFTS(db: db, match: ftsAndMatch(column: nil, tokens: tokens), promotion: qualifiedPromotion, keepFirstSQL: tokens.map { _ in "(drinks.search_name || ' ' || drinks.search_brand || ' ' || drinks.search_category) LIKE ? ESCAPE '\\'" }.joined(separator: " AND "), keepFirstBinds: tokens.map { "%" + likeEscaped($0) + "%" })
            // Patch 363: LIKE scan only for short tokens (see foods).
            if tokens.contains(where: { $0.unicodeScalars.count < 3 }) {
                rows += fetchDrinkTierLIKE(
                    db: db,
                    whereClause: tokens.map { _ in "(search_name || ' ' || search_brand || ' ' || search_category) LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                    patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                    promotion: unqualifiedPromotion()
                )
            }
            gather(rows, keep: { row in
                let haystack = row.searchName + " " + row.searchBrand + " " + row.searchCategory
                return tokens.allSatisfy { haystack.contains($0) }
            }, tier: 3)
        }
        // Tier 4: trigram/fuzzy, floor-gated; or the
        // whole-query substring fallback for stopword-only
        // queries (no tokens). Patch 128.2: floor-gated like
        // foods (see `meetsFuzzyFloor`); the haystack adds the
        // category, matching tier 3. Patch 137: the fetch is
        // trigram-OR (see `ftsTrigramMatch`); ordering is the
        // local-IDF score below.
        if cancelled() { return [] }
        if !tokens.isEmpty, let fuzzy = ftsTrigramMatch(tokens: tokens) {
            gather(
                fetchDrinkTierFuzzy(db: db, match: fuzzy, limit: 1000, promotion: qualifiedPromotion),
                keep: { meetsFuzzyFloor(tokens: tokens, haystack: $0.searchName + " " + $0.searchBrand + " " + $0.searchCategory) },
                tier: 4
            )
        } else if tokens.isEmpty {
            let rows = fetchDrinkTierLIKE(
                db: db,
                whereClause: "(search_name || ' ' || search_brand || ' ' || search_category) LIKE ? ESCAPE '\\'",
                patterns: ["%" + likeEscaped(foldedQuery) + "%"],
                promotion: unqualifiedPromotion()
            )
            gather(rows, keep: { row in
                let haystack = row.searchName + " " + row.searchBrand + " " + row.searchCategory
                return haystack.contains(foldedQuery)
            }, tier: 4)
        }

        // Fuzzy-tier local-IDF coverage scores (P49 §5B), over
        // the floor-kept fetched tier-4 rows only; the haystack
        // adds the category, matching tier 3. The stopword-only
        // fallback gathers no scores and keeps the rowid tail.
        var fuzzyScores: [Int64: Double] = [:]
        if !tokens.isEmpty {
            let tier4Rows = gathered.filter { $0.tier == 4 }.map(\.row)
            if !tier4Rows.isEmpty {
                let haystacks = tier4Rows.map { $0.searchName + " " + $0.searchBrand + " " + $0.searchCategory }
                let total = Double(haystacks.count)
                var idf: [String: Double] = [:]
                for token in tokens {
                    let df = haystacks.reduce(0) { $0 + ($1.contains(token) ? 1 : 0) }
                    idf[token] = log(total / Double(max(1, df)))
                }
                for (row, haystack) in zip(tier4Rows, haystacks) {
                    fuzzyScores[row.rowid] = tokens.reduce(0.0) { $0 + (haystack.contains($1) ? idf[$1, default: 0] : 0) }
                }
            }
        }

        // Patch 261: decorate-sort (favorite/boost/score keys
        // once per row). Patch 680 order, mirroring foods:
        // strong before fuzzy, favorites within group, plain
        // generic exact (plain Water / Coffee tops the
        // branded exact rows instead of sitting at its
        // bundle position), exact, boost, tier, fuzzy
        // score/rank or bundle order. Before, boost beat
        // tier and exact rows kept bundle order, so branded
        // Water led and 99 identical unbranded Water rows
        // repeated. Identical-display rows dedupe after
        // the sort, best-ranked twin kept. Drink favorites
        // and boost are name-keyed, so every same-name row
        // shares them — the plain row still tops its name.
        struct Decorated {
            let sequence: Int
            let tier: Int
            let row: LightDrinkRow
            let isFavorite: Bool
            let boost: Int
            let fuzzyScore: Double?
        }
        let decorated = gathered.map { item in
            Decorated(
                sequence: item.sequence,
                tier: item.tier,
                row: item.row,
                isFavorite: favorites.contains(item.row.row.name),
                boost: boost?[item.row.row.name] ?? 0,
                fuzzyScore: fuzzyScores[item.row.rowid]
            )
        }
        let ordered = decorated.sorted { a, b in
            let aWeak = a.tier == 4
            let bWeak = b.tier == 4
            if aWeak != bWeak { return bWeak }
            if a.isFavorite != b.isFavorite { return a.isFavorite }
            let aPlain = a.tier == 0 && isGenericBrand(a.row.row.brand)
            let bPlain = b.tier == 0 && isGenericBrand(b.row.row.brand)
            if aPlain != bPlain { return aPlain }
            let aExact = a.tier == 0
            let bExact = b.tier == 0
            if aExact != bExact { return aExact }
            if a.boost != b.boost { return a.boost > b.boost }
            if a.tier != b.tier { return a.tier < b.tier }
            if a.tier == 4, let aScore = a.fuzzyScore, let bScore = b.fuzzyScore {
                if aScore != bScore { return aScore > bScore }
                if a.row.rank != b.row.rank { return a.row.rank < b.row.rank }
            } else if a.row.rowid != b.row.rowid {
                return a.row.rowid < b.row.rowid
            }
            return a.sequence < b.sequence
        }
        return dedupedByDisplayKey(ordered.map(\.row.row)) { row in
            drinkDisplayDedupeKey(name: row.name, brand: row.brand, category: row.category, amountOz: row.amountOz)
        }
    }

    /// Legacy renames for the given old names, from
    /// `drink_legacy_map` (one IN query on its primary key).
    /// Names with no map row are absent from the result.
    static func legacyMappings(for names: [String]) -> [String: String] {
        guard !names.isEmpty else { return [:] }
        let placeholders = names.map { _ in "?" }.joined(separator: ",")
        return BundledSQLiteStore.withDatabase { db in
            let rows = sqliteQuery(db, sql: "SELECT old_name, new_name FROM drink_legacy_map WHERE old_name IN (\(placeholders))", bind: { statement in
                for (offset, name) in names.enumerated() {
                    sqliteBindText(statement, Int32(offset + 1), name)
                }
            }, map: { statement in
                (old: sqliteColumnText(statement, 0) ?? "", new: sqliteColumnText(statement, 1) ?? "")
            })
            return Dictionary(rows.map { ($0.old, $0.new) }, uniquingKeysWith: { first, _ in first })
        } ?? [:]
    }

    /// The subset of the given names present in the new drinks
    /// table (one IN query, one scan — no per-name scans).
    static func existingDrinkNames(_ names: [String]) -> Set<String> {
        guard !names.isEmpty else { return [] }
        let placeholders = names.map { _ in "?" }.joined(separator: ",")
        return BundledSQLiteStore.withDatabase { db in
            Set(sqliteQuery(db, sql: "SELECT name FROM drinks WHERE name IN (\(placeholders))", bind: { statement in
                for (offset, name) in names.enumerated() {
                    sqliteBindText(statement, Int32(offset + 1), name)
                }
            }, map: { sqliteColumnText($0, 0) }))
        } ?? []
    }
}

// MARK: - One-time catalogue migration (Patch 115)

/// Migrates stored favorites from the JSON catalogues to the
/// SQLite database, once. Idempotent: a `UserDefaults` flag
/// records completion, and re-running is a no-op. Runs at app
/// launch (see `PlatonApp`); if the database is unavailable the
/// migration is skipped WITHOUT setting the flag, so it retries
/// on a later launch instead of dropping favorites against a
/// missing database. Patch 138: the same retry rule covers a
/// failed fetch or save inside a pass — a pass sets its flag
/// only when it fetched and saved successfully, so a transient
/// failure retries on a later launch instead of permanently
/// skipping the migration. Nothing else is touched: custom foods,
/// custom drinks, logged entries, and saved meals keep their
/// snapshots verbatim. V2 (Patch 133) adds a second one-shot
/// flag for the rebuilt database: food favorites remap through
/// the generated `foodRemapV2` table and drink favorites
/// re-run through the fresh bundled `drink_legacy_map`.
enum BundledDatabaseMigration {

    private static let flagKey = "platonBundledDatabaseMigrationV1"
    private static let flagKeyV2 = "platonBundledDatabaseMigrationV2"

    @MainActor
    static func runIfNeeded(container: ModelContainer) {
        // Patch 261: the migrated-flag check comes FIRST.
        // `isDatabaseAvailable` probes (opens) the 221 MB
        // bundled database; on every launch after the one-time
        // migration that probe was pure waste. Both flags set
        // = nothing to do, no probe. Either flag unset keeps
        // the exact old path, probe included.
        guard !UserDefaults.standard.bool(forKey: flagKey)
                || !UserDefaults.standard.bool(forKey: flagKeyV2) else { return }
        guard FoodDatabase.isDatabaseAvailable else { return }
        let context = ModelContext(container)
        // V2 FIRST (Patch 133.1, F70): for a direct pre-115 -> 133
        // upgrader neither flag is set, and the V1 food pass below
        // deletes bare-barcode favorites that do not resolve in the
        // new database before V2 ever sees them — but every
        // foodRemapV2 key is such a bare barcode, so V1 deleted
        // exactly the stars V2 exists to rescue. Running V2 first
        // lets the remap rescue them; the V1 pass that follows is
        // idempotent on the survivors (remapped keys resolve, and
        // for keys V2 did not remap the source:name handling is
        // identical), so it changes nothing for these users. Users
        // who already carry the V1 flag skip the V1 block entirely,
        // exactly as before, so their path is the V2-only pass
        // unchanged. Fresh installs run both passes on empty
        // favorites, as before. The drink pass re-runs in both
        // blocks unchanged: it reads the fresh drink_legacy_map
        // bundled in the new database. Patch 138 (F112): each
        // flag is set only when its own block — food pass and
        // drink pass — fetched and saved successfully. A failed
        // pass leaves its flag unset, so the next launch retries
        // that block; each block is idempotent, so re-running a
        // block whose food pass already saved is harmless.
        if !UserDefaults.standard.bool(forKey: flagKeyV2) {
            let foodOK = migrateFoodFavoritesV2(context: context)
            let drinkOK = migrateDrinkFavorites(context: context)
            if foodOK && drinkOK {
                UserDefaults.standard.set(true, forKey: flagKeyV2)
            }
        }
        if !UserDefaults.standard.bool(forKey: flagKey) {
            let foodOK = migrateFoodFavorites(context: context)
            let drinkOK = migrateDrinkFavorites(context: context)
            if foodOK && drinkOK {
                UserDefaults.standard.set(true, forKey: flagKey)
            }
        }
    }

    /// Food favorites resolve-or-drop, with two guards the bare
    /// rule would get wrong. Only BARE barcode keys are dropped
    /// when unresolvable. `source:name` keys are kept as-is when
    /// the database cannot adjudicate them — custom foods
    /// ("Custom food:<name>") and live-lookup foods
    /// ("Open Food Facts:<name>") share that form, and dropping
    /// them would silently unstar the user's own foods. And a
    /// `source:name` key whose name folds to a bundled row (the
    /// harvest turned "Café" into "Cafe") is REWRITTEN to the
    /// bundled spelling, so the star survives the rename; a
    /// rewrite that collides with an already-stored key keeps
    /// one copy. (Every bundled row carries a barcode, so every
    /// bundled favorite key is a bare barcode key; seed
    /// favorites all resolve.) Returns false when the fetch or
    /// the save fails (Patch 138, F112) — the caller then leaves
    /// the block's flag unset so the pass retries on a later
    /// launch. A pass with nothing to change succeeds: no save
    /// is needed. The database-availability guard keeps a pass
    /// that cannot adjudicate keys from deleting on empty
    /// lookups.
    private static func migrateFoodFavorites(context: ModelContext) -> Bool {
        guard FoodDatabase.isDatabaseAvailable else { return false }
        let descriptor = FetchDescriptor<FavoriteFood>()
        guard let stored = try? context.fetch(descriptor) else { return false }
        // Patch 517: a live Open Food Facts star is a bare
        // barcode that may exist ONLY in the live cache, not
        // the bundled database. If this pass ever runs after
        // such a star exists (restore/import ordering, flags
        // unset), the bare-barcode drop below would delete a
        // live star. Keys the live cache can resolve are
        // kept as-is, like the source:name keys.
        let liveKeys = Set(LiveFoodCache.itemsByFoodKey().keys)
        var targets: [(favorite: FavoriteFood, target: String?)] = []
        targets.reserveCapacity(stored.count)
        for favorite in stored {
            let key = favorite.foodKey
            if FoodDatabase.lookupByFoodKey(key) != nil
                || liveKeys.contains(canonicalFoodKey(key)) {
                targets.append((favorite, key))
            } else if key.contains(":") {
                targets.append((favorite, FoodDatabase.foldedFoodKey(for: key) ?? key))
            } else {
                targets.append((favorite, nil))
            }
        }
        var changed = false
        var seen = Set<String>()
        for (favorite, target) in targets {
            guard let target, seen.insert(target).inserted else {
                context.delete(favorite)
                changed = true
                continue
            }
            if favorite.foodKey != target {
                favorite.foodKey = target
                changed = true
            }
        }
        if changed {
            do {
                try context.save()
            } catch {
                return false
            }
        }
        return true
    }

    /// V2 food pass (Patch 133): the rebuilt database drops the
    /// folded-key duplicate rows the old database shipped, so a
    /// favorite key that resolved against the old database may
    /// not resolve against the new one. Resolution order: the key
    /// itself resolves (unchanged row) -> the Patch 133 remap
    /// (dropped key -> survivor key, every value verified present
    /// in the rebuilt database at build time and re-checked here,
    /// so a stale entry can never point a star at a missing row)
    /// -> the V1 `source:name` handling (folded rewrite, else
    /// kept as-is: custom and live-lookup foods the database
    /// cannot adjudicate) -> bare barcodes drop, exactly as V1.
    /// Logged entries, saved meals, and custom foods are never
    /// touched: they store snapshots and custom records, not
    /// bundled keys, so the rebuild cannot orphan them. The
    /// dedupe tail is V1's, duplicated verbatim rather than
    /// refactored, so the proven V1 path is untouched. Returns
    /// false when the fetch or the save fails (Patch 138, F112),
    /// like the V1 pass, so a failed pass retries on a later
    /// launch instead of being marked complete.
    private static func migrateFoodFavoritesV2(context: ModelContext) -> Bool {
        guard FoodDatabase.isDatabaseAvailable else { return false }
        let descriptor = FetchDescriptor<FavoriteFood>()
        guard let stored = try? context.fetch(descriptor) else { return false }
        // Patch 517: same live-star guard as the V1 pass —
        // a bare barcode resolvable only through the live
        // Open Food Facts cache is kept, never dropped.
        let liveKeys = Set(LiveFoodCache.itemsByFoodKey().keys)
        var targets: [(favorite: FavoriteFood, target: String?)] = []
        targets.reserveCapacity(stored.count)
        for favorite in stored {
            let key = favorite.foodKey
            if FoodDatabase.lookupByFoodKey(key) != nil
                || liveKeys.contains(canonicalFoodKey(key)) {
                targets.append((favorite, key))
            } else if let survivor = foodRemapV2[key],
                      FoodDatabase.lookupByFoodKey(survivor) != nil {
                targets.append((favorite, survivor))
            } else if key.contains(":") {
                targets.append((favorite, FoodDatabase.foldedFoodKey(for: key) ?? key))
            } else {
                targets.append((favorite, nil))
            }
        }
        var changed = false
        var seen = Set<String>()
        for (favorite, target) in targets {
            guard let target, seen.insert(target).inserted else {
                context.delete(favorite)
                changed = true
                continue
            }
            if favorite.foodKey != target {
                favorite.foodKey = target
                changed = true
            }
        }
        if changed {
            do {
                try context.save()
            } catch {
                return false
            }
        }
        return true
    }

    // MARK: - Patch 133 food remap (generated; see db-harvest/build_remaps.py)
// Generated by db-harvest/build_remaps.py — Patch 133 V2 migration.
// Maps dropped food keys (barcode or "source:name") to survivor keys.
// Every value was verified present in the rebuilt foods.sqlite.
static let foodRemapV2: [String: String] = [
    "0001403701389": "4061462801389",
    "00022002": "00088008",
    "0003006013180": "0003006012749",
    "00030223": "3596710496945",
    "0004131802080": "0041318020526",
    "0004141543362": "0041415633629",
    "0009542026653": "0037466053820",
    "0010089484158": "0017082470157",
    "0011110022820": "0011110022691",
    "0011110883681": "0011110883650",
    "0011215679158": "0011215678939",
    "0011225122033": "0011225122026",
    "0018102100108": "0020138138321",
    "0021230985943": "0021130282586",
    "0024126018268": "0024126018770",
    "0033604004280": "0033604002125",
    "0034000077106": "0034000077175",
    "0034000225156": "0034000225774",
    "0034000531172": "03401907",
    "0034000567195": "0034000567225",
    "0034000870219": "0034000870370",
    "0035826096777": "0035826096760",
    "0036655079108": "0036655079092",
    "0040600361439": "0040600043328",
    "0041000437298": "0041000437267",
    "0041268119415": "0041268194155",
    "0041268135851": "0041268132058",
    "0041268206186": "0041268122240",
    "0041358500156": "0041358501238",
    "0041383774508": "0041383154508",
    "0041498206123": "0041498206116",
    "0041508803861": "0041508803854",
    "0041695309719": "0041695309795",
    "0041695310715": "0041695310791",
    "0043000062814": "0043000062777",
    "0046000831006": "0046000860312",
    "0049022515260": "0049022744851",
    "0049022847309": "0049022703957",
    "0049022873599": "0049022873582",
    "0050428083086": "0050428083093",
    "0050428087138": "0050428087145",
    "0050428451472": "0050428450192",
    "0051379104127": "0051379103052",
    "0051900400261": "0051900016028",
    "0052100010595": "0052100034874",
    "0052100025759": "0052100570075",
    "0065000034042": "3083680482042",
    "0066613701024": "0066613337025",
    "0068200148953": "0006820014895",
    "0070305005529": "0070305006526",
    "0072101344697": "0072101012206",
    "0072600042155": "0072600016071",
    "0073621077201": "0073621003958",
    "0073981340694": "0073981340687",
    "0074175301736": "0074175301552",
    "0074175301743": "0074175301538",
    "0074175464301": "0074175446482",
    "0074175820008": "0074175819996",
    "0074690065540": "0074690064444",
    "0074892707089": "0748927070897",
    "0075002313137": "0075002723141",
    "0075391013984": "0075391030592",
    "0076410902937": "0076410902074",
    "0077172667201": "0077172667171",
    "0077636010512": "0077636010413",
    "0077890387702": "0077890373842",
    "0077890575659": "0202869315237",
    "0078000039108": "0078000035308",
    "0078742012896": "0194346116805",
    "0078742113340": "0078742048017",
    "0079200530297": "0079200325725",
    "0079893126517": "0079893110691",
    "0084000589895": "0028400769228",
    "0085239260173": "0085239262535",
    "0085239342343": "0085239301784",
    "0085239939314": "0085239939529",
    "0085239939512": "0085239939529",
    "0092227787123": "0092227878081",
    "0099482539566": "0099482539573",
    "01502268": "4260363482196",
    "0190912720025": "0190912100056",
    "0194346122189": "0078742013275",
    "0200570000060": "20057640",
    "0200829009264": "0200829007666",
    "0200903025579": "0200903609892",
    "0202495508720": "0202869315237",
    "0202495609175": "0202869315237",
    "02071404": "4311501491652",
    "0207299002948": "0075501972972",
    "0209363107030": "0217321905192",
    "0212473408492": "0203141307995",
    "0215390227139": "0235057525125",
    "0218320810197": "0208087400007",
    "0248142013490": "0200829007666",
    "0261046403129": "0261046703540",
    "02627241": "4001956215414",
    "0270476311621": "0270476211952",
    "0284510166511": "0627843538424",
    "0299006515315": "0075501972972",
    "0341627002818": "0891627002542",
    "0345045306466": "4251105514572",
    "0440854599488": "4021851599419",
    "0497514113027": "0497514111023",
    "05547289": "4025500289386",
    "0596355867547": "0850011381335",
    "0600350124318": "0600350124311",
    "0609613285738": "0609613285721",
    "0628678725553": "0628678725140",
    "0639277990112": "0639277576255",
    "0643297070228": "0050428411407",
    "0645457292839": "0645457110942",
    "0655956004383": "0655956004291",
    "0673181006712": "0834366438814",
    "0688267003400": "0688267133121",
    "0688267162091": "0688267161834",
    "0695457125651": "8695077125651",
    "0708820106994": "0708820106758",
    "0708820953246": "0708820953208",
    "0719283812292": "0708820773899",
    "0724447620798": "0850047620798",
    "0737094211226": "0737094211141",
    "0744994009594": "0744994009549",
    "0748927060515": "0748927026658",
    "0753695280065": "0753695260067",
    "0764014000066": "0764014000493",
    "0764460991284": "8904406390623",
    "0766298001753": "0766298001746",
    "0768395479381": "0034000449002",
    "0768395494674": "0768395481988",
    "0795706000965": "0795706000972",
    "0801538345379": "0080153214059",
    "0810090991009": "0810090991030",
    "0810093786275": "0810093786268",
    "0810113511450": "0810113510828",
    "0819496021969": "0810155484347",
    "0826088519339": "0826088511104",
    "0829515326586": "0829515336264",
    "0831604002356": "7802900002312",
    "0840229305902": "0840229306145",
    "0850005324843": "0850005324713",
    "0850038905460": "0850038905453",
    "0850057089806": "0850057089240",
    "0850065948249": "0850065948256",
    "0850069093983": "0185689000272",
    "0850511006455": "0851921006455",
    "0850975006718": "0850975006534",
    "0854143006586": "0854143006562",
    "0856648000380": "0856648000359",
    "0857127003113": "0857127003267",
    "0857965075105": "0857965007861",
    "0874659002926": "0874659000144",
    "0890600200494": "8906002004430",
    "09180253": "27082591",
    "09823123": "02343518",
    "2000000046198": "03826433",
    "2000000109973": "2000000109975",
    "2000000151431": "2000000151605",
    "20034641": "20030391",
    "2027225005793": "2027225008299",
    "2027724006710": "2027225008299",
    "20325183": "20162849",
    "2202110801180": "8852537012214",
    "2202932003090": "05117303",
    "2220474009646": "4056489022053",
    "2224658080629": "2224658061925",
    "2244380004847": "2106086002346",
    "2245333043296": "2245333039039",
    "2264757034833": "2453637031554",
    "2305245002948": "2305245003648",
    "2315002010123": "2315005010106",
    "2350258004359": "2350258004397",
    "2380841347518": "7624841347518",
    "2382669216328": "2382668512483",
    "2400305003603": "2409000002454",
    "24037976": "4099200177885",
    "2405134588220783016115": "4000515007125",
    "24934664": "24845953",
    "2498505080364": "2969083003149",
    "26006789": "2006050016549",
    "2816270001900": "2816270001344",
    "28458036": "4008452036635",
    "2848900004418": "7802900004408",
    "3019081236342": "3019080067039",
    "3021762448333": "3021762516391",
    "3033610070900": "3033610075950",
    "3033610072355": "3033610075950",
    "3033710055227": "3033710055203",
    "3038686601812": "3038680063661",
    "3070220282620": "3080920989620",
    "3073781099225": "3073781099249",
    "3096760386105": "3095750386105",
    "3104544074019": "3104544073821",
    "3110811057586": "3095756218011",
    "3154230801207": "3154230801610",
    "3155250367889": "3155250361429",
    "3180940087723": "3180940089406",
    "3182280072124": "3182280072162",
    "3222110024005": "3341504004802",
    "3222471002926": "3222471002988",
    "3222471103203": "3222471103210",
    "3222472693703": "3222477013445",
    "3222473166107": "3222473166091",
    "3222474870614": "3222472777519",
    "3222476752574": "3222476752581",
    "3222477013360": "3222470004723",
    "3222477790469": "3222473419098",
    "3228022140086": "3228023060192",
    "3242272348566": "3242272348559",
    "3243610098921": "3243610098907",
    "3256221667806": "3256221667790",
    "3256221952292": "3256221952599",
    "325622366210600": "3256223662106",
    "3256224231462": "3256224231486",
    "325622439538600": "3256220367899",
    "325622847314100": "3256220505642",
    "325622928007600": "3256229280076",
    "3257980019912": "3257980336286",
    "3262970805710": "3262970808025",
    "3266140058824": "3266140057824",
    "3270160745555": "3270160890156",
    "3275461006800": "3275461001003",
    "3276650126019": "3276650126187",
    "3280249800204": "3280249801508",
    "3302180001004": "3302180002001",
    "3302740047336": "3095757901011",
    "3322680006613": "3322680009492",
    "3348680000079": "3348680000369",
    "3412290015997": "3412290011074",
    "3450970000963": "16702554",
    "3451790851759": "0345179011252",
    "3451790991233": "3451790186677",
    "3473904042372": "0445291225275",
    "3560070969678": "3245412890987",
    "3560071111656": "3560071221522",
    "3560071534301": "3245411815141",
    "3564700004777": "3564700004760",
    "3596710383696": "3596710383689",
    "3596710448340": "3596710451319",
    "3596710464715": "3596710478125",
    "3596710465804": "3596710465828",
    "3596710477302": "3596710477296",
    "3596710492138": "3596710492145",
    "3596710522590": "3596710354092",
    "3608394447707": "3608394447547",
    "3608580005124": "3608580008262",
    "3700785480031": "3700785000031",
    "3760267400766": "3760267400858",
    "3770000535693": "3760128849413",
    "3770003809128": "02069538",
    "3850108031263": "3850108037388",
    "4000540041873": "4000540081886",
    "4001784113111": "4001784010458",
    "4001956211386": "4001956211218",
    "4002221027923": "4002221015104",
    "4002468228855": "4002468228954",
    "4002966004104": "4002966004678",
    "4008100164635": "04815716",
    "4010355178015": "4010355370440",
    "4013595644210": "4013595644227",
    "4017100282713": "4017100253515",
    "4017434003701": "4017434002575",
    "4056489351825": "4056489022978",
    "4056489451075": "4056489450962",
    "4056489678823": "4056489678755",
    "4056489730316": "20440268",
    "4058172241345": "5000037615821",
    "4058172831669": "4066447148565",
    "4061459595086": "07631160",
    "4061459792102": "4061461229917",
    "4061463401717": "4099100216844",
    "4061463978905": "4061462679681",
    "4061464437760": "4061462989544",
    "4062300423503": "4062300282773",
    "4069365842928": "4061463811783",
    "4099200011622": "4099200171890",
    "4104060010958": "4104060025815",
    "4104420045866": "12445806",
    "4104420180505": "4104420180567",
    "4104450003188": "4105960003941",
    "42413653": "42369943",
    "4260066932042": "4260066931052",
    "4260363498876": "4260363497879",
    "4262410835030": "4260640854029",
    "4304256438669": "4304218438669",
    "4305720074345": "4305720001457",
    "4306188434726": "4306188041634",
    "4311501447116": "4311501350881",
    "4311501635094": "4311501026731",
    "4311501671191": "4311501159804",
    "4311501767658": "4311501672921",
    "4316268464567": "4316268513791",
    "4316268545884": "42489894",
    "4316268688222": "01488647",
    "4316268703208": "4316268722094",
    "4337185462801": "4103520002809",
    "4337256204538": "4388860640458",
    "4337256285384": "4337256287968",
    "4337256519052": "4388844148123",
    "4337256679978": "4337256104623",
    "4337256754705": "4337256264440",
    "4337256756600": "4337256621601",
    "4388844216792": "4388844177314",
    "4607092632643": "11249955",
    "4630055070329": "4670149301588",
    "4673743550352": "4673728135925",
    "4680046729309": "4610169568479",
    "4770349232788": "3080216060156",
    "4820003481561": "4820003482407",
    "4823005211884": "4823005204596",
    "4850089001216": "4850089001209",
    "4967825003226": "0090976120338",
    "4987176108630": "8901058006292",
    "5000112592153": "5000112514100",
    "5000118061905": "7615200514023",
    "5000169663424": "5000169663400",
    "5011038022273": "5011038139766",
    "5033579001906": "5033579013329",
    "5035230100027": "5035230100072",
    "5038862236812": "5038862230001",
    "5038862333306": "5038862333313",
    "5053990118977": "5053990123568",
    "5056517311264": "5056517316153",
    "5059883118277": "5055534325865",
    "5059883118291": "5055936800427",
    "5059883169897": "5055936800151",
    "5060896624945": "5060896622644",
    "52315671": "3123931281199",
    "5281128104824": "5281128104817",
    "5400113723752": "5400117598103",
    "5400117588838": "5400117588814",
    "5400141234534": "5400141234572",
    "5400141380422": "5400141331691",
    "5413548280189": "8000500238899",
    "5419980010735": "5419980010780",
    "5449000059727": "5000112642698",
    "5449000204394": "5449000204332",
    "5449000213617": "5449000213600",
    "5449000224699": "5449000224200",
    "5507408004562": "7501008001363",
    "5600499519622": "5607780010189",
    "5601363012645": "8410199021052",
    "5604127000216": "5902768611076",
    "5701979994707": "5701979994653",
    "5745000052837": "5902860418344",
    "5900512320601": "5907809284158",
    "5900541007832": "5900541007863",
    "5903767002452": "5903767003480",
    "5999086458308": "5999086438065",
    "6004110033921": "8003180033921",
    "6132522250084": "6132522250091",
    "6288857444206": "3688857000090",
    "6300900237402": "6300900237396",
    "6415600574556": "5000112638868",
    "6415712103040": "08671981",
    "6754602003047": "8853662003078",
    "6953652007696": "4099100116359",
    "7032069105283": "7032069205778",
    "7061319075366": "4061459075366",
    "7310532305492": "7310532305485",
    "7312060005417": "7312060502251",
    "7315122338324": "1404863490005",
    "7500313202340": "7500313202331",
    "7500515202341": "7500515202331",
    "7501209703080": "7501209703073",
    "7501295640726": "7501295640719",
    "7610058218260": "7610058008601",
    "7610095002006": "7610095003003",
    "7610095125002": "7610095147004",
    "7613035336223": "7613035336193",
    "7613035937390": "7613035937420",
    "7613036849395": "15987952",
    "7614200009096": "7614200009171",
    "7617400047318": "7617400047325",
    "7630294505375": "7630294506204",
    "7790070507358": "7790070507341",
    "7801552008260": "7801552000691",
    "7801620010775": "7801620010485",
    "7801930001777": "7801930001845",
    "7802900005245": "7802900005238",
    "7803525979546": "0843525999004",
    "7804627173009": "7804627173337",
    "7808744500039": "7808744500038",
    "8000050026373": "8000050840924",
    "8000483151000": "8000483152533",
    "8001505000399": "8001505008005",
    "8001561009367": "8001561350858",
    "8001665705578": "8001665708050",
    "8002270186622": "8002270296604",
    "8005120002011": "80180180",
    "8008660890001": "8008660890025",
    "8402001000706": "8480000234247",
    "8410076901248": "8410076610416",
    "8437012899445": "8437009729946",
    "8445290172846": "7613036731607",
    "8455890941612": "3451790015649",
    "8586024422414": "8586024422391",
    "8595229919254": "8595229918653",
    "8710438108187": "8710438101614",
    "8710438124057": "8710438105735",
    "8712100876622": "8712100875519",
    "8715300505743": "5410438010031",
    "8718774014995": "8718774014896",
    "8719200112148": "8719200019577",
    "8723400776291": "87108019",
    "8901058007268": "89080672",
    "8901063016880": "8901063016873",
    "8996001355633": "8850580200039",
    "9001455014940": "9001455011949",
    "9002490249922": "90446412",
    "9002490289560": "90446412",
    "9028800638644": "9028800616482",
    "9044400918863": "9044400823839",
    "9100000047607": "9100000738352",
    "9100000091532": "9100000091501",
    "9100000709246": "9100000707228",
    "9172772744343": "0005561285477",
    "9300830091904": "9300830091898",
    "9318122389196": "9318122389127",
    "9384542366734": "7622210396334",
]

    /// Drink favorites: each stored name resolves through
    /// `drink_legacy_map` (old name to new name). A mapped target
    /// is followed ONLY when it exists in the new drinks table
    /// (Patch 138, G14 — the V2 food pass's survivor re-check,
    /// mirrored here, so a stale map entry can never point a
    /// star at a missing row; latent on this revision, where
    /// every mapped target exists). Names the map cannot match
    /// are kept as-is (Patch 138, F113 — the food pass's
    /// keep-as-is fallback for keys the database cannot
    /// adjudicate), whether they exist in the new drinks table,
    /// name a custom drink, or match nothing at all: no drink
    /// star is dropped by this pass. A rename onto an
    /// already-starred name stars it exactly once (the
    /// `migrateFavoriteDrinkName` semantics). Order is
    /// preserved; the store is rewritten only when something
    /// actually changed. Returns false when the database is
    /// unavailable or the custom-drink fetch fails (Patch 138,
    /// F112) — the caller then leaves the block's flag unset so
    /// the pass retries on a later launch. An empty favorites
    /// list succeeds: there is nothing to migrate.
    private static func migrateDrinkFavorites(context: ModelContext) -> Bool {
        guard FoodDatabase.isDatabaseAvailable else { return false }
        let raw = UserDefaults.standard.string(forKey: "platonFavoriteDrinkNames") ?? "[]"
        let names = decodeFavoriteDrinkNames(raw)
        guard !names.isEmpty else { return true }
        let customNames: Set<String>
        do {
            let descriptor = FetchDescriptor<CustomDrink>()
            let drinks = try context.fetch(descriptor)
            customNames = Set(drinks.map(\.name))
        } catch {
            return false
        }
        let mapped = DrinkCatalog.legacyMappings(for: names)
        // G14: verify mapped targets exist, in the same single
        // query that checks the stored names themselves.
        let existing = DrinkCatalog.existingDrinkNames(names + Array(mapped.values))
        var changed = false
        var result: [String] = []
        var seen = Set<String>()
        for name in names {
            let resolved: String
            if let newName = mapped[name], existing.contains(newName) {
                resolved = newName
            } else if existing.contains(name) || customNames.contains(name) {
                resolved = name
            } else {
                // F113: unadjudicable — keep as-is, never drop.
                resolved = name
            }
            guard seen.insert(resolved).inserted else {
                changed = true
                continue
            }
            if resolved != name { changed = true }
            result.append(resolved)
        }
        if changed {
            UserDefaults.standard.set(encodeFavoriteDrinkNames(result), forKey: "platonFavoriteDrinkNames")
        }
        return true
    }
}

// MARK: - Patch 351: recipe/snapshot micros from the database

/// Patch 351 (user, Dec 20, 2026): recipe ingredients imported
/// from CSV carry macros + fiber/sugar/sodium, but the
/// micronutrient columns arrive blank, so the recipe page's
/// Nutrition facts showed only three rows. The foods are in
/// the bundled database — retrieve the missing nutrients from
/// there instead of leaving them blank. Only missing values
/// are filled (a listed value always wins; zinc goes through
/// `listedZinc`, so the shifted-file gram weights count as
/// missing and are replaced). Lookup is by the ingredient's
/// stored `foodKey` (barcode = exact product) first, then by
/// exact name, with a brand guard on the name path so a
/// same-named different product never donates its numbers.
/// Scaling is by gram weight only (ingredient grams over the
/// database serving's grams). Patch 517: the calorie-ratio
/// fallback and the ml-counts-as-grams bridge are removed —
/// both invented micronutrients (a millilitre of oil is not a
/// gram, and equal calories do not mean equal potassium).
/// No gram bridge on either side leaves the value missing,
/// never invented; the recipe page then shows fewer rows,
/// which is the honest completeness trade (flagged).
extension SavedMealItem {
    var isMissingListedNutrients: Bool {
        fiber == nil || sugar == nil || sodium == nil
            || cholesterol == nil || vitaminC == nil
            || vitaminD == nil || vitaminB12 == nil
            || calcium == nil || iron == nil
            || magnesium == nil || potassium == nil
            || listedZinc == nil
    }

    /// Grams in the ingredient amount as listed, when a bridge
    /// is known; nil when the unit has no verified weight.
    var listedGramWeight: Double? {
        guard servingAmount.isFinite, servingAmount > 0 else { return nil }
        let unit = servingUnit.lowercased()
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        switch unit {
        case "g", "gr", "gm", "gram", "grams":
            return servingAmount
        case "kg":
            return servingAmount * 1000
        case "oz", "oza":
            return servingAmount * 28.3495
        case "lb", "lbs":
            return servingAmount * 453.592
        default:
            break
        }
        if let bridge = weightPerServingUnit, bridge > 0, bridge.isFinite {
            return servingAmount * bridge
        }
        if let weights = unitWeightsGrams {
            for (key, grams) in weights where grams > 0 && grams.isFinite {
                let normalized = key.lowercased()
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if normalized == unit {
                    return servingAmount * grams
                }
            }
        }
        return nil
    }

    func fillingMissingNutrients(from food: FoodItem) -> SavedMealItem {
        let dbGrams: Double? = {
            if let grams = food.servingWeightGrams, grams > 0, grams.isFinite {
                return grams
            }
            let unit = food.servingUnit.lowercased()
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard food.serving.isFinite, food.serving > 0 else { return nil }
            switch unit {
            case "g", "gr", "gm", "gram", "grams":
                return food.serving
            case "kg":
                return food.serving * 1000
            case "oz", "oza":
                return food.serving * 28.3495
            case "lb", "lbs":
                return food.serving * 453.592
            default:
                return nil
            }
        }()
        // Patch 517: gram-weight scale only. No calorie-ratio
        // fallback — it priced missing micros off calories,
        // which invents values the source never listed.
        let factor: Double?
        if let ingredientGrams = listedGramWeight, let dbGrams {
            factor = ingredientGrams / dbGrams
        } else {
            factor = nil
        }
        guard let factor, factor.isFinite,
              factor >= 0.0001, factor <= 1000 else { return self }
        func scaled(_ value: Double?) -> Double? {
            guard let value, value.isFinite, value >= 0 else { return nil }
            let result = value * factor
            return result.isFinite ? result : nil
        }
        var filled = self
        if filled.fiber == nil { filled.fiber = scaled(food.fiber) }
        if filled.sugar == nil { filled.sugar = scaled(food.sugar) }
        if filled.sodium == nil { filled.sodium = scaled(food.sodium) }
        if filled.cholesterol == nil { filled.cholesterol = scaled(food.cholesterol) }
        if filled.vitaminC == nil { filled.vitaminC = scaled(food.vitaminC) }
        if filled.vitaminD == nil { filled.vitaminD = scaled(food.vitaminD) }
        if filled.vitaminB12 == nil { filled.vitaminB12 = scaled(food.vitaminB12) }
        if filled.calcium == nil { filled.calcium = scaled(food.calcium) }
        if filled.iron == nil { filled.iron = scaled(food.iron) }
        if filled.magnesium == nil { filled.magnesium = scaled(food.magnesium) }
        if filled.potassium == nil { filled.potassium = scaled(food.potassium) }
        if filled.listedZinc == nil { filled.zinc = scaled(food.zinc) }
        return filled
    }
}

extension Array where Element == SavedMealItem {
    /// Patch 351: fill every ingredient's missing nutrients
    /// from the bundled database (see `SavedMealItem` above).
    /// Name lookups batch into one query; ingredients that
    /// already list everything are never looked up.
    func fillingMissingNutrientsFromDatabase() -> [SavedMealItem] {
        var resolved: [Int: FoodItem] = [:]
        var namesToResolve: [String] = []
        for (index, item) in enumerated() where item.isMissingListedNutrients {
            if let key = item.foodKey,
               !key.trimmingCharacters(in: .whitespaces).isEmpty,
               let food = FoodDatabase.lookupByFoodKey(key) {
                resolved[index] = food
            } else {
                namesToResolve.append(item.name)
            }
        }
        let byName = namesToResolve.isEmpty
            ? [:]
            : FoodDatabase.lookupItemsByNames(namesToResolve)
        return enumerated().map { index, item in
            guard item.isMissingListedNutrients else { return item }
            if let food = resolved[index] {
                return item.fillingMissingNutrients(from: food)
            }
            guard let food = byName[item.name] else { return item }
            // Brand guard on the name path: a same-named
            // different product must not donate its numbers.
            // "Generic" (the imported placeholder) and a
            // missing brand on either side pass.
            if let brand = item.brand?.trimmingCharacters(in: .whitespaces),
               !brand.isEmpty, brand.lowercased() != "generic",
               let foodBrand = food.brand?.trimmingCharacters(in: .whitespaces),
               !foodBrand.isEmpty {
                let lhs = brand.lowercased()
                let rhs = foodBrand.lowercased()
                guard lhs.contains(rhs) || rhs.contains(lhs) else { return item }
            }
            return item.fillingMissingNutrients(from: food)
        }
    }
}
