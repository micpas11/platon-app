import Foundation

/// Patch 713: live restaurant/branded food search via the
/// fatsecret Platform API, blended into the existing typed
/// search as ONE list (Michael, Dec 31, 2026: no source
/// distinction shown; the most relevant match first, e.g.
/// "Burger King Whopper" puts the Whopper on top).
///
/// SECURITY: fatsecret requires OAuth 2.0 tokens to be
/// requested through a proxy server, and token requests are
/// limited to registered IP addresses. The client secret
/// therefore NEVER ships in the app. Platón only knows a
/// proxy endpoint URL, configured in Info.plist
/// (`PlatonFatSecretProxyURL`, declared in project.yml
/// info.properties). The proxy holds the Client ID/Secret,
/// mints the token from its registered IP, calls
/// foods.search, and returns fatsecret's JSON unchanged.
/// Contract: POST {"search_expression": "...",
/// "max_results": 20, "page_number": 0} to the configured
/// URL; response is the fatsecret foods.search JSON body.
///
/// OFF STATE: with no URL configured (the shipped default,
/// empty string) `isConfigured` is false, no request is
/// ever made, and search behaves exactly as before this
/// patch. No key is invented and no signup is assumed.
///
/// STORAGE GATE (do not enable for release until cleared):
/// fatsecret's free terms require content not marked
/// storable to be removed/re-requested within 24 hours;
/// only food_id/serving_id may be stored indefinitely.
/// Platón never caches these rows (LiveFoodCache is
/// Open-Food-Facts-only), but logging one writes its
/// name/macros into the user's diary history. Written
/// permission for that (history + Recents/Favorites) must
/// be obtained from fatsecret before this is turned on
/// beyond development/testing.
///
/// ATTRIBUTION: fatsecret's terms require clear attribution
/// everywhere its content is displayed, using its badge.
/// The search list shows the smallest compliant form: the
/// official badge image linking to platform.fatsecret.com,
/// once, at the foot of the results, only while fatsecret
/// rows are on screen.
enum FatSecretService {
    /// Info.plist key carrying the proxy endpoint URL.
    /// Empty/missing/non-HTTPS means restaurant search is
    /// off — gracefully, with no error shown.
    static let proxyURLInfoKey = "PlatonFatSecretProxyURL"

