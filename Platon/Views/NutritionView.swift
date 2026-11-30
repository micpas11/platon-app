import SwiftUI
import SwiftData

/// Destinations inside the Nutrition tab's single NavigationStack.
/// AddFoodView (Worker E) is a pushed page and is pushed here.
/// FoodSearchView (Worker E) is a FLOW ROOT: it owns its own
/// NavigationStack(path:) with internal push destinations, so it
/// is presented as this flow's ONE sheet (see `searchMeal` below),
/// never pushed into this stack. Every other detail is a pushed
/// page defined in this file.
private enum NutritionPage: Hashable {
    case editEntry(PersistentIdentifier)
    case displaySettings
    case breakdown
    case copyMeals
    case saveMeal
    case savedMeals
    case renameMeal(PersistentIdentifier)
}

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
    @State private var path: [NutritionPage] = []
    /// Per-macro meal-header chip visibility (Display Settings sheet).
    /// Persisted with @AppStorage so a change survives relaunch;
    /// defaults all ON; the hero macros always show.
    @AppStorage("nutrition.display.showCalChip") private var showCalChip = true
    @AppStorage("nutrition.display.showProteinChip") private var showProteinChip = true
    @AppStorage("nutrition.display.showCarbsChip") private var showCarbsChip = true
    @AppStorage("nutrition.display.showFatChip") private var showFatChip = true
    @State private var showCopyPopover = false
    /// The meal food search was opened for, or nil. Food search is
    /// the flow's one sheet: Worker E's FoodSearchView owns its
    /// own NavigationStack, and pushing it here would nest stacks.
    @State private var searchMeal: Meal?
    @State private var entryToCopy: FoodEntry?
    /// Entry awaiting swipe-Delete confirmation (one tap on
    /// Delete must not destroy it outright; see the single
    /// alert hoisted to the NavigationStack level in `body`).
    @State private var entryPendingDelete: FoodEntry?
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
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Nutrition")
                        .font(.system(size: PlatonType.title, weight: .bold))
                    dayPager
                    topControlsRow
                    calorieHeroCard
                    mealsCard
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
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
            .navigationDestination(for: NutritionPage.self) { page in
                switch page {
                case .editEntry(let id):
                    if let entry = allEntries.first(where: { $0.persistentModelID == id }) {
                        // Owned by Worker E (AddFoodView), a pushed
                        // page: no own stack. Rebuild the FoodItem
                        // from the stored entry for editing.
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
                    } else {
                        PlatonEmptyState(message: "This food entry no longer exists.", systemImage: "fork.knife")
                            .platonPageTitle("Edit food")
                    }
                case .displaySettings:
                    DisplaySettingsPage(
                        showCalories: $showCalChip,
                        showProtein: $showProteinChip,
                        showCarbs: $showCarbsChip,
                        showFat: $showFatChip
                    )
                    .platonPageTitle("Display Settings")
                case .breakdown:
                    FullBreakdownPage(entries: dayEntries)
                        .platonPageTitle("Full Breakdown")
                case .copyMeals:
                    CopyMealsPage(
                        fromMeal: $copyFromMeal,
                        toMeal: $copyToMeal,
                        mealCounts: Meal.allCases.map { ($0, entries(for: $0).count) },
                        onCopy: { copyMeal(from: copyFromMeal, to: copyToMeal) }
                    )
                    .platonPageTitle("Copy Meals")
                case .saveMeal:
                    SaveMealPage(
                        meal: $saveMealMeal,
                        name: $saveMealName,
                        mealCounts: Meal.allCases.map { ($0, entries(for: $0).count) },
                        existingNames: savedMeals.map(\.name),
                        onSave: { saveMealAsSavedMeal(meal: saveMealMeal, name: saveMealName) }
                    )
                    .platonPageTitle("Save Meal")
                case .savedMeals:
                    SavedMealsManagePage(
                        savedMeals: savedMeals,
                        onDelete: { deleteSavedMeal($0) },
                        onRenameRequest: { path.append(.renameMeal($0.persistentModelID)) }
                    )
                    .platonPageTitle("Saved meals")
                case .renameMeal(let id):
                    if let meal = savedMeals.first(where: { $0.persistentModelID == id }) {
                        RenameSavedMealPage(
                            meal: meal,
                            otherNames: savedMeals.filter { $0.persistentModelID != meal.persistentModelID }.map(\.name),
                            onRename: { name in
                                renameSavedMeal(meal, to: name)
                                if !path.isEmpty { path.removeLast() }
                            }
                        )
                        .platonPageTitle("Rename saved meal")
                    } else {
                        PlatonEmptyState(message: "This saved meal no longer exists.", systemImage: "tray")
                            .platonPageTitle("Rename saved meal")
                    }
                }
            }
            .popover(isPresented: $showCopyPopover) {
                // RETAINED (Patch 24): the copy icon opens a small
                // action menu; each action now pushes its page in
                // this stack instead of opening a sheet. The menu
                // itself stays a popover (not a page, not a sheet).
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Button("Copy Meals") { path.append(.copyMeals); showCopyPopover = false }
                        .platonSecondary()
                    Button("Save Meal") { path.append(.saveMeal); showCopyPopover = false }
                        .platonSecondary()
                    Button("Saved meals") { path.append(.savedMeals); showCopyPopover = false }
                        .platonSecondary()
                }
                .padding(PlatonLayout.margin)
                // Adaptive width (UN-2l): a max-width, not a fixed
                // 280pt — on iPhone a popover presents as a sheet.
                .frame(maxWidth: 280)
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
            // UM-6: ONE delete-confirmation alert at the
            // NavigationStack level (as the Copy-to-meal alert
            // above), not one per meal card: all four cards
            // shared one binding, so which alert SwiftUI
            // presented was undefined.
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
    }

    // MARK: - Body sections (SH-5, Patch 31)
    //
    // Extracted from `body` exactly as the Patch 27 DEXA
    // extraction was done: wording, gating, and state reads are
    // identical; only the expression is split so the compiler
    // type-checks each section separately.

    /// Calorie hero card (Patch 41, reference layout): huge number
    /// + small "kcal" unit, the calorie bar, and the three macro
    /// columns inside this card. Values, the bar rule, and the
    /// remaining/over math are unchanged from the pre-Patch-41
    /// hero; only placement moved — the segmented control and
    /// Full Breakdown now sit in `topControlsRow` above the card,
    /// and the macro columns moved in from the separate row.
    private var calorieHeroCard: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    if showConsumed {
                        Text(calories.cleanNumber)
                            .font(.system(size: PlatonType.hero, weight: .bold))
                        Text("kcal")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    } else if let top = heroCalorieTop {
                        // Remaining headline at hero (34pt) scale,
                        // matching Consumed mode (UM-8). Wording and
                        // math are the existing remainingText value.
                        Text(remainingText(consumed: calories, top: top, unit: "calories"))
                            .font(.system(size: PlatonType.hero, weight: .bold))
                    } else if calorieRangeTop != nil {
                        // A target exists but is not positive:
                        // honest about it instead of showing
                        // remaining/over text against it.
                        Text("Calorie target unavailable — check your targets.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    } else if profile == nil {
                        // No profile, Remaining mode: the reference
                        // no-target explainer, in the headline slot
                        // the old "set up your profile" line occupied.
                        // In Consumed mode the same explainer sits
                        // below the macro columns instead (see below),
                        // so it is never shown twice.
                        Text("Set up your profile (Settings → Profile) to get calorie and macro targets for the day.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Set up your profile to see a calorie target.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let over = overBadge {
                        // Over-range chip uses the amber token
                        // (Design.swift: amber is for over-range
                        // only), never hard-coded .orange.
                        PlatonChip(text: "+\(over)", color: PlatonColor.amber)
                    }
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
                HStack(spacing: PlatonLayout.gap) {
                    MacroColumn(title: "Protein", value: protein, top: positiveTargetTop(macroTop?.protein), color: PlatonColor.protein, showsNoTargetCaption: profile != nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MacroColumn(title: "Carbs", value: carbs, top: positiveTargetTop(macroTop?.carbs), color: PlatonColor.carbs, showsNoTargetCaption: profile != nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MacroColumn(title: "Fat", value: fat, top: positiveTargetTop(macroTop?.fat), color: PlatonColor.fat, showsNoTargetCaption: profile != nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if profile == nil, showConsumed {
                    // Reference no-target explainer (Consumed mode;
                    // in Remaining mode it is the headline above).
                    // Shown only when no profile exists.
                    Text("Set up your profile (Settings → Profile) to get calorie and macro targets for the day.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Row above the hero card (Patch 41, reference layout): the
    /// Consumed/Remaining segmented control on the left and the
    /// white pill Full Breakdown button on the right. Both keep
    /// their existing behavior: the picker is the same
    /// @AppStorage-backed control that used to sit inside the hero
    /// card, and the button pushes the same Full Breakdown page.
    private var topControlsRow: some View {
        HStack(spacing: PlatonLayout.gap) {
            Picker("View", selection: $showConsumed) {
                Text("Consumed").tag(true)
                Text("Remaining").tag(false)
            }
            .pickerStyle(.segmented)
            Button { path.append(.breakdown) } label: {
                HStack(spacing: 4) {
                    Text("Full Breakdown")
                    Image(systemName: "chevron.down")
                }
                .font(.system(size: PlatonType.sub, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.9)
            }
            .buttonStyle(WhitePillButtonStyle())
        }
    }

    /// Meals card header: chips toggle + copy / save actions.
    private var mealsCard: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Meals")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    Spacer()
                    Button { path.append(.displaySettings) } label: {
                        Image(systemName: "gearshape")
                    }
                    .buttonStyle(WhiteCircleButtonStyle())
                    .accessibilityLabel("Display settings")
                    Button { showCopyPopover = true } label: {
                        Image(systemName: "square.on.square")
                    }
                    .buttonStyle(WhiteCircleButtonStyle())
                    .accessibilityLabel("Copy meals or save meal")
                }
                if dayEntries.isEmpty {
                    PlatonEmptyState(message: "No logged foods yet.", systemImage: "fork.knife")
                }
                ForEach(Meal.allCases.indices, id: \.self) { index in
                    if index > 0 {
                        Divider()
                    }
                    mealCard(Meal.allCases[index])
                }
            }
        }
    }

    /// Day pager (Patch 41, reference form): white circular arrow
    /// buttons with "Today" (or the weekday name off today) bold
    /// above the short date in grey. Arrows are the day-change
    /// mechanism, as before; the old separate "Today" button is
    /// gone with the old pager chrome.
    private var dayPager: some View {
        HStack {
            Button { moveDay(by: -1) } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(WhiteCircleButtonStyle())
            .accessibilityLabel("Previous day")
            Spacer()
            VStack(spacing: 2) {
                Text(dayPagerTitle)
                    .font(.system(size: PlatonType.body, weight: .bold))
                Text(selectedDate, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { moveDay(by: 1) } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(WhiteCircleButtonStyle())
            .accessibilityLabel("Next day")
        }
    }

    /// Pager centre line: "Today" on today, otherwise the weekday
    /// name — the short date below always names the day, so the
    /// centre never claims a non-today is today.
    private var dayPagerTitle: String {
        selectedDate.isSameDay(as: Date())
            ? "Today"
            : selectedDate.formatted(.dateTime.weekday(.wide))
    }

    /// Day pager: chevron arrows only (Patch 41 reference form;
    /// the old separate "Today" button is gone). Swipe day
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
            // without also toggling expansion. Reference order is
            // label/chips, chevron indicator, then the + button;
            // the chevron is a plain indicator, and the
            // label/chips area toggles expansion. Parity check
            // needed against the test build (Nutrition, meal
            // header + tap).
            HStack(spacing: 8) {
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
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                Button {
                    searchMeal = meal
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(WhiteCircleButtonStyle())
                .accessibilityLabel("Add food to \(meal.label)")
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
                            path.append(.editEntry(entry.persistentModelID))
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
        // Duplicate names are rejected (SN-3c): the page shows
        // the alert; this guard keeps a duplicate from ever
        // being inserted if the check is bypassed.
        guard !isDuplicateSavedMealName(trimmedName, existingNames: savedMeals.map(\.name)) else { return }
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
    /// rename sheet and never reaches this function, as is a name
    /// already used by another saved meal (SN-3c).
    private func renameSavedMeal(_ meal: SavedMeal, to name: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let otherNames = savedMeals.filter { $0.persistentModelID != meal.persistentModelID }.map(\.name)
        guard !isDuplicateSavedMealName(trimmedName, existingNames: otherNames) else { return }
        meal.name = trimmedName
        try? modelContext.save()
    }
}

/// Copy Meals page (pushed): pick the source and destination meals on the
/// current day. Copy is disabled when the source meal is empty or
/// the source and destination are the same meal.
private struct CopyMealsPage: View {
    @Binding var fromMeal: Meal
    @Binding var toMeal: Meal
    var mealCounts: [(Meal, Int)]
    var onCopy: () -> Void
    @Environment(\.dismiss) private var dismiss

    private func count(for meal: Meal) -> Int {
        mealCounts.first { $0.0 == meal }?.1 ?? 0
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UH-9)
        // (ScrollView + margin + 96pt clearance over the glass field).
        // No Cancel toolbar item (UM-22): this page is pushed,
        // so the system back chevron is the exit; the Copy
        // button below is the action. Back discards without
        // copying (no draft is kept).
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
            }
        .platonPushedPage()
    }
}

/// Save Meal page (pushed): pick one meal and name it; only that meal's
/// foods are saved. A name already used by another saved meal is
/// rejected with an alert (SN-3c): same-named templates are
/// indistinguishable in the relog list.
private struct SaveMealPage: View {
    @Binding var meal: Meal
    @Binding var name: String
    var mealCounts: [(Meal, Int)]
    /// Names of the saved meals already stored, for the
    /// duplicate-name check.
    var existingNames: [String]
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showDuplicateNameAlert = false

    private func count(for meal: Meal) -> Int {
        mealCounts.first { $0.0 == meal }?.1 ?? 0
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UH-9)
        // (ScrollView + margin + 96pt clearance over the glass field).
        // No Cancel toolbar item (UM-22): pushed pages use the
        // back chevron; the Save button below is the action.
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
                    .platonField()
                Button("Save meal") {
                    if isDuplicateSavedMealName(name, existingNames: existingNames) {
                        showDuplicateNameAlert = true
                    } else {
                        onSave()
                        dismiss()
                    }
                }
                .platonPrimary()
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || count(for: meal) == 0)
            }
        .platonPushedPage()
        .alert("A saved meal with that name already exists", isPresented: $showDuplicateNameAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Choose a different name so saved meals stay distinguishable in the relog list.")
        }
    }
}

/// Saved-meals management (pushed page): delete (with confirmation) and rename
/// (trimmed, non-empty name required) saved meal templates. Deleting
/// a template never deletes entries already logged from it.
private struct SavedMealsManagePage: View {
    var savedMeals: [SavedMeal]
    var onDelete: (SavedMeal) -> Void
    var onRenameRequest: (SavedMeal) -> Void
    @State private var mealPendingDelete: SavedMeal?

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UH-9)
        // (ScrollView + margin + 96pt clearance over the glass field),
        // whether the list is empty or not.
            VStack(spacing: PlatonLayout.gap) {
                if savedMeals.isEmpty {
                    PlatonEmptyState(message: "No saved meals yet.", systemImage: "tray")
                } else {
                    // PATCH28: card rows (the one card-row style
                    // used across Nutrition/food search) instead
                    // of a plain List. Rename/Delete behaviour
                    // and the delete confirmation are unchanged.
                    ForEach(savedMeals) { meal in
                        PlatonCard {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(meal.name).font(.system(size: PlatonType.body, weight: .medium))
                                    Text("\(meal.snapshotEntries.count) items")
                                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Rename") { onRenameRequest(meal) }
                                    .font(.system(size: PlatonType.sub))
                                Button("Delete", role: .destructive) { mealPendingDelete = meal }
                                    .font(.system(size: PlatonType.sub))
                            }
                        }
                    }
                }
            }
        .platonPushedPage()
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
    }
}

