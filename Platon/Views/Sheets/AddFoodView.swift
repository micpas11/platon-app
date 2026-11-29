import SwiftUI
import SwiftData

/// Add / edit food detail. Every selection has a measurement-unit
/// picker. Mass conversions use the serving weight only when it is
/// set; volume units convert among themselves exactly. Volume <->
/// mass is honestly unavailable (no density data) and says so.
struct AddFoodView: View {
    var food: FoodItem
    var meal: Meal
    var date: Date
    /// When non-nil, editing this entry instead of creating one.
    var existingEntry: FoodEntry?

    /// The meal this entry logs into. A local state (not the passed-in
    /// `meal` directly) so the detail shows a meal picker the user can
    /// change before saving.
    @State private var selectedMeal: Meal

    init(food: FoodItem, meal: Meal, date: Date, existingEntry: FoodEntry? = nil) {
        self.food = food
        self.meal = meal
        self.date = date
        self.existingEntry = existingEntry
        _selectedMeal = State(initialValue: existingEntry?.meal ?? meal)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var favorites: [FavoriteFood]

    @State private var amountText: String = ""
    @State private var selectedUnit: String = ""
    @State private var isFavorite: Bool = false

    /// Weight units convertible through serving weight (grams).
    private static let weightUnitsInGrams: [String: Double] = [
        "g": 1, "oz": 28.3495, "lb": 453.592, "kg": 1000,
    ]

    private var units: [String] {
        var list = [food.servingUnit]
        for unit in ["g", "oz", "lb", "kg", "ml", "fl oz", "cup", "tbsp", "tsp"] where !list.contains(unit) {
            list.append(unit)
        }
        return list
    }

    /// Scale factor from the chosen amount/unit to one listed serving.
    /// Nil means conversion is honestly unavailable for this unit.
    /// Delegates to the Logic helper `scaleForAmount`, which guards
    /// every divisor and result: a zero or non-positive serving (one
    /// bundled food has serving 0.0) yields nil, never an infinite
    /// scale. Mass units convert through the serving weight (servings
    /// <-> grams, via the Logic bridge — never guessed). Volume units
    /// convert to each other exactly through millilitres. Volume <->
    /// mass is never offered: it needs the food's density, which no
    /// record carries.
    private var scale: Double? {
        guard let amount = Double(amountText) else { return nil }
        return scaleForAmount(
            amount: amount,
            selectedUnit: selectedUnit,
            serving: food.serving,
            servingUnit: food.servingUnit,
            servingWeightGrams: food.servingWeightGrams,
            gramsPerUnit: Self.weightUnitsInGrams[selectedUnit]
        )
    }

    /// The honest reason a conversion is unavailable, naming the
    /// actual blocker: a volume unit (density) or a missing serving
    /// weight — not a blanket "serving weight not listed".
    private var conversionUnavailableText: String? {
        guard scale == nil else { return nil }
        if isVolumeUnit(selectedUnit) {
            return "Volume units can't convert to weight without this food's density, which isn't listed. Choose \(food.servingUnit) to log it."
        }
        if Self.weightUnitsInGrams[selectedUnit] != nil {
            return "Serving weight is not listed for this food, so weight units can't convert to servings. Choose \(food.servingUnit) to log it."
        }
        return "This unit can't be converted for this food. Choose \(food.servingUnit) to log it."
    }

    private var scaledCalories: Double? { scale.map { $0 * food.calories } }
    private var scaledProtein: Double? { scale.map { $0 * food.protein } }
    /// Carbs/fat stay nil when the food does not list them (like
    /// fiber/sugar/sodium): the row shows "not listed" instead of a
    /// zero the source never stated.
    private var scaledCarbs: Double? { food.carbs.flatMap { carbs in scale.map { $0 * carbs } } }
    private var scaledFat: Double? { food.fat.flatMap { fat in scale.map { $0 * fat } } }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text(food.name)
                            .font(.system(size: PlatonType.title2, weight: .semibold))
                        if let brand = food.brand {
                            Text(brand).font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                        }
                        Text(listedServingText)
                            .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)

