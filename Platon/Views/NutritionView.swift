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
                    FullBreakdownPage(entries: dayEntries, date: selectedDate, calorieTop: heroCalorieTop, macroTop: macroTop)
                        .platonPageTitle("Full Breakdown")
                case .copyMeals:
                    CopyMealsPage(
                        destinationDate: selectedDate,
                        allEntries: allEntries,
                        onCopy: { source, meals in copyMealsFromDate(source: source, meals: meals, to: selectedDate) }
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
                // D16: `.nut-pop` geometry, built locally — the
                // shared PlatonPopDialog is a centered scrim
                // dialog with a title/X, not an anchored menu, so
                // its API does not fit this popover. Two rows
                // only (Copy Meals, Save Meal): Display settings
                // is the separate gear button in the meals
                // header, and Saved meals stays reachable from
                // the Meals tab in food search.
                VStack(spacing: 0) {
                    nutPopRow(title: "Copy Meals", systemImage: "calendar") {
                        path.append(.copyMeals); showCopyPopover = false
                    }
                    Rectangle().fill(PlatonColor.line).frame(height: 1).padding(.horizontal, 12)
                    nutPopRow(title: "Save Meal", systemImage: "square.and.arrow.down") {
                        path.append(.saveMeal); showCopyPopover = false
                    }
                }
                .padding(6)
                .frame(width: 248)
                .background(PlatonColor.sheetBg)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(PlatonColor.glassLine, lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 44, x: 0, y: 18)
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
                            .tracking(-0.68)
                            .monospacedDigit()
                        Text("kcal")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    } else if let top = heroCalorieTop {
                        // Remaining headline at hero (34pt) scale,
                        // matching Consumed mode (UM-8). Wording and
                        // math are the existing remainingText value.
                        Text(remainingText(consumed: calories, top: top, unit: "calories"))
                            .font(.system(size: PlatonType.hero, weight: .bold))
                            .tracking(-0.68)
                            .monospacedDigit()
                    } else if calorieRangeTop != nil {
                        // A target exists but is not positive:
                        // honest about it instead of showing
                        // remaining/over text against it.
                        Text("Calorie target unavailable — check your targets.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.muted)
                    } else if profile == nil {
                        // No profile, Remaining mode: the reference
                        // no-target explainer, in the headline slot
                        // the old "set up your profile" line occupied.
                        // In Consumed mode the same explainer sits
                        // below the macro columns instead (see below),
                        // so it is never shown twice.
                        Text("Set up your profile (Settings → Profile) to get calorie and macro targets for the day.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.muted)
                    } else {
                        Text("Set up your profile to see a calorie target.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.muted)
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
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                // 12pt below the calorie bar (D1/D2): the hero
                // stack's 8pt gap plus 4pt here, only when the bar
                // is present.
                HStack(spacing: PlatonLayout.gap) {
                    MacroColumn(title: "Protein", value: protein, top: positiveTargetTop(macroTop?.protein), color: PlatonColor.protein, showsNoTargetCaption: profile != nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MacroColumn(title: "Carbs", value: carbs, top: positiveTargetTop(macroTop?.carbs), color: PlatonColor.carbs, showsNoTargetCaption: profile != nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MacroColumn(title: "Fat", value: fat, top: positiveTargetTop(macroTop?.fat), color: PlatonColor.fat, showsNoTargetCaption: profile != nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, heroCalorieTop == nil ? 0 : 4)
                if profile == nil, showConsumed {
                    // Reference no-target explainer (Consumed mode;
                    // in Remaining mode it is the headline above).
                    // Shown only when no profile exists.
                    Text("Set up your profile (Settings → Profile) to get calorie and macro targets for the day.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.muted)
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
            // D17: `.seg` pill control (shared PlatonSegmentControl),
            // same @AppStorage-backed `showConsumed` binding.
            PlatonSegmentControl(options: [true, false], selection: $showConsumed) { $0 ? "Consumed" : "Remaining" }
            Spacer()
            Button { path.append(.breakdown) } label: {
                HStack(spacing: 4) {
                    Text("Full Breakdown")
                    Image(systemName: "chevron.down")
                }
                .font(.system(size: PlatonType.sub, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 40)
                .background(PlatonColor.surfaceSecondary)
                .foregroundStyle(PlatonColor.accent)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    /// Meals card header: chips toggle + copy / save actions.
    private var mealsCard: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Meals")
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(-0.24)
                    Spacer()
                    Button { path.append(.displaySettings) } label: {
                        Image(systemName: "gearshape")
                    }
                    .buttonStyle(NutHeadButtonStyle())
                    .accessibilityLabel("Display settings")
                    Button { showCopyPopover = true } label: {
                        Image(systemName: "square.on.square")
                    }
                    .buttonStyle(NutHeadButtonStyle())
                    .accessibilityLabel("Copy meals or save meal")
                }
                if dayEntries.isEmpty {
                    NutritionEmptyText(message: "No logged foods yet.")
                }
                ForEach(Meal.allCases.indices, id: \.self) { index in
                    if index > 0 {
                        Rectangle().fill(PlatonColor.line).frame(height: 1)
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
            // D7: `.navbtn` — 44pt surface circle, text chevron.
            Button { moveDay(by: -1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
            }
            .frame(width: 44, height: 44)
            .background(PlatonColor.surface)
            .foregroundStyle(PlatonColor.text)
            .clipShape(Circle())
            .buttonStyle(.plain)
            .accessibilityLabel("Previous day")
            Spacer()
            VStack(spacing: 2) {
                Text(dayPagerTitle)
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .tracking(-0.16)
                Text(selectedDate, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.faint)
            }
            Spacer()
            Button { moveDay(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 18, weight: .semibold))
            }
            .frame(width: 44, height: 44)
            .background(PlatonColor.surface)
            .foregroundStyle(PlatonColor.text)
            .clipShape(Circle())
            .buttonStyle(.plain)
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

    /// One `.nut-pop` menu row (D16): 52pt, 20pt link icon,
    /// 16/600 label, 12pt row radius.
    private func nutPopRow(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 20))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(width: 20, height: 20)
                Text(title)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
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
        let isExpanded = expandedMeal == meal
        return VStack(alignment: .leading, spacing: 8) {
            // The + button is a SIBLING of the expand button, not
            // nested inside its label: a + tap must open search
            // without also toggling expansion. Reference order is
            // label/chips, chevron indicator, then the + button;
            // the chevron is a plain indicator, and the
            // label/chips area toggles expansion.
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
                    .font(.system(size: 15))
                    .foregroundStyle(PlatonColor.faint)
                Button {
                    searchMeal = meal
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(NutMealAddButtonStyle())
                .accessibilityLabel("Add food to \(meal.label)")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .frame(minHeight: 44)
            if isExpanded {
                // D25: expanded items padding 2/0/10, row gap 9;
                // the extra "N cal total" line is removed.
                VStack(alignment: .leading, spacing: 9) {
                    if mealEntries.isEmpty {
                        Text("Nothing logged in \(meal.label.lowercased()) yet.")
                            .font(.system(size: PlatonType.body, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                    } else {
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
                .padding(.top, 2)
                .padding(.bottom, 10)
            }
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

    /// Copies the selected meals from the `source` day into the
    /// same meals on the `destination` day (D15 calendar model),
    /// preserving every field as in `copyEntryToMeal`.
    private func copyMealsFromDate(source: Date, meals: Set<Meal>, to destination: Date) {
        for entry in allEntries where entry.date.isSameDay(as: source) && meals.contains(entry.meal) {
            modelContext.insert(FoodEntry(
                date: destination, meal: entry.meal, foodName: entry.foodName, brand: entry.brand,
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

/// Copy Meals (pushed, D15 rebuild): calendar-based copy.
/// Destination is the currently selected Nutrition day; the
/// source defaults to the day before it. Copying appends each
/// selected source meal's entries into the SAME meal on the
/// destination day. Same-day and empty-day notes and Copy
/// gating follow the quoted reference rules; nothing beyond
/// them is invented. The banner/month-nav/legend geometry is
/// not quoted in the audit, so those pieces use the shared
/// tokens and are flagged.
private struct CopyMealsPage: View {
    var destinationDate: Date
    var allEntries: [FoodEntry]
    var onCopy: (_ sourceDate: Date, _ meals: Set<Meal>) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var sourceDate: Date
    @State private var viewedMonth: Date
    @State private var selectedMeals: Set<Meal> = []
    @State private var expandedMeal: Meal?

    init(destinationDate: Date, allEntries: [FoodEntry], onCopy: @escaping (_ sourceDate: Date, _ meals: Set<Meal>) -> Void) {
        self.destinationDate = destinationDate
        self.allEntries = allEntries
        self.onCopy = onCopy
        _sourceDate = State(initialValue: Calendar.current.date(byAdding: .day, value: -1, to: destinationDate) ?? destinationDate)
        _viewedMonth = State(initialValue: Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: destinationDate)) ?? destinationDate)
    }

    /// Sunday-first calendar: lead blanks = `first.getDay()`.
    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = 1
        return cal
    }

    private func entries(on day: Date) -> [FoodEntry] {
        allEntries.filter { $0.date.isSameDay(as: day) }
    }

    private func entries(for meal: Meal, on day: Date) -> [FoodEntry] {
        entries(on: day).filter { $0.meal == meal }
    }

    private var isSameDay: Bool { sourceDate.isSameDay(as: destinationDate) }
    private var sourceHasEntries: Bool { !entries(on: sourceDate).isEmpty }
    private var canCopy: Bool {
        !isSameDay && selectedMeals.contains { !entries(for: $0, on: sourceDate).isEmpty }
    }

    private func shortDate(_ day: Date) -> String {
        day.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "Today, Nov 30" / "Yesterday, Nov 29" / short date.
    private func dayLabel(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today, \(shortDate(day))" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday, \(shortDate(day))" }
        return shortDate(day)
    }

    /// Calendar cells for the viewed month: leading blanks for
    /// the Sunday-first offset, then the month's days, then
    /// trailing blanks completing the last week.
    private var dayCells: [Date?] {
        let comps = calendar.dateComponents([.year, .month], from: viewedMonth)
        guard let first = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: viewedMonth) else { return [] }
        var cells: [Date?] = Array(repeating: nil, count: calendar.component(.weekday, from: first) - 1)
        for day in range {
            cells.append(calendar.date(byAdding: .day, value: day - 1, to: first))
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()`.
        // No Cancel toolbar item (UM-22): pushed page, back
        // chevron discards without copying.
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // `.cm-banner`
            Text("Copying to \(dayLabel(destinationDate))")
                .font(.system(size: PlatonType.sub, weight: .semibold))
                .foregroundStyle(PlatonColor.text)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(12)
                .background(PlatonColor.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            HStack {
                Button {
                    viewedMonth = calendar.date(byAdding: .month, value: -1, to: viewedMonth) ?? viewedMonth
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                }
                .frame(width: 44, height: 44)
                .foregroundStyle(PlatonColor.accent)
                .buttonStyle(.plain)
                .accessibilityLabel("Previous month")
                Spacer()
                Text(viewedMonth.formatted(.dateTime.month(.wide).year()))
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .tracking(-0.16)
                Spacer()
                Button {
                    viewedMonth = calendar.date(byAdding: .month, value: 1, to: viewedMonth) ?? viewedMonth
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                }
                .frame(width: 44, height: 44)
                .foregroundStyle(PlatonColor.accent)
                .buttonStyle(.plain)
                .accessibilityLabel("Next month")
            }
            LazyVGrid(columns: gridColumns, spacing: 6) {
                ForEach(["S", "M", "T", "W", "T", "F", "S"], id: \.self) { dow in
                    Text(dow)
                        .font(.system(size: PlatonType.footnote, weight: .semibold))
                        .foregroundStyle(PlatonColor.faint)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: gridColumns, spacing: 6) {
                ForEach(dayCells.indices, id: \.self) { index in
                    dayCell(dayCells[index])
                }
            }
            // Legend for the three cell states above. Wording is
            // composed from the implemented states (flagged —
            // the audit quotes a legend but not its labels).
            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Circle().fill(PlatonColor.accent).frame(width: 6, height: 6)
                    Text("Logged").font(.system(size: PlatonType.footnote, weight: .medium)).foregroundStyle(PlatonColor.muted)
                }
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(PlatonColor.linkSoft).frame(width: 12, height: 12)
                    Text("Copying to").font(.system(size: PlatonType.footnote, weight: .medium)).foregroundStyle(PlatonColor.muted)
                }
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(PlatonGradient.primaryButton).frame(width: 12, height: 12)
                    Text("Selected").font(.system(size: PlatonType.footnote, weight: .medium)).foregroundStyle(PlatonColor.muted)
                }
            }
            .padding(.top, 2)
            Text("Select Meals from \(dayLabel(sourceDate))")
                .font(.system(size: PlatonType.body, weight: .bold))
                .tracking(-0.16)
                .foregroundStyle(PlatonColor.text)
                .padding(.top, 6)
            VStack(spacing: 0) {
                ForEach(Array(Meal.allCases.enumerated()), id: \.offset) { pair in
                    mealRow(pair.element)
                    if pair.offset < Meal.allCases.count - 1 {
                        Rectangle().fill(PlatonColor.line).frame(height: 1)
                    }
                }
            }
            if isSameDay {
                Text("You can't copy meals to the same day — pick a different day above to copy from.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
            } else if !sourceHasEntries {
                Text("No logged meals on this day")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
            }
            Button("Copy") { onCopy(sourceDate, selectedMeals); dismiss() }
                .platonPrimary()
                .disabled(!canCopy)
                .padding(.top, 6)
        }
        .platonPushedPage()
    }

    @ViewBuilder
    private func dayCell(_ day: Date?) -> some View {
        if let day {
            let isDest = day.isSameDay(as: destinationDate)
            let isSel = day.isSameDay(as: sourceDate)
            let hasEntries = !entries(on: day).isEmpty
            Button {
                sourceDate = day
                selectedMeals = []
                expandedMeal = nil
            } label: {
                VStack(spacing: 3) {
                    Text("\(calendar.component(.day, from: day))")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Circle()
                        .fill(hasEntries ? (isSel ? PlatonColor.buttonInk : PlatonColor.accent) : Color.clear)
                        .frame(width: 6, height: 6)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 46)
                .background(
                    Group {
                        if isSel { PlatonGradient.primaryButton }
                        else if isDest { PlatonColor.linkSoft }
                        else { PlatonColor.surface }
                    }
                )
                .foregroundStyle(isSel ? PlatonColor.buttonInk : (isDest ? PlatonColor.accent : PlatonColor.text))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(dayLabel(day))
        } else {
            Color.clear.frame(minHeight: 46)
        }
    }

    private func mealRow(_ meal: Meal) -> some View {
        let items = entries(for: meal, on: sourceDate)
        let isSelected = selectedMeals.contains(meal)
        let isExpanded = expandedMeal == meal
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                // 27x27 radio; disabled when the meal is empty.
                // The checkmark inside a selected radio is
                // assistant-chosen (no inner glyph is quoted).
                Button {
                    if isSelected { selectedMeals.remove(meal) } else { selectedMeals.insert(meal) }
                } label: {
                    ZStack {
                        Circle()
                            .fill(isSelected ? PlatonColor.accent : Color.clear)
                            .frame(width: 27, height: 27)
                        Circle()
                            .strokeBorder(isSelected ? PlatonColor.accent : PlatonColor.faint, lineWidth: 2)
                            .frame(width: 27, height: 27)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(PlatonColor.buttonInk)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(items.isEmpty)
                .opacity(items.isEmpty ? 0.45 : 1)
                Button {
                    expandedMeal = isExpanded ? nil : meal
                } label: {
                    HStack {
                        Text(meal.label)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                        Spacer()
                        Text("\(items.count) items")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.faint)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 12)
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    if items.isEmpty {
                        Text("No items")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    } else {
                        ForEach(items) { item in
                            HStack {
                                Text(item.foodName)
                                    .font(.system(size: PlatonType.body, weight: .medium))
                                    .foregroundStyle(PlatonColor.text)
                                Spacer()
                                Text("\(item.servingAmount.cleanNumber) \(item.servingUnit) · \(item.calories.cleanNumber) cal")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                    }
                }
                .padding(.leading, 39)
                .padding(.bottom, 12)
            }
        }
    }
}

/// Save Meal page (pushed, D32 rebuild): selectable meal rows
/// (38pt icon tile, 2pt link selection outline) + centred amber
/// 14/600 note. Selecting a non-empty meal proceeds to the name
/// step; an empty row shows "This meal is empty" and does not
/// select. The name step (field + duplicate-name alert) is the
/// native equivalent of the reference name step and is kept.
/// Row meta values (`.lm1`/`.lm2`) are NOT shown: excluded by
/// the §10 list (flagged — the v.126 JS does quote them).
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
    @State private var showNameStep = false
    @State private var showEmptyNote = false

    private func count(for meal: Meal) -> Int {
        mealCounts.first { $0.0 == meal }?.1 ?? 0
    }

    /// Meal icons, SF Symbols standing in for the reference
    /// `.sv-ic` SVGs (sunrise / sun / moon / star, 21x21) —
    /// no SVG paths are invented; glyph rendering is
    /// device-only.
    private var mealIcon: [Meal: String] {
        [.breakfast: "sunrise", .lunch: "sun.max", .dinner: "moon", .snacks: "star"]
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()`.
        // No Cancel toolbar item (UM-22): pushed page, back
        // chevron discards. The page margin stands in for the
        // intro line's 18pt top margin.
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Select the meal you'd like to save to use again in the future.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            ForEach(Meal.allCases, id: \.self) { rowMeal in
                saveMealRow(rowMeal)
            }
            if showEmptyNote {
                Text("This meal is empty")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.amber)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            if showNameStep {
                PlatonTextInput(placeholder: "Saved meal name", text: $name)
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
        }
        .platonPushedPage()
        .alert("A saved meal with that name already exists", isPresented: $showDuplicateNameAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Choose a different name so saved meals stay distinguishable in the relog list.")
        }
    }

    private func saveMealRow(_ rowMeal: Meal) -> some View {
        let isSelected = showNameStep && meal == rowMeal
        return Button {
            if count(for: rowMeal) == 0 {
                showEmptyNote = true
                showNameStep = false
            } else {
                meal = rowMeal
                showNameStep = true
                showEmptyNote = false
            }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(PlatonColor.surfaceSecondary)
                        .frame(width: 38, height: 38)
                    Image(systemName: mealIcon[rowMeal] ?? "fork.knife")
                        .font(.system(size: 20))
                        .foregroundStyle(PlatonColor.accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(rowMeal.label)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                    Text("\(count(for: rowMeal)) item(s)")
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(PlatonColor.accent, lineWidth: isSelected ? 2 : 0)
            )
        }
        .buttonStyle(.plain)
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
                    NutritionEmptyText(message: "No saved meals yet.")
                } else {
                    // PATCH28: card rows (the one card-row style
                    // used across Nutrition/food search) instead
                    // of a plain List. Rename/Delete behaviour
                    // and the delete confirmation are unchanged.
                    ForEach(savedMeals) { meal in
                        // D30: `.librow` geometry — surface fill,
                        // radius 18, padding 14/16, subtitle
                        // 12/500 faint. No `.lm1`/`.lm2` meta:
                        // excluded (§10), flagged.
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(meal.name)
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .foregroundStyle(PlatonColor.text)
                                Text("\(meal.snapshotEntries.count) items")
                                    .font(.system(size: PlatonType.footnote, weight: .medium))
                                    .foregroundStyle(PlatonColor.faint)
                            }
                            Spacer()
                            Button("Rename") { onRenameRequest(meal) }
                                .font(.system(size: PlatonType.sub))
                            Button("Delete", role: .destructive) { mealPendingDelete = meal }
                                .font(.system(size: PlatonType.sub))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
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
                PlatonTextInput(placeholder: "Saved meal name", text: $renameText)
                if renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Enter a name.")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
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

/// `.nut-head-btn` (D7/D8): 36pt circle, glass-line border,
/// surface-2 fill, link glyph — the meals-header gear and copy
/// buttons. File-local: the shared button styles are the 52pt
/// primary/secondary capsules, not this control.
private struct NutHeadButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .semibold))
            .frame(width: 36, height: 36)
            .background(PlatonColor.surfaceSecondary)
            .foregroundStyle(PlatonColor.accent)
            .clipShape(Circle())
            .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// `.meal-add` (D7): transparent 36pt link button; the pressed
/// state shows the surface-2 fill. The plus glyph is 19pt
/// semibold (the 19x19, stroke 2.4 reference glyph, rendered
/// with the SF plus symbol — device-only check).
private struct NutMealAddButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 19, weight: .semibold))
            .frame(width: 36, height: 36)
            .background(configuration.isPressed ? PlatonColor.surfaceSecondary : Color.clear)
            .foregroundStyle(PlatonColor.accent)
            .clipShape(Circle())
    }
}

/// Text-only empty state (D34, `.hist-empty` pattern): 16/500
/// faint, centred, padding 30/12/10. No icon block.
private struct NutritionEmptyText: View {
    var message: String

    var body: some View {
        Text(message)
            .font(.system(size: PlatonType.body, weight: .medium))
            .foregroundStyle(PlatonColor.faint)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 30, leading: 12, bottom: 10, trailing: 12))
    }
}

/// One macro column inside the hero card (Patch 59, D1/D2/D22/
/// D3/D23): colored dot + name, value, mini bar. The "of Xg" and
/// remaining/over lines are gone — remaining/over lives only in
/// the hero. Value 16/700 tabular with a 12/600 muted unit small;
/// bar height 6 (local literal; PlatonBar's 10pt default is the
/// hero calorie bar). A non-positive macro top is treated as no
/// target, never "of -12g".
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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(title).font(.system(size: PlatonType.sub, weight: .semibold))
            }
            // Value + unit small: the unit is a 12/600 muted
            // `small`, not part of the 16/700 value. Single-line
            // text, so the 1.15 line-height has no visible
            // effect; nowrap is the lineLimit below.
            (Text(value.cleanNumber)
                .font(.system(size: PlatonType.body, weight: .bold))
                .monospacedDigit()
                + Text("g")
                .font(.system(size: PlatonType.footnote, weight: .semibold))
                .foregroundStyle(PlatonColor.muted))
                .lineLimit(1)
                .padding(.top, 2)
            if let top {
                PlatonBar(value: value, topOfRange: top, fillColor: color, height: 6)
                    .padding(.top, 6)
            } else if showsNoTargetCaption {
                Text("No target yet")
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 6)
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
            // D24: shared PlatonChip, 11/700 with 9pt horizontal
            // padding via the Phase 1 fix. `uppercase: false` at
            // every site: chip labels stay mixed-case ("123 Cal").
            // Cal uses the link-light ink (the `.mchip` Cal
            // pairing is link-soft/link-light; the shared chip
            // carries one color, so the exact soft fill and the
            // tabular numerals are NOT carried — flagged).
            if showCalories {
                PlatonChip(text: "\(entries.reduce(0) { $0 + $1.calories }.cleanNumber) Cal", color: PlatonColor.linkLight, uppercase: false)
            }
            if showProtein {
                PlatonChip(text: "\(entries.reduce(0) { $0 + $1.protein }.cleanNumber) P", color: PlatonColor.protein, uppercase: false)
            }
            if showCarbs {
                PlatonChip(text: "\(entries.reduce(0) { $0 + $1.carbs }.cleanNumber) C", color: PlatonColor.carbs, uppercase: false)
            }
            if showFat {
                PlatonChip(text: "\(entries.reduce(0) { $0 + $1.fat }.cleanNumber) F", color: PlatonColor.fat, uppercase: false)
            }
        }
    }
}

private struct FoodRow: View {
    var entry: FoodEntry
    var onTap: () -> Void
    var onCopy: () -> Void
    var onDelete: () -> Void

    /// D27: content-translate swipe, built NUTRITION-LOCAL. The
    /// shared SwipeableRow keeps its overlay motion (its sole
    /// other consumer relies on it), so this row owns its own
    /// gesture: the content translates left (0.22s) to reveal
    /// the actions beneath it, the reference `.swipe` motion.
    /// Actions total 148pt; labels 12/600. Copy uses the shared
    /// primary-button gradient (`--link-bg`) with link-ink text;
    /// Delete keeps the danger fill (verified matching — not
    /// changed).
    @State private var isOpen = false
    @GestureState private var dragTranslation: CGFloat = 0

    private let actionsWidth: CGFloat = 148

    private var revealedWidth: CGFloat {
        let raw = (isOpen ? actionsWidth : 0) - dragTranslation
        return min(actionsWidth, max(0, raw))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Actions sit BENEATH the content; the content
            // translates away to reveal them.
            HStack(spacing: 0) {
                Button("Copy", action: onCopy)
                    .frame(width: actionsWidth / 2)
                    .frame(maxHeight: .infinity)
                    .background(PlatonGradient.primaryButton)
                    .foregroundStyle(PlatonColor.buttonInk)
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                Button("Delete", action: onDelete)
                    .frame(width: actionsWidth / 2)
                    .frame(maxHeight: .infinity)
                    .background(PlatonColor.danger)
                    .foregroundStyle(PlatonColor.buttonInk)
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
            }
            .frame(width: actionsWidth)
            .disabled(!isOpen && dragTranslation == 0)
            content
                .offset(x: -revealedWidth)
                .onTapGesture {
                    if isOpen {
                        withAnimation(.easeOut(duration: 0.22)) { isOpen = false }
                    } else {
                        onTap()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .updating($dragTranslation) { value, state, _ in
                            state = value.translation.width
                        }
                        .onEnded { value in
                            withAnimation(.easeOut(duration: 0.22)) {
                                isOpen = (isOpen ? actionsWidth : 0) - value.translation.width > actionsWidth / 2
                            }
                        }
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    /// D4/D5/D6: padding 13/14, radius 14. Name 16/500;
    /// subline 12/500 faint (brand, when the entry has one).
    /// Right column: calories 14/600 tabular, portion 12/500
    /// faint below it. The fill is surface-SOLID, not
    /// surface-2: the reference `.swipe.food` background is
    /// surface-solid, and a translucent fill would let the
    /// actions ghost through the content (flagged — the task
    /// paraphrase said surface-2).
    private var content: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.foodName)
                    .font(.system(size: PlatonType.body, weight: .medium))
                    .foregroundStyle(PlatonColor.text)
                if let brand = entry.brand, !brand.isEmpty {
                    Text(brand)
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(entry.calories.cleanNumber) cal")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.text)
                Text("\(entry.servingAmount.cleanNumber) \(entry.servingUnit)")
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
            }
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surfaceSolid)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

private struct DisplaySettingsPage: View {
    @Binding var showCalories: Bool
    @Binding var showProtein: Bool
    @Binding var showCarbs: Bool
    @Binding var showFat: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // D18: divider-separated rows with live chip previews,
        // labels, and explainer text — the reference
        // `#nutdisplay-sheet` composition. Switches are
        // `.pg-switch` (52x32). The reference Smart Suggestions
        // row has no native backing setting, so it is omitted
        // rather than given a non-functional toggle (flagged).
        // Pushed-page chrome: shared `platonPushedPage()`.
        VStack(alignment: .leading, spacing: 0) {
            Text("Nutrition Display Settings")
                .font(.system(size: PlatonType.body, weight: .bold))
                .tracking(-0.24)
                .foregroundStyle(PlatonColor.text)
            Text("Choose which nutrition values to display beside your meal logs")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, 6)
            displayRow(preview: DisplayChipPreview(text: "Cal", fill: PlatonColor.linkSoft, ink: PlatonColor.linkLight), label: "Calories", isOn: $showCalories)
                .padding(.top, 18)
            Rectangle().fill(PlatonColor.line).frame(height: 1)
            displayRow(preview: DisplayChipPreview(text: "P", fill: PlatonColor.macroProteinSoft, ink: PlatonColor.protein), label: "Protein", isOn: $showProtein)
            Rectangle().fill(PlatonColor.line).frame(height: 1)
            displayRow(preview: DisplayChipPreview(text: "C", fill: PlatonColor.macroCarbsSoft, ink: PlatonColor.carbs), label: "Carbs", isOn: $showCarbs)
            Rectangle().fill(PlatonColor.line).frame(height: 1)
            displayRow(preview: DisplayChipPreview(text: "F", fill: PlatonColor.macroFatSoft, ink: PlatonColor.fat), label: "Fat", isOn: $showFat)
            Text("These control the chips on each meal header only. The calorie hero and macro columns always show.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, 18)
            Button("Done") { dismiss() }
                .platonPrimary()
                .padding(.top, 18)
        }
        .platonPushedPage()
    }

    /// One display row: chip preview + label + `.pg-switch`.
    private func displayRow(preview: DisplayChipPreview, label: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            preview
            Text(label)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.text)
            Spacer()
            Toggle(label, isOn: isOn)
                .labelsHidden()
                .platonPgSwitch()
        }
        .padding(.vertical, 12)
    }
}

/// `.disp-chip` preview (D18): 11/700, 5/10 padding, min-width
/// 46, soft fill + ink pairing. Built locally because the
/// shared PlatonChip pads 9/4 with no min-width and carries
/// one color, not a fill/ink pair. The preview shows the
/// label stem only — this page receives no day totals, so no
/// invented sample numbers are shown.
private struct DisplayChipPreview: View {
    var text: String
    var fill: Color
    var ink: Color

    var body: some View {
        Text(text)
            .font(.system(size: PlatonType.caption, weight: .bold))
            .tracking(0.44)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(minWidth: 46)
            .background(fill)
            .foregroundStyle(ink)
            .clipShape(Capsule())
    }
}

/// Full Breakdown (pushed page, D14 rebuild): date line, 16/700
/// section headings outside flat `.bd-card` rows (radius 18,
/// padding 6/16), rows with name/value + 7pt bar + 17pt status
/// icon, dividers, name 16/600, value muted 14/600 tabular with
/// a 700 bold part. Section names are kept. Macro order follows
/// the reference: Protein, Fat, Carbohydrates. Status icons:
/// only the TOP-based warn rules are reproduced (calories and
/// carbs over the range top); the Protein OK icon needs the
/// range LOW bound, which PlatonTargets does not expose (tops
/// only), so no OK icons are drawn rather than inventing a
/// threshold — flagged. Fat has no icon in the reference.
/// Nutrients with no data read "not listed" — never zero.
/// Calories and macros are sums of stored entries, and stored
/// entries hold 0 for unlisted values (non-optional model
/// fields), so the totals carry an honest partial-data caption.
private struct FullBreakdownPage: View {
    var entries: [FoodEntry]
    var date: Date
    var calorieTop: Double?
    var macroTop: (protein: Double, carbs: Double, fat: Double)?

    private var calories: Double { entries.reduce(0) { $0 + $1.calories } }
    private var protein: Double { entries.reduce(0) { $0 + $1.protein } }
    private var carbs: Double { entries.reduce(0) { $0 + $1.carbs } }
    private var fat: Double { entries.reduce(0) { $0 + $1.fat } }

    /// Date line: Today/Yesterday + short date, like the
    /// reference `rel + ", Mon D"`.
    private var dateLine: String {
        let short = date.formatted(.dateTime.month(.abbreviated).day())
        if Calendar.current.isDateInToday(date) { return "Today, \(short)" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday, \(short)" }
        return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()`.
        // No Done toolbar item (UM-22): read-only pushed page;
        // the back chevron is the exit.
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text(dateLine)
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.faint)
            if entries.isEmpty {
                NutritionEmptyText(message: "No logged foods yet.")
                vitaminsSection
            } else {
                breakdownSection(title: "Calories Eaten") {
                    breakdownMetricRow(
                        name: calorieTop == nil ? "Calories Eaten" : "Daily Target",
                        consumed: calories,
                        top: calorieTop,
                        unit: "cal",
                        fill: PlatonColor.calories,
                        showWarn: calorieTop.map { calories > $0 } ?? false
                    )
                }
                breakdownSection(title: "Macronutrients") {
                    breakdownMetricRow(name: "Protein", consumed: protein, top: positiveTargetTop(macroTop?.protein), unit: "g", fill: PlatonColor.protein, showWarn: false)
                    bdDivider
                    breakdownMetricRow(name: "Fat", consumed: fat, top: positiveTargetTop(macroTop?.fat), unit: "g", fill: PlatonColor.fat, showWarn: false)
                    bdDivider
                    breakdownMetricRow(name: "Carbs", consumed: carbs, top: positiveTargetTop(macroTop?.carbs), unit: "g", fill: PlatonColor.carbs, showWarn: positiveTargetTop(macroTop?.carbs).map { carbs > $0 } ?? false)
                }
                Text("Totals may be partial: foods that do not list a nutrient count as 0 here.")
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
                breakdownSection(title: "Other Nutrients") {
                    // Partial sums are labelled partial: the sum
                    // covers only the entries that list the
                    // nutrient. When no entry lists it, the row
                    // reads "not listed" — never zero.
                    optionalRow("Fiber", entries.compactMap(\.fiber).reduce(0, +), listedCount: entries.filter { $0.fiber != nil }.count, totalCount: entries.count, unit: "g")
                    bdDivider
                    optionalRow("Sugar", entries.compactMap(\.sugar).reduce(0, +), listedCount: entries.filter { $0.sugar != nil }.count, totalCount: entries.count, unit: "g")
                    bdDivider
                    optionalRow("Sodium", entries.compactMap(\.sodium).reduce(0, +), listedCount: entries.filter { $0.sodium != nil }.count, totalCount: entries.count, unit: "mg")
                }
                vitaminsSection
            }
        }
        .platonPushedPage()
    }

    /// Vitamins section: no vitamin data exists for any day (see
    /// the note copy), so it renders in both branches above.
    private var vitaminsSection: some View {
        breakdownSection(title: "Vitamins") {
            Text("Vitamin data is not tracked for logged foods.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
        }
    }

    /// One `.bd-card`: the heading sits OUTSIDE the flat card
    /// (8pt heading-to-card gap is assistant-chosen — no value
    /// is quoted for it); the card is surface, radius 18,
    /// padding 6/16.
    private func breakdownSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: PlatonType.body, weight: .bold))
                .tracking(-0.24)
                .foregroundStyle(PlatonColor.text)
                .padding(.bottom, 8)
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }

    private var bdDivider: some View {
        Rectangle().fill(PlatonColor.line).frame(height: 1)
    }

    /// Warn status icon: 17pt circle, 10pt glyph.
    private var breakdownWarnIcon: some View {
        ZStack {
            Circle().fill(PlatonColor.effortMax).frame(width: 17, height: 17)
            Image(systemName: "exclamationmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(PlatonColor.onMax)
        }
        .accessibilityLabel("Over target")
    }

    /// One calories/macros row: name/value + 7pt bar (margin-top
    /// 8). Value is muted 14/600 tabular with the consumed part
    /// in 700. With no target the bar uses the reference
    /// no-target rule: 4% fill when anything was consumed, else 0.
    private func breakdownMetricRow(name: String, consumed: Double, top: Double?, unit: String, fill: Color, showWarn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(name)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                if showWarn { breakdownWarnIcon }
                (Text(consumed.cleanNumber)
                    .font(.system(size: PlatonType.sub, weight: .bold))
                    .monospacedDigit()
                    + Text(top.map { " / \($0.cleanNumber) \(unit)" } ?? " \(unit)")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .monospacedDigit())
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
            }
            PlatonBar(value: consumed, topOfRange: top ?? max(consumed * 25, 1), fillColor: fill, height: 7)
        }
        .padding(.vertical, 12)
    }

    private func optionalRow(_ label: String, _ value: Double, listedCount: Int, totalCount: Int, unit: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.text)
            Spacer()
            if listedCount == 0 {
                Text("not listed")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(value.cleanNumber) \(unit)")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                    if let caption = nutrientCoverageCaption(listedCount: listedCount, totalCount: totalCount, label: label) {
                        Text(caption)
                            .font(.system(size: PlatonType.footnote, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                    }
                }
            }
        }
        .padding(.vertical, 12)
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
