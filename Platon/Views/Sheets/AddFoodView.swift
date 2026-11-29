import SwiftUI
import SwiftData

/// Add / edit food detail. Every selection has a measurement-unit
/// picker. Conversions use the serving weight only when it is set;
/// otherwise only the food's own serving unit is available and every
/// other unit honestly reports that conversion is unavailable.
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
    private var scale: Double? {
        guard let amount = Double(amountText), amount > 0 else { return nil }
        if selectedUnit == food.servingUnit {
            return amount / food.serving
        }
        if let gramsPerUnit = Self.weightUnitsInGrams[selectedUnit],
           let servingWeight = food.servingWeightGrams, servingWeight > 0 {
            return (amount * gramsPerUnit) / servingWeight
        }
        return nil
    }

    private var scaledCalories: Double? { scale.map { $0 * food.calories } }
    private var scaledProtein: Double? { scale.map { $0 * food.protein } }
    private var scaledCarbs: Double? { scale.map { $0 * food.carbs } }
    private var scaledFat: Double? { scale.map { $0 * food.fat } }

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

                        if scale == nil {
                            Text("Conversion unavailable for this unit. Serving weight is not listed for this food, so only its listed serving unit can be converted. Choose \(food.servingUnit) to log it.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }

                        nutrientRow(label: "Calories", value: scaledCalories, unit: "cal")
                        nutrientRow(label: "Protein", value: scaledProtein, unit: "g")
                        nutrientRow(label: "Carbs", value: scaledCarbs, unit: "g")
                        nutrientRow(label: "Fat", value: scaledFat, unit: "g")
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
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .onAppear {
                    selectedUnit = food.servingUnit
                    amountText = food.serving.cleanNumber
                    if let existingEntry {
                        amountText = existingEntry.servingAmount.cleanNumber
                        selectedUnit = existingEntry.servingUnit
                    }
                    isFavorite = favorites.contains { $0.foodKey == foodKey }
                }
            }
        }
    }

    private var foodKey: String {
        food.barcode ?? "\(food.source):\(food.name)"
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
        guard let scale,
              let calories = scaledCalories,
              let protein = scaledProtein,
              let carbs = scaledCarbs,
              let fat = scaledFat,
              let amount = Double(amountText) else { return }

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
        } else {
            let entry = FoodEntry(
                date: date, meal: selectedMeal, foodName: food.name, brand: food.brand,
                calories: calories, protein: protein, carbs: carbs, fat: fat,
                fiber: food.fiber.map { $0 * scale },
                sugar: food.sugar.map { $0 * scale },
                sodium: food.sodium.map { $0 * scale },
                servingAmount: amount, servingUnit: selectedUnit,
                servingWeightGrams: food.servingWeightGrams
            )
            modelContext.insert(entry)
        }

        let key = foodKey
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
