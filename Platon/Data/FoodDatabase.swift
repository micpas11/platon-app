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
public struct FoodItem: Codable, Identifiable, Hashable {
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
    /// never matched barcode-less foods.)
    public var foodKey: String {
        if let barcode, !barcode.isEmpty { return barcode }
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
/// version, every function behaves exactly as it did with a missing
/// `foods.json`: empty results, never a crash.
///
/// Note: the XcodeGen project must include `Platon/Resources` as a
/// resource bundle so `Bundle.main` can find `foods.sqlite` at runtime
/// (explicit `project.yml` entry; regeneration required).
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
    private static func foodItem(from statement: OpaquePointer) -> FoodItem {
        FoodItem(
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
    }

    /// Parses the stored `unitWeightsGrams` JSON text. A malformed
    /// value reads as nil (no verified weights), never a crash.
    private static func unitWeights(from json: String?) -> [String: Double]? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([String: Double].self, from: data)
    }

    /// All bundled foods, in bundle (rowid) order. Returns `[]` if
    /// the bundle resource is missing or unreadable — never crashes.
    ///
    /// EXPENSIVE: a full scan of all 500,000 rows. Kept for
    /// compatibility; no UI path calls it. UI paths use the
    /// targeted lookups below.
    public static func loadAll() -> [FoodItem] {
        BundledSQLiteStore.withDatabase { db in
            sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods ORDER BY rowid", bind: { _ in }, map: { foodItem(from: $0) })
        } ?? []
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
    ///   often-logged order. Nil (or a map that misses a row)
    ///   means no boost for that row, and the pre-117 ordering
    ///   is exactly preserved.
    public static func search(
        _ query: String,
        favorites: Set<String>,
        oftenLogged: [String],
        boost: [String: Int]? = nil
    ) -> [FoodItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return emptyQueryResults(favorites: favorites, oftenLogged: oftenLogged)
        }
        let folded = foldedSearchText(trimmed)
        guard !folded.isEmpty else { return [] }
        let tokens = foldedQueryTokens(folded)
        return BundledSQLiteStore.withDatabase { db in
            tieredFoodSearch(db: db, foldedQuery: folded, tokens: tokens, favorites: favorites, oftenLogged: oftenLogged, boost: boost)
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
            // foodKey. Barcode keys match the raw `barcode`
            // column (`foodKey` carries the raw barcode, never
            // the zero-stripped form); `source:name` keys match
            // source + name. The two batches merge in rowid
            // order so a barcode favorite never jumps ahead of
            // an earlier `source:name` favorite.
            var favoriteRows: [(rowid: Int64, item: FoodItem)] = []
            let favoriteBarcodes = favorites.filter { !$0.contains(":") }
            if !favoriteBarcodes.isEmpty {
                let placeholders = favoriteBarcodes.map { _ in "?" }.joined(separator: ",")
                let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE barcode IN (\(placeholders)) ORDER BY rowid", bind: { statement in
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
                if !pairs.isEmpty {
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
            let byName = itemsByNamesLocked(db: db, names: oftenLogged)
            for name in oftenLogged {
                if let (rowid, item) = byName[name], seenIDs.insert(item.id).inserted {
                    seenRowIDs.insert(rowid)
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
        let wanted = normalizedBarcode(code)
        guard !wanted.isEmpty else { return nil }
        let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE barcode_norm = ? ORDER BY rowid LIMIT 1", bind: { sqliteBindText($0, 1, wanted) }, map: { foodItem(from: $0) })
        return rows.first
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
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return BundledSQLiteStore.withDatabase { db in
            if let byBarcode = lookupBarcodeLocked(db: db, code: trimmed) { return byBarcode }
            let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE source = ? AND name = ? ORDER BY rowid LIMIT 1", bind: { statement in
                sqliteBindText(statement, 1, parts[0])
                sqliteBindText(statement, 2, parts[1])
            }, map: { foodItem(from: $0) })
            return rows.first
        }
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
        let placeholders = distinct.map { _ in "?" }.joined(separator: ",")
        let rows = sqliteQuery(db, sql: "SELECT \(foodColumns) FROM foods WHERE name IN (\(placeholders)) ORDER BY rowid", bind: { statement in
            for (offset, name) in distinct.enumerated() {
                sqliteBindText(statement, Int32(offset + 1), name)
            }
        }, map: { statement in
            (name: sqliteColumnText(statement, 0) ?? "", rowid: sqlite3_column_int64(statement, 26), item: foodItem(from: statement))
        })
        var byName: [String: (rowid: Int64, item: FoodItem)] = [:]
        for row in rows where byName[row.name] == nil {
            byName[row.name] = (rowid: row.rowid, item: row.item)
        }
        return byName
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
            var rows = fetchFoodTierFTS(db: db, match: ftsAndMatch(column: nil, tokens: tokens))
            rows += fetchFoodTierLIKE(
                db: db,
                whereClause: tokens.map { _ in "(search_name || ' ' || search_brand) LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                favoriteBarcodes: favorites.filter { !$0.contains(":") },
                oftenNames: oftenLogged
            )
            var seen = Set<Int64>()
            var matched: [LightFoodRow] = []
            for row in rows where seen.insert(row.rowid).inserted {
                let haystack = row.searchName + " " + row.searchBrand
                if tokens.allSatisfy({ haystack.contains($0) }) { matched.append(row) }
            }
            guard !matched.isEmpty else { return [] }
            let items = fetchFoodItems(db: db, rowids: matched.map(\.rowid))
            let oftenIndex: [String: Int] = Dictionary(
                oftenLogged.enumerated().map { ($0.element, $0.offset) },
                uniquingKeysWith: { first, _ in first }
            )
            return Array(items.sorted {
                let aFav = favorites.contains($0.foodKey)
                let bFav = favorites.contains($1.foodKey)
                if aFav != bFav { return aFav }
                // Patch 117 boost: log-count map, highest first,
                // after favorites, before the generic tier.
                let aBoost = boost?[$0.foodKey] ?? 0
                let bBoost = boost?[$1.foodKey] ?? 0
                if aBoost != bBoost { return aBoost > bBoost }
                let aGeneric = isGenericFood($0)
                let bGeneric = isGenericFood($1)
                if aGeneric != bGeneric { return aGeneric }
                let aOften = oftenIndex[$0.name] ?? Int.max
                let bOften = oftenIndex[$1.name] ?? Int.max
                if aOften != bOften { return aOften < bOften }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }.prefix(100))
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
/// is the one the data actually carries, verified against all 23,216
/// bundled entries in `foods.json`: the `brand` field is always
/// present, and exactly 4,031 entries carry brand "Generic" (the only
/// brand value containing "generic" in any case). The comparison is
/// trimmed and case-insensitive so a " generic " variant would still
/// match. A missing or blank brand (possible only for constructed
/// items — custom foods and live-lookup items, whose brand is
/// optional) means the food is unbranded, and is treated the same
/// way. The `source` field carries no generic flag and is not used.
func isGenericFood(_ item: FoodItem) -> Bool {
    guard let brand = item.brand?.trimmingCharacters(in: .whitespacesAndNewlines), !brand.isEmpty else {
        return true
    }
    return brand.lowercased() == "generic"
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
        self.name = normalizedSearchText(item.name)
        self.brand = normalizedSearchText(item.brand ?? "")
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
    let q = normalizedSearchText(query)
    guard !q.isEmpty else { return nil }
    let foldedName = normalizedSearchText(name)
    let foldedHaystack = normalizedSearchText(haystack)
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
    let q = normalizedSearchText(trimmed)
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
            often: oftenIndex[entry.item.name] ?? Int.max
        ))
    }
    ranked.sort {
        if $0.rank != $1.rank { return $0.rank < $1.rank }
        if $0.favorite != $1.favorite { return $0.favorite }
        if $0.often != $1.often { return $0.often < $1.often }
        return $0.sortName < $1.sortName
    }
    return Array(ranked.prefix(100).map(\.item))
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
    return normalizedSearchText(query)
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty && !stopwords.contains($0) }
}

/// Whether every token appears (as a substring) in the food's
/// name or brand. Substring matching, so "egg" finds "Eggs" and
/// "grilled" finds "Grilled" regardless of word order.
func matchesDescriptionTokens(name: String, brand: String?, tokens: [String]) -> Bool {
    guard !tokens.isEmpty else { return false }
    let haystack = normalizedSearchText("\(name) \(brand ?? "")")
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
    return Array(matched.sorted {
        let aFav = favorites.contains($0.foodKey)
        let bFav = favorites.contains($1.foodKey)
        if aFav != bFav { return aFav }
        let aGeneric = isGenericFood($0)
        let bGeneric = isGenericFood($1)
        if aGeneric != bGeneric { return aGeneric }
        let aOften = oftenIndex[$0.name] ?? Int.max
        let bOften = oftenIndex[$1.name] ?? Int.max
        if aOften != bOften { return aOften < bOften }
        return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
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
    /// FTS5 bm25 rank, only for fuzzy-tier rows (lower is better).
    var rank: Double = 0
}

/// The favorite key for a catalogue row: barcode when non-empty,
/// else "source:name" — exactly `FoodItem.foodKey` (whitespace-only
/// barcodes count as present here, matching that formula verbatim).
private func foodKeyForRow(barcode: String?, source: String, name: String) -> String {
    if let barcode, !barcode.isEmpty { return barcode }
    return "\(source):\(name)"
}

extension FoodDatabase {

    /// Light-column list for tier fetches, in `lightFoodRow(from:)`
    /// order: 0 rowid, 1 search_name, 2 search_brand, 3 brand,
    /// 4 barcode, 5 source, 6 name.
    private static let lightFoodColumns = "rowid, search_name, search_brand, brand, barcode, source, name"

    private static func lightFoodRow(from statement: OpaquePointer) -> LightFoodRow? {
        LightFoodRow(
            rowid: sqlite3_column_int64(statement, 0),
            searchName: sqliteColumnText(statement, 1) ?? "",
            searchBrand: sqliteColumnText(statement, 2) ?? "",
            brand: sqliteColumnText(statement, 3),
            barcode: sqliteColumnText(statement, 4),
            source: sqliteColumnText(statement, 5) ?? "",
            name: sqliteColumnText(statement, 6) ?? ""
        )
    }

    private static func lightFoodRowWithRank(from statement: OpaquePointer) -> LightFoodRow? {
        guard var row = lightFoodRow(from: statement) else { return nil }
        row.rank = sqlite3_column_double(statement, 7)
        return row
    }

    /// One FTS5 tier fetch (light rows, no LIMIT: the index
    /// narrows; Swift filtering + sorting decide, so a favorite
    /// at a high rowid is never truncated away by the fetch).
    private static func fetchFoodTierFTS(db: OpaquePointer, match: String) -> [LightFoodRow] {
        let sql = "SELECT foods.rowid, foods.search_name, foods.search_brand, foods.brand, foods.barcode, foods.source, foods.name FROM foods JOIN foods_fts ON foods.rowid = foods_fts.rowid WHERE foods_fts MATCH ?"
        return sqliteQuery(db, sql: sql, bind: { sqliteBindText($0, 1, match) }, map: { lightFoodRow(from: $0) })
    }

    /// One LIKE tier fetch (light rows). LIKE is the fallback that
    /// keeps short tokens working: FTS5's trigram tokenizer
    /// returns nothing for bare tokens under 3 characters
    /// (verified against the real database — "7", "up", "a"
    /// match nothing via MATCH, while the phrase "7 up" does),
    /// and LIKE is substring-exact, matching the old ranking
    /// semantics. Bounded (5,000 rows, favorites and
    /// often-logged first) because a one-character LIKE pattern
    /// can match most of the catalogue; the Swift tier sort
    /// still decides the final order within the fetched set.
    private static func fetchFoodTierLIKE(
        db: OpaquePointer,
        whereClause: String,
        patterns: [String],
        favoriteBarcodes: [String],
        oftenNames: [String]
    ) -> [LightFoodRow] {
        var orderTerms: [String] = []
        var extraBinds: [String] = []
        if !favoriteBarcodes.isEmpty {
            orderTerms.append("CASE WHEN barcode IN (\(favoriteBarcodes.map { _ in "?" }.joined(separator: ","))) THEN 0 ELSE 1 END")
            extraBinds += favoriteBarcodes
        }
        if !oftenNames.isEmpty {
            orderTerms.append("CASE WHEN name IN (\(oftenNames.map { _ in "?" }.joined(separator: ","))) THEN 0 ELSE 1 END")
            extraBinds += oftenNames
        }
        orderTerms.append("rowid")
        let sql = "SELECT \(lightFoodColumns) FROM foods WHERE \(whereClause) ORDER BY \(orderTerms.joined(separator: ", ")) LIMIT 5000"
        return sqliteQuery(db, sql: sql, bind: { statement in
            var index: Int32 = 1
            for pattern in patterns {
                sqliteBindText(statement, index, pattern)
                index += 1
            }
            for value in extraBinds {
                sqliteBindText(statement, index, value)
                index += 1
            }
        }, map: { lightFoodRow(from: $0) })
    }

    /// Fuzzy-tier fetch: trigram-OR MATCH, FTS5 rank order, capped
    /// (the fuzzy tier is recall-heavy by construction — the probe
    /// query returns 9,612 rows — so the rank cap is load-bearing).
    private static func fetchFoodTierFuzzy(db: OpaquePointer, match: String, limit: Int) -> [LightFoodRow] {
        let sql = "SELECT foods.rowid, foods.search_name, foods.search_brand, foods.brand, foods.barcode, foods.source, foods.name, foods_fts.rank FROM foods JOIN foods_fts ON foods.rowid = foods_fts.rowid WHERE foods_fts MATCH ? ORDER BY foods_fts.rank LIMIT ?"
        return sqliteQuery(db, sql: sql, bind: { statement in
            sqliteBindText(statement, 1, match)
            sqliteBindInt64(statement, 2, Int64(limit))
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

    /// The tiered search itself. Tiers fill the 100 slots in
    /// order; within a tier the order is exactly
    /// `rankSearchIndex`'s (favorites, often-logged, folded-name
    /// alphabetical), except the fuzzy tier, where FTS5 rank
    /// replaces alphabetical order after favorites/often-logged
    /// (tiers + favorites ordering sit above rank, per the
    /// search plan). FTS narrows, Swift decides: every tier's
    /// candidates are re-checked against the folded columns in
    /// Swift, so tokenizer quirks can neither invent nor lose a
    /// tier-0–3 match — the LIKE fallback additionally covers
    /// the short-token rows FTS cannot see at all.
    private static func tieredFoodSearch(
        db: OpaquePointer,
        foldedQuery: String,
        tokens: [String],
        favorites: Set<String>,
        oftenLogged: [String],
        boost: [String: Int]?
    ) -> [FoodItem] {
        let oftenIndex: [String: Int] = Dictionary(
            oftenLogged.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let favoriteBarcodes = Array(favorites.filter { !$0.contains(":") })
        var seen = Set<Int64>()
        var ordered: [LightFoodRow] = []

        func sortTier(_ rows: [LightFoodRow], rankOrdered: Bool) -> [LightFoodRow] {
            rows.sorted {
                let aFav = favorites.contains(foodKeyForRow(barcode: $0.barcode, source: $0.source, name: $0.name))
                let bFav = favorites.contains(foodKeyForRow(barcode: $1.barcode, source: $1.source, name: $1.name))
                if aFav != bFav { return aFav }
                // Patch 117 boost: log-count map, highest first,
                // after favorites, before often-logged order. A
                // missing key counts as zero, so callers that
                // pass no boost get the pre-117 order exactly.
                let aBoost = boost?[foodKeyForRow(barcode: $0.barcode, source: $0.source, name: $0.name)] ?? 0
                let bBoost = boost?[foodKeyForRow(barcode: $1.barcode, source: $1.source, name: $1.name)] ?? 0
                if aBoost != bBoost { return aBoost > bBoost }
                let aOften = oftenIndex[$0.name] ?? Int.max
                let bOften = oftenIndex[$1.name] ?? Int.max
                if aOften != bOften { return aOften < bOften }
                if rankOrdered, $0.rank != $1.rank { return $0.rank < $1.rank }
                return $0.searchName < $1.searchName
            }
        }

        func collect(_ rows: [LightFoodRow], keep: (LightFoodRow) -> Bool, rankOrdered: Bool) {
            guard ordered.count < 100 else { return }
            var fresh: [LightFoodRow] = []
            for row in rows where keep(row) && seen.insert(row.rowid).inserted {
                fresh.append(row)
            }
            for row in sortTier(fresh, rankOrdered: rankOrdered).prefix(100 - ordered.count) {
                ordered.append(row)
            }
        }

        // Tier 0: exact folded name.
        collect(
            fetchFoodTierFTS(db: db, match: ftsPhraseMatch(column: "search_name", foldedQuery: foldedQuery)),
            keep: { $0.searchName == foldedQuery },
            rankOrdered: false
        )
        // Tier 1: folded-name prefix. FTS prefix + LIKE prefix
        // (the LIKE side covers short first tokens, which the
        // FTS prefix cannot see).
        if ordered.count < 100, let firstToken = foldedQuery.split(separator: " ").first.map(String.init), !firstToken.isEmpty {
            var rows = fetchFoodTierFTS(db: db, match: ftsPrefixMatch(column: "search_name", token: firstToken))
            rows += fetchFoodTierLIKE(
                db: db,
                whereClause: "search_name LIKE ? ESCAPE '\\'",
                patterns: [likeEscaped(foldedQuery) + "%"],
                favoriteBarcodes: favoriteBarcodes,
                oftenNames: oftenLogged
            )
            collect(rows, keep: { $0.searchName.hasPrefix(foldedQuery) }, rankOrdered: false)
        }
        // Tier 2: every query token in the folded name.
        if ordered.count < 100, !tokens.isEmpty {
            var rows = fetchFoodTierFTS(db: db, match: ftsAndMatch(column: "search_name", tokens: tokens))
            rows += fetchFoodTierLIKE(
                db: db,
                whereClause: tokens.map { _ in "search_name LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                favoriteBarcodes: favoriteBarcodes,
                oftenNames: oftenLogged
            )
            collect(rows, keep: { row in tokens.allSatisfy { row.searchName.contains($0) } }, rankOrdered: false)
        }
        // Tier 3: every query token in name + brand.
        if ordered.count < 100, !tokens.isEmpty {
            var rows = fetchFoodTierFTS(db: db, match: ftsAndMatch(column: nil, tokens: tokens))
            rows += fetchFoodTierLIKE(
                db: db,
                whereClause: tokens.map { _ in "(search_name || ' ' || search_brand) LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                favoriteBarcodes: favoriteBarcodes,
                oftenNames: oftenLogged
            )
            collect(rows, keep: { row in
                let haystack = row.searchName + " " + row.searchBrand
                return tokens.allSatisfy { haystack.contains($0) }
            }, rankOrdered: false)
        }
        // Tier 4: trigram/fuzzy, rank-ordered; or, for a
        // stopword-only query (no tokens — the old substring
        // fallback), the whole folded query as a substring of
        // name or brand. Patch 128.2: the fuzzy fetch is
        // floor-gated — a candidate must share enough trigrams
        // with the name+brand haystack (see `meetsFuzzyFloor`),
        // so gibberish no longer returns weak trigram matches.
        if ordered.count < 100 {
            if !tokens.isEmpty, let fuzzy = ftsTrigramMatch(tokens: tokens) {
                collect(
                    fetchFoodTierFuzzy(db: db, match: fuzzy, limit: 1000),
                    keep: { meetsFuzzyFloor(tokens: tokens, haystack: $0.searchName + " " + $0.searchBrand) },
                    rankOrdered: true
                )
            } else if tokens.isEmpty {
                let rows = fetchFoodTierLIKE(
                    db: db,
                    whereClause: "search_name LIKE ? ESCAPE '\\' OR search_brand LIKE ? ESCAPE '\\'",
                    patterns: ["%" + likeEscaped(foldedQuery) + "%", "%" + likeEscaped(foldedQuery) + "%"],
                    favoriteBarcodes: favoriteBarcodes,
                    oftenNames: oftenLogged
                )
                collect(rows, keep: { $0.searchName.contains(foldedQuery) || $0.searchBrand.contains(foldedQuery) }, rankOrdered: false)
            }
        }

        guard !ordered.isEmpty else { return [] }
        return fetchFoodItems(db: db, rowids: ordered.map(\.rowid))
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

/// Trigram/fuzzy MATCH: per token, its trigrams ORed; tokens
/// ANDed — `("chi" OR "hik" ...) AND ("bre" OR ...)`. Nil when
/// any token yields no trigrams (short tokens): the fuzzy tier
/// is then skipped, and the LIKE fallbacks cover those rows.
private func ftsTrigramMatch(tokens: [String]) -> String? {
    var groups: [String] = []
    for token in tokens {
        let grams = trigrams(of: token)
        guard !grams.isEmpty else { return nil }
        groups.append("(" + grams.map { "\"\($0)\"" }.joined(separator: " OR ") + ")")
    }
    return groups.joined(separator: " AND ")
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
/// are the same tuple shape the picker has always consumed
/// (`BeverageCatalogEntry` decoding + `beverageCatalogEntries`
/// are retained, unused, for the JSON files that stay in the
/// bundle; see the companion).
enum DrinkCatalog {

    /// One catalogue row, in the picker's tuple shape. `rowid`
    /// is the stable row identity (Patch 130.1): name + brand is
    /// NOT unique — 8,420 shipped rows share a (name, brand)
    /// pair — so row identity can never key on name + brand.
    typealias Row = (rowid: Int64, name: String, amountOz: Double, category: String?, brand: String?)

    /// All bundled drinks, in bundle (rowid) order. Returns `[]`
    /// if the database is unavailable; the caller falls back to
    /// the ten hard-coded reference drinks.
    static func loadAllDrinks() -> [Row] {
        BundledSQLiteStore.withDatabase { db in
            sqliteQuery(
                db,
                sql: "SELECT name, brand, category, defaultAmountOz, unit, rowid FROM drinks ORDER BY rowid",
                bind: { _ in },
                map: { drinkRow(from: $0, rowidColumn: 5) }
            )
        } ?? []
    }

    /// Maps one drink row, applying the old
    /// `beverageCatalogEntries` rules: unit must be ounces, name
    /// non-empty, default amount positive; brand whitespace-trimmed
    /// and blank-to-nil; category passed through untrimmed and
    /// un-normalized. A row failing the rules maps to nil (the
    /// shipped database satisfies them by construction).
    /// `rowidColumn` is the rowid's column index in the caller's
    /// SELECT: 5 for `loadAllDrinks`, 8 for the tiered fetches
    /// (`drinkColumns`). The rowid rides the row so the picker
    /// can key rows on it (Patch 130.1).
    private static func drinkRow(from statement: OpaquePointer, rowidColumn: Int32) -> Row? {
        let name = sqliteColumnText(statement, 0) ?? ""
        let brandRaw = sqliteColumnText(statement, 1)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let brand = (brandRaw?.isEmpty == true) ? nil : brandRaw
        let category = sqliteColumnText(statement, 2)
        let amount = sqlite3_column_double(statement, 3)
        let unit = sqliteColumnText(statement, 4) ?? ""
        guard unit.lowercased() == "oz", !name.isEmpty, amount > 0 else { return nil }
        return (rowid: sqlite3_column_int64(statement, rowidColumn), name: name, amountOz: amount, category: category, brand: brand)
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
    static func searchDrinks(_ query: String, favorites: Set<String>, boost: [String: Int]? = nil) -> [Row] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return loadAllDrinks() }
        let folded = foldedSearchText(trimmed)
        guard !folded.isEmpty else { return [] }
        let tokens = foldedQueryTokens(folded)
        return BundledSQLiteStore.withDatabase { db in
            tieredDrinkSearch(db: db, foldedQuery: folded, tokens: tokens, favorites: favorites, boost: boost)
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
        guard let row = drinkRow(from: statement, rowidColumn: 8) else { return nil }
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

    private static func fetchDrinkTierFTS(db: OpaquePointer, match: String) -> [LightDrinkRow] {
        let sql = "SELECT \(drinkColumns) FROM drinks JOIN drinks_fts ON drinks.rowid = drinks_fts.rowid WHERE drinks_fts MATCH ?"
        return sqliteQuery(db, sql: sql, bind: { sqliteBindText($0, 1, match) }, map: { lightDrinkRow(from: $0) })
    }

    private static func fetchDrinkTierLIKE(
        db: OpaquePointer,
        whereClause: String,
        patterns: [String],
        favoriteNames: Set<String>
    ) -> [LightDrinkRow] {
        // Bounded like the food LIKE fallback (5,000 rows,
        // favorites first): a one-character pattern can match
        // most of the catalogue.
        let orderBy: String
        var extraBinds: [String] = []
        if favoriteNames.isEmpty {
            orderBy = "rowid"
        } else {
            orderBy = "CASE WHEN name IN (\(favoriteNames.map { _ in "?" }.joined(separator: ","))) THEN 0 ELSE 1 END, rowid"
            extraBinds = Array(favoriteNames)
        }
        let sql = "SELECT \(drinkColumns) FROM drinks WHERE \(whereClause) ORDER BY \(orderBy) LIMIT 5000"
        return sqliteQuery(db, sql: sql, bind: { statement in
            var index: Int32 = 1
            for pattern in patterns {
                sqliteBindText(statement, index, pattern)
                index += 1
            }
            for value in extraBinds {
                sqliteBindText(statement, index, value)
                index += 1
            }
        }, map: { lightDrinkRow(from: $0) })
    }

    private static func fetchDrinkTierFuzzy(db: OpaquePointer, match: String, limit: Int) -> [LightDrinkRow] {
        let sql = "SELECT \(drinkColumns), drinks_fts.rank FROM drinks JOIN drinks_fts ON drinks.rowid = drinks_fts.rowid WHERE drinks_fts MATCH ? ORDER BY drinks_fts.rank LIMIT ?"
        return sqliteQuery(db, sql: sql, bind: { statement in
            sqliteBindText(statement, 1, match)
            sqliteBindInt64(statement, 2, Int64(limit))
        }, map: { lightDrinkRowWithRank(from: $0) })
    }

    private static func tieredDrinkSearch(
        db: OpaquePointer,
        foldedQuery: String,
        tokens: [String],
        favorites: Set<String>,
        boost: [String: Int]?
    ) -> [Row] {
        var seen = Set<Int64>()
        var ordered: [Row] = []

        func collect(_ rows: [LightDrinkRow], keep: (LightDrinkRow) -> Bool, rankOrdered: Bool) {
            var fresh: [LightDrinkRow] = []
            for row in rows where keep(row) && seen.insert(row.rowid).inserted {
                fresh.append(row)
            }
            fresh.sort {
                let aFav = favorites.contains($0.row.name)
                let bFav = favorites.contains($1.row.name)
                if aFav != bFav { return aFav }
                // Patch 117 boost: log-count map keyed by drink
                // name, highest first, after favorites, before
                // bundle order. A missing key counts as zero.
                let aBoost = boost?[$0.row.name] ?? 0
                let bBoost = boost?[$1.row.name] ?? 0
                if aBoost != bBoost { return aBoost > bBoost }
                if rankOrdered, $0.rank != $1.rank { return $0.rank < $1.rank }
                return $0.rowid < $1.rowid
            }
            ordered += fresh.map(\.row)
        }

        // Tier 0: exact folded name.
        collect(
            fetchDrinkTierFTS(db: db, match: ftsPhraseMatch(column: "search_name", foldedQuery: foldedQuery)),
            keep: { $0.searchName == foldedQuery },
            rankOrdered: false
        )
        // Tier 1: folded-name prefix (FTS prefix + LIKE prefix
        // for short first tokens).
        if let firstToken = foldedQuery.split(separator: " ").first.map(String.init), !firstToken.isEmpty {
            var rows = fetchDrinkTierFTS(db: db, match: ftsPrefixMatch(column: "search_name", token: firstToken))
            rows += fetchDrinkTierLIKE(
                db: db,
                whereClause: "search_name LIKE ? ESCAPE '\\'",
                patterns: [likeEscaped(foldedQuery) + "%"],
                favoriteNames: favorites
            )
            collect(rows, keep: { $0.searchName.hasPrefix(foldedQuery) }, rankOrdered: false)
        }
        // Tier 2: every query token in the folded name.
        if !tokens.isEmpty {
            var rows = fetchDrinkTierFTS(db: db, match: ftsAndMatch(column: "search_name", tokens: tokens))
            rows += fetchDrinkTierLIKE(
                db: db,
                whereClause: tokens.map { _ in "search_name LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                favoriteNames: favorites
            )
            collect(rows, keep: { row in tokens.allSatisfy { row.searchName.contains($0) } }, rankOrdered: false)
        }
        // Tier 3: every query token in name + brand + category
        // (the picker's old haystack: name + kind + brand +
        // category, folded).
        if !tokens.isEmpty {
            var rows = fetchDrinkTierFTS(db: db, match: ftsAndMatch(column: nil, tokens: tokens))
            rows += fetchDrinkTierLIKE(
                db: db,
                whereClause: tokens.map { _ in "(search_name || ' ' || search_brand || ' ' || search_category) LIKE ? ESCAPE '\\'" }.joined(separator: " AND "),
                patterns: tokens.map { "%" + likeEscaped($0) + "%" },
                favoriteNames: favorites
            )
            collect(rows, keep: { row in
                let haystack = row.searchName + " " + row.searchBrand + " " + row.searchCategory
                return tokens.allSatisfy { haystack.contains($0) }
            }, rankOrdered: false)
        }
        // Tier 4: trigram/fuzzy, rank-ordered; or the
        // whole-query substring fallback for stopword-only
        // queries (no tokens). Patch 128.2: floor-gated like
        // foods (see `meetsFuzzyFloor`); the haystack adds the
        // category, matching tier 3.
        if !tokens.isEmpty, let fuzzy = ftsTrigramMatch(tokens: tokens) {
            collect(
                fetchDrinkTierFuzzy(db: db, match: fuzzy, limit: 1000),
                keep: { meetsFuzzyFloor(tokens: tokens, haystack: $0.searchName + " " + $0.searchBrand + " " + $0.searchCategory) },
                rankOrdered: true
            )
        } else if tokens.isEmpty {
            let rows = fetchDrinkTierLIKE(
                db: db,
                whereClause: "(search_name || ' ' || search_brand || ' ' || search_category) LIKE ? ESCAPE '\\'",
                patterns: ["%" + likeEscaped(foldedQuery) + "%"],
                favoriteNames: favorites
            )
            collect(rows, keep: { row in
                let haystack = row.searchName + " " + row.searchBrand + " " + row.searchCategory
                return haystack.contains(foldedQuery)
            }, rankOrdered: false)
        }
        return ordered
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
/// missing database. Nothing else is touched: custom foods,
/// custom drinks, logged entries, and saved meals keep their
/// snapshots verbatim.
enum BundledDatabaseMigration {

    private static let flagKey = "platonBundledDatabaseMigrationV1"

    @MainActor
    static func runIfNeeded(container: ModelContainer) {
        guard !UserDefaults.standard.bool(forKey: flagKey) else { return }
        guard FoodDatabase.isDatabaseAvailable else { return }
        let context = ModelContext(container)
        migrateFoodFavorites(context: context)
        migrateDrinkFavorites(context: context)
        UserDefaults.standard.set(true, forKey: flagKey)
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
    /// favorites all resolve.)
    private static func migrateFoodFavorites(context: ModelContext) {
        let descriptor = FetchDescriptor<FavoriteFood>()
        guard let stored = try? context.fetch(descriptor) else { return }
        var targets: [(favorite: FavoriteFood, target: String?)] = []
        targets.reserveCapacity(stored.count)
        for favorite in stored {
            let key = favorite.foodKey
            if FoodDatabase.lookupByFoodKey(key) != nil {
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
        if changed { try? context.save() }
    }

    /// Drink favorites: each stored name resolves through
    /// `drink_legacy_map` (old name to new name); unmapped names
    /// are kept if they exist in the new drinks table or name a
    /// custom drink, and dropped otherwise. A rename onto an
    /// already-starred name stars it exactly once (the
    /// `migrateFavoriteDrinkName` semantics). Order is
    /// preserved; the store is rewritten only when something
    /// actually changed.
    private static func migrateDrinkFavorites(context: ModelContext) {
        let raw = UserDefaults.standard.string(forKey: "platonFavoriteDrinkNames") ?? "[]"
        let names = decodeFavoriteDrinkNames(raw)
        guard !names.isEmpty else { return }
        let customNames: Set<String> = {
            let descriptor = FetchDescriptor<CustomDrink>()
            let drinks = (try? context.fetch(descriptor)) ?? []
            return Set(drinks.map(\.name))
        }()
        let mapped = DrinkCatalog.legacyMappings(for: names)
        let existing = DrinkCatalog.existingDrinkNames(names)
        var changed = false
        var result: [String] = []
        var seen = Set<String>()
        for name in names {
            let resolved: String?
            if let newName = mapped[name] {
                resolved = newName
            } else if existing.contains(name) || customNames.contains(name) {
                resolved = name
            } else {
                resolved = nil
            }
            guard let resolved, seen.insert(resolved).inserted else {
                changed = true
                continue
            }
            if resolved != name { changed = true }
            result.append(resolved)
        }
        if changed {
            UserDefaults.standard.set(encodeFavoriteDrinkNames(result), forKey: "platonFavoriteDrinkNames")
        }
    }
}