/// Rename form for a saved meal, pushed from
/// SavedMealsManagePage in the same stack (was a sheet stacked
/// over the manage sheet). Back discards; Rename calls onRename
/// and the caller saves and pops. A name already used by another
/// saved meal is rejected with an alert (SN-3c).
private struct RenameSavedMealPage: View {
    var meal: SavedMeal
    /// Names of the OTHER saved meals, for the duplicate check.
    var otherNames: [String]
    var onRename: (String) -> Void

    @State private var renameText: String
    @State private var showDuplicateNameAlert = false

    init(meal: SavedMeal, otherNames: [String], onRename: @escaping (String) -> Void) {
        self.meal = meal
        self.otherNames = otherNames
        self.onRename = onRename
        _renameText = State(initialValue: meal.name)
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UH-9)
        // (ScrollView + margin + 96pt clearance over the glass field).
            VStack(spacing: PlatonLayout.gap) {
                TextField("Saved meal name", text: $renameText)
                    .platonField()
                if renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Enter a name.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.danger)
                }
                Button("Rename") {
                    if isDuplicateSavedMealName(renameText, existingNames: otherNames) {
                        showDuplicateNameAlert = true
                    } else {
                        onRename(renameText)
                    }
                }
                .platonPrimary()
                .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        .platonPushedPage()
        .alert("A saved meal with that name already exists", isPresented: $showDuplicateNameAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Choose a different name so saved meals stay distinguishable in the relog list.")
        }
    }
}

