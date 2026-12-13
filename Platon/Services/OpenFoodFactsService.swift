import Foundation

/// Live barcode lookup against Open Food Facts. Barcode-only
/// (Patch 115): live TEXT search was removed — the bundled
/// SQLite database is the only text-search path, and this
/// service is reachable only from the barcode flow.
/// Never fabricates results: on any failure (network, non-2xx
/// HTTP status, unparseable response) callers fall back to the
/// bundled `FoodDatabase` and show the honest message "Live lookup
/// unavailable — showing the built-in database only".
///
/// Two failure kinds are kept distinct: `.unavailable` (the
/// lookup could not run) vs `.notFound` (the lookup ran and the
/// product genuinely has no match), so barcode lookup can say
/// "not found" instead of conflating it with "unavailable".
///
/// Assumption (reported to the parent agent): `FoodItem.id` is a `String`.
/// If the data-layer sibling types it differently, this construction
/// site is the one place to adjust.
enum OpenFoodFactsService {
    enum LookupError: Error {
        case unavailable
        case notFound
    }

    private static let productBase = "https://world.openfoodfacts.org/api/v0/product"
    /// User-Agent identifying the app, as Open Food Facts requires.
    /// No contact URL is claimed: none is published for this app.
    private static let userAgent = "Platon/1.0"
    /// Dedicated session with a bounded request timeout: the
    /// shared session's 60s default left barcode lookups hanging
    /// on a slow lookup for a full minute. 15s is assistant-chosen
    /// (flagged): the product endpoint routinely answers in a few
    /// seconds when healthy, and a stalled lookup must never hold
    /// the barcode page hostage.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    /// Builds a GET request with the app User-Agent header. A
    /// missing/invalid URL is the caller's `.unavailable`.
    private static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// True only for a 2xx HTTP response. Any other status (or a
    /// non-HTTP response) means the lookup did not run: unavailable,
    /// never "not found".
    private static func isSuccessResponse(_ response: URLResponse) -> Bool {
        guard let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }


