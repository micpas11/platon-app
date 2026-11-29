import SwiftUI
import SwiftData

struct NutritionView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \FoodEntry.date) private var allEntries: [FoodEntry]
    @Query private var favorites: [FavoriteFood]
    @Query private var savedMeals: [SavedMeal]

    @State private var selectedDate = Date()
    @State private var showConsumed = true
    @State private var expandedMeal: Meal?
    @State private var showDisplaySettings = false
    @State private var showChips = true
    @State private var showCopyPopover = false
    @State private var searchMeal: Meal?
    @State private var selectedFood: FoodItem?
    @State private var editingEntry: FoodEntry?
    @State private var copyDestination: Meal = .lunch
    @State private var entryToCopy: FoodEntry?
    @State private var showBreakdown = false
    @State private var showSaveMeal = false
    @State private var saveMealName = ""

    private var profile: Profile? { profiles.first }

    private var dayEntries: [FoodEntry] {
        allEntries.filter { $0.date.isSameDay(as: selectedDate) }
    }

    private func entries(for meal: Meal) -> [FoodEntry] {
        dayEntries.filter { $0.meal == meal }
    }

    private var calories: Double { dayEntries.reduce(0) { $0 + $1.calories } }
    private var protein: Double { dayEntries.reduce(0) { $0 + $1.protein } }
    private var carbs: Double { dayEntries.reduce(0) { $0 + $1.carbs } }
    private var fat: Double { dayEntries.reduce(0) { $0 + $1.fat } }

    private var calorieTop: Double? { profile.flatMap { PlatonTargets.calorieCenter(profile: $0) } }
    private var macroTop: (protein: Double, carbs: Double, fat: Double)? {
        profile.flatMap { PlatonTargets.macroTargets(profile: $0) }
    }

    private var overBadge: Int? {
        guard let top = calorieTop, calories > top else { return nil }
        return Int((calories - top).rounded())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    dayPager

                    // Calorie hero.
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Calories")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Spacer()
                                if let over = overBadge {
                                    PlatonChip(text: "+\(over)", color: .orange)
                                }
                                Picker("View", selection: $showConsumed) {
                                    Text("Consumed").tag(true)
                                    Text("Remaining").tag(false)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 190)
                            }
                            if showConsumed {
                                Text("\(calories.cleanNumber) cal")
                                    .font(.system(size: PlatonType.hero, weight: .bold))
                            } else if let top = calorieTop {
                                Text(remainingText(consumed: calories, top: top, unit: "calories"))
                                    .font(.system(size: PlatonType.title2, weight: .semibold))
                            } else {
                                Text("Set up your profile to see a calorie target.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                            if let top = calorieTop {
                                PlatonBar(value: calories, topOfRange: top, fillColor: PlatonColor.calories)
                            }
                            Button("Full Breakdown") { showBreakdown = true }
                                .font(.system(size: PlatonType.sub))
                        }
                    }

                    // Macros side by side in 3 columns.
                    HStack(spacing: PlatonLayout.gap) {
                        MacroColumn(title: "Protein", value: protein, top: macroTop?.protein, color: PlatonColor.protein)
                        MacroColumn(title: "Carbs", value: carbs, top: macroTop?.carbs, color: PlatonColor.carbs)
                        MacroColumn(title: "Fat", value: fat, top: macroTop?.fat, color: PlatonColor.fat)
                    }

                    // Meals card header: chips toggle + copy / save actions.
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Meals")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Spacer()
                                Button { showDisplaySettings = true } label: {
                                    Image(systemName: "gearshape")
                                }
                                .accessibilityLabel("Display settings")
                                Button { showCopyPopover = true } label: {
                                    Image(systemName: "square.on.square")
                                }
                                .accessibilityLabel("Copy meals or save meal")
                            }
                            if dayEntries.isEmpty {
                                PlatonEmptyState(message: "No logged foods yet.", systemImage: "fork.knife")
                            }
                            ForEach(Meal.allCases, id: \.self) { meal in
                                mealCard(meal)
                            }
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .navigationTitle("Nutrition")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $searchMeal) { meal in
                FoodSearchView(meal: meal, date: selectedDate) { item in
                    searchMeal = nil
                    selectedFood = item
                }
            }
            .sheet(isPresented: Binding(
                get: { selectedFood != nil },
                set: { if !$0 { selectedFood = nil } }
            )) {
                if let item = selectedFood {
                    AddFoodView(food: item, meal: searchMeal ?? .breakfast, date: selectedDate)
                }
            }
            .sheet(isPresented: Binding(
                get: { editingEntry != nil },
                set: { if !$0 { editingEntry = nil } }
            )) {
                if let entry = editingEntry {
                    // Rebuild the FoodItem from the stored entry for editing.
                    AddFoodView(
                        food: FoodItem(
                            id: UUID().uuidString, name: entry.foodName, brand: entry.brand,
                            serving: entry.servingAmount, servingUnit: entry.servingUnit,
                            calories: entry.calories, protein: entry.protein,
                            carbs: entry.carbs, fat: entry.fat,
                            fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
                            barcode: nil, source: "Logged food",
                            servingWeightGrams: entry.servingWeightGrams
                        ),
                        meal: entry.meal, date: entry.date, existingEntry: entry
                    )
                }
            }
            .sheet(isPresented: $showDisplaySettings) {
                DisplaySettingsSheet(showChips: $showChips)
            }
            .sheet(isPresented: $showBreakdown) {
                FullBreakdownView(entries: dayEntries)
            }
            .popover(isPresented: $showCopyPopover) {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Copy Meals").font(.system(size: PlatonType.title3, weight: .semibold))
                    Text("Copy a meal's foods into another meal on this day.")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                    Picker("From", selection: $copyDestination) {
                        ForEach(Meal.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Button("Save Meal") { showSaveMeal = true; showCopyPopover = false }
                        .platonSecondary()
                    TextField("Saved meal name", text: $saveMealName)
                        .textFieldStyle(.roundedBorder)
                    Button("Save current day as meal") {
                        saveCurrentDayAsMeal()
                        showCopyPopover = false
                    }
                    .platonPrimary()
                    .disabled(saveMealName.isEmpty || dayEntries.isEmpty)
                }
                .padding(PlatonLayout.margin)
                .frame(width: 320)
            }
            .alert("Copy to meal", isPresented: Binding(
                get: { entryToCopy != nil },
                set: { if !$0 { entryToCopy = nil } }
            )) {
                ForEach(Meal.allCases, id: \.self) { meal in
                    Button(meal.label) { copyEntryToMeal(meal) }
                }
                Button("Cancel", role: .cancel) { entryToCopy = nil }
            }
        }
    }

    private var dayPager: some View {
        HStack {
            Button { moveDay(by: -1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
            }
            Spacer()
            Text(selectedDate, style: .date)
                .font(.system(size: PlatonType.title3, weight: .semibold))
            if !selectedDate.isSameDay(as: Date()) {
                Button("Today") { selectedDate = Date() }
                    .font(.system(size: PlatonType.sub))
            }
            Spacer()
            Button { moveDay(by: 1) } label: {
                Image(systemName: "chevron.right").font(.system(size: 18, weight: .semibold))
            }
        }
    }

    private func moveDay(by offset: Int) {
        if let moved = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) {
            selectedDate = moved
        }
    }

    private func mealCard(_ meal: Meal) -> some View {
        let mealEntries = entries(for: meal)
        let mealCalories = mealEntries.reduce(0) { $0 + $1.calories }
        let isExpanded = expandedMeal == meal
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                expandedMeal = isExpanded ? nil : meal
            } label: {
                HStack {
                    Text(meal.label)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Spacer()
                    if showChips {
                        MealChips(entries: mealEntries)
                    }
                    Button {
                        searchMeal = meal
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(PlatonColor.accent)
                    }
                    .buttonStyle(.plain)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            if isExpanded {
                if mealEntries.isEmpty {
                    Text("Nothing logged in \(meal.label.lowercased()) yet.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(mealCalories.cleanNumber) cal total")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    ForEach(mealEntries) { entry in
                        FoodRow(entry: entry) {
                            editingEntry = entry
                        } onCopy: {
                            entryToCopy = entry
                        } onDelete: {
                            modelContext.delete(entry)
                            try? modelContext.save()
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func copyEntryToMeal(_ meal: Meal) {
        guard let entry = entryToCopy else { return }
        let copy = FoodEntry(
            date: entry.date, meal: meal, foodName: entry.foodName, brand: entry.brand,
            calories: entry.calories, protein: entry.protein, carbs: entry.carbs,
            fat: entry.fat, fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
            servingAmount: entry.servingAmount, servingUnit: entry.servingUnit,
            servingWeightGrams: entry.servingWeightGrams, isCustom: entry.isCustom
        )
        modelContext.insert(copy)
        try? modelContext.save()
        entryToCopy = nil
    }

    private func saveCurrentDayAsMeal() {
        let items = dayEntries.map {
            SavedMealItem(
                name: $0.foodName, calories: $0.calories, protein: $0.protein,
                carbs: $0.carbs, fat: $0.fat,
                servingAmount: $0.servingAmount, servingUnit: $0.servingUnit
            )
        }
        modelContext.insert(SavedMeal(name: saveMealName, snapshotEntries: items))
        try? modelContext.save()
        saveMealName = ""
    }
}

private struct MacroColumn: View {
    var title: String
    var value: Double
    var top: Double?
    var color: Color

    var body: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: PlatonType.sub, weight: .semibold))
                Text("\(value.cleanNumber)g")
                    .font(.system(size: PlatonType.title2, weight: .semibold))
                if let top {
                    PlatonBar(value: value, topOfRange: top, fillColor: color, height: 8)
                    Text("of \(top.cleanNumber)g")
                        .font(.system(size: PlatonType.caption))
                        .foregroundStyle(.secondary)
                } else {
                    Text("No target yet")
                        .font(.system(size: PlatonType.caption))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct MealChips: View {
    var entries: [FoodEntry]

    var body: some View {
        HStack(spacing: 4) {
            PlatonChip(text: "\(entries.reduce(0) { $0 + $1.calories }.cleanNumber) Cal", color: PlatonColor.calories)
            PlatonChip(text: "\(entries.reduce(0) { $0 + $1.protein }.cleanNumber) P", color: PlatonColor.protein)
            PlatonChip(text: "\(entries.reduce(0) { $0 + $1.carbs }.cleanNumber) C", color: PlatonColor.carbs)
            PlatonChip(text: "\(entries.reduce(0) { $0 + $1.fat }.cleanNumber) F", color: PlatonColor.fat)
        }
    }
}

private struct FoodRow: View {
    var entry: FoodEntry
    var onTap: () -> Void
    var onCopy: () -> Void
    var onDelete: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.foodName).font(.system(size: PlatonType.body))
                    Text("\(entry.servingAmount.cleanNumber) \(entry.servingUnit) · \(entry.calories.cleanNumber) cal")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button("Copy", action: onCopy).tint(.blue)
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

private struct DisplaySettingsSheet: View {
    @Binding var showChips: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatonSheet {
            NavigationStack {
                Form {
                    Toggle("Show meal header chips (Cal / P / C / F)", isOn: $showChips)
                }
                .navigationTitle("Display Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }
}

/// Full Breakdown: Calories Eaten, Macronutrients, Other Nutrients,
/// Vitamins. Nutrients with no data read "not listed" — never zero.
private struct FullBreakdownView: View {
    var entries: [FoodEntry]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Calories Eaten").font(.system(size: PlatonType.title3, weight: .semibold))
                                Text("\(entries.reduce(0) { $0 + $1.calories }.cleanNumber) cal")
                                    .font(.system(size: PlatonType.title2, weight: .bold))
                            }
                        }
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Macronutrients").font(.system(size: PlatonType.title3, weight: .semibold))
                                breakdownRow("Protein", entries.reduce(0) { $0 + $1.protein }, "g")
                                breakdownRow("Carbs", entries.reduce(0) { $0 + $1.carbs }, "g")
                                breakdownRow("Fat", entries.reduce(0) { $0 + $1.fat }, "g")
                            }
                        }
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Other Nutrients").font(.system(size: PlatonType.title3, weight: .semibold))
                                optionalRow("Fiber", entries.compactMap(\.fiber).reduce(0, +), hasData: entries.contains { $0.fiber != nil }, unit: "g")
                                optionalRow("Sugar", entries.compactMap(\.sugar).reduce(0, +), hasData: entries.contains { $0.sugar != nil }, unit: "g")
                                optionalRow("Sodium", entries.compactMap(\.sodium).reduce(0, +), hasData: entries.contains { $0.sodium != nil }, unit: "mg")
                            }
                        }
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Vitamins").font(.system(size: PlatonType.title3, weight: .semibold))
                                Text("Vitamin data is not listed for the foods logged today.")
                                    .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                            }
                        }
                        if entries.isEmpty {
                            PlatonEmptyState(message: "No logged foods yet.", systemImage: "fork.knife")
                        }
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Full Breakdown")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }

    private func breakdownRow(_ label: String, _ value: Double, _ unit: String) -> some View {
        HStack {
            Text(label).font(.system(size: PlatonType.body))
            Spacer()
            Text("\(value.cleanNumber) \(unit)").font(.system(size: PlatonType.body))
        }
    }

    private func optionalRow(_ label: String, _ value: Double, hasData: Bool, unit: String) -> some View {
        HStack {
            Text(label).font(.system(size: PlatonType.body))
            Spacer()
            if hasData {
                Text("\(value.cleanNumber) \(unit)").font(.system(size: PlatonType.body))
            } else {
                Text("not listed").font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
            }
        }
    }
}

// Meal is a local data-layer enum; Identifiable lets sheets present by meal.
extension Meal: Identifiable {
    var id: String { rawValue }
}