/// White circular icon button (Patch 41, file-local only — not a
/// shared component): the reference Meals header and meal-row "+"
/// buttons and the day-pager arrows. Solid white disc with a dark
/// icon; no shared white-circle token exists in Design.swift, and
/// Design.swift is outside this worker's scope.
private struct WhiteCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .semibold))
            .frame(width: 36, height: 36)
            .background(Color.white)
            .foregroundStyle(.black)
            .clipShape(Circle())
            .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 2)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// White pill button (Patch 41, file-local only — not a shared
/// component): the reference "Full Breakdown" button above the
/// hero card. Same white-disc treatment as
/// `WhiteCircleButtonStyle`, in capsule form.
private struct WhitePillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white)
            .foregroundStyle(.black)
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.12), radius: 6, x: 0, y: 2)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// One macro column inside the hero card (Patch 41): colored dot +
/// name, value, mini bar, and the existing "of" / remaining-over
/// lines. Previously three separate cards in their own row; the
/// card wrapper is gone and the columns live in the hero card.
/// A non-positive macro top is treated as no target (see
/// positiveTargetTop), never "of -12g". Equal widths are set at
/// the call site (UM-10): each column takes a third of the row so
/// bars + remaining text are never squeezed unevenly; the
/// remaining line wraps deliberately, never truncates.
private struct MacroColumn: View {
    var title: String
    var value: Double
    var top: Double?
    var color: Color
    /// Show the "No target yet" caption when there is no usable
    /// target. False when no profile exists at all: the hero's
    /// reference explainer already covers that state, so the
    /// caption would duplicate it.
    var showsNoTargetCaption: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(title).font(.system(size: PlatonType.sub, weight: .semibold))
            }
            Text("\(value.cleanNumber)g")
                .font(.system(size: PlatonType.title2, weight: .semibold))
            if let top {
                PlatonBar(value: value, topOfRange: top, fillColor: color, height: 8)
                Text("of \(top.cleanNumber)g")
                    .font(.system(size: PlatonType.caption))
                    .foregroundStyle(.secondary)
                // Remaining/over text for the macro bar, using the
                // same generic helper as the calorie hero.
                // Deliberate wrap (UM-10): the remaining line may
                // wrap to two lines in a narrow column; it must
                // never truncate.
                Text(remainingText(consumed: value, top: top, unit: "g"))
                    .font(.system(size: PlatonType.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if showsNoTargetCaption {
                Text("No target yet")
                    .font(.system(size: PlatonType.caption))
                    .foregroundStyle(.secondary)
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
        // UH-2 (verified against the Patch 31 SwipeableRow
        // rewrite in Design.swift): the shared row keeps the
        // content unmoved and slides the actions OVER its
        // trailing area. This content ends in a Spacer, so no
        // readable text is ever covered; the call signature
        // is unchanged, so no consumer change was needed.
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
                // Swipe ink is token-only (UN-2a/UM-32,
                // assistant-chosen): the action fills are the
                // accent/danger tokens and both labels use the
                // theme-aware button ink, which reads white on
                // the Light fills and dark navy on the Dark
                // fills. The previous hard-coded dark-brown Copy
                // ink and `Color.red` Delete fill are gone.
                Button("Copy", action: onCopy)
                    .frame(width: 76)
                    .frame(maxHeight: .infinity)
                    .background(PlatonColor.accent)
                    .foregroundStyle(PlatonColor.buttonInk)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                Button("Delete", action: onDelete)
                    .frame(width: 76)
                    .frame(maxHeight: .infinity)
                    .background(PlatonColor.danger)
                    .foregroundStyle(PlatonColor.buttonInk)
                    .font(.system(size: PlatonType.body, weight: .semibold))
            }
        }
    }
}

