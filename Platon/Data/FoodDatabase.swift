import Foundation

/// A single bundled food entry, decoded from `foods.json`.
///
/// The bundled JSON has no `id` field: `id` is derived on decode —
/// the barcode when present, otherwise `"name|brand"`.
/// `servingWeightGrams` is `nil` for bundled entries; the app fills it
/// in only for user-created custom foods.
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
    /// The bundled file carries none of these keys yet (the
    /// combined OFF re-harvest populates them); live-lookup and
    /// custom foods may carry them sooner.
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

/// Access to the bundled food database (`foods.json`).
///
/// Note: the XcodeGen project must include `Platon/Resources` as a
/// resource bundle so `Bundle.main` can find `foods.json` at runtime.
public enum FoodDatabase {

    private static let cachedItems: [FoodItem] = {
        guard let url = Bundle.main.url(forResource: "foods", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let lenient = try? JSONDecoder().decode([LenientFoodItem].self, from: data)
        else {
            return []
        }
        return lenient.compactMap(\.item)
    }()

    /// Decodes one array element tolerantly. A single malformed entry
    /// decodes to nil instead of failing the whole array (a plain
    /// `[FoodItem]` decode is all-or-nothing, which once silently
    /// emptied the entire library at runtime). Carbs/fat are
    /// optional on `FoodItem`, so the 34 bundled entries with null
    /// carbs/fat (screenshot-derived foods whose screenshots did not
    /// show them) now decode with those fields nil instead of being
    /// skipped. Skipped entries are incomplete records in some other
    /// required field.
    private struct LenientFoodItem: Decodable {
        let item: FoodItem?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            item = try? container.decode(FoodItem.self)
        }
    }

    /// Precomputed folded search text for every bundled item, built
    /// once alongside `cachedItems` so a search never re-folds all
    /// 23k names per keystroke (the old scan's main-thread cost).
    private static let searchIndex: [IndexedFood] = cachedItems.map { IndexedFood(item: $0) }

    /// All bundled foods, in file order. Returns `[]` if the bundle
    /// resource is missing or undecodable — never crashes.
    public static func loadAll() -> [FoodItem] {
        cachedItems
    }

    /// Ranked food search (capped at 100 results).
    ///
    /// - Empty query: favorites first (bundle order), then often-logged
    ///   ids in the order given, then everything else in bundle order.
    /// - Non-empty query: ranked by `rankSearchIndex` over the
    ///   precomputed search index — exact name, name starts-with,
    ///   every query token in the name, every token in name+brand,
    ///   then the whole query as a substring (stopword fallback).
    ///   Matching is token-based (word order does not matter) and
    ///   diacritic-insensitive, so "chicken breast grilled" finds
    ///   "Grilled Chicken Breast" and "cafe" finds "Café".
    public static func search(_ query: String, favorites: Set<String>, oftenLogged: [String]) -> [FoodItem] {
        let all = cachedItems
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            var seen = Set<String>()
            var ordered: [FoodItem] = []
            for item in all where favorites.contains(item.foodKey) && seen.insert(item.id).inserted {
                ordered.append(item)
            }
            // `oftenLogged` holds food NAMES: match by name, not id,
            // and track the matched item's id so it is not listed twice.
            for name in oftenLogged {
                if let item = all.first(where: { $0.name == name }), seen.insert(item.id).inserted {
                    ordered.append(item)
                }
            }
            for item in all where seen.insert(item.id).inserted {
                ordered.append(item)
            }
            return Array(ordered.prefix(100))
        }

        return rankSearchIndex(searchIndex, query: trimmed, favorites: favorites, oftenLogged: oftenLogged)
    }

    /// The first bundled food whose barcode matches `code`, or
    /// `nil`. Comparison is on the GTIN-normalised form (see
    /// `normalizedBarcode`): the bundled file stores most US
    /// products zero-padded to 13 digits (20,444 of 23,182
    /// stored barcodes start with `0`), while a camera scan
    /// or the digits printed on the package deliver the
    /// 12-digit UPC-A form — an exact comparison missed every
    /// such food on both the scan and manual paths (Patch
    /// 92.1, F6). Leading zeros in a GTIN are padding, so
    /// stripping them on both sides is exact, never a guess.
    public static func lookupBarcode(_ code: String) -> FoodItem? {
        let wanted = normalizedBarcode(code)
        guard !wanted.isEmpty else { return nil }
        return cachedItems.first {
            guard let stored = $0.barcode else { return false }
            return normalizedBarcode(stored) == wanted
        }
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
    /// record's verified `unitWeightsGrams`: a logged entry
    /// stores its own values but no weights (no schema
    /// change), so without this lookup a re-edit would lose
    /// the weights and with them the grams<->tablespoons
    /// conversion. A barcode key matches the same product
    /// exactly; a source:name key matches source and name
    /// exactly. Custom and live-lookup foods that match no
    /// bundled record return nil — honestly weightless.
    public static func lookupByFoodKey(_ key: String) -> FoodItem? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let byBarcode = lookupBarcode(trimmed) { return byBarcode }
        let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return cachedItems.first { $0.source == parts[0] && $0.name == parts[1] }
    }

    /// Token search over the bundled database (Describe flow):
    /// every word of the query must appear in the food's name or
    /// brand, in any order. See `tokenMatchingItems` for the
    /// matching rule and its tests.
    public static func searchByTokens(_ query: String, favorites: Set<String>, oftenLogged: [String]) -> [FoodItem] {
        tokenMatchingItems(cachedItems, query: query, favorites: favorites, oftenLogged: oftenLogged)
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
/// once for the whole bundle (`FoodDatabase.searchIndex`) so the
/// hot path never allocates a lowercased copy of all 23k names
/// per keystroke: matching runs `contains` over these stored
/// strings only.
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
/// without `foods.json`; `FoodDatabase.search` is the thin bundle
/// wrapper that passes the cached `searchIndex`.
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
/// without `foods.json`; `searchByTokens` is the thin bundle
/// wrapper used by the Describe sheet.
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