                        // Meal picker only when EDITING an entry (so it can be
                        // moved). For a fresh add the meal was already
                        // chosen by the + button that opened this flow;
                        // asking again is redundant, and the button
                        // below names that meal.
                        if existingEntry != nil {
                            Picker("Meal", selection: $selectedMeal) {
                                ForEach(Meal.allCases, id: \.self) { meal in
                                    Text(meal.label).tag(meal)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        HStack(spacing: PlatonLayout.gap) {
                            TextField("Amount", text: $amountText)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                            Picker("Unit", selection: $selectedUnit) {
                                ForEach(units, id: \.self) { unit in
                                    Text(unit).tag(unit)
                                }
                            }
                            .pickerStyle(.menu)
                        }

                        if let unavailableText = conversionUnavailableText {
                            Text(unavailableText)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }

                        nutrientRow(label: "Calories", value: scaledCalories, unit: "cal")
                        nutrientRow(label: "Protein", value: scaledProtein, unit: "g")
                        nutrientRow(label: "Carbs", value: scaledCarbs, unit: "g", listed: food.carbs != nil)
                        nutrientRow(label: "Fat", value: scaledFat, unit: "g", listed: food.fat != nil)
                        nutrientRow(label: "Fiber", value: scale.flatMap { $0 * (food.fiber ?? 0) }, unit: "g", listed: food.fiber != nil)
                        nutrientRow(label: "Sugar", value: scale.flatMap { $0 * (food.sugar ?? 0) }, unit: "g", listed: food.sugar != nil)
                        nutrientRow(label: "Sodium", value: scale.flatMap { $0 * (food.sodium ?? 0) }, unit: "mg", listed: food.sodium != nil)

                        Toggle("Favorite", isOn: $isFavorite)

                        Button(existingEntry == nil ? "Add to \(selectedMeal.label)" : "Save changes") {
                            save()
                        }
                        .platonPrimary()
                        .disabled(scale == nil)
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Add food")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .onAppear {
                    selectedUnit = food.servingUnit
                    // A zero or non-finite serving leaves Amount
                    // blank for the user to type; the scale guard
                    // keeps Add disabled for such foods rather than
                    // showing a placeholder that parses to nothing.
                    amountText = (food.serving.isFinite && food.serving > 0) ? food.serving.cleanNumber : ""
                    if let existingEntry {
                        amountText = existingEntry.servingAmount.cleanNumber
                        selectedUnit = existingEntry.servingUnit
                    }
                    isFavorite = favorites.contains { $0.foodKey == effectiveFoodKey }
                }
            }
        }
    }

    private var foodKey: String {
        food.barcode ?? "\(food.source):\(food.name)"
    }

    /// The favorites key for this sheet: the stored key when editing
    /// an entry that has one, so the favorite link survives the edit
    /// sheet rebuilding the food without its barcode/source.
    private var effectiveFoodKey: String {
        existingEntry?.foodKey ?? foodKey
    }

    /// "Listed serving: 100 g" — the weight suffix is omitted when the
    /// serving unit is already grams, so it never reads "100 g · 100 g".
    private var listedServingText: String {
        var text = "Listed serving: \(food.serving.cleanNumber) \(food.servingUnit)"
        if let weight = food.servingWeightGrams {
            if food.servingUnit != "g" {
                text += " · \(weight.cleanNumber) g"
            }
        } else {
            text += " · serving weight not listed"
        }
        return text
    }

    private func nutrientRow(label: String, value: Double?, unit: String, listed: Bool = true) -> some View {
        HStack {
            Text(label).font(.system(size: PlatonType.body))
            Spacer()
            if !listed {
                Text("not listed").font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
            } else if let value {
                Text("\(value.cleanNumber) \(unit)").font(.system(size: PlatonType.body))
            } else {
                Text("—").font(.system(size: PlatonType.body)).foregroundStyle(.secondary)
            }
        }
    }

    private func save() {
        // Calories/protein are required: FoodItem always carries
        // them. Carbs/fat may be unlisted: FoodEntry's schema stores
        // them non-optionally and cannot represent "not listed", so
        // an unlisted nutrient is stored as 0 in the entry only.
        // The food record itself keeps nil (see FoodItem), and the
        // row above shows "not listed" at log time. Making
        // FoodEntry.carbs/fat optional needs a schema change, which
        // is out of scope here — flagged as a seam note.
        guard let scale,
              let calories = scaledCalories,
              let protein = scaledProtein,
              let amount = Double(amountText) else { return }
        let carbs = scaledCarbs ?? 0
        let fat = scaledFat ?? 0

        if let existingEntry {
            existingEntry.meal = selectedMeal
            existingEntry.foodName = food.name
            existingEntry.brand = food.brand
            existingEntry.calories = calories
            existingEntry.protein = protein
            existingEntry.carbs = carbs
            existingEntry.fat = fat
            existingEntry.fiber = food.fiber.map { $0 * scale }
            existingEntry.sugar = food.sugar.map { $0 * scale }
            existingEntry.sodium = food.sodium.map { $0 * scale }
            existingEntry.servingAmount = amount
            existingEntry.servingUnit = selectedUnit
            existingEntry.servingWeightGrams = food.servingWeightGrams
            existingEntry.foodKey = effectiveFoodKey
        } else {
            let entry = FoodEntry(
                date: date, meal: selectedMeal, foodName: food.name, brand: food.brand,
                calories: calories, protein: protein, carbs: carbs, fat: fat,
                fiber: food.fiber.map { $0 * scale },
                sugar: food.sugar.map { $0 * scale },
                sodium: food.sodium.map { $0 * scale },
                servingAmount: amount, servingUnit: selectedUnit,
                servingWeightGrams: food.servingWeightGrams,
                foodKey: foodKey
            )
            modelContext.insert(entry)
        }

        let key = effectiveFoodKey
        let alreadyFavorite = favorites.contains { $0.foodKey == key }
        if isFavorite && !alreadyFavorite {
            modelContext.insert(FavoriteFood(foodKey: key))
        } else if !isFavorite && alreadyFavorite,
                  let record = favorites.first(where: { $0.foodKey == key }) {
            modelContext.delete(record)
        }

        try? modelContext.save()
        dismiss()
    }
}