    static var proxyURL: URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: proxyURLInfoKey) as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              url.scheme == "https" else { return nil }
        return url
    }

    static var isConfigured: Bool { proxyURL != nil }

    /// Official attribution badge (fatsecret Attribution
    /// Policy) and its link target.
    static let attributionBadgeURL = URL(
        string: "https://platform.fatsecret.com/api/static/images/powered_by_fatsecret_horizontal_brand.png")
    static let attributionLinkURL = URL(string: "https://platform.fatsecret.com")

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    enum SearchError: Error, Sendable {
        case unavailable
    }

    /// One live search. Only the query text leaves the
    /// device (to the configured proxy). Failure is
    /// `.unavailable`, distinct from an empty success, so
    /// the caller can say so plainly instead of implying
    /// no restaurant food exists. Unconfigured is an empty
    /// success: the feature is off, not broken.
    static func search(query: String) async -> Result<[FoodItem], SearchError> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return .success([]) }
        guard let url = proxyURL else { return .success([]) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Platon/1.0", forHTTPHeaderField: "User-Agent")
        let body: [String: Any] = [
            "search_expression": trimmed,
            "max_results": 20,
            "page_number": 0,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            return .failure(.unavailable)
        }
        request.httpBody = data
        do {
            let (responseData, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let items = itemsIfWellFormed(fromSearchData: responseData) else {
                return .failure(.unavailable)
            }
            return .success(items)
        } catch {
            return .failure(.unavailable)
        }
    }

    /// Parses a fatsecret foods.search response. Pure and
    /// synchronous so the guards are unit-testable against
    /// fixtures. Nil only when the body is not a search
    /// response at all (malformed, or a fatsecret error
    /// body) — the caller then reports unavailable, never
    /// "no matches".
    ///
    /// Guards mirror the live Open Food Facts gate: name
    /// present and sane, calories + protein + carbs + fat
    /// ALL listed (never invented, never zero-filled), and
    /// macro energy 4P+4C+9F agreeing with calories within
    /// max(30 Cal, 35%). Rows failing any guard drop.
    ///
    /// Two response shapes are read: foods.search v1
    /// (`food_description` text: "Per 1 serving - Calories:
    /// 360kcal | Fat: 13.00g | Carbs: 8.00g | Protein:
    /// 60.00g") and the servings shape (`servings.serving`
    /// with numeric fields, first serving used).
    static func itemsIfWellFormed(fromSearchData data: Data) -> [FoodItem]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error"] == nil,
              let foods = json["foods"] as? [String: Any] else {
            return nil
        }
        // fatsecret returns a lone object instead of a
        // one-element array when exactly one food matches.
        let rawFoods: [[String: Any]]
        if let array = foods["food"] as? [[String: Any]] {
            rawFoods = array
        } else if let single = foods["food"] as? [String: Any] {
            rawFoods = [single]
        } else if foods["food"] == nil {
            rawFoods = []
        } else {
            return nil
        }
        var items: [FoodItem] = []
        var seenIDs = Set<String>()
        for food in rawFoods {
            guard let item = item(from: food),
                  seenIDs.insert(item.id).inserted else { continue }
            items.append(item)
            if items.count == 20 { break }
        }
        return items
    }

    private static func item(from food: [String: Any]) -> FoodItem? {
        guard let name = nonEmptyString(food["food_name"]),
              name.count <= 200 else { return nil }
        let brand = nonEmptyString(food["brand_name"])
        let foodID = stringValue(food["food_id"]) ?? "\(name)|\(brand ?? "")"

        var serving = 1.0
        var servingUnit = "serving"
        var servingWeightGrams: Double?
        var calories: Double?
        var protein: Double?
        var carbs: Double?
        var fat: Double?
        var fiber: Double?
        var sugar: Double?
        var sodium: Double?

        if let servings = food["servings"] as? [String: Any] {
            let list: [[String: Any]]
            if let array = servings["serving"] as? [[String: Any]] {
                list = array
            } else if let single = servings["serving"] as? [String: Any] {
                list = [single]
            } else {
                list = []
            }
            if let first = list.first {
                calories = numberValue(first["calories"])
                protein = numberValue(first["protein"])
                carbs = numberValue(first["carbohydrate"])
                fat = numberValue(first["fat"])
                fiber = numberValue(first["fiber"])
                sugar = numberValue(first["sugar"])
                sodium = numberValue(first["sodium"])
                if let amount = numberValue(first["number_of_units"]), amount > 0 {
                    serving = amount
                }
                if let unit = nonEmptyString(first["measurement_description"]) {
                    servingUnit = unit
                }
                if let metric = numberValue(first["metric_serving_amount"]),
                   metric >= 1, metric <= 2000,
                   (nonEmptyString(first["metric_serving_unit"]) ?? "").lowercased() == "g" {
                    servingWeightGrams = metric
                }
            }
        }
        if calories == nil, let description = nonEmptyString(food["food_description"]) {
            // "Per 1 sandwich - Calories: 657kcal | Fat:
            // 40.00g | Carbs: 49.00g | Protein: 28.00g"
            calories = describedNumber("Calories:", in: description)
            fat = describedNumber("Fat:", in: description)
            carbs = describedNumber("Carbs:", in: description)
            protein = describedNumber("Protein:", in: description)
            if let per = description.range(of: "Per "),
               let dash = description.range(of: " - ", range: per.upperBound..<description.endIndex) {
                let servingText = String(description[per.upperBound..<dash.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
                let parts = servingText.split(separator: " ", maxSplits: 1)
                if let first = parts.first, let amount = Double(first), amount > 0 {
                    serving = amount
                    if parts.count == 2 {
                        servingUnit = String(parts[1])
                    }
                } else if !servingText.isEmpty {
                    servingUnit = servingText
                }
            }
        }

        guard let calories, let protein, let carbs, let fat,
              calories >= 0, calories <= 10000,
              protein >= 0, carbs >= 0, fat >= 0 else { return nil }
        // Plausibility, same gate as live Open Food Facts:
        // macro energy must roughly agree with calories.
        let macroCalories = protein * 4 + carbs * 4 + fat * 9
        guard abs(macroCalories - calories) <= max(30, calories * 0.35) else { return nil }

        return FoodItem(
            id: "fatsecret:\(foodID)",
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
            barcode: nil,
            source: "fatsecret",
            servingWeightGrams: servingWeightGrams
        )
    }

    private static func describedNumber(_ label: String, in text: String) -> Double? {
        guard let range = text.range(of: label) else { return nil }
        let rest = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
        var numberText = ""
        for character in rest {
            if character.isNumber || character == "." {
                numberText.append(character)
            } else {
                break
            }
        }
        return Double(numberText)
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = nonEmptyString(value) { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func numberValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }
}
