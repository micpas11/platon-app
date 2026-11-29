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
    /// Per-macro meal-header chip visibility (Display Settings sheet).
    /// Defaults all ON; the hero macros always show.
    @State private var showCalChip = true
    @State private var showProteinChip = true
    @State private var showCarbsChip = true
    @State private var showFatChip = true
    @State private var showCopyPopover = false
    @State private var searchMeal: Meal?
    /// The meal the detail sheet logs into. Kept separate from
    /// `searchMeal`: the search sheet's callback clears `searchMeal`
    /// when it dismisses, so reading `searchMeal ?? .breakfast` in the
    /// detail sheet always fell back to Breakfast — food opened from
    /// Dinner was labeled (and saved) as Breakfast.
    @State private var pendingMeal: Meal = .breakfast
    @State private var selectedFood: FoodItem?
    @State private var editingEntry: FoodEntry?
    @State private var entryToCopy: FoodEntry?
    @State private var showBreakdown = false
    @State private var showSaveMeal = false
    @State private var showCopyMeals = false
    @State private var copyFromMeal: Meal = .breakfast
    @State private var copyToMeal: Meal = .lunch
    @State private var saveMealMeal: Meal = .breakfast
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

    /// Top of the calorie target RANGE (centre +/- 50 kcal, the UI
    /// presentation rule documented in Logic). The hero bar, the over
    /// badge, and Remaining all measure against the range top, so
    /// 100% fill is the top of the range — not the centre.
    private var calorieRangeTop: Double? { calorieTop.map { $0 + 50 } }
    private var macroTop: (protein: Double, carbs: Double, fat: Double)? {
        profile.flatMap { PlatonTargets.macroTargets(profile: $0) }
    }

    private var overBadge: Int? {
        guard let top = calorieRangeTop, calories > top else { return nil }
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
                            } else if let top = calorieRangeTop {
                                Text(remainingText(consumed: calories, top: top, unit: "calories"))
                                    .font(.system(size: PlatonType.title2, weight: .semibold))
                            } else {
                                Text("Set up your profile to see a calorie target.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                            if let top = calorieRangeTop {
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
            .background(PlatonField())
            .navigationTitle("Nutrition")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                // Collapsed by default whenever the tab is opened.
                expandedMeal = nil
            }
            .sheet(item: $searchMeal) { meal in
                FoodSearchView(meal: meal, date: selectedDate) { item in
                    pendingMeal = meal
                    searchMeal = nil
                    selectedFood = item
                }
            }
            .sheet(isPresented: Binding(
                get: { selectedFood != nil },
                set: { if !$0 { selectedFood = nil } }
            )) {
                if let item = selectedFood {
                    AddFoodView(food: item, meal: pendingMeal, date: selectedDate)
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
                DisplaySettingsSheet(
                    showCalories: $showCalChip,
                    showProtein: $showProteinChip,
                    showCarbs: $showCarbsChip,
                    showFat: $showFatChip
                )
            }
            .sheet(isPresented: $showBreakdown) {
                FullBreakdownView(entries: dayEntries)
            }
            .popover(isPresented: $showCopyPopover) {
                // The copy icon opens a menu with exactly two
                // choices, as in the prototype: Copy Meals (copy one
                // meal's foods into another meal on this day) and
                // Save Meal (save one meal as a reusable meal).
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Button("Copy Meals") { showCopyMeals = true; showCopyPopover = false }
                        .platonSecondary()
                    Button("Save Meal") { showSaveMeal = true; showCopyPopover = false }
                        .platonSecondary()
                }
                .padding(PlatonLayout.margin)
                .frame(width: 280)
            }
            .sheet(isPresented: $showCopyMeals) {
                CopyMealsSheet(
                    fromMeal: $copyFromMeal,
                    toMeal: $copyToMeal,
                    mealCounts: Meal.allCases.map { ($0, entries(for: $0).count) },
                    onCopy: { copyMeal(from: copyFromMeal, to: copyToMeal) }
                )
            }
            .sheet(isPresented: $showSaveMeal) {
                SaveMealSheet(
                    meal: $saveMealMeal,
                    name: $saveMealName,
                    mealCounts: Meal.allCases.map { ($0, entries(for: $0).count) },
                    onSave: { saveMealAsSavedMeal(meal: saveMealMeal, name: saveMealName) }
                )
            }
            .alert("Copy to meal", isPresented: Binding(
                get: { entryToCopy != nil },
                set: { if !$0 { entryToCopy = nil } }
            )) {
                ForEach(copyTargetMeals, id: \.self) { meal in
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
                    if showCalChip || showProteinChip || showCarbsChip || showFatChip {
                        MealChips(
                            entries: mealEntries,
                            showCalories: showCalChip,
                            showProtein: showProteinChip,
                            showCarbs: showCarbsChip,
                            showFat: showFatChip
                        )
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

    /// Meals a copied entry may go to: every meal except the one
    /// the entry already belongs to (copying into the same meal
    /// would just duplicate it in place).
    private var copyTargetMeals: [Meal] {
        Meal.allCases.filter { $0 != entryToCopy?.meal }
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

    /// Copies every food in one meal into another meal on the
    /// same day (the Copy Meals action).
    private func copyMeal(from source: Meal, to destination: Meal) {
        guard source != destination else { return }
        for entry in entries(for: source) {
            modelContext.insert(FoodEntry(
                date: entry.date, meal: destination, foodName: entry.foodName, brand: entry.brand,
                calories: entry.calories, protein: entry.protein, carbs: entry.carbs,
                fat: entry.fat, fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
                servingAmount: entry.servingAmount, servingUnit: entry.servingUnit,
                servingWeightGrams: entry.servingWeightGrams, isCustom: entry.isCustom
            ))
        }
        try? modelContext.save()
    }

    /// Saves one meal's foods as a reusable saved meal, snapshotting
    /// the values as they are now.
    private func saveMealAsSavedMeal(meal: Meal, name: String) {
        let items = entries(for: meal).map {
            SavedMealItem(
                name: $0.foodName, calories: $0.calories, protein: $0.protein,
                carbs: $0.carbs, fat: $0.fat,
                servingAmount: $0.servingAmount, servingUnit: $0.servingUnit
            )
        }
        modelContext.insert(SavedMeal(name: name, snapshotEntries: items))
        try? modelContext.save()
        saveMealName = ""
    }
}

/// Copy Meals sheet: pick the source and destination meals on the
/// current day. Copy is disabled when the source meal is empty or
/// the source and destination are the same meal.
private struct CopyMealsSheet: View {
    @Binding var fromMeal: Meal
    @Binding var toMeal: Meal
    var mealCounts: [(Meal, Int)]
    var onCopy: () -> Void
    @Environment(\.dismiss) private var dismiss

    private func count(for meal: Meal) -> Int {
        mealCounts.first { $0.0 == meal }?.1 ?? 0
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Copy a meal's foods into another meal on this day.")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                    Picker("From", selection: $fromMeal) {
                        ForEach(Meal.allCases, id: \.self) { Text("\($0.label) (\(count(for: $0)))").tag($0) }
                    }
                    Picker("To", selection: $toMeal) {
                        ForEach(Meal.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Button("Copy") { onCopy(); dismiss() }
                        .platonPrimary()
                        .disabled(fromMeal == toMeal || count(for: fromMeal) == 0)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Copy Meals")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}

/// Save Meal sheet: pick one meal and name it; only that meal's
/// foods are saved.
private struct SaveMealSheet: View {
    @Binding var meal: Meal
    @Binding var name: String
    var mealCounts: [(Meal, Int)]
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss

    private func count(for meal: Meal) -> Int {
        mealCounts.first { $0.0 == meal }?.1 ?? 0
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Picker("Meal", selection: $meal) {
                        ForEach(Meal.allCases, id: \.self) { Text("\($0.label) (\(count(for: $0)))").tag($0) }
                    }
                    TextField("Saved meal name", text: $name)
                        .textFieldStyle(.roundedBorder)
                    Button("Save meal") { onSave(); dismiss() }
                        .platonPrimary()
                        .disabled(name.isEmpty || count(for: meal) == 0)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Save Meal")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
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
    var showCalories: Bool = true
    var showProtein: Bool = true
    var showCarbs: Bool = true
    var showFat: Bool = true

    var body: some View {
        HStack(spacing: 4) {
            if showCalories {
                PlatonChip(text: "\(entries.reduce(0) { $0 + $1.calories }.cleanNumber) Cal", color: PlatonColor.calories)
            }
            if showProtein {
                PlatonChip(text: "\(entries.reduce(0) { $0 + $1.protein }.cleanNumber) P", color: PlatonColor.protein)
            }
            if showCarbs {
                PlatonChip(text: "\(entries.reduce(0) { $0 + $1.carbs }.cleanNumber) C", color: PlatonColor.carbs)
            }
            if showFat {
                PlatonChip(text: "\(entries.reduce(0) { $0 + $1.fat }.cleanNumber) F", color: PlatonColor.fat)
            }
        }
    }
}

private struct FoodRow: View {
    var entry: FoodEntry
    var onTap: () -> Void
    var onCopy: () -> Void
    var onDelete: () -> Void

    var body: some View {
        SwipeableRow(onTap: onTap, actionsWidth: 152) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.foodName).font(.system(size: PlatonType.body))
                    Text("\(entry.servingAmount.cleanNumber) \(entry.servingUnit) · \(entry.calories.cleanNumber) cal")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 4)
        } actions: {
            HStack(spacing: 0) {
                Button("Copy", action: onCopy)
                    .frame(width: 76)
                    .frame(maxHeight: .infinity)
                    .background(PlatonColor.accent)
                    .foregroundStyle(Color(red: 0.20, green: 0.15, blue: 0.07))
                    .font(.system(size: PlatonType.body, weight: .semibold))
                Button("Delete", action: onDelete)
                    .frame(width: 76)
                    .frame(maxHeight: .infinity)
                    .background(Color.red)
                    .foregroundStyle(.white)
                    .font(.system(size: PlatonType.body, weight: .semibold))
            }
        }
    }
}

private struct DisplaySettingsSheet: View {
    @Binding var showCalories: Bool
    @Binding var showProtein: Bool
    @Binding var showCarbs: Bool
    @Binding var showFat: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Meal header chips")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Toggle("Calories", isOn: $showCalories)
                        Toggle("Protein", isOn: $showProtein)
                        Toggle("Carbs", isOn: $showCarbs)
                        Toggle("Fat", isOn: $showFat)
                        Text("These control the chips on each meal header only. The calorie hero and macro columns always show.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    .padding(PlatonLayout.margin)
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
