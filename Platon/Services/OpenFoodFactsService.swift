import Foundation

/// Live Open Food Facts lookup: barcode (Patch 115) and, since
/// Patch 208, typed food TEXT search. The bundled SQLite
/// database stays the primary text-search path — local results
/// render first and untouched, and live results append below
/// them in the same list (user correction, Dec 13, 2026: no
/// section header, no visual separation). Only the query text
/// (or barcode) leaves the device; no account, no API key, no
/// user data is sent.
/// Never fabricates results: on any failure (network, non-2xx
/// HTTP status other than a proven not-found 404 body —
/// Patch 517 — or unparseable response) barcode callers fall back
/// to the bundled `FoodDatabase` and show the honest message
/// "Live lookup unavailable — showing the built-in database
/// only", and text search silently stays local-only.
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
    enum LookupError: Error, Sendable {
        case unavailable
        case notFound
        /// Patch 295: the product exists but Open Food Facts
        /// lists no energy for it, so there is no nutrition
        /// to log. Distinct from both not-found and
        /// unavailable: the scanner names the product and
        /// offers custom-food entry prefilled with its
        /// name/brand/barcode instead of logging a
        /// fabricated 0-calorie food.
        case noNutrition(name: String, brand: String?, barcode: String)
        /// Patch 387: values are listed but do not add up
        /// (gross macro/calorie disagreement or absurd
        /// amounts) — never log them as if they were the box.
        case badNutrition(name: String, brand: String?, barcode: String)
    }

    /// Patch 399: v2 product endpoint with a `fields`
    /// filter — the parser reads eight fields, but the old
    /// v0 request downloaded the whole product document
    /// (images, ingredients, ecoscore…) on every live
    /// barcode lookup. Response shape (`code`/`product`/
    /// `status`) is the same one `parseProduct` reads.
    private static let productBase = "https://world.openfoodfacts.org/api/v2/product"
    private static let productFields =
        "code,product_name,product_name_en,brands,serving_size,serving_quantity,serving_quantity_unit,nutriments"
    /// User-Agent identifying the app, as Open Food Facts requires.
    /// No contact URL is claimed: none is published for this app.
    private static let userAgent = "Platon/1.0"
    /// Dedicated session with bounded timeouts. Patch 240
    /// (Dec 14, 2026): the device console showed a barcode
    /// lookup to world.openfoodfacts.org timing out with
    /// NSURLError -1001 while the scanner sat frozen in its
    /// checking phase — the old 15s request timeout with no
    /// resource cap held the page hostage. 8s request / 10s
    /// resource: a healthy product endpoint answers in a few
    /// seconds, and a stalled lookup must resolve to the
    /// retry state fast. The scanner additionally races a
    /// hard deadline, so checking always resolves even if
    /// the session itself wedges.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        config.waitsForConnectivity = false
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
              let url = URL(string: "\(productBase)/\(encoded).json?fields=\(productFields)") else {
            return .failure(.unavailable)
        }
        do {
            let (data, response) = try await session.data(for: request(for: url))
            // Patch 517: OFF's v2 product endpoint answers a
            // valid-but-absent barcode with HTTP 404 AND a
            // well-formed body (`status: 0`, "product not
            // found"). The old non-2xx guard returned
            // `.unavailable` without ever reading that body,
            // so a genuine not-found always read as "lookup
            // failed". A 404 whose body parses as not-found
            // is `.notFound`; every other non-2xx (and a 404
            // with any other body) stays `.unavailable` —
            // only the proven not-found shape is trusted.
            if let http = response as? HTTPURLResponse,
               http.statusCode == 404 {
                if case .notFound = parseProduct(data: data, barcode: code) {
                    return .failure(.notFound)
                }
                return .failure(.unavailable)
            }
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
            case .noNutrition(let name, let brand, let code):
                return .failure(.noNutrition(name: name, brand: brand, barcode: code))
            case .badNutrition(let name, let brand, let code):
                return .failure(.badNutrition(name: name, brand: brand, barcode: code))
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
        /// Patch 295: product found, no listed energy.
        case noNutrition(name: String, brand: String?, barcode: String)
        /// Patch 387: listed values are implausible.
        case badNutrition(name: String, brand: String?, barcode: String)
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
            // Patch 295: a named product with no listed
            // energy is found-but-unloggable, not malformed
            // and never a 0-calorie item.
            if let rawName = nonEmptyString(product["product_name"])
                ?? nonEmptyString(product["product_name_en"]) {
                let name = asciiNormalizedText(rawName)
                if !name.isEmpty {
                    let brand = nonEmptyString(product["brands"]).map(asciiNormalizedText)
                    let cleanBrand = (brand?.isEmpty == false) ? brand : nil
                    let foundCode = codeString(product["code"]) ?? barcode
                    if !hasListedEnergy(product) {
                        return .noNutrition(name: name, brand: cleanBrand, barcode: foundCode)
                    }
                    // Patch 387: energy listed but the item was
                    // rejected — the values do not add up.
                    return .badNutrition(name: name, brand: cleanBrand, barcode: foundCode)
                }
            }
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
        // Patch 295: thousands commas ("1,200", "1,200.5")
        // are grouping, not a decimal comma — the old rule
        // read 1,200 as 1.2.
        if text.range(of: #"^\d{1,3}(,\d{3})+(\.\d+)?$"#, options: .regularExpression) != nil {
            return Double(text.replacingOccurrences(of: ",", with: ""))
        }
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

    /// Patch 295: whether the product lists any energy value
    /// (kcal or kJ, number or numeric string). A listed 0 is
    /// data (diet drinks); a missing value is not.
    static func hasListedEnergy(_ product: [String: Any]) -> Bool {
        let nutriments = product["nutriments"] as? [String: Any] ?? [:]
        for key in ["energy-kcal_serving", "energy_serving", "energy-kj_serving",
                    "energy-kcal_100g", "energy_100g", "energy-kj_100g"] {
            if nutriments[key] is NSNumber { return true }
            if let string = nutriments[key] as? String,
               parseAmount(string.trimmingCharacters(in: .whitespacesAndNewlines)) != nil {
                return true
            }
        }
        return false
    }

    /// Patch 387: gross plausibility for a scanned item.
    /// Deliberately looser than the live-search gate (fiber
    /// and sugar alcohols break exact 4/4/9 agreement): only
    /// absurd amounts or a disagreement beyond
    /// max(100 Cal, 75%) is rejected. The bundled catalogue
    /// carries ~2,900 such rows of 500,000; they must not
    /// log as if they were the box. Patch 387.1: 0 Cal with
    /// 1 g carbs is NOT assumed to be label rounding — the
    /// Snack Pack box reads 5 Cal while the catalogue row
    /// reads 0. That shape is plausible enough not to reject,
    /// but suspicious enough to cross-check (below).
    static func barcodeNutritionIsPlausible(
        calories: Double, protein: Double, carbs: Double?, fat: Double?
    ) -> Bool {
        guard calories.isFinite, protein.isFinite,
              calories >= 0, calories <= 5000,
              protein >= 0, protein <= 1000 else { return false }
        if let carbs, !(carbs.isFinite && carbs >= 0 && carbs <= 1000) { return false }
        if let fat, !(fat.isFinite && fat >= 0 && fat <= 1000) { return false }
        guard let carbs, let fat else { return true }
        let macroKcal = 4 * protein + 4 * carbs + 9 * fat
        return abs(macroKcal - calories) <= max(100, 0.75 * calories)
    }

    /// Patch 387.1: a bundled row can be plausible yet wrong
    /// (Snack Pack: 0 Cal, 1 g carbs; box: 5 Cal). Rows whose
    /// calories and macros disagree beyond the stricter
    /// live-search tolerance — or that list 0 Cal beside
    /// macro energy that would round to a nonzero label —
    /// earn a live cross-check before they are trusted. The
    /// bundled row remains the offline fallback.
    static func barcodeNutritionNeedsCrossCheck(
        calories: Double, protein: Double, carbs: Double?, fat: Double?,
        fiber: Double? = nil
    ) -> Bool {
        guard let carbs, let fat else { return calories == 0 && protein >= 1 }
        // Patch 417: fiber carries ~2 Cal/g, not 4 — a high-
        // fiber row whose listed calories already account for
        // that is not suspicious and must not pay the live
        // cross-check wait on every scan.
        let macroKcal = 4 * protein + 4 * carbs + 9 * fat
            - 2 * min(fiber ?? 0, carbs)
        if calories == 0 { return macroKcal >= 4 }
        return abs(macroKcal - calories) > max(30, 0.35 * calories)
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
        // Patch 295: no listed energy -> no item. The old
        // `?? 0` logged a found product as 0 cal / 0 protein
        // when OFF simply had no nutriments for it.
        // Patch 295.1: computed before the guard — `??` plus a
        // trailing `.map { }` closure inside `guard let` breaks
        // Swift's parser ("Expected 'else' after 'guard'").
        let listedCaloriesPer100g = number("energy-kcal_100g")
            ?? number("energy_100g").map { $0 / 4.184 }
            ?? number("energy-kj_100g").map { $0 / 4.184 }
        // Patch 387: label per-serving energy, when listed.
        let listedCaloriesPerServing = number("energy-kcal_serving")
            ?? number("energy_serving").map { $0 / 4.184 }
            ?? number("energy-kj_serving").map { $0 / 4.184 }
        guard listedCaloriesPer100g != nil || listedCaloriesPerServing != nil else { return nil }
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
        var serving = parseServingSize(nonEmptyString(product["serving_size"]))
        if serving == nil {
            // Patch 387: serving_quantity (grams) proves the
            // serving weight when serving_size text does not.
            let quantity: Double?
            if let value = product["serving_quantity"] as? NSNumber {
                quantity = value.doubleValue
            } else if let text = product["serving_quantity"] as? String {
                quantity = parseAmount(text.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                quantity = nil
            }
            let unit = nonEmptyString(product["serving_quantity_unit"])?.lowercased()
            if let quantity, quantity > 0, quantity <= 5000,
               unit == nil || unit == "g" || unit == "gram" || unit == "grams" {
                serving = ParsedServing(amount: quantity, unit: "g", weightGrams: quantity)
            }
        }
        let scale = serving.map { $0.weightGrams / 100 } ?? 1
        func scaled(_ value: Double?) -> Double? { value.map { $0 * scale } }
        // Patch 387: the box lists per-serving values; prefer
        // them over per-100 g values scaled by a serving text
        // that may describe the package, not one serving.
        // Per-serving fields are only used when a serving
        // weight is proven, so the basis stays truthful.
        func servingOrScaled(_ servingKey: String, _ per100Key: String,
                             multiplier: Double = 1,
                             zeroThreshold: Double = 0.5) -> Double? {
            let scaledValue = scaled(number(per100Key).map { $0 * multiplier })
            if serving != nil, let value = number(servingKey) {
                let servingValue = value * multiplier
                // Patch 387.1: a listed serving 0 can be a
                // truncated/rounded source value, not the box.
                // When per-100 g math proves a materially
                // nonzero amount for the same serving, trust
                // the math (Snack Pack carbs/protein shape).
                if servingValue == 0, let scaledValue,
                   scaledValue > zeroThreshold {
                    return scaledValue
                }
                return servingValue
            }
            return scaledValue
        }
        let scaledCalories = listedCaloriesPer100g.map { $0 * scale }
        let calories: Double? = {
            guard serving != nil, let servingCalories = listedCaloriesPerServing else {
                return scaledCalories
            }
            // Patch 387.1: OFF listed Snack Pack at 0 Cal per
            // serving while its own per-100 g energy scales to
            // ~5 Cal for the 92 g cup — the box value. A serving
            // 0 only stands when scaled energy would still
            // label-round to 0 (under ~4.5 Cal).
            if servingCalories == 0, let scaledCalories, scaledCalories >= 4.5 {
                return scaledCalories
            }
            return servingCalories
        }()
        guard let calories else { return nil }
        let protein = servingOrScaled("proteins_serving", "proteins_100g") ?? 0
        let carbs = servingOrScaled("carbohydrates_serving", "carbohydrates_100g")
        let fat = servingOrScaled("fat_serving", "fat_100g")
        guard barcodeNutritionIsPlausible(
            calories: calories, protein: protein, carbs: carbs, fat: fat
        ) else { return nil }

        return FoodItem(
            id: UUID().uuidString,
            name: name,
            brand: brand,
            serving: serving?.amount ?? 100,
            servingUnit: serving?.unit ?? "g",
            // Calories/protein default to 0: FoodItem requires them.
            // Carbs/fat stay nil when OFF omits them.
            calories: calories,
            protein: protein,
            carbs: carbs,
            fat: fat,
            fiber: servingOrScaled("fiber_serving", "fiber_100g"),
            sugar: servingOrScaled("sugars_serving", "sugars_100g"),
            // Open Food Facts reports sodium in GRAMS per 100 g; the
            // app stores milligrams. Without the x1000 every live
            // result understated sodium 1000x. Falls back to salt
            // (grams), which OFF reports as sodium x 2.5.
            sodium: servingOrScaled("sodium_serving", "sodium_100g", multiplier: 1000, zeroThreshold: 10)
                ?? servingOrScaled("salt_serving", "salt_100g", multiplier: 400, zeroThreshold: 10),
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
            cholesterol: servingOrScaled("cholesterol_serving", "cholesterol_100g", multiplier: 1000, zeroThreshold: 1),
            vitaminC: servingOrScaled("vitamin-c_serving", "vitamin-c_100g", multiplier: 1000, zeroThreshold: 1),
            calcium: servingOrScaled("calcium_serving", "calcium_100g", multiplier: 1000, zeroThreshold: 1),
            iron: servingOrScaled("iron_serving", "iron_100g", multiplier: 1000, zeroThreshold: 1),
            magnesium: servingOrScaled("magnesium_serving", "magnesium_100g", multiplier: 1000, zeroThreshold: 1),
            potassium: servingOrScaled("potassium_serving", "potassium_100g", multiplier: 1000, zeroThreshold: 1),
            zinc: servingOrScaled("zinc_serving", "zinc_100g", multiplier: 1000, zeroThreshold: 1)
        )
    }
}

// MARK: - Patch 208: live text search

extension OpenFoodFactsService {

    /// One guarded live-search candidate: the built item plus
    /// the raw per-100 g macros the guards and the same-name
    /// collapse read (the item's own values are scaled to its
    /// listed serving, so they cannot serve either check).
    struct LiveCandidate {
        var item: FoodItem
        var kcalPer100g: Double
        var proteinPer100g: Double
        var carbsPer100g: Double
        var fatPer100g: Double
    }

    /// The newer OFF search endpoint. The old cgi search API
    /// answered 503 under load in the Dec 13, 2026 feasibility
    /// test; this one answered every probe query.
    private static let searchBase = "https://search.openfoodfacts.org/search"

    /// Live text search (Patch 208, user-approved Dec 13, 2026
    /// after the feasibility test in
    /// files/live-search-test-2026-12-13.txt). Fetches up to
    /// 100 hits and returns the ones passing every guard,
    /// ranked by the local logic (see `rankLiveCandidates`).
    /// Only the query text is sent. Any failure — network,
    /// non-2xx, unparseable body, cancellation — returns an
    /// empty list: the caller stays local-only and no error
    /// ever blocks the list.
    static func searchLiveFoods(query: String) async -> [LiveCandidate] {
        switch await searchLiveFoodsResult(query: query) {
        case .success(let candidates): return candidates
        case .failure: return []
        }
    }

    /// Patch 295: the same live search with its failure
    /// visible. The plain form above stays for callers that
    /// only want rows; typed search uses this so "live
    /// lookup unavailable" is never silently identical to
    /// "no live matches".
    static func searchLiveFoodsResult(query: String) async -> Result<[LiveCandidate], LookupError> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return .success([]) }
        var components = URLComponents(string: searchBase)
        components?.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "page_size", value: "100"),
            URLQueryItem(name: "fields", value: "code,product_name,brands,nutriments,serving_size,lang"),
        ]
        guard let url = components?.url else { return .failure(.unavailable) }
        do {
            let (data, response) = try await session.data(for: request(for: url))
            guard isSuccessResponse(response) else { return .failure(.unavailable) }
            guard let candidates = liveCandidatesIfWellFormed(fromSearchData: data) else {
                return .failure(.unavailable)
            }
            return .success(candidates)
        } catch {
            return .failure(.unavailable)
        }
    }

    /// Parses a search response body into guarded candidates.
    /// Pure and synchronous so the guard rules are unit-tested
    /// against fixtures shaped like the test data. A hit is
    /// dropped when any guard fails:
    /// - no usable barcode code (the foodKey must be stable;
    ///   OFF hits carry a code by construction),
    /// - name missing/blank after entity decoding, or absurdly
    ///   long (over 200 characters — a label dump, not a name),
    /// - completeness: kcal + protein + carbs + fat per 100 g
    ///   must ALL be listed (the test cut banana 100 -> 45),
    /// - plausibility: macro energy 4P+4C+9F must agree with
    ///   kcal within max(30 kcal, 35% of kcal). The test's
    ///   banana #1 (67 kcal, 33.3P/66.7C/0F = 400 macro-kcal)
    ///   fails; every legit row in the test passes.
    /// Serving text is kept only when it proves a sane gram
    /// weight (1...2000 g); otherwise the item stays on the
    /// per-100 g basis and logs by grams — a serving weight is
    /// never invented.
    static func liveCandidates(fromSearchData data: Data) -> [LiveCandidate] {
        liveCandidatesIfWellFormed(fromSearchData: data) ?? []
    }

    /// Patch 295: nil only when the body is not a search
    /// response at all (malformed), so the caller can say
    /// the live lookup failed instead of "no matches".
    static func liveCandidatesIfWellFormed(fromSearchData data: Data) -> [LiveCandidate]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hits = json["hits"] as? [[String: Any]] else {
            return nil
        }
        var candidates: [LiveCandidate] = []
        var seenCodes = Set<String>()
        for hit in hits {
            guard let code = codeString(hit["code"]),
                  seenCodes.insert(canonicalFoodKey(code)).inserted else {
                continue
            }
            guard let rawName = nonEmptyString(hit["product_name"])
                ?? nonEmptyString(hit["product_name_en"]) else {
                continue
            }
            let decodedName = decodeHTMLEntities(rawName)
                .split(whereSeparator: { $0.isWhitespace })
                .joined(separator: " ")
            guard !decodedName.isEmpty, decodedName.count <= 200 else { continue }
            let nutriments = hit["nutriments"] as? [String: Any] ?? [:]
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
            let kcal = number("energy-kcal_100g")
                ?? number("energy_100g").map { $0 / 4.184 }
                ?? number("energy-kj_100g").map { $0 / 4.184 }
            guard let kcal,
                  let protein = number("proteins_100g"),
                  let carbs = number("carbohydrates_100g"),
                  let fat = number("fat_100g") else {
                continue
            }
            guard macrosArePlausible(kcal: kcal, protein: protein, carbs: carbs, fat: fat) else {
                continue
            }
            // Rebuild the product dictionary in the shape the
            // barcode parser reads: cleaned name/brand, and a
            // serving only when its gram weight is sane. Item
            // construction (serving scaling, micros, sodium
            // units, ASCII name normalization like the bundled
            // rows) is then exactly the barcode flow's — one
            // construction path, no drift.
            var product = hit
            product["product_name"] = String(decodedName.prefix(120))
            if let brand = cleanedLiveBrand(hit["brands"]) {
                product["brands"] = brand
            } else {
                product.removeValue(forKey: "brands")
            }
            let servingText = nonEmptyString(hit["serving_size"])
                .map { decodeHTMLEntities($0) }
            if let servingText,
               let serving = parseServingSize(servingText),
               (1...2000).contains(serving.weightGrams) {
                product["serving_size"] = servingText
            } else {
                product.removeValue(forKey: "serving_size")
            }
            guard let item = parseProductDictionary(product, barcode: code) else {
                continue
            }
            candidates.append(LiveCandidate(
                item: item,
                kcalPer100g: kcal,
                proteinPer100g: protein,
                carbsPer100g: carbs,
                fatPer100g: fat
            ))
        }
        return candidates
    }

    /// The plausibility gate (Patch 208): macro energy must
    /// agree with the listed kcal within max(30, 35%). Fiber
    /// and sugar alcohols make exact agreement impossible on
    /// legit rows; the test's garbage row disagreed by 333
    /// kcal, far outside either bound.
    static func macrosArePlausible(kcal: Double, protein: Double, carbs: Double, fat: Double) -> Bool {
        let macroKcal = 4 * protein + 4 * carbs + 9 * fat
        return abs(macroKcal - kcal) <= max(30, 0.35 * kcal)
    }

    /// The search API's brand list ("xx:lotus", slugs with
    /// hyphens) as one display brand, or nil. First brand
    /// only, language prefix stripped, hyphens spaced, length
    /// capped; an all-lowercase slug is title-cased, a brand
    /// that already carries case ("LOTUS BAKERIES BELGIE NV",
    /// "Idilia Foods") is left verbatim.
    static func cleanedLiveBrand(_ raw: Any?) -> String? {
        let first: String?
        if let list = raw as? [String] {
            first = list.first
        } else if let string = raw as? String {
            first = string.split(separator: ",").first.map(String.init)
        } else {
            first = nil
        }
        guard var brand = first else { return nil }
        brand = decodeHTMLEntities(brand)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if brand.count > 3,
           brand.prefix(2).allSatisfy({ $0.isLetter }),
           brand.dropFirst(2).first == ":" {
            brand = String(brand.dropFirst(3))
        }
        brand = brand
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !brand.isEmpty else { return nil }
        if brand == brand.lowercased() {
            brand = brand.split(separator: " ")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
        }
        return String(brand.prefix(60))
    }

    /// Decodes the HTML entities OFF text actually carries
    /// (&quot; in serving text was in the test data) plus
    /// numeric character references. Unknown entities pass
    /// through verbatim — decoding never invents text.
    static func decodeHTMLEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        let named: [(String, String)] = [
            ("&quot;", "\""), ("&#34;", "\""), ("&apos;", "'"),
            ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"),
            ("&nbsp;", " "), ("&amp;", "&"),
        ]
        for (entity, replacement) in named {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        // Numeric references (&#233; / &#xE9;) beyond the named
        // few above.
        while let start = result.range(of: "&#"),
              let end = result.range(of: ";", range: start.upperBound..<result.endIndex) {
            let body = String(result[start.upperBound..<end.lowerBound])
            let scalarValue: UInt32?
            if body.hasPrefix("x") || body.hasPrefix("X") {
                scalarValue = UInt32(body.dropFirst(), radix: 16)
            } else {
                scalarValue = UInt32(body)
            }
            guard let scalarValue, let scalar = Unicode.Scalar(scalarValue) else { break }
            result.replaceSubrange(start.lowerBound..<end.upperBound, with: String(scalar))
        }
        return result
    }

    /// Ranks guarded candidates by the local logic and applies
    /// the merge guards (Patch 208):
    /// - tier: exact folded name, then name prefix, then every
    ///   query token a whole name word, then every token a
    ///   substring, then the rest;
    /// - within a tier, generic (no-brand) first, then shorter
    ///   folded name, then original fetch order (stable);
    /// - dedupe against the local results by canonical
    ///   barcode and by folded name+brand, so nothing shows
    ///   twice in the continuous list;
    /// - same-name collapse: equal folded name with
    ///   near-identical macros keeps one row, preferring
    ///   branded with a sane serving (the test's Biscoff
    ///   cookie trio collapses to the Lotus row);
    /// - at most 3 rows per folded name (Jamón serrano filled
    ///   all 15 test slots), at most 15 live rows total.
    /// Pure: the view re-runs the dedupe half at render time
    /// via `dedupeLiveItems` so a late local landing can never
    /// duplicate a live row already on screen.
    static func rankLiveCandidates(
        _ candidates: [LiveCandidate],
        query: String,
        excludingLocal localItems: [FoodItem]
    ) -> [FoodItem] {
        let foldedQuery = foldedSearchText(query)
        let queryTokens = foldedQuery.split(separator: " ").map(String.init)
        func tier(of candidate: LiveCandidate) -> Int {
            let foldedName = foldedSearchText(candidate.item.name)
            if foldedName == foldedQuery { return 0 }
            if foldedName.hasPrefix(foldedQuery) { return 1 }
            let nameWords = Set(foldedName.split(separator: " ").map(String.init))
            if queryTokens.allSatisfy({ nameWords.contains($0) }) { return 2 }
            if queryTokens.allSatisfy({ foldedName.contains($0) }) { return 3 }
            return 4
        }
        let ranked = candidates.enumerated().sorted { lhs, rhs in
            let lTier = tier(of: lhs.element)
            let rTier = tier(of: rhs.element)
            if lTier != rTier { return lTier < rTier }
            let lGeneric = (lhs.element.item.brand ?? "").isEmpty
            let rGeneric = (rhs.element.item.brand ?? "").isEmpty
            if lGeneric != rGeneric { return lGeneric }
            let lLength = foldedSearchText(lhs.element.item.name).count
            let rLength = foldedSearchText(rhs.element.item.name).count
            if lLength != rLength { return lLength < rLength }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let deduped = dedupeLiveCandidates(ranked, excludingLocal: localItems)
        let collapsed = collapseSameNameCandidates(deduped)
        var perNameCount: [String: Int] = [:]
        var capped: [FoodItem] = []
        for candidate in collapsed {
            let foldedName = foldedSearchText(candidate.item.name)
            let count = perNameCount[foldedName, default: 0]
            guard count < 3 else { continue }
            perNameCount[foldedName] = count + 1
            capped.append(candidate.item)
            if capped.count == 15 { break }
        }
        return capped
    }

    /// Live candidates minus anything already in the local
    /// results: same canonical barcode, or same folded
    /// name+brand. Order preserved.
    static func dedupeLiveCandidates(
        _ candidates: [LiveCandidate],
        excludingLocal localItems: [FoodItem]
    ) -> [LiveCandidate] {
        let localBarcodes = Set(localItems.compactMap { item -> String? in
            guard let barcode = item.barcode, !barcode.isEmpty else { return nil }
            return canonicalFoodKey(barcode)
        })
        let localNameBrands = Set(localItems.map {
            foldedSearchText($0.name) + "|" + foldedSearchText($0.brand ?? "")
        })
        return candidates.filter { candidate in
            if let barcode = candidate.item.barcode, !barcode.isEmpty,
               localBarcodes.contains(canonicalFoodKey(barcode)) {
                return false
            }
            let nameBrand = foldedSearchText(candidate.item.name)
                + "|" + foldedSearchText(candidate.item.brand ?? "")
            return !localNameBrands.contains(nameBrand)
        }
    }

    /// Render-time dedupe for already-ranked live items (the
    /// view applies this against the CURRENT local results on
    /// every render, closing the race where live lands before
    /// local). Same two keys as `dedupeLiveCandidates`.
    static func dedupeLiveItems(
        _ liveItems: [FoodItem],
        excludingLocal localItems: [FoodItem]
    ) -> [FoodItem] {
        let localBarcodes = Set(localItems.compactMap { item -> String? in
            guard let barcode = item.barcode, !barcode.isEmpty else { return nil }
            return canonicalFoodKey(barcode)
        })
        let localNameBrands = Set(localItems.map {
            foldedSearchText($0.name) + "|" + foldedSearchText($0.brand ?? "")
        })
        return liveItems.filter { item in
            if let barcode = item.barcode, !barcode.isEmpty,
               localBarcodes.contains(canonicalFoodKey(barcode)) {
                return false
            }
            let nameBrand = foldedSearchText(item.name)
                + "|" + foldedSearchText(item.brand ?? "")
            return !localNameBrands.contains(nameBrand)
        }
    }

    /// Same-name collapse: within one folded name, a row whose
    /// macros are near-identical to a kept row is dropped.
    /// Which row survives prefers branded, then a sane listed
    /// serving, then ranked order — so the Biscoff trio keeps
    /// the Lotus row with its 15.5 g serving, not the no-brand
    /// row the generic boost ranked first. Survivors keep
    /// their ranked positions relative to other names.
    static func collapseSameNameCandidates(
        _ candidates: [LiveCandidate]
    ) -> [LiveCandidate] {
        func preference(_ candidate: LiveCandidate) -> (Int, Int) {
            let branded = (candidate.item.brand ?? "").isEmpty ? 1 : 0
            let served = candidate.item.servingWeightGrams == nil ? 1 : 0
            return (branded, served)
        }
        var survivors: [(offset: Int, candidate: LiveCandidate)] = []
        // Decide survival per name group in preference order,
        // then restore ranked order for the survivors.
        var groups: [String: [(offset: Int, candidate: LiveCandidate)]] = [:]
        for (offset, candidate) in candidates.enumerated() {
            groups[foldedSearchText(candidate.item.name), default: []]
                .append((offset: offset, candidate: candidate))
        }
        for (_, group) in groups {
            let byPreference = group.sorted { lhs, rhs in
                let l = preference(lhs.candidate)
                let r = preference(rhs.candidate)
                if l.0 != r.0 { return l.0 < r.0 }
                if l.1 != r.1 { return l.1 < r.1 }
                return lhs.offset < rhs.offset
            }
            var kept: [LiveCandidate] = []
            for entry in byPreference {
                if kept.contains(where: { macrosNearIdentical($0, entry.candidate) }) {
                    continue
                }
                kept.append(entry.candidate)
                survivors.append(entry)
            }
        }
        return survivors.sorted { $0.offset < $1.offset }.map(\.candidate)
    }

    /// Near-identical per-100 g macros for the collapse:
    /// kcal within max(15, 10%), protein/carbs/fat each within
    /// max(3 g, 25%). The Biscoff trio (452–484 kcal, protein
    /// 4.0–6.5) collapses; Jamón serrano variants spanning
    /// 210–290 kcal mostly do not, and the per-name cap
    /// bounds them instead.
    static func macrosNearIdentical(_ lhs: LiveCandidate, _ rhs: LiveCandidate) -> Bool {
        func close(_ a: Double, _ b: Double, floor: Double, fraction: Double) -> Bool {
            abs(a - b) <= max(floor, fraction * max(a, b))
        }
        return close(lhs.kcalPer100g, rhs.kcalPer100g, floor: 15, fraction: 0.10)
            && close(lhs.proteinPer100g, rhs.proteinPer100g, floor: 3, fraction: 0.25)
            && close(lhs.carbsPer100g, rhs.carbsPer100g, floor: 3, fraction: 0.25)
            && close(lhs.fatPer100g, rhs.fatPer100g, floor: 3, fraction: 0.25)
    }
}

