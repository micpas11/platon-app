import SwiftUI
import SwiftData

struct NutritionView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \FoodEntry.date) private var allEntries: [FoodEntry]
    @Query private var favorites: [FavoriteFood]
    @Query private var savedMeals: [SavedMeal]
    @Query(sort: \ActivityLog.date) private var activities: [ActivityLog]

    @State private var selectedDate = Date()
    /// Consumed/Remaining hero view, persisted like the Display
    /// Settings toggles below so the choice survives relaunch.
    @AppStorage("nutrition.display.showConsumed") private var showConsumed = true
    @State private var expandedMeal: Meal?
    @State private var showDisplaySettings = false
    /// Per-macro meal-header chip visibility (Display Settings sheet).
    /// Persisted with @AppStorage so a change survives relaunch;
    /// defaults all ON; the hero macros always show.
    @AppStorage("nutrition.display.showCalChip") private var showCalChip = true
    @AppStorage("nutrition.display.showProteinChip") private var showProteinChip = true
    @AppStorage("nutrition.display.showCarbsChip") private var showCarbsChip = true
    @AppStorage("nutrition.display.showFatChip") private var showFatChip = true
    @State private var showCopyPopover = false
    @State private var searchMeal: Meal?
    @State private var editingEntry: FoodEntry?
    @State private var entryToCopy: FoodEntry?
    /// Entry awaiting swipe-Delete confirmation (one tap on
    /// Delete must not destroy it outright; see the alert in
    /// `mealCard`).
    @State private var entryPendingDelete: FoodEntry?
    @State private var showBreakdown = false
    @State private var showSaveMeal = false
    @State private var showCopyMeals = false
    @State private var showSavedMealsManage = false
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

    /// Logged cardio calories by day, built locally from the app's
    /// own ActivityLog records (see `groupCardioCaloriesByDay` for
    /// the cardio-kind rule). Steps are always passed as [:]: this
    /// build has no step source and must never fake step counts or
    /// call HealthKit. When an all-set nutrition override is active,
    /// PlatonTargets returns the override regardless of this dict.
    private var cardioCaloriesByDay: [Date: Double] {
        groupCardioCaloriesByDay(activities: activities.map {
            (date: $0.date, kind: $0.kind, calories: $0.calories)
        })
    }

    private var calorieTop: Double? {
        profile.flatMap {
            PlatonTargets.calorieCenter(profile: $0, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
        }
    }

    /// Top of the calorie target RANGE (centre +/- 50 kcal, the UI
    /// presentation rule documented in Logic). The hero bar, the over
    /// badge, and Remaining all measure against the range top, so
    /// 100% fill is the top of the range — not the centre.
    private var calorieRangeTop: Double? { calorieTop.map { $0 + 50 } }

    /// The range top the hero actually displays against: only a
    /// positive, finite top. A non-positive top (degenerate
    /// profile/override) shows no bar and no over badge instead of
    /// nonsense ("of -12g", "over" at zero intake); see
    /// `positiveTargetTop`.
    private var heroCalorieTop: Double? { positiveTargetTop(calorieRangeTop) }
    private var macroTop: (protein: Double, carbs: Double, fat: Double)? {
        profile.flatMap {
            PlatonTargets.macroTargets(profile: $0, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
        }
    }

    private var overBadge: Int? {
        guard let top = heroCalorieTop, calories > top else { return nil }
        // An overage under half a calorie rounds to 0: no "+0"
        // chip beside text saying "0.4 calories over".
        let over = Int((calories - top).rounded())
        return over >= 1 ? over : nil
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
                                    // Over-range chip uses the amber token
                                    // (Design.swift: amber is for over-range
                                    // only), never hard-coded .orange.
                                    PlatonChip(text: "+\(over)", color: PlatonColor.amber)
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
                            } else if let top = heroCalorieTop {
                                Text(remainingText(consumed: calories, top: top, unit: "calories"))
                                    .font(.system(size: PlatonType.title2, weight: .semibold))
                            } else if calorieRangeTop != nil {
                                // A target exists but is not positive:
                                // honest about it instead of showing
                                // remaining/over text against it.
                                Text("Calorie target unavailable — check your targets.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Set up your profile to see a calorie target.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                            if let top = heroCalorieTop {
                                // Only the calorie bar turns amber out of
                                // range (Design.swift); otherwise it keeps
                                // the calorie colour.
                                PlatonBar(
                                    value: calories,
                                    topOfRange: top,
                                    fillColor: overBadge != nil ? PlatonColor.amber : PlatonColor.calories
                                )
                                if showConsumed {
                                    // Remaining/over text under the hero
                                    // bar in Consumed mode; Remaining mode
                                    // already shows it as the headline.
                                    Text(remainingText(consumed: calories, top: top, unit: "calories"))
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Button("Full Breakdown") { showBreakdown = true }
                                .font(.system(size: PlatonType.sub))
                        }
                    }

                    // Macros side by side in 3 columns. A
                    // non-positive macro top is treated as no target
                    // (see positiveTargetTop), never "of -12g".
                    HStack(spacing: PlatonLayout.gap) {
                        MacroColumn(title: "Protein", value: protein, top: positiveTargetTop(macroTop?.protein), color: PlatonColor.protein)
                        MacroColumn(title: "Carbs", value: carbs, top: positiveTargetTop(macroTop?.carbs), color: PlatonColor.carbs)
                        MacroColumn(title: "Fat", value: fat, top: positiveTargetTop(macroTop?.fat), color: PlatonColor.fat)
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
                // Add Food is presented from inside FoodSearchView,
                // so dismissing it returns to search with the query
                // intact instead of dropping back here.
                FoodSearchView(meal: meal, date: selectedDate)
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
                // The copy icon opens a menu: Copy Meals (copy one
                // meal's foods into another meal on this day), Save
                // Meal (save one meal as a reusable meal), and Saved
                // meals (delete/rename saved meal templates).
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Button("Copy Meals") { showCopyMeals = true; showCopyPopover = false }
                        .platonSecondary()
                    Button("Save Meal") { showSaveMeal = true; showCopyPopover = false }
                        .platonSecondary()
                    Button("Saved meals") { showSavedMealsManage = true; showCopyPopover = false }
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
            .sheet(isPresented: $showSavedMealsManage) {
                SavedMealsManageSheet(
                    savedMeals: savedMeals,
                    onDelete: { deleteSavedMeal($0) },
                    onRename: { meal, name in renameSavedMeal(meal, to: name) }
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

    /// Day pager: chevron arrows + a "Today" button only. Swipe day
    /// navigation is optional in the standing design, not required,
    /// so none is added (a drag gesture here would fight the vertical
    /// scroll). Future days stay reachable: nothing is invented for
    /// them — past and future days are honestly empty when nothing
    /// was logged — and "today" wording is used only for today.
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
            // The + button is a SIBLING of the expand button, not
            // nested inside its label: a + tap must open search
            // without also toggling expansion. Visual order is
            // unchanged (label, chips, +, chevron); the chevron is
            // now a plain indicator, and the label/chips area
            // toggles expansion. Parity check needed against the
            // test build (Nutrition, meal header + tap).
            HStack {
                Button {
                    expandedMeal = isExpanded ? nil : meal
                } label: {
                    HStack {
                        Text(meal.label)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        Spacer()
                        // Empty meals show no zero chips.
                        if !mealEntries.isEmpty, showCalChip || showProteinChip || showCarbsChip || showFatChip {
                            MealChips(
                                entries: mealEntries,
                                showCalories: showCalChip,
                                showProtein: showProteinChip,
                                showCarbs: showCarbsChip,
                                showFat: showFatChip
                            )
                        }
                    }
                }
                .buttonStyle(.plain)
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
                            entryPendingDelete = entry
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .alert(
            "Delete this entry?",
            isPresented: Binding(
                get: { entryPendingDelete != nil },
                set: { if !$0 { entryPendingDelete = nil } }
            ),
            presenting: entryPendingDelete
        ) { entry in
            Button("Delete", role: .destructive) {
                modelContext.delete(entry)
                try? modelContext.save()
                entryPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { entryPendingDelete = nil }
        } message: { entry in
            Text("“\(entry.foodName)” will be removed from \(entry.meal.label). This can't be undone.")
        }
    }

    /// Meals a copied entry may go to: every meal except the one
    /// the entry already belongs to (copying into the same meal
    /// would just duplicate it in place).
    private var copyTargetMeals: [Meal] {
        Meal.allCases.filter { $0 != entryToCopy?.meal }
    }

    private func copyEntryToMeal(_ meal: Meal) {
        guard let entry = entryToCopy else { return }
        // The copy preserves the source entry's foodKey (nil stays
        // nil — never fabricated) and its micronutrients, so the
        // copy keeps the same favorite link and the same micros.
        let copy = FoodEntry(
            date: entry.date, meal: meal, foodName: entry.foodName, brand: entry.brand,
            calories: entry.calories, protein: entry.protein, carbs: entry.carbs,
            fat: entry.fat, fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
            servingAmount: entry.servingAmount, servingUnit: entry.servingUnit,
            servingWeightGrams: entry.servingWeightGrams, isCustom: entry.isCustom,
            foodKey: entry.foodKey
        )
        modelContext.insert(copy)
        try? modelContext.save()
        entryToCopy = nil
    }

    /// Copies every food in one meal into another meal on the
    /// same day (the Copy Meals action). Each copy preserves the
    /// source entry's foodKey and micronutrients, as in
    /// `copyEntryToMeal`.
    private func copyMeal(from source: Meal, to destination: Meal) {
        guard source != destination else { return }
        for entry in entries(for: source) {
            modelContext.insert(FoodEntry(
                date: entry.date, meal: destination, foodName: entry.foodName, brand: entry.brand,
                calories: entry.calories, protein: entry.protein, carbs: entry.carbs,
                fat: entry.fat, fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
                servingAmount: entry.servingAmount, servingUnit: entry.servingUnit,
                servingWeightGrams: entry.servingWeightGrams, isCustom: entry.isCustom,
                foodKey: entry.foodKey
            ))
        }
        try? modelContext.save()
    }

    /// Saves one meal's foods as a reusable saved meal, snapshotting
    /// the values as they are now, including brand, foodKey,
    /// micros and serving weight — `SavedMealItem` carries all of
    /// them, and relogging (FoodSearchView) restores all of them.
    private func saveMealAsSavedMeal(meal: Meal, name: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let items = entries(for: meal).map {
            SavedMealItem(
                name: $0.foodName, calories: $0.calories, protein: $0.protein,
                carbs: $0.carbs, fat: $0.fat,
                servingAmount: $0.servingAmount, servingUnit: $0.servingUnit,
                fiber: $0.fiber, sugar: $0.sugar, sodium: $0.sodium,
                brand: $0.brand, foodKey: $0.foodKey,
                servingWeightGrams: $0.servingWeightGrams
            )
        }
        modelContext.insert(SavedMeal(name: trimmedName, snapshotEntries: items))
        try? modelContext.save()
        saveMealName = ""
    }

    /// Deletes a saved meal template. Entries already logged from it
    /// are separate FoodEntry rows and are kept.
    private func deleteSavedMeal(_ meal: SavedMeal) {
        modelContext.delete(meal)
        try? modelContext.save()
    }

    /// Renames a saved meal. A trimmed-empty name is rejected by the
    /// rename sheet and never reaches this function.
    private func renameSavedMeal(_ meal: SavedMeal, to name: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        meal.name = trimmedName
        try? modelContext.save()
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
                    HStack {
                        Text("From")
                            .font(.system(size: PlatonType.body))
                        Spacer()
                        Picker("From", selection: $fromMeal) {
                            ForEach(Meal.allCases, id: \.self) { Text("\($0.label) (\(count(for: $0)))").tag($0) }
                        }
                        .labelsHidden()
                        .tint(PlatonColor.accent)
                    }
                    HStack {
                        Text("To")
                            .font(.system(size: PlatonType.body))
                        Spacer()
                        Picker("To", selection: $toMeal) {
                            ForEach(Meal.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .tint(PlatonColor.accent)
                    }
                    Button("Copy") { onCopy(); dismiss() }
                        .platonPrimary()
                        .disabled(fromMeal == toMeal || count(for: fromMeal) == 0)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Copy Meals")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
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
                    HStack {
                        Text("Meal")
                            .font(.system(size: PlatonType.body))
                        Spacer()
                        Picker("Meal", selection: $meal) {
                            ForEach(Meal.allCases, id: \.self) { Text("\($0.label) (\(count(for: $0)))").tag($0) }
                        }
                        .labelsHidden()
                        .tint(PlatonColor.accent)
                    }
                    TextField("Saved meal name", text: $name)
                        .textFieldStyle(.roundedBorder)
                    Button("Save meal") { onSave(); dismiss() }
                        .platonPrimary()
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || count(for: meal) == 0)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Save Meal")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}

/// Saved-meals management: delete (with confirmation) and rename
/// (trimmed, non-empty name required) saved meal templates. Deleting
/// a template never deletes entries already logged from it.
private struct SavedMealsManageSheet: View {
    var savedMeals: [SavedMeal]
    var onDelete: (SavedMeal) -> Void
    var onRename: (SavedMeal, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mealPendingDelete: SavedMeal?
    @State private var mealToRename: SavedMeal?
    @State private var renameText = ""

    var body: some View {
        PlatonSheet {
            NavigationStack {
                Group {
                    if savedMeals.isEmpty {
                        PlatonEmptyState(message: "No saved meals yet.", systemImage: "tray")
                    } else {
                        List(savedMeals) { meal in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(meal.name).font(.system(size: PlatonType.body, weight: .medium))
                                    Text("\(meal.snapshotEntries.count) items")
                                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Rename") {
                                    renameText = meal.name
                                    mealToRename = meal
                                }
                                .font(.system(size: PlatonType.sub))
                                Button("Delete", role: .destructive) { mealPendingDelete = meal }
                                    .font(.system(size: PlatonType.sub))
                            }
                        }
                        .listStyle(.plain)
                    }
                }
                .navigationTitle("Saved meals")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .alert(
                    "Delete this saved meal?",
                    isPresented: Binding(
                        get: { mealPendingDelete != nil },
                        set: { if !$0 { mealPendingDelete = nil } }
                    ),
                    presenting: mealPendingDelete
                ) { meal in
                    Button("Delete", role: .destructive) {
                        onDelete(meal)
                        mealPendingDelete = nil
                    }
                    Button("Cancel", role: .cancel) { mealPendingDelete = nil }
                } message: { meal in
                    Text("“\(meal.name)” will be removed. Foods already logged from it are kept.")
                }
                .sheet(isPresented: Binding(
                    get: { mealToRename != nil },
                    set: { if !$0 { mealToRename = nil } }
                )) {
                    if let meal = mealToRename {
                        PlatonSheet {
                            NavigationStack {
                                VStack(spacing: PlatonLayout.gap) {
                                    TextField("Saved meal name", text: $renameText)
                                        .textFieldStyle(.roundedBorder)
                                    if renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Text("Enter a name.")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(PlatonColor.danger)
                                    }
                                    Button("Rename") {
                                        onRename(meal, renameText)
                                        mealToRename = nil
                                    }
                                    .platonPrimary()
                                    .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    Spacer()
                                }
                                .padding(PlatonLayout.margin)
                                .navigationTitle("Rename saved meal")
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                                .toolbarBackground(.visible, for: .navigationBar)
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("Cancel") { mealToRename = nil }
                                    }
                                }
                            }
                        }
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
                    // Remaining/over text for the macro bar, using the
                    // same generic helper as the calorie hero.
                    Text(remainingText(consumed: value, top: top, unit: "g"))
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
                        PlatonCard {
                            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                                Text("Meal header chips")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Toggle("Calories", isOn: $showCalories)
                                Toggle("Protein", isOn: $showProtein)
                                Toggle("Carbs", isOn: $showCarbs)
                                Toggle("Fat", isOn: $showFat)
                            }
                        }
                        Text("These control the chips on each meal header only. The calorie hero and macro columns always show.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Display Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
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
/// Calories and macros are sums of stored entries, and stored
/// entries hold 0 for unlisted values (non-optional model fields;
/// the OFF zero-fill for calories/protein is the same class of
/// gap), so those two sections carry an honest partial-data
/// caption: the totals may understate the day. The schema
/// decision that would fix this per-entry (optional macros) is
/// flagged for the user and is not made here.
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
                                if !entries.isEmpty {
                                    Text("Totals may be partial: foods that do not list a nutrient count as 0 here.")
                                        .font(.system(size: PlatonType.caption))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Macronutrients").font(.system(size: PlatonType.title3, weight: .semibold))
                                breakdownRow("Protein", entries.reduce(0) { $0 + $1.protein }, "g")
                                breakdownRow("Carbs", entries.reduce(0) { $0 + $1.carbs }, "g")
                                breakdownRow("Fat", entries.reduce(0) { $0 + $1.fat }, "g")
                                if !entries.isEmpty {
                                    Text("Totals may be partial: foods that do not list a nutrient count as 0 here.")
                                        .font(.system(size: PlatonType.caption))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Other Nutrients").font(.system(size: PlatonType.title3, weight: .semibold))
                                // Partial sums are labelled partial: the sum
                                // covers only the entries that list the
                                // nutrient. When no entry lists it, the row
                                // reads "not listed" — never zero.
                                optionalRow("Fiber", entries.compactMap(\.fiber).reduce(0, +), listedCount: entries.filter { $0.fiber != nil }.count, totalCount: entries.count, unit: "g")
                                optionalRow("Sugar", entries.compactMap(\.sugar).reduce(0, +), listedCount: entries.filter { $0.sugar != nil }.count, totalCount: entries.count, unit: "g")
                                optionalRow("Sodium", entries.compactMap(\.sodium).reduce(0, +), listedCount: entries.filter { $0.sodium != nil }.count, totalCount: entries.count, unit: "mg")
                            }
                        }
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Vitamins").font(.system(size: PlatonType.title3, weight: .semibold))
                                // Honest empty state: FoodEntry/FoodItem
                                // carry no vitamin fields at all (only
                                // fiber/sugar/sodium optionals), so there
                                // is no vitamin data to show for any day.
                                Text("Vitamin data is not tracked for logged foods.")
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
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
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

    private func optionalRow(_ label: String, _ value: Double, listedCount: Int, totalCount: Int, unit: String) -> some View {
        HStack {
            Text(label).font(.system(size: PlatonType.body))
            Spacer()
            if listedCount == 0 {
                Text("not listed").font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(value.cleanNumber) \(unit)").font(.system(size: PlatonType.body))
                    if let caption = nutrientCoverageCaption(listedCount: listedCount, totalCount: totalCount, label: label) {
                        Text(caption)
                            .font(.system(size: PlatonType.caption))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// Meal is a local data-layer enum; Identifiable lets sheets present by meal.
extension Meal: Identifiable {
    var id: String { rawValue }
}

// MARK: - Pure helpers (unit-tested in NutritionHydrationTests.swift)

/// Groups logged activity calories by start-of-day, cardio kinds
/// only: bike, treadmill, soccer, and other cardio. Full-workout and
/// accessory ActivityLogs are excluded even when they carry a
/// calorie value, because Add Activity shares one calories field
/// across kinds and the delegated blended-TDEE rule counts measured
/// *cardio* activity. Assistant-chosen definition: no other file
/// names the cardio subset. Records with nil calories contribute
/// nothing. Steps are never produced here (always [:] at call
/// sites): no step source exists in this build.
func groupCardioCaloriesByDay(activities: [(date: Date, kind: ActivityKind, calories: Double?)]) -> [Date: Double] {
    let cardioKinds: Set<ActivityKind> = [.bike, .treadmill, .soccer, .otherCardio]
    var byDay: [Date: Double] = [:]
    for activity in activities where cardioKinds.contains(activity.kind) {
        if let calories = activity.calories {
            byDay[activity.date.dayStart, default: 0] += calories
        }
    }
    return byDay
}

/// Caption labelling a partial nutrient sum, or nil when the sum is
/// complete (every food lists the nutrient) or absent (no food lists
/// it — the row itself reads "not listed").
func nutrientCoverageCaption(listedCount: Int, totalCount: Int, label: String) -> String? {
    guard listedCount > 0, listedCount < totalCount else { return nil }
    return "Partial total — \(listedCount) of \(totalCount) foods list \(label.lowercased())"
}

/// A target top safe to display a bar against: the top itself when
/// positive and finite, nil otherwise. A non-positive top (custom
/// override at/below 0, or a computed range that went negative)
/// must show the "no target" state, never a 0-fill bar with
/// "of -12g" and an "over" message at zero intake. No target is
/// invented: nil means "no usable target", exactly as when no
/// profile exists.
func positiveTargetTop(_ top: Double?) -> Double? {
    guard let top, top > 0, top.isFinite else { return nil }
    return top
}