    static func lookupBarcode(_ barcode: String) async -> Result<FoodItem, LookupError> {
        let code = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty,
              let encoded = code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(productBase)/\(encoded).json") else {
            return .failure(.unavailable)
        }
        do {
            let (data, response) = try await session.data(for: request(for: url))
            guard isSuccessResponse(response) else { return .failure(.unavailable) }
            // Patch 206 (F184): only a well-formed "no such
            // product" answer is `.notFound`. A malformed body
            // or a product with no usable name is an error
            // (`.unavailable`) — the old code reported both as
            // "not found" and offered custom-food creation for
            // a product that may well exist.
            switch parseProduct(data: data, barcode: code) {
            case .item(let item):
                return .success(item)
            case .notFound:
                return .failure(.notFound)
            case .malformed:
                return .failure(.unavailable)
            }
        } catch {
            return .failure(.unavailable)
        }
    }

    // MARK: - Parsing (tolerant; unlisted carbs/fat/fiber/sugar/sodium
    // stay nil, never zero-filled. Calories/protein still default to
    // 0 when OFF omits them: FoodItem stores them non-optionally, so
    // a missing value cannot stay nil there. SCHEMA DECISION,
    // flagged for the user: making them optional is a FoodItem
    // change this service must not make alone; until then the
    // Full Breakdown view carries an honest partial-data caption.)

    /// Patch 206 (F184): the three ways a 200 response can
    /// read. `.notFound` only for a well-formed answer saying
    /// the product does not exist (OFF `status: 0` with no
    /// product); `.malformed` for unparseable JSON, a missing
    /// product with no status saying so, or a product with no
    /// usable name.
    enum ParseOutcome {
        case item(FoodItem)
        case notFound
        case malformed
    }

    static func parseProduct(data: Data, barcode: String) -> ParseOutcome {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .malformed
        }
        guard let product = json["product"] as? [String: Any] else {
            // OFF answers a missing product with `status: 0`
            // (number or string) and no product object. That
            // is the genuine not-found; anything else without
            // a product is a response we cannot read.
            if let status = json["status"] as? NSNumber, status.intValue == 0 {
                return .notFound
            }
            if let status = json["status"] as? String,
               status.trimmingCharacters(in: .whitespacesAndNewlines) == "0" {
                return .notFound
            }
            return .malformed
        }
        guard let item = parseProductDictionary(product, barcode: barcode) else {
            return .malformed
        }
        return .item(item)
    }

    /// A non-blank string value, or nil for a missing, non-string,
    /// or whitespace-only value.
    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The product code as a string, whether OFF sent it as a string
    /// or a number (JSON numbers arrive as NSNumber, so a plain
    /// `as? String` yielded nil for numeric codes). String codes
    /// are trimmed: an untrimmed code defeated barcode dedupe.
    private static func codeString(_ value: Any?) -> String? {
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    /// A serving parsed from OFF `serving_size` (Patch 206,
    /// F152 service half): the listed amount/unit and the
    /// grams in that serving, when the text proves them.
    struct ParsedServing: Equatable {
        var amount: Double
        var unit: String
        var weightGrams: Double
    }

    /// Parses `serving_size` text such as "2 Tbsp (32g)",
    /// "1 cookie (16 g)", "30 g", "1.5 oz", "250 ml (240 g)".
    /// Returns nil when no serving weight in grams can be
    /// proven from the text — the caller then keeps the
    /// per-100 g basis with weight unknown instead of
    /// inventing a 100 g serving. Rules:
    /// - A parenthetical gram weight ("(32g)", "(32 g)") is
    ///   the serving weight; the text before it gives
    ///   amount/unit when it parses ("2 Tbsp", "1 cookie"),
    ///   else the serving is 1 "serving".
    /// - Without parentheses, a mass amount converts exactly
    ///   ("30 g", "1.5 oz", "0.5 kg", "1 lb").
    /// - A bare volume ("250 ml", "1 cup") proves no gram
    ///   weight (density unknown) and returns nil.
    static func parseServingSize(_ raw: String?) -> ParsedServing? {
        guard let raw else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Parenthetical weight: "(32g)" / "(32 g)" / "(1.1 oz)".
        if let open = text.firstIndex(of: "("),
           let close = text[open...].firstIndex(of: ")") {
            let inside = String(text[text.index(after: open)..<close])
            if let grams = massGrams(from: inside) {
                let before = String(text[..<open])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let amountUnit = amountAndUnit(from: before) {
                    return ParsedServing(amount: amountUnit.amount,
                                         unit: amountUnit.unit,
                                         weightGrams: grams)
                }
                return ParsedServing(amount: 1, unit: "serving", weightGrams: grams)
            }
        }
        // Bare mass serving: "30 g", "1.5 oz".
        if let grams = massGrams(from: text),
           let amountUnit = amountAndUnit(from: text) {
            return ParsedServing(amount: amountUnit.amount,
                                 unit: amountUnit.unit,
                                 weightGrams: grams)
        }
        return nil
    }

    /// "2 Tbsp" -> (2, "tbsp"); "1 cookie" -> (1, "cookie");
    /// "30g" -> (30, "g"); "1/2 cup" -> (0.5, "cup"). The unit
    /// is lowercased, matching the bundled rows' unit style.
    /// Nil when no positive amount + unit word parses.
    private static func amountAndUnit(from text: String) -> (amount: Double, unit: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Split the leading number (digits, decimal point,
        // fraction slash, comma decimal) from the unit text.
        var numberText = ""
        var rest = trimmed[...]
        while let first = rest.first, first.isNumber || first == "." || first == "/" || first == "," {
            numberText.append(first)
            rest = rest.dropFirst()
        }
        guard let amount = parseAmount(numberText), amount > 0 else { return nil }
        let unit = String(rest)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !unit.isEmpty,
              unit.allSatisfy({ $0.isLetter || $0 == " " }) else { return nil }
        return (amount, unit)
    }

    /// "2", "1.5", "1,5", "1/2" -> Double. Nil otherwise.
    private static func parseAmount(_ text: String) -> Double? {
        if text.contains("/") {
            let parts = text.split(separator: "/")
            guard parts.count == 2,
                  let numerator = Double(parts[0]),
                  let denominator = Double(parts[1]), denominator != 0
            else { return nil }
            return numerator / denominator
        }
        if let value = Double(text) { return value }
        // Comma decimal separator ("1,5"), only when no dot.
        if text.contains(","), !text.contains(".") {
            return Double(text.replacingOccurrences(of: ",", with: "."))
        }
        return nil
    }

    /// Grams proven by a mass amount text ("32g", "32 g",
    /// "1.1 oz", "0.5 kg", "1 lb"); nil for volume or
    /// unparseable text. Conversions are exact unit factors.
    private static func massGrams(from text: String) -> Double? {
        guard let amountUnit = amountAndUnit(from: text) else { return nil }
        switch amountUnit.unit {
        case "g", "gram", "grams":
            return amountUnit.amount
        case "kg", "kilogram", "kilograms":
            return amountUnit.amount * 1000
        case "oz", "ounce", "ounces":
            return amountUnit.amount * 28.349523125
        case "lb", "lbs", "pound", "pounds":
            return amountUnit.amount * 453.59237
        default:
            return nil
        }
    }

    private static func parseProductDictionary(_ product: [String: Any], barcode: String?) -> FoodItem? {
        // The name: `product_name` is empty for many products whose
        // name lives in a language variant (`product_name_en`).
        // Requiring `product_name` alone silently dropped those
        // results; fall back to the English name before giving up.
        // No name in either field means no usable result.
        // Patch 115 (F25): names and brands are ASCII-normalized
        // with the harvest rule (`asciiNormalizedText` — NFKD +
        // explicit Ø/ß/æ/œ map, case and punctuation kept), so a
        // live-resolved "Café" stores as "Cafe" like the bundled
        // rows. Display text only: the favorite key for these
        // items is the barcode, so normalization cannot detach
        // a barcode-keyed favorite.
        guard let rawName = nonEmptyString(product["product_name"])
            ?? nonEmptyString(product["product_name_en"]) else { return nil }
        let name = asciiNormalizedText(rawName)
        guard !name.isEmpty else { return nil }
        let brand: String? = {
            guard let raw = product["brands"] as? String,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let normalized = asciiNormalizedText(raw)
            return normalized.isEmpty ? nil : normalized
        }()
        let nutriments = product["nutriments"] as? [String: Any] ?? [:]
        // Patch 206 (F184): nutriments arrive as strings from
        // some OFF records; parse those too (comma decimals
        // included). Negative or absurd values are not data:
        // they read as not listed, never as a stored number.
        func number(_ key: String) -> Double? {
            let value: Double?
            if let double = nutriments[key] as? Double {
                value = double
            } else if let nsNumber = nutriments[key] as? NSNumber {
                value = nsNumber.doubleValue
            } else if let string = nutriments[key] as? String {
                value = parseAmount(string.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                value = nil
            }
            guard let value, value.isFinite, value >= 0, value <= 100_000 else { return nil }
            return value
        }
        // Patch 206 (F184): kJ-only energy converts to kcal
        // (1 kcal = 4.184 kJ) instead of reading as 0.
        let caloriesPer100g = number("energy-kcal_100g")
            ?? number("energy_100g").map { $0 / 4.184 }
            ?? number("energy-kj_100g").map { $0 / 4.184 }
            ?? 0
        // Patch 206 (W2-9): the product's canonical code wins
        // over the scanned code, so the same product scanned
        // in a different GTIN padding keeps one identity.
        let code = codeString(product["code"]) ?? barcode

        // Patch 206 (F152 service half): a parsed serving_size
        // becomes the listed serving, with every per-100 g
        // nutriment scaled to that serving's grams — the item
        // no longer arrives as a fake "100 g serving" that
        // priced a household piece at 100 g. When no serving
        // weight can be proven, the basis stays 100 g (the
        // nutriments' own basis, truthful) but
        // `servingWeightGrams` is nil = weight unknown, which
        // also blocks the household-unit suggestion that
        // required a known weight.
        let serving = parseServingSize(nonEmptyString(product["serving_size"]))
        let scale = serving.map { $0.weightGrams / 100 } ?? 1
        func scaled(_ value: Double?) -> Double? { value.map { $0 * scale } }

        return FoodItem(
            id: UUID().uuidString,
            name: name,
            brand: brand,
            serving: serving?.amount ?? 100,
            servingUnit: serving?.unit ?? "g",
            // Calories/protein default to 0: FoodItem requires them.
            // Carbs/fat stay nil when OFF omits them.
            calories: caloriesPer100g * scale,
            protein: (number("proteins_100g") ?? 0) * scale,
            carbs: scaled(number("carbohydrates_100g")),
            fat: scaled(number("fat_100g")),
            fiber: scaled(number("fiber_100g")),
            sugar: scaled(number("sugars_100g")),
            // Open Food Facts reports sodium in GRAMS per 100 g; the
            // app stores milligrams. Without the x1000 every live
            // result understated sodium 1000x. Falls back to salt
            // (grams), which OFF reports as sodium x 2.5.
            sodium: scaled(number("sodium_100g").map { $0 * 1000 }
                ?? number("salt_100g").map { $0 * 400 }),
            // Patch 99: the same grams-per-100g convention as
            // sodium holds for these seven (OFF reports them in
            // grams; the app stores milligrams). Vitamin D and
            // B12 are deliberately NOT parsed here: their OFF
            // unit (micrograms vs grams) is unverified, and a
            // wrong assumption is a million-fold error. They
            // stay nil on live items until the harvest verifies
            // the units — the breakdown renders nil as
            // "Not tracked yet", never zero.
            barcode: code,
            source: "Open Food Facts",
            servingWeightGrams: serving?.weightGrams,
            cholesterol: scaled(number("cholesterol_100g").map { $0 * 1000 }),
            vitaminC: scaled(number("vitamin-c_100g").map { $0 * 1000 }),
            calcium: scaled(number("calcium_100g").map { $0 * 1000 }),
            iron: scaled(number("iron_100g").map { $0 * 1000 }),
            magnesium: scaled(number("magnesium_100g").map { $0 * 1000 }),
            potassium: scaled(number("potassium_100g").map { $0 * 1000 }),
            zinc: scaled(number("zinc_100g").map { $0 * 1000 })
        )
    }
}
