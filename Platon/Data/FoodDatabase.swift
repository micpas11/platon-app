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
    /// Optional like fiber/sugar/sodium: 34 bundled entries have
    /// null carbs/fat (their screenshots did not show them). Nil
    /// means "not listed", never zero.
    public var carbs: Double?
    public var fat: Double?
    public var fiber: Double?
    public var sugar: Double?
    public var sodium: Double?
    public var barcode: String?
    public var source: String
    public var servingWeightGrams: Double?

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
        servingWeightGrams: Double?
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
        servingWeightGrams: Double?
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
            servingWeightGrams: servingWeightGrams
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
        case barcode
        case source
        case servingWeightGrams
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
        let barcode = try container.decodeIfPresent(String.self, forKey: .barcode)
        let source = try container.decode(String.self, forKey: .source)
        let servingWeightGrams = try container.decodeIfPresent(Double.self, forKey: .servingWeightGrams)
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
            servingWeightGrams: servingWeightGrams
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
        try container.encodeIfPresent(barcode, forKey: .barcode)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(servingWeightGrams, forKey: .servingWeightGrams)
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

    /// All bundled foods, in file order. Returns `[]` if the bundle
    /// resource is missing or undecodable — never crashes.
    public static func loadAll() -> [FoodItem] {
        cachedItems
    }

    /// Ranked food search (capped at 100 results).
    ///
    /// - Empty query: favorites first (bundle order), then often-logged
    ///   ids in the order given, then everything else in bundle order.
    /// - Non-empty query: rank by exact name match, then name
    ///   starts-with, then name contains, then brand contains. Within
    ///   each rank, favorites come first, then often-logged (in the
    ///   order given), then alphabetical by name.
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

        let q = trimmed.lowercased()
        let oftenIndex: [String: Int] = Dictionary(
            oftenLogged.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )

        struct Ranked {
            let item: FoodItem
            let rank: Int
        }
        var ranked: [Ranked] = []
        ranked.reserveCapacity(all.count)
        for item in all {
            let name = item.name.lowercased()
            let rank: Int
            if name == q {
                rank = 0
            } else if name.hasPrefix(q) {
                rank = 1
            } else if name.contains(q) {
                rank = 2
            } else if let brand = item.brand?.lowercased(), brand.contains(q) {
                rank = 3
            } else {
                continue
            }
            ranked.append(Ranked(item: item, rank: rank))
        }
        ranked.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            let aFav = favorites.contains($0.item.foodKey)
            let bFav = favorites.contains($1.item.foodKey)
            if aFav != bFav { return aFav }
            // `oftenLogged` holds food NAMES.
            let aOften = oftenIndex[$0.item.name] ?? Int.max
            let bOften = oftenIndex[$1.item.name] ?? Int.max
            if aOften != bOften { return aOften < bOften }
            return $0.item.name.localizedCaseInsensitiveCompare($1.item.name) == .orderedAscending
        }
        return Array(ranked.prefix(100).map(\.item))
    }

    /// The first bundled food whose barcode matches `code`
    /// (whitespace-trimmed comparison), or `nil`.
    public static func lookupBarcode(_ code: String) -> FoodItem? {
        let wanted = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return cachedItems.first {
            $0.barcode?.trimmingCharacters(in: .whitespacesAndNewlines) == wanted
        }
    }

    /// Token search over the bundled database (Describe flow):
    /// every word of the query must appear in the food's name or
    /// brand, in any order. See `tokenMatchingItems` for the
    /// matching rule and its tests.
    public static func searchByTokens(_ query: String, favorites: Set<String>, oftenLogged: [String]) -> [FoodItem] {
        tokenMatchingItems(cachedItems, query: query, favorites: favorites, oftenLogged: oftenLogged)
    }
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
    return query.lowercased()
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty && !stopwords.contains($0) }
}

/// Whether every token appears (as a substring) in the food's
/// name or brand. Substring matching, so "egg" finds "Eggs" and
/// "grilled" finds "Grilled" regardless of word order.
func matchesDescriptionTokens(name: String, brand: String?, tokens: [String]) -> Bool {
    guard !tokens.isEmpty else { return false }
    let haystack = "\(name) \(brand ?? "")".lowercased()
    return tokens.allSatisfy { haystack.contains($0) }
}

/// Items matching all description tokens, ordered like
/// `FoodDatabase.search`'s tie-breaks: favorites first, then
/// often-logged (in the order given), then alphabetical by name.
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
        let aOften = oftenIndex[$0.name] ?? Int.max
        let bOften = oftenIndex[$1.name] ?? Int.max
        if aOften != bOften { return aOften < bOften }
        return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
    }.prefix(100))
}
