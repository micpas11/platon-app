import Foundation

/// Live lookup against the Open Food Facts public search API.
/// Never fabricates results: on any failure (network, parse, empty)
/// callers fall back to the bundled `FoodDatabase` and show the honest
/// message "Live lookup unavailable — showing the built-in database only".
///
/// Assumption (reported to the parent agent): `FoodItem.id` is a `String`.
/// If the data-layer sibling types it differently, this construction
/// site is the one place to adjust.
enum OpenFoodFactsService {
    enum LookupError: Error {
        case unavailable
    }

    private static let searchBase = "https://world.openfoodfacts.org/cgi/search.pl"
    private static let productBase = "https://world.openfoodfacts.org/api/v0/product"

    static func search(_ query: String) async -> Result<[FoodItem], LookupError> {
        var components = URLComponents(string: searchBase)
        components?.queryItems = [
            URLQueryItem(name: "search_terms", value: query),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: "20"),
        ]
        guard let url = components?.url else { return .failure(.unavailable) }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            return .success(parseSearch(data: data))
        } catch {
            return .failure(.unavailable)
        }
    }

    static func lookupBarcode(_ barcode: String) async -> Result<FoodItem, LookupError> {
        guard let url = URL(string: "\(productBase)/\(barcode).json") else {
            return .failure(.unavailable)
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let item = parseProduct(data: data, barcode: barcode) else {
                return .failure(.unavailable)
            }
            return .success(item)
        } catch {
            return .failure(.unavailable)
        }
    }

    // MARK: - Parsing (tolerant; unlisted carbs/fat/fiber/sugar/sodium
    // stay nil, never zero-filled. Calories/protein still default to
    // 0 when OFF omits them: FoodItem stores them non-optionally, so
    // a missing value cannot stay nil there.)

    private static func parseSearch(data: Data) -> [FoodItem] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let products = json["products"] as? [[String: Any]] else { return [] }
        return products.compactMap { parseProductDictionary($0, barcode: nil) }
    }

    private static func parseProduct(data: Data, barcode: String) -> FoodItem? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let product = json["product"] as? [String: Any] else { return nil }
        return parseProductDictionary(product, barcode: barcode)
    }

    /// The product code as a string, whether OFF sent it as a string
    /// or a number (JSON numbers arrive as NSNumber, so a plain
    /// `as? String` yielded nil for numeric codes).
    private static func codeString(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func parseProductDictionary(_ product: [String: Any], barcode: String?) -> FoodItem? {
        guard let name = product["product_name"] as? String, !name.isEmpty else { return nil }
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
            barcode: code,
            source: "Open Food Facts",
            servingWeightGrams: 100
        )
    }
}