private struct DisplaySettingsPage: View {
    @Binding var showCalories: Bool
    @Binding var showProtein: Bool
    @Binding var showCarbs: Bool
    @Binding var showFat: Bool

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UH-9)
        // (ScrollView + margin + 96pt clearance over the glass field).
        // No Done toolbar item (UM-22): this page is pushed and
        // its toggles save on change, so the back chevron is
        // the only exit needed.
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
        .platonPushedPage()
    }
}

/// Full Breakdown (pushed page): Calories Eaten, Macronutrients, Other Nutrients,
/// Vitamins. Nutrients with no data read "not listed" — never zero.
/// Calories and macros are sums of stored entries, and stored
/// entries hold 0 for unlisted values (non-optional model fields;
/// the OFF zero-fill for calories/protein is the same class of
/// gap), so those two sections carry an honest partial-data
/// caption: the totals may understate the day. The schema
/// decision that would fix this per-entry (optional macros) is
/// flagged for the user and is not made here.
private struct FullBreakdownPage: View {
    var entries: [FoodEntry]

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UH-9)
        // (ScrollView + margin + 96pt clearance over the glass field).
        // No Done toolbar item (UM-22): read-only pushed page;
        // the back chevron is the exit. On a fully empty day
        // (UN-2j, assistant-chosen) the totals cards are
        // suppressed and only the honest empty state (plus the
        // day-independent Vitamins note) shows, instead of
        // zero totals above an empty state.
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                if entries.isEmpty {
                    PlatonEmptyState(message: "No logged foods yet.", systemImage: "fork.knife")
                    vitaminsCard
                } else {
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Calories Eaten").font(.system(size: PlatonType.title3, weight: .semibold))
                            Text("\(entries.reduce(0) { $0 + $1.calories }.cleanNumber) cal")
                                .font(.system(size: PlatonType.title2, weight: .bold))
                            Text("Totals may be partial: foods that do not list a nutrient count as 0 here.")
                                .font(.system(size: PlatonType.caption))
                                .foregroundStyle(.secondary)
                        }
                    }
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Macronutrients").font(.system(size: PlatonType.title3, weight: .semibold))
                            breakdownRow("Protein", entries.reduce(0) { $0 + $1.protein }, "g")
                            breakdownRow("Carbs", entries.reduce(0) { $0 + $1.carbs }, "g")
                            breakdownRow("Fat", entries.reduce(0) { $0 + $1.fat }, "g")
                            Text("Totals may be partial: foods that do not list a nutrient count as 0 here.")
                                .font(.system(size: PlatonType.caption))
                                .foregroundStyle(.secondary)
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
                    vitaminsCard
                }
            }
        .platonPushedPage()
    }

    /// Vitamins note: no vitamin data exists for any day (see the
    /// card copy), so it renders in both branches above.
    private var vitaminsCard: some View {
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

/// Whether `name` duplicates an existing saved-meal name,
/// comparing trimmed and case-insensitively (SN-3c). A blank
/// name is never a duplicate (it fails the non-empty check
/// separately). Callers pass the names to compare against —
/// all stored names when saving, the other meals' names when
/// renaming — so the meal being renamed never collides with
/// itself.
func isDuplicateSavedMealName(_ name: String, existingNames: [String]) -> Bool {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return false }
    return existingNames.contains {
        $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmed
    }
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
