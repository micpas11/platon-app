import Foundation

/// Live lookup against the Open Food Facts public search API.
/// Never fabricates results: on any failure (network, non-2xx
/// HTTP status, unparseable response) callers fall back to the
/// bundled `FoodDatabase` and show the honest message "Live lookup
/// unavailable — showing the built-in database only".
///
/// Two failure kinds are kept distinct: `.unavailable` (the
/// lookup could not run) vs `.notFound` (the lookup ran and the
/// product/search genuinely has no match), so barcode lookup can
/// say "not found" instead of conflating it with "unavailable".
/// Search callers distinguish the same two states from the
/// result itself (failure vs empty success), as before.
///
/// Assumption (reported to the parent agent): `FoodItem.id` is a `String`.
/// If the data-layer sibling types it differently, this construction
/// site is the one place to adjust.
enum OpenFoodFactsService {
    enum LookupError: Error {
        case unavailable
        case notFound
    }

    private static let searchBase = "https://world.openfoodfacts.org/cgi/search.pl"
    private static let productBase = "https://world.openfoodfacts.org/api/v0/product"
    /// User-Agent identifying the app, as Open Food Facts requires.
    /// No contact URL is claimed: none is published for this app.
    private static let userAgent = "Platon/1.0"
    /// Dedicated session with a bounded request timeout: the
    /// shared session's 60s default left searches hanging on a
    /// slow lookup for a full minute. 15s is assistant-chosen
    /// (flagged): the search endpoint routinely answers in a few
    /// seconds when healthy, and a stalled lookup must never hold
    /// the results list hostage — the bundled results are already
    /// shown by then.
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

    static func search(_ query: String) async -> Result<[FoodItem], LookupError> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .success([]) }
        var components = URLComponents(string: searchBase)
        components?.queryItems = [
            URLQueryItem(name: "search_terms", value: trimmed),
            URLQueryItem(name: "json", value: "1"),
            // 50 results: 20 was thin once products without a usable
            // name are dropped in parsing. `fields` keeps the payload
            // to what parsing reads, so the response is smaller and
            // faster; an endpoint that ignores it just returns the
            // full document, which parsing already tolerates.
            URLQueryItem(name: "page_size", value: "50"),
            URLQueryItem(name: "fields", value: "code,product_name,product_name_en,brands,nutriments"),
        ]
        guard let url = components?.url else { return .failure(.unavailable) }
        do {
            let (data, response) = try await session.data(for: request(for: url))
            guard isSuccessResponse(response) else { return .failure(.unavailable) }
            guard let items = parseSearch(data: data) else { return .failure(.unavailable) }
            return .success(items)
        } catch {
            return .failure(.unavailable)
        }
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
            guard let item = parseProduct(data: data, barcode: code) else {
                // HTTP 200 with no product object: a genuine
                // not-found, distinct from a failed lookup.
                return .failure(.notFound)
            }
            return .success(item)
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

    private static func parseSearch(data: Data) -> [FoodItem]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let products = json["products"] as? [[String: Any]] else { return nil }
        // Dedupe repeated products in one response by trimmed
        // barcode, keeping the first occurrence; barcode-less
        // products are kept here and deduped by the caller.
        var seenBarcodes = Set<String>()
        var kept: [FoodItem] = []
        for product in products {
            guard let item = parseProductDictionary(product, barcode: nil) else { continue }
            if let barcode = item.barcode?.trimmingCharacters(in: .whitespacesAndNewlines), !barcode.isEmpty {
                guard seenBarcodes.insert(barcode).inserted else { continue }
            }
            kept.append(item)
        }
        return kept
    }

    private static func parseProduct(data: Data, barcode: String) -> FoodItem? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let product = json["product"] as? [String: Any] else { return nil }
        return parseProductDictionary(product, barcode: barcode)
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

    private static func parseProductDictionary(_ product: [String: Any], barcode: String?) -> FoodItem? {
        // The name: `product_name` is empty for many products whose
        // name lives in a language variant (`product_name_en`).
        // Requiring `product_name` alone silently dropped those
        // results; fall back to the English name before giving up.
        // No name in either field means no usable result.
        guard let name = nonEmptyString(product["product_name"])
            ?? nonEmptyString(product["product_name_en"]) else { return nil }
        let nutriments = product["nutriments"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Double? {
            if let value = nutriments[key] as? Double { return value }
            if let value = nutriments[key] as? NSNumber { return value.doubleValue }
            return nil
        }
        let code = barcode ?? codeString(product["code"])
        return FoodItem(
            id: UUID().uuidString,
            name: name,
            brand: product["brands"] as? String,
            serving: 100,
            servingUnit: "g",
            // Calories/protein default to 0: FoodItem requires them.
            // Carbs/fat stay nil when OFF omits them.
            calories: number("energy-kcal_100g") ?? 0,
            protein: number("proteins_100g") ?? 0,
            carbs: number("carbohydrates_100g"),
            fat: number("fat_100g"),
            fiber: number("fiber_100g"),
            sugar: number("sugars_100g"),
            // Open Food Facts reports sodium in GRAMS per 100 g; the
            // app stores milligrams. Without the x1000 every live
            // result understated sodium 1000x. Falls back to salt
            // (grams), which OFF reports as sodium x 2.5.
            sodium: number("sodium_100g").map { $0 * 1000 }
                ?? number("salt_100g").map { $0 * 400 },
            // Patch 99: the same grams-per-100g convention as
            // sodium holds for these seven (OFF reports them in
            // grams; the app stores milligrams). Vitamin D and
            // B12 are deliberately NOT parsed here: their OFF
            // unit (micrograms vs grams) is unverified, and a
            // wrong assumption is a million-fold error. They
            // stay nil on live items until the harvest verifies
            // the units — the breakdown renders nil as
            // "Not tracked yet", never zero.
            cholesterol: number("cholesterol_100g").map { $0 * 1000 },
            vitaminC: number("vitamin-c_100g").map { $0 * 1000 },
            calcium: number("calcium_100g").map { $0 * 1000 },
            iron: number("iron_100g").map { $0 * 1000 },
            magnesium: number("magnesium_100g").map { $0 * 1000 },
            potassium: number("potassium_100g").map { $0 * 1000 },
            zinc: number("zinc_100g").map { $0 * 1000 },
            barcode: code,
            source: "Open Food Facts",
            servingWeightGrams: 100
        )
    }
}