// MARK: - Patch 208: on-device cache for live foods

/// Foods the user actually used from live lookup (logged,
/// favorited, queued, or opened), kept on-device so they
/// still render in Recents/Favorites offline afterward —
/// Recents resolves by name against the bundled catalogue and
/// custom foods only, so an uncached live food silently
/// vanished there (the pre-208 barcode-flow gap, now closed
/// for both live paths). A capped UserDefaults JSON store
/// keyed by canonical foodKey, like the custom-units store
/// (`platon.customFoodUnits.v1`); no SwiftData model, no
/// migration. Only Open Food Facts items with a barcode are
/// stored — the key must be stable, and bundled/custom foods
/// already have their own records. Export/import carries the
/// store as `live_food` rows in user-defaults.csv (Patch 208,
/// F183 contract extended, never reshaped).
enum LiveFoodCache {
    static let defaultsKey = "platon.liveFoodCache.v1"
    /// Assistant-chosen cap (flagged): 200 interacted-with
    /// live foods, oldest evicted first. Any later interaction
    /// re-stores (and re-dates) the food, so a favorite in
    /// regular use never ages out.
    static let cap = 200

    struct Entry: Codable {
        var item: FoodItem
        var storedAt: Double
    }

    /// The whole store, keyed by canonical foodKey. Invalid
    /// records (blank key, non-OFF source, missing barcode)
    /// are dropped on decode, never offered.
    static func decode(_ data: Data?) -> [String: Entry] {
        guard let data,
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data)
        else { return [:] }
        return decoded.filter { key, entry in
            !key.isEmpty
                && entry.item.source == "Open Food Facts"
                && !(entry.item.barcode ?? "").isEmpty
        }
    }

    /// Patch 377: decoded-store cache keyed by the exact
    /// stored bytes (standard defaults only). Browse
    /// computations re-decoded up to 200 items per keystroke.
    private static let decodeCacheLock = NSLock()
    private static var decodeCache: (data: Data, entries: [String: Entry])?

    static func load(from defaults: UserDefaults = .standard) -> [String: Entry] {
        let data = defaults.data(forKey: defaultsKey)
        guard defaults === UserDefaults.standard, let data else {
            return decode(data)
        }
        decodeCacheLock.lock()
        defer { decodeCacheLock.unlock() }
        if let decodeCache, decodeCache.data == data {
            return decodeCache.entries
        }
        let entries = decode(data)
        decodeCache = (data, entries)
        return entries
    }

    /// Every cached item by canonical foodKey (Recents/paired
    /// resolution reads this once per browse computation).
    static func itemsByFoodKey(from defaults: UserDefaults = .standard) -> [String: FoodItem] {
        load(from: defaults).mapValues(\.item)
    }

    /// Patch 683: the cached item for a scanned code,
    /// matched on barcode VARIANTS like the saved-copy
    /// override (Patch 399) — a copy cached under the
    /// UPC-A form must answer a compressed UPC-E scan
    /// (and the reverse), or an offline rescan read as
    /// lookup-failed while the answer sat on device.
    /// Exact canonical key wins first; then any cached
    /// barcode whose variant set meets the scan's.
    /// Pure over the passed store, unit-testable.
    static func item(
        forBarcode code: String, in items: [String: FoodItem]
    ) -> FoodItem? {
        if let exact = items[canonicalFoodKey(code)] {
            return exact
        }
        let wanted = Set(
            FoodDatabase.barcodeLookupVariants(code)
                .map { FoodDatabase.normalizedBarcode($0) })
            .subtracting([""])
        guard !wanted.isEmpty else { return nil }
        // Sorted keys: deterministic if two cached forms
        // of one product somehow coexist.
        for key in items.keys.sorted() {
            guard let item = items[key],
                  let barcode = item.barcode, !barcode.isEmpty
            else { continue }
            let variants = Set(
                FoodDatabase.barcodeLookupVariants(barcode)
                    .map { FoodDatabase.normalizedBarcode($0) })
            if !variants.isDisjoint(with: wanted) {
                return item
            }
        }
        return nil
    }

    /// Stores one live food the user interacted with. A no-op
    /// for bundled/custom items and barcode-less items.
    /// Re-storing refreshes the eviction date.
    static func store(_ item: FoodItem, in defaults: UserDefaults = .standard) {
        guard item.source == "Open Food Facts",
              let barcode = item.barcode, !barcode.isEmpty else { return }
        var entries = load(from: defaults)
        entries[canonicalFoodKey(barcode)] = Entry(
            item: item, storedAt: Date().timeIntervalSince1970)
        entries = capped(entries)
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    /// The store trimmed to the cap, newest kept. Ties break
    /// by key so the result is deterministic.
    static func capped(_ entries: [String: Entry]) -> [String: Entry] {
        guard entries.count > cap else { return entries }
        let kept = entries.sorted { lhs, rhs in
            if lhs.value.storedAt != rhs.value.storedAt {
                return lhs.value.storedAt > rhs.value.storedAt
            }
            return lhs.key < rhs.key
        }.prefix(cap)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }
}
