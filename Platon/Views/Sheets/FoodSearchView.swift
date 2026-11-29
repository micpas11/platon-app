import SwiftUI
import SwiftData
import AVFoundation

enum FoodSearchTab: String, CaseIterable {
    case food
    case meals

    var label: String {
        switch self {
        case .food: return "Food"
        case .meals: return "Meals"
        }
    }
}

/// Food search: the single sheet of its flow, opened from a meal
/// card's + button. Detail pages (Add Food, barcode, Describe,
/// Quick Log, custom food, AI Scan) PUSH inside this view's one
/// NavigationStack (PATCH24-MENU) — never a second sheet over
/// this sheet. Popping Add Food returns to the search page with
/// the query and results intact, so several foods log fast
/// without retyping the query.
///
/// The Recipes tab was removed in Patch 20 (H-16): it was dead UI —
/// always empty, with zero `Recipe(...)` constructions and no
/// create/edit/delete UI anywhere in the tree. The `Recipe` @Model
/// itself is untouched: removing a model from the SwiftData schema
/// (Models.swift / PlatonApp.swift) is owned by another worker and
/// needs a migration decision, so this file only drops the tab and
/// its dead UI.
///
/// The detail page (Add Food) is presented from THIS view, not
/// from NutritionView: popping Add Food returns to the search
/// page with the query and results intact, so several foods log
/// fast without retyping the query.

// MARK: - Push destinations (PATCH24-MENU: one NavigationStack per flow)

/// Every page reachable from food search. The flow's
/// `NavigationStack` path holds these values; a destination is
/// pushed by appending and replaced by overwriting the top of
/// the path (see `foodSearchPathPushing` /
/// `foodSearchPathReplacingTop`). `FoodItem` is `Hashable`, so
/// the enum synthesises `Hashable` and works as a
/// `navigationDestination(for:)` value type.
enum FoodSearchDestination: Hashable {
    case barcode
    case aiScan
    case describe
    case quickLog
    case customFood(initialName: String)
    case addFood(FoodItem)
}

/// The stack path after pushing `destination` on top of `path`:
/// the existing path is kept in order, with the new destination
/// last. Used for rows, tiles, and toolbar actions that open a
/// fresh page from the search page itself.
func foodSearchPathPushing(_ path: [FoodSearchDestination], _ destination: FoodSearchDestination) -> [FoodSearchDestination] {
    path + [destination]
}

/// The stack path after navigating from the current top page to
/// `destination`: the top entry is replaced, so Back from the new
/// page returns to the page below the replaced one (search), not
/// to the picker page that opened it. An empty path appends, so
/// the same call is safe when no page is on the stack yet. Used
/// by barcode and Describe, whose "Add" action opens Add Food
/// (and by barcode's "Add as a custom food" action).
func foodSearchPathReplacingTop(_ path: [FoodSearchDestination], _ destination: FoodSearchDestination) -> [FoodSearchDestination] {
    guard !path.isEmpty else { return [destination] }
    return Array(path.dropLast()) + [destination]
}

struct FoodSearchView: View {
    var meal: Meal
    var date: Date = Date()

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var favorites: [FavoriteFood]
    @Query private var savedMeals: [SavedMeal]
    @Query private var customFoods: [CustomFood]
    @Query(sort: \FoodEntry.date, order: .reverse) private var recentEntries: [FoodEntry]

    @State private var tab: FoodSearchTab = .food
    @State private var query = ""
    @State private var results: [FoodItem] = []
    @State private var liveLookupStatus: LiveLookupStatus = .idle
    @State private var searchTask: Task<Void, Never>?
    /// Push destinations inside this flow's single NavigationStack
    /// (PATCH24-MENU): one sheet per flow, detail pages push, never
    /// a second sheet. Empty means the search page itself is showing.
    @State private var navPath: [FoodSearchDestination] = []
    /// Saved meal awaiting relog confirmation (tap a row to
    /// confirm, instead of logging immediately with no check).
    @State private var mealPendingRelog: SavedMeal?
    /// One-line confirmation after a one-tap quick log, cleared
    /// when the query changes.
    @State private var justLoggedMessage: String?

    /// The query with surrounding whitespace removed. A
    /// whitespace-only query is empty: it shows recents/hint text
    /// and never fires a live lookup.
    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var favoriteKeys: [String] {
        favorites.map(\.foodKey)
    }

    /// Live-lookup outcome for the current query. "Not found" (the
    /// lookup succeeded but returned nothing) and "unavailable" (the
    /// lookup failed) are distinct states with distinct messages.
    /// The status is reset on every new query so a failure banner
    /// never sticks across queries.
    private enum LiveLookupStatus {
        case idle
        case pending
        case unavailable
        case notFound
    }

    /// Empty-state message for a non-empty query with no results,
    /// honest about whether live lookup failed, found nothing, or is
    /// still running.
    private var emptyResultsMessage: String {
        switch liveLookupStatus {
        case .unavailable:
            return "No foods found in the built-in database for \"\(query)\". Live lookup was unavailable."
        case .notFound:
            return "No foods found for \"\(query)\" in the built-in or live database."
        case .pending:
            return "No foods found in the built-in database for \"\(query)\" yet — checking live lookup…"
        case .idle:
            return "No foods found for \"\(query)\"."
        }
    }

    private var oftenLoggedNames: [String] {
        // Most recent distinct food names, for ordering only.
        var seen: [String] = []
        for entry in recentEntries where !seen.contains(entry.foodName) {
            seen.append(entry.foodName)
        }
        return Array(seen.prefix(20))
    }

    /// A stored custom food as a searchable `FoodItem`, with the
    /// same "Custom food" source the favorites key formula uses,
    /// so a custom food's favorite key is "Custom food:<name>".
    private func customFoodItem(_ custom: CustomFood) -> FoodItem {
        FoodItem(
            name: custom.name, brand: custom.brand,
            serving: custom.servingAmount, servingUnit: custom.servingUnit,
            calories: custom.calories, protein: custom.protein,
            carbs: custom.carbs, fat: custom.fat,
            fiber: custom.fiber, sugar: custom.sugar, sodium: custom.sodium,
            barcode: custom.barcode, source: "Custom food",
            servingWeightGrams: custom.servingWeightGrams
        )
    }

    /// Recents: foods logged most recently, most recent first,
    /// resolved to bundled/custom records by name. A clearly
    /// labelled section of its own, never mixed into the
    /// favorites -> generics -> rest ranking tiers. Name-only
    /// matching can surface the wrong same-name variant (see
    /// N20); foods logged from live lookup that match no bundled
    /// or custom record do not appear here.
    private var recentItems: [FoodItem] {
        let bundled = FoodDatabase.loadAll()
        var seen = Set<String>()
        var items: [FoodItem] = []
        for name in oftenLoggedNames {
            if let item = bundled.first(where: { $0.name == name }), seen.insert(item.id).inserted {
                items.append(item)
                continue
            }
            if let custom = customFoods.first(where: { $0.name == name }) {
                let item = customFoodItem(custom)
                if seen.insert(item.id).inserted { items.append(item) }
            }
        }
        return items
    }

    /// Pushes a destination on top of the search page.
    private func pushDestination(_ destination: FoodSearchDestination) {
        navPath = foodSearchPathPushing(navPath, destination)
    }

    /// Opens the Add Food detail page from a search row. Popping
    /// Add Food returns here with the query intact.
    private func openFoodDetail(_ item: FoodItem) {
        pushDestination(.addFood(item))
    }

    /// Opens the Add Food detail page from a picker page (barcode,
    /// Describe) by REPLACING that page, so Back from Add Food
    /// returns to search instead of to the picker.
    private func openFoodDetailReplacingCurrent(_ item: FoodItem) {
        navPath = foodSearchPathReplacingTop(navPath, .addFood(item))
    }

    /// The pushed page for one stack destination. Barcode and
    /// Describe replace themselves with Add Food (see
    /// `openFoodDetailReplacingCurrent`); every other destination
    /// is pushed by the caller.
    @ViewBuilder
    private func destinationView(for destination: FoodSearchDestination) -> some View {
        switch destination {
        case .barcode:
            BarcodePage(
                meal: meal,
                onSelect: { openFoodDetailReplacingCurrent($0) },
                onAddCustom: { navPath = foodSearchPathReplacingTop(navPath, .customFood(initialName: "")) }
            )
        case .aiScan:
            AIScanPage()
        case .describe:
            DescribePage(onSelect: { openFoodDetailReplacingCurrent($0) })
        case .quickLog:
            QuickLogPage(meal: meal, date: date)
        case .customFood(let initialName):
            CustomFoodPage(meal: meal, date: date, initialName: initialName)
        case .addFood(let item):
            AddFoodView(food: item, meal: meal, date: date)
        }
    }

    /// The last-used amount for a result, when one exists and the
    /// amount converts exactly for this food. Nil means no
    /// one-tap Log button: the row itself still opens Add Food.
    private func quickLogServing(for item: FoodItem) -> LastUsedServing? {
        guard let lastUsed = loadLastUsedServing(foodKey: item.foodKey, from: .standard) else { return nil }
        let scale = scaleForAmount(
            amount: lastUsed.amount,
            selectedUnit: lastUsed.unit,
            serving: item.serving,
            servingUnit: item.servingUnit,
            servingWeightGrams: item.servingWeightGrams,
            gramsPerUnit: gramsPerMassUnit(lastUsed.unit)
        )
        return scale == nil ? nil : lastUsed
    }

    /// One-tap log at the last-used amount, using the same exact
    /// scaling Add Food uses (never a guessed conversion). The
    /// search page stays open with the query intact, and a
    /// confirmation line names what was logged.
    private func quickLog(_ item: FoodItem, serving: LastUsedServing) {
        guard let scale = scaleForAmount(
            amount: serving.amount,
            selectedUnit: serving.unit,
            serving: item.serving,
            servingUnit: item.servingUnit,
            servingWeightGrams: item.servingWeightGrams,
            gramsPerUnit: gramsPerMassUnit(serving.unit)
        ) else { return }
        let entry = FoodEntry(
            date: date, meal: meal, foodName: item.name, brand: item.brand,
            calories: scale * item.calories, protein: scale * item.protein,
            carbs: item.carbs.map { scale * $0 } ?? 0,
            fat: item.fat.map { scale * $0 } ?? 0,
            fiber: item.fiber.map { scale * $0 },
            sugar: item.sugar.map { scale * $0 },
            sodium: item.sodium.map { scale * $0 },
            servingAmount: serving.amount, servingUnit: serving.unit,
            servingWeightGrams: item.servingWeightGrams,
            foodKey: item.foodKey
        )
        modelContext.insert(entry)
        try? modelContext.save()
        justLoggedMessage = "Logged \(item.name) — \(serving.amount.cleanNumber) \(serving.unit)."
    }

    /// Relogs a saved meal after confirmation, restoring every
    /// field the snapshot carries: brand, foodKey, micros and
    /// serving weight, not just name/macros/amount.
    private func relogSavedMeal(_ savedMeal: SavedMeal) {
        for item in savedMeal.snapshotEntries {
            modelContext.insert(FoodEntry(
                date: date, meal: meal, foodName: item.name, brand: item.brand,
                calories: item.calories, protein: item.protein,
                carbs: item.carbs, fat: item.fat,
                fiber: item.fiber, sugar: item.sugar, sodium: item.sodium,
                servingAmount: item.servingAmount, servingUnit: item.servingUnit,
                servingWeightGrams: item.servingWeightGrams,
                foodKey: item.foodKey
            ))
        }
        try? modelContext.save()
        mealPendingRelog = nil
        dismiss()
    }

    var body: some View {
        PlatonSheet {
            NavigationStack(path: $navPath) {
                VStack(spacing: PlatonLayout.gap) {
                    Picker("Search", selection: $tab) {
                        ForEach(FoodSearchTab.allCases, id: \.self) { tab in
                            Text(tab.label).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)

                    if tab == .food {
                        searchTiles
                        Patch24PillSearchField(query: $query, placeholder: "Search foods", onSearch: runSearch)
                            .onChange(of: query) { _, _ in
                                justLoggedMessage = nil
                                scheduleSearch()
                            }
                        if liveLookupStatus == .unavailable {
                            Text("Live lookup unavailable — showing the built-in database only")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        if let justLoggedMessage {
                            Text(justLoggedMessage)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        if trimmedQuery.isEmpty {
                            if recentItems.isEmpty {
                                Text("Search the built-in food database, or use a tile above.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            } else {
                                recentsList
                            }
                        } else if results.isEmpty {
                            PlatonEmptyState(message: emptyResultsMessage, systemImage: "magnifyingglass")
                            // A genuine not-found (live lookup ran
                            // and found nothing) offers the
                            // existing custom-food entry point,
                            // prefilled with the searched name.
                            if liveLookupStatus == .notFound {
                                Button("Add \"\(trimmedQuery)\" as a custom food") {
                                    pushDestination(.customFood(initialName: trimmedQuery))
                                }
                                .platonSecondary()
                            }
                        } else {
                            foodResultsList
                        }
                    } else {
                        savedMealsList
                            .alert(
                                "Log this saved meal?",
                                isPresented: Binding(
                                    get: { mealPendingRelog != nil },
                                    set: { if !$0 { mealPendingRelog = nil } }
                                ),
                                presenting: mealPendingRelog
                            ) { savedMeal in
                                Button("Log") { relogSavedMeal(savedMeal) }
                                Button("Cancel", role: .cancel) { mealPendingRelog = nil }
                            } message: { savedMeal in
                                Text("\(savedMeal.snapshotEntries.count) items will be logged into \(meal.label) with the amounts saved.")
                            }
                    }
                    // No Spacer: the results/recents ScrollViews take
                    // the remaining height (PATCH24-MENU card lists).
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Add to \(meal.label)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Custom food") {
                            pushDestination(.customFood(initialName: ""))
                        }
                    }
                }
                // PATCH24-MENU: detail pages push inside this one
                // NavigationStack; no second sheet is stacked over
                // this sheet. See `destinationView(for:)`.
                .navigationDestination(for: FoodSearchDestination.self) { destination in
                    destinationView(for: destination)
                }
                .onAppear { runSearch() }
            }
        }
    }

    private var searchTiles: some View {
        HStack(spacing: PlatonLayout.gap) {
            SearchTile(title: "Barcode", systemImage: "barcode.viewfinder") { pushDestination(.barcode) }
            // The AI Scan tile is kept only with honest labelling: it
            // opens the existing stub, which states plainly that the
            // feature is not yet available and will run on-device only.
            SearchTile(title: "AI Scan", systemImage: "camera.viewfinder", subtitle: "Not yet available") { pushDestination(.aiScan) }
            SearchTile(title: "Describe", systemImage: "text.bubble") { pushDestination(.describe) }
            SearchTile(title: "Quick Log", systemImage: "bolt.fill") { pushDestination(.quickLog) }
        }
    }

    /// One result row: tap the food to open Add Food (confirm
    /// screen whenever the amount/unit is not already known);
    /// a "Log" button appears only when a last-used amount exists
    /// for the food and converts exactly. A star marks favorites,
    /// so the favorites-first ranking is visible in the list.
    private func foodRow(_ item: FoodItem) -> some View {
        // PATCH24-MENU: one card-row style — the shared white-glass
        // card (star, name, brand/serving subtitle, calories value),
        // like the web rows. The row tap still opens Add Food; the
        // text "Log" button is unchanged (not a pill: the web row
        // itself is the log action, and the pill was the native
        // deviation in the Beverages evidence).
        PlatonCard {
            HStack {
                Button {
                    openFoodDetail(item)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(item.name).font(.system(size: PlatonType.body, weight: .medium))
                            if favoriteKeys.contains(item.foodKey) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: PlatonType.caption))
                                    .foregroundStyle(PlatonColor.accent)
                                    .accessibilityLabel("Favorite")
                            }
                        }
                        Text("\(item.brand ?? item.source) · \(item.serving.cleanNumber) \(item.servingUnit) · \(item.calories.cleanNumber) cal")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                if let serving = quickLogServing(for: item) {
                    Button("Log") { quickLog(item, serving: serving) }
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .accessibilityLabel("Log \(item.name), \(serving.amount.cleanNumber) \(serving.unit)")
                }
            }
        }
    }

    private var recentsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: PlatonLayout.gap) {
                PlatonSectionHeader(title: "Recents")
                ForEach(recentItems, id: \.id) { item in
                    foodRow(item)
                }
            }
        }
    }

    private var foodResultsList: some View {
        ScrollView {
            LazyVStack(spacing: PlatonLayout.gap) {
                ForEach(results, id: \.id) { item in
                    foodRow(item)
                }
            }
        }
    }

    private var savedMealsList: some View {
        Group {
            if savedMeals.isEmpty {
                PlatonEmptyState(message: "No saved meals yet.", systemImage: "tray")
            } else {
                ScrollView {
                    LazyVStack(spacing: PlatonLayout.gap) {
                        ForEach(savedMeals) { meal in
                            PlatonCard {
                                Button {
                                    // Confirmation first (alert in the body):
                                    // relogging inserts every snapshot item
                                    // with its saved amounts, restoring brand,
                                    // foodKey, micros and serving weight.
                                    mealPendingRelog = meal
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(meal.name).font(.system(size: PlatonType.body, weight: .medium))
                                        Text("\(meal.snapshotEntries.count) items")
                                            .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Search as the user types (debounced 0.3s), so results appear
    /// without waiting for the Return key and the live lookup is not
    /// fired on every keystroke.
    private func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            runSearch()
        }
    }

    private func runSearch() {
        // Reset the live-lookup status on EVERY new query, so a
        // failure banner never sticks across queries.
        liveLookupStatus = .idle
        let searched = trimmedQuery
        var found = FoodDatabase.search(searched, favorites: Set(favoriteKeys), oftenLogged: oftenLoggedNames)
        // Custom foods live in SwiftData, not the bundled database:
        // merge the ones matching the query so foods the user created
        // are findable again instead of write-only. Their position
        // comes from the ranking order below, not from being merged
        // in front: custom foods must not outrank favorites.
        // Duplicate custom records with the same name/brand derive
        // the same id and are merged once, keeping the first.
        if !searched.isEmpty {
            let q = searched.lowercased()
            let customs = customFoods
                .filter { $0.name.lowercased().contains(q) || ($0.brand?.lowercased().contains(q) ?? false) }
                .map { customFoodItem($0) }
            let newCustoms = mergeCustomFoods(customs, into: found)
            found = orderSearchResults(found + newCustoms, query: searched, favoriteKeys: Set(favoriteKeys))
        }
        results = found
        // Live lookup is attempted in the background; a failure only
        // sets the honest fallback message, never fabricates results.
        // A whitespace-only query never fires it (see trimmedQuery).
        if !searched.isEmpty {
            // Guard against stale responses: a lookup started for an
            // earlier query must not append its items to the results
            // of the query the user has since typed.
            let searchedQuery = searched
            liveLookupStatus = .pending
            Task {
                let live = await OpenFoodFactsService.search(searchedQuery)
                guard searchedQuery == trimmedQuery else { return }
                switch live {
                case .success(let items):
                    if items.isEmpty {
                        // "Not found" is distinct from "unavailable":
                        // the lookup succeeded and returned nothing.
                        // Only meaningful when nothing else matched.
                        if results.isEmpty {
                            liveLookupStatus = .notFound
                        } else {
                            liveLookupStatus = .idle
                        }
                    } else {
                        let deduped = dedupeLiveResults(items, against: results)
                        // Re-apply the user's ranking order to the
                        // combined list, so live generics and
                        // favorites tier with bundled results. Within
                        // a tier the existing order is preserved, so
                        // bundled results stay ahead of live ones.
                        results = orderSearchResults(results + deduped, query: searchedQuery, favoriteKeys: Set(favoriteKeys))
                        // A successful merge leaves no stale pending
                        // status for any future reader of the state.
                        liveLookupStatus = .idle
                    }
                case .failure:
                    liveLookupStatus = .unavailable
                }
            }
        }
    }
}

private struct SearchTile: View {
    let title: String
    let systemImage: String
    var subtitle: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage).font(.system(size: 20))
                Text(title).font(.system(size: PlatonType.caption, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: PlatonType.micro))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

// PATCH24-MENU: unify into shared helper — the ONE search-field
// style (web pill field with magnifier). No second search-field
// style may be introduced in this file; the coordinator unifies
// this local helper into Design.swift. Used by food search and by
// Describe (same file, same search affordance).
private struct Patch24PillSearchField: View {
    @Binding var query: String
    var placeholder: String
    var onSearch: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder, text: $query)
                .font(.system(size: PlatonType.body))
                .onSubmit(onSearch)
            if !query.isEmpty {
                Button("Clear") { query = ""; onSearch() }
                    .font(.system(size: PlatonType.sub))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(Capsule())
    }
}

// MARK: - Barcode

private struct BarcodePage: View {
    var meal: Meal
    var onSelect: (FoodItem) -> Void
    /// Opens the custom-food page in the parent (for a barcode
    /// the live lookup genuinely did not find), replacing this
    /// page on the stack. Nil when the parent offers no such path.
    var onAddCustom: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var barcode = ""
    @State private var message: String?
    @State private var found: FoodItem?
    @State private var barcodeNotFound = false
    @State private var scanning = true
    @State private var scanSession = 0
    @State private var cameraDenied = false

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            if scanning && !cameraDenied {
                BarcodeScannerView(
                    onCode: { code in
                        barcode = code
                        scanning = false
                        lookUp()
                    },
                    onDenied: {
                        cameraDenied = true
                        message = "Camera access is off. Allow camera access in Settings to scan, or enter the barcode below."
                    }
                )
                .id(scanSession)
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(PlatonColor.accent, lineWidth: 2)
                )
                Text("Point the camera at the barcode.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            } else if !cameraDenied {
                Button("Scan again") {
                    found = nil
                    message = nil
                    barcodeNotFound = false
                    scanSession += 1
                    scanning = true
                }
                .platonSecondary()
            }
            Text("Or enter a barcode manually to look it up in the built-in database, with a live lookup as a fallback.")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            TextField("Barcode", text: $barcode)
                // Code39 barcodes carry letters, so the
                // keyboard must accept letters, not digits
                // only; no autocapitalisation/correction.
                .keyboardType(.default)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            Button("Look up") { lookUp() }
                .platonPrimary()
                .disabled(barcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let message {
                Text(message)
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
            if let found {
                // No dismiss here: the parent replaces this page
                // with Add Food on the stack, so Back from Add Food
                // returns to search, not here.
                Button("Add \(found.name)") {
                    onSelect(found)
                }
                .platonSecondary()
            }
            if barcodeNotFound, let onAddCustom {
                // No dismiss here: the parent replaces this page
                // with the custom-food page on the stack.
                Button("Add as a custom food") {
                    onAddCustom()
                }
                .platonSecondary()
            }
            Spacer()
        }
        .padding(PlatonLayout.margin)
        .navigationTitle("Barcode")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    private func lookUp() {
        // Trim the entered code, and look it up through
        // FoodDatabase.lookupBarcode (which trims and compares
        // against stored barcodes) instead of scanning the whole
        // database inline. The live fallback receives the trimmed
        // code, and the service now distinguishes "not found"
        // from "unavailable", so each gets its own message.
        let code = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        if let bundled = FoodDatabase.lookupBarcode(code) {
            found = bundled
            message = nil
            barcodeNotFound = false
            return
        }
        Task {
            let result = await OpenFoodFactsService.lookupBarcode(code)
            switch result {
            case .success(let item):
                found = item
                message = nil
                barcodeNotFound = false
            case .failure(.notFound):
                found = nil
                barcodeNotFound = true
                message = "No match for this barcode in the built-in or live database."
            case .failure(.unavailable):
                found = nil
                barcodeNotFound = false
                message = "Live lookup unavailable — showing the built-in database only. No match in the built-in database for this barcode."
            }
        }
    }
}

// MARK: - Barcode camera scanner (AVFoundation, on-device only)

/// Live camera barcode scanning. Frames never leave the device: the
/// capture session only reports the decoded number, which is looked
/// up exactly like a manually entered barcode.
private struct BarcodeScannerView: UIViewRepresentable {
    var onCode: (String) -> Void
    var onDenied: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode, onDenied: onDenied)
    }

    func makeUIView(context: Context) -> ScannerPreviewView {
        let view = ScannerPreviewView()
        context.coordinator.start(in: view)
        return view
    }

    func updateUIView(_ uiView: ScannerPreviewView, context: Context) {}

    static func dismantleUIView(_ uiView: ScannerPreviewView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        private let onCode: (String) -> Void
        private let onDenied: () -> Void
        private var session: AVCaptureSession?
        private var didReport = false
        private var cancelled = false

        init(onCode: @escaping (String) -> Void, onDenied: @escaping () -> Void) {
            self.onCode = onCode
            self.onDenied = onDenied
        }

        func start(in view: ScannerPreviewView) {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                configure(in: view)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    guard let self else { return }
                    if granted {
                        DispatchQueue.main.async { self.configure(in: view) }
                    } else {
                        DispatchQueue.main.async { self.onDenied() }
                    }
                }
            default:
                onDenied()
            }
        }

        func stop() {
            cancelled = true
            session?.stopRunning()
            session = nil
        }

        private func configure(in view: ScannerPreviewView) {
            guard !cancelled,
                  let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                onDenied()
                return
            }
            let session = AVCaptureSession()
            let output = AVCaptureMetadataOutput()
            guard session.canAddInput(input), session.canAddOutput(output) else {
                onDenied()
                return
            }
            session.addInput(input)
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            // Only types this camera actually offers: setting an
            // unsupported type throws.
            output.metadataObjectTypes = [.ean8, .ean13, .upce, .code39, .code128]
                .filter { output.availableMetadataObjectTypes.contains($0) }
            // Safe cast: layerClass guarantees the preview layer's
            // type, but a failed cast must not trap — without a
            // preview layer there is nothing to show the camera in.
            guard let previewLayer = view.previewLayer else {
                onDenied()
                return
            }
            previewLayer.session = session
            previewLayer.videoGravity = .resizeAspectFill
            self.session = session
            // Never start a session whose view is already gone:
            // without this the camera would keep running after the
            // page closed.
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self, session === self.session else { return }
                session.startRunning()
            }
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard !didReport,
                  let code = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = code.stringValue, !value.isEmpty else { return }
            didReport = true
            stop()
            onCode(value)
        }
    }
}

private final class ScannerPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    /// Safe optional cast instead of a force-unwrap: `layerClass`
    /// guarantees this type for this view, and the caller falls back
    /// (camera-denied path) if the cast ever fails, with behaviour
    /// identical to before when it succeeds.
    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
}

// MARK: - AI Scan (honest stub) and Describe

private struct AIScanPage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("AI Scan is not yet available — on-device only.")
                .font(.system(size: PlatonType.title3, weight: .semibold))
            Text("Photo-based food recognition is not available yet. When it arrives it will run on-device only — no photos will leave the device. Use search, barcode entry, or Quick Log instead.")
                .font(.system(size: PlatonType.body))
            Spacer()
        }
        .padding(PlatonLayout.margin)
        .navigationTitle("AI Scan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
    }
}

private struct DescribePage: View {
    var onSelect: (FoodItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query private var favorites: [FavoriteFood]
    @Query private var customFoods: [CustomFood]
    @State private var description = ""
    @State private var results: [FoodItem] = []
    @State private var didSearch = false

    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            Text("Describe the food in words. Results match all the words you type, in any order, from the built-in database and your custom foods.")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            // PATCH24-MENU: the one pill search field, shared with
            // food search (see Patch24PillSearchField).
            Patch24PillSearchField(query: $description, placeholder: "For example: grilled chicken sandwich", onSearch: search)
            Button("Search") {
                search()
            }
            .platonPrimary()
            if didSearch && results.isEmpty && !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No foods matched all those words. Try fewer words.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
            // PATCH24-MENU (PARTIAL): these rows keep the plain List
            // style — the card-row style lives in FoodSearchView's
            // `foodRow`, which this page cannot reuse (different
            // struct, own favoriteKeys). Unifying needs the shared
            // card-row helper in Design.swift (coordinator TODO);
            // ranking and row content are unchanged.
            List(results, id: \.id) { item in
                Button {
                    // No dismiss here: the parent replaces this page
                    // with Add Food on the stack.
                    onSelect(item)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(item.name).font(.system(size: PlatonType.body, weight: .medium))
                            if favoriteKeys.contains(item.foodKey) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: PlatonType.caption))
                                    .foregroundStyle(PlatonColor.accent)
                                    .accessibilityLabel("Favorite")
                            }
                        }
                        Text("\(item.brand ?? item.source) · \(item.serving.cleanNumber) \(item.servingUnit) · \(item.calories.cleanNumber) cal")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.plain)
            Spacer()
        }
        .padding(PlatonLayout.margin)
        .navigationTitle("Describe")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    private var favoriteKeys: Set<String> {
        Set(favorites.map(\.foodKey))
    }

    /// Token matching over bundled foods plus custom foods
    /// (custom foods were invisible here before). No live
    /// lookup: the copy promises only the databases on the
    /// device. Ranking is the same user order as main search:
    /// favorites, then generics, then everything else.
    private func search() {
        didSearch = true
        let tokens = descriptionTokens(description)
        guard !tokens.isEmpty else {
            results = []
            return
        }
        let bundled = FoodDatabase.searchByTokens(description, favorites: favoriteKeys, oftenLogged: [])
        let customs = customFoods
            .filter { matchesDescriptionTokens(name: $0.name, brand: $0.brand, tokens: tokens) }
            .map { custom in
                FoodItem(
                    name: custom.name, brand: custom.brand,
                    serving: custom.servingAmount, servingUnit: custom.servingUnit,
                    calories: custom.calories, protein: custom.protein,
                    carbs: custom.carbs, fat: custom.fat,
                    fiber: custom.fiber, sugar: custom.sugar, sodium: custom.sodium,
                    barcode: custom.barcode, source: "Custom food",
                    servingWeightGrams: custom.servingWeightGrams
                )
            }
        let newCustoms = mergeCustomFoods(customs, into: bundled)
        results = orderSearchResults(bundled + newCustoms, query: description, favoriteKeys: favoriteKeys)
    }
}

// MARK: - Quick Log and Custom Food

private struct QuickLogPage: View {
    var meal: Meal
    var date: Date

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var name = ""
    @State private var caloriesText = ""
    @State private var proteinText = ""
    @State private var carbsText = ""
    @State private var fatText = ""

    /// Validation message, or nil when the form is valid: the name
    /// must be non-empty after trimming, calories must parse to
    /// a value greater than 0, and any macro entered must parse
    /// to a value of 0 or more — negatives and garbage text are
    /// errors, never silently stored as 0. A blank macro stays 0
    /// in storage only because FoodEntry's fields are
    /// non-optional (see the save comment below).
    private var quickLogErrorMessage: String? {
        quickLogValidationError(
            name: name, caloriesText: caloriesText,
            proteinText: proteinText, carbsText: carbsText, fatText: fatText
        )
    }

    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            TextField("Food name", text: $name)
                .textFieldStyle(.roundedBorder)
            TextField("Calories (required)", text: $caloriesText)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
            TextField("Protein (g)", text: $proteinText)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
            TextField("Carbs (g)", text: $carbsText)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
            TextField("Fat (g)", text: $fatText)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
            if let message = quickLogErrorMessage {
                Text(message)
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.danger)
            }
            Button("Log") {
                guard quickLogErrorMessage == nil,
                      let calories = Double(caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)),
                      calories > 0,
                      let protein = nonNegativeMacroValue(proteinText),
                      let carbs = nonNegativeMacroValue(carbsText),
                      let fat = nonNegativeMacroValue(fatText) else { return }
                // Blank macros stay 0 in storage: FoodEntry's
                // protein/carbs/fat are non-optional Doubles
                // (Models.swift), so there is no nil/"not
                // listed" value to store. The 0 is never
                // presented as listed data: no per-entry
                // macro display in this app shows it, and
                // day totals sum it as nothing.
                // Making the macro fields optional is a model
                // change owned by another worker (see the
                // SEAM note at the end of this file).
                // foodKey stays nil here: a Quick Log entry
                // has no searchable counterpart, so no
                // stable favorite key exists for it (see N7).
                // Inventing one would fragment favorites.
                let entry = FoodEntry(
                    date: date, meal: meal,
                    foodName: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    calories: calories,
                    protein: protein,
                    carbs: carbs,
                    fat: fat,
                    servingAmount: 1, servingUnit: "serving",
                    isCustom: true
                )
                modelContext.insert(entry)
                try? modelContext.save()
                dismiss()
            }
            .platonPrimary()
            .disabled(quickLogErrorMessage != nil)
            Spacer()
        }
        .padding(PlatonLayout.margin)
        .navigationTitle("Quick Log")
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

private struct CustomFoodPage: View {
    var meal: Meal
    var date: Date
    /// Name prefilled when opened from a not-found search; empty
    /// for the toolbar/barcode paths.
    var initialName: String = ""

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allCustomFoods: [CustomFood]
    @State private var name = ""
    @State private var brand = ""
    @State private var servingAmount = ""
    @State private var servingUnit = "serving"
    @State private var servingWeight = ""
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var fiber = ""
    @State private var sugar = ""
    @State private var sodium = ""

    /// The unit picker uses the same unit set Add Food offers
    /// (the serving unit first, then the mass/volume units), so
    /// a custom food's unit is always one Add Food can convert
    /// from — no free-text synonyms like "grams" vs "g".
    private var unitOptions: [String] {
        var list = ["serving"]
        for unit in ["g", "oz", "lb", "kg", "ml", "fl oz", "cup", "tbsp", "tsp"] where !list.contains(unit) {
            list.append(unit)
        }
        return list
    }

    /// A custom food with the same trimmed name and brand already
    /// exists (case-insensitive): creating another would show
    /// the same food twice in search. The existing record is
    /// findable in search instead.
    private var isDuplicateCustomFood: Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmedName.isEmpty else { return false }
        return allCustomFoods.contains {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmedName
                && ($0.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmedBrand
        }
    }

    /// Validation message, or nil when the form is valid. Serving
    /// size and calories must be greater than 0, serving weight
    /// is blank or a number greater than 0 (never guessed), and
    /// every macro/micro entered must parse to 0 or more —
    /// negatives and garbage text are errors, never silently 0.
    private var customFoodErrorMessage: String? {
        customFoodValidationError(
            name: name,
            servingAmount: servingAmount,
            servingUnit: servingUnit,
            servingWeight: servingWeight,
            calories: calories,
            proteinText: protein, carbsText: carbs, fatText: fat,
            fiberText: fiber, sugarText: sugar, sodiumText: sodium
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: PlatonLayout.gap) {
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                TextField("Brand", text: $brand).textFieldStyle(.roundedBorder)
                TextField("Serving size", text: $servingAmount)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                HStack {
                    Text("Serving unit")
                        .font(.system(size: PlatonType.body))
                    Spacer()
                    Picker("Serving unit", selection: $servingUnit) {
                        ForEach(unitOptions, id: \.self) { unit in
                            Text(unit).tag(unit)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .tint(PlatonColor.accent)
                }
                TextField("Serving weight in grams (leave blank if not listed)", text: $servingWeight)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                Text("Serving weight is never guessed. Leave it blank when it is not listed.")
                    .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                TextField("Calories", text: $calories)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                TextField("Protein (g)", text: $protein)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                TextField("Carbs (g)", text: $carbs)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                TextField("Fat (g)", text: $fat)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                TextField("Fiber (g)", text: $fiber)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                TextField("Sugar (g)", text: $sugar)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                TextField("Sodium (mg)", text: $sodium)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                if isDuplicateCustomFood {
                    Text("A custom food with this name and brand already exists. Find it in search instead of creating a duplicate.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.danger)
                }
                if let message = customFoodErrorMessage {
                    Text(message)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.danger)
                }
                // "Save" keeps the food for later without
                // logging it; "Save & log" is the previous
                // behaviour (record + entry). Both validate
                // identically.
                Button("Save") { saveCustomFood(logEntry: false) }
                    .platonSecondary()
                    .disabled(customFoodErrorMessage != nil || isDuplicateCustomFood)
                Button("Save & log") { saveCustomFood(logEntry: true) }
                    .platonPrimary()
                    .disabled(customFoodErrorMessage != nil || isDuplicateCustomFood)
            }
            .padding(PlatonLayout.margin)
        }
        .navigationTitle("Custom food")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        .onAppear {
            if name.isEmpty, !initialName.isEmpty {
                name = initialName
            }
        }
    }

    /// Builds the custom-food record (and, when `logEntry`, the
    /// logged entry) from the validated fields. Blank micros
    /// stay nil on the record — never guessed, never zero-filled
    /// as listed data — while the entry stores 0 for them only
    /// because FoodEntry's fields are non-optional. The entry
    /// carries the same favorite key as the searchable custom
    /// food ("Custom food:<name>"), so favouriting it lifts the
    /// custom food in search ranking.
    private func saveCustomFood(logEntry: Bool) {
        guard customFoodErrorMessage == nil, !isDuplicateCustomFood,
              let amount = Double(servingAmount.trimmingCharacters(in: .whitespacesAndNewlines)),
              amount > 0,
              let caloriesValue = Double(calories.trimmingCharacters(in: .whitespacesAndNewlines)),
              caloriesValue > 0,
              let proteinValue = nonNegativeMacroValue(protein),
              let carbsValue = nonNegativeMacroValue(carbs),
              let fatValue = nonNegativeMacroValue(fat),
              let fiberValue = nonNegativeMacroValue(fiber),
              let sugarValue = nonNegativeMacroValue(sugar),
              let sodiumValue = nonNegativeMacroValue(sodium) else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUnit = servingUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedWeight = servingWeight.trimmingCharacters(in: .whitespacesAndNewlines)
        // Blank serving weight is nil ("not listed", never
        // guessed); non-blank text reaching here parsed cleanly
        // and is greater than 0, because invalid text is a
        // validation error.
        let weightGrams: Double? = trimmedWeight.isEmpty ? nil : Double(trimmedWeight)
        // Blank micros stay nil on the record (unlisted), while
        // the entry below stores 0 for them (schema-forced).
        let fiberListed: Double? = fiber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : fiberValue
        let sugarListed: Double? = sugar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : sugarValue
        let sodiumListed: Double? = sodium.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : sodiumValue
        let custom = CustomFood(
            name: trimmedName,
            brand: trimmedBrand.isEmpty ? nil : trimmedBrand,
            servingAmount: amount,
            servingUnit: trimmedUnit,
            servingWeightGrams: weightGrams,
            calories: caloriesValue,
            protein: proteinValue,
            carbs: carbsValue,
            fat: fatValue,
            fiber: fiberListed, sugar: sugarListed, sodium: sodiumListed
        )
        modelContext.insert(custom)
        if logEntry {
            let entry = FoodEntry(
                date: date, meal: meal, foodName: trimmedName,
                brand: trimmedBrand.isEmpty ? nil : trimmedBrand,
                calories: caloriesValue,
                protein: proteinValue,
                carbs: carbsValue,
                fat: fatValue,
                fiber: fiberListed, sugar: sugarListed, sodium: sodiumListed,
                servingAmount: amount, servingUnit: trimmedUnit,
                servingWeightGrams: weightGrams,
                isCustom: true,
                foodKey: "Custom food:\(trimmedName)"
            )
            modelContext.insert(entry)
        }
        try? modelContext.save()
        dismiss()
    }
}

// MARK: - Pure helpers (unit-tested in NutritionHydrationTests.swift)

/// Whether a food counts as generic for search ranking. The marker
/// is the one the data actually carries, verified against all 23,216
/// bundled entries in `foods.json`: the `brand` field is always
/// present, and exactly 4,031 entries carry brand "Generic" (the only
/// brand value containing "generic" in any case). The comparison is
/// trimmed and case-insensitive so a " generic " variant would still
/// match. A missing or blank brand (possible only for constructed
/// items — custom foods and live-lookup items, whose brand is
/// optional) means the food is unbranded, and is treated the same
/// way. The `source` field carries no generic flag and is not used.
func isGenericFood(_ item: FoodItem) -> Bool {
    guard let brand = item.brand?.trimmingCharacters(in: .whitespacesAndNewlines), !brand.isEmpty else {
        return true
    }
    return brand.lowercased() == "generic"
}

/// Search ranking order, decided by the user (Nov 29, 2026) and
/// implemented exactly, in the view layer only — the sort lives in
/// `FoodDatabase.search`, which this file does not own:
///
///   1. favorites
///   2. generics (see `isGenericFood`)
///   3. everything else
///
/// Within a tier the input order is preserved exactly (the sort is
/// by tier, then by the item's original position), so the bundled
/// database's own ranking still orders items inside each tier.
/// CONFLICT, flagged explicitly: `FoodDatabase.search` ranks by
/// name match first (exact name, then starts-with, then contains,
/// then brand-contains), with favorites only as a tie-break inside
/// each rank — so an exact-name branded match currently outranks a
/// generic, and a favorite in a lower rank sits below a non-favorite
/// in a higher rank. This ordering deliberately overrides both:
/// an exact-name branded match does NOT outrank a generic, and an
/// exact-name generic does NOT outrank a favorite. With an empty
/// (blank) query the input is returned unchanged: the empty-query
/// list is not shown, and its favorites/often-logged order is left
/// to the database. Live-lookup items are ranked by the same
/// function after being appended, so the final displayed list
/// follows this order across sources.
func orderSearchResults(_ items: [FoodItem], query: String, favoriteKeys: Set<String>) -> [FoodItem] {
    guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return items }
    func tier(of item: FoodItem) -> Int {
        if favoriteKeys.contains(item.foodKey) { return 0 }
        if isGenericFood(item) { return 1 }
        return 2
    }
    return items.enumerated()
        .sorted { (tier(of: $0.element), $0.offset) < (tier(of: $1.element), $1.offset) }
        .map(\.element)
}

/// Removes live-lookup results that duplicate foods already shown,
/// by barcode. Live items carry random UUID ids
/// (`OpenFoodFactsService` builds them with `UUID().uuidString`),
/// while bundled ids are the barcode or "name|brand", so deduping by
/// id never matched and the same product appeared twice. Items with
/// a barcode dedupe on the trimmed barcode string (including
/// duplicates among the live items themselves). Barcode-less items
/// dedupe on normalised name + brand + calories + protein: the
/// same barcode-less product twice in one response is one product,
/// while a same-name food with different calories/protein is kept
/// (assistant-chosen identity, flagged — it can only merge two
/// distinct products that share name, brand, calories and
/// protein exactly). Items whose barcode is empty/whitespace are
/// treated as barcode-less.
func dedupeLiveResults(_ live: [FoodItem], against existing: [FoodItem]) -> [FoodItem] {
    var seenBarcodes = Set(existing.compactMap { barcodeOrNil($0.barcode) })
    var seenBarcodeLess = Set(existing.filter { barcodeOrNil($0.barcode) == nil }.map(barcodeLessIdentity))
    var kept: [FoodItem] = []
    for item in live {
        if let barcode = barcodeOrNil(item.barcode) {
            guard !seenBarcodes.contains(barcode) else { continue }
            seenBarcodes.insert(barcode)
        } else {
            let identity = barcodeLessIdentity(item)
            guard !seenBarcodeLess.contains(identity) else { continue }
            seenBarcodeLess.insert(identity)
        }
        kept.append(item)
    }
    return kept
}

/// Normalised identity for a barcode-less food: lowercased,
/// whitespace-collapsed name and brand, plus the exact calories
/// and protein (the two values live lookup always carries).
private func barcodeLessIdentity(_ item: FoodItem) -> String {
    func normalised(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    return "\(normalised(item.name))|\(normalised(item.brand ?? ""))|\(item.calories)|\(item.protein)"
}

private func barcodeOrNil(_ barcode: String?) -> String? {
    guard let barcode else { return nil }
    let trimmed = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}

/// Custom foods not already present in `existing`, deduped among
/// themselves by id (two records with the same name/brand derive
/// the same id), keeping the first occurrence.
func mergeCustomFoods(_ customs: [FoodItem], into existing: [FoodItem]) -> [FoodItem] {
    var seen = Set(existing.map(\.id))
    var kept: [FoodItem] = []
    for item in customs where seen.insert(item.id).inserted {
        kept.append(item)
    }
    return kept
}

/// A macro/micro field value: blank means 0 (the schema-forced
/// storage for "not listed" on non-optional fields); a non-blank
/// value must parse to a finite number of 0 or more. Nil means
/// the text is garbage or negative and must be rejected, never
/// silently zero-filled.
func nonNegativeMacroValue(_ text: String) -> Double? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return 0 }
    guard let value = Double(trimmed), value.isFinite, value >= 0 else { return nil }
    return value
}

/// Validation message for one optional macro/micro field, or nil
/// when it is blank or a valid non-negative number.
func macroFieldError(_ text: String, fieldName: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    guard let value = Double(trimmed), value.isFinite else {
        return "\(fieldName) must be a number, or leave it blank."
    }
    guard value >= 0 else { return "\(fieldName) must be 0 or more." }
    return nil
}

/// Validation message for Quick Log, or nil when valid: trimmed
/// non-empty name, calories parsing to a value greater than 0
/// (zero and negative calories are rejected, not just unparseable
/// text), and any macro entered parsing to 0 or more (negatives
/// and garbage are errors, never silently stored as 0).
func quickLogValidationError(
    name: String,
    caloriesText: String,
    proteinText: String = "",
    carbsText: String = "",
    fatText: String = ""
) -> String? {
    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "Enter a food name."
    }
    guard let calories = Double(caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        return "Enter calories greater than 0."
    }
    guard calories > 0 else {
        return "Calories must be greater than 0."
    }
    if let error = macroFieldError(proteinText, fieldName: "Protein") { return error }
    if let error = macroFieldError(carbsText, fieldName: "Carbs") { return error }
    if let error = macroFieldError(fatText, fieldName: "Fat") { return error }
    return nil
}

/// Validation message for Custom Food, or nil when valid: trimmed
/// non-empty name, serving size greater than 0, non-empty serving
/// unit (always true with the unit picker, kept as a guard),
/// serving weight either blank or a number greater than 0
/// (invalid text and 0/negative weights are errors, never
/// silently nil or stored), calories greater than 0, and every
/// macro/micro entered parsing to 0 or more.
func customFoodValidationError(
    name: String,
    servingAmount: String,
    servingUnit: String,
    servingWeight: String,
    calories: String,
    proteinText: String = "",
    carbsText: String = "",
    fatText: String = "",
    fiberText: String = "",
    sugarText: String = "",
    sodiumText: String = ""
) -> String? {
    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "Enter a name."
    }
    guard let serving = Double(servingAmount.trimmingCharacters(in: .whitespacesAndNewlines)), serving > 0 else {
        return "Enter a serving size greater than 0."
    }
    if servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "Enter a serving unit."
    }
    let weightText = servingWeight.trimmingCharacters(in: .whitespacesAndNewlines)
    if !weightText.isEmpty {
        guard let weight = Double(weightText), weight > 0 else {
            return "Serving weight must be greater than 0, or leave it blank."
        }
    }
    guard let caloriesValue = Double(calories.trimmingCharacters(in: .whitespacesAndNewlines)), caloriesValue > 0 else {
        return "Enter calories greater than 0."
    }
    if let error = macroFieldError(proteinText, fieldName: "Protein") { return error }
    if let error = macroFieldError(carbsText, fieldName: "Carbs") { return error }
    if let error = macroFieldError(fatText, fieldName: "Fat") { return error }
    if let error = macroFieldError(fiberText, fieldName: "Fiber") { return error }
    if let error = macroFieldError(sugarText, fieldName: "Sugar") { return error }
    if let error = macroFieldError(sodiumText, fieldName: "Sodium") { return error }
    return nil
}

// MARK: - SEAM notes for the coordinator (service / model changes this file must not make)
//
// 1. OpenFoodFactsService — M-18 remainders FIXED in Patch 22
//    (this worker owns the service file in this patch):
//    b. Distinct lookup errors: `LookupError.notFound` now exists
//       (product JSON parsed but no product) separate from
//       `.unavailable` (network/HTTP failure); barcode lookup
//       says "not found" instead of conflating it.
//    c. HTTP handling: status codes are checked (2xx only) and a
//       User-Agent header ("Platon/1.0") is sent.
//    d. Numeric product codes: already handled before this patch
//       (`codeString` accepts NSNumber); codes are now also
//       trimmed, which barcode dedupe needs.
//    a. Stable live-item identity: NOT done and no longer
//       required — dedupe works on trimmed barcode plus
//       normalised name/brand/calories/protein for barcode-less
//       items, so the random UUID ids are harmless.
//    e. Macro zero-fill: narrowed — only calories/protein still
//       default to 0 when OFF omits them (structurally forced
//       because `FoodItem` stores them non-optionally; see seam
//       2). Carbs/fat/fiber/sugar/sodium stay nil. Do not "fix"
//       the comment without the model change.
// 2. FoodItem / FoodEntry macro optionality (Models.swift /
//    FoodDatabase.swift, owned by other workers): `FoodItem`
//    carbs/fat are now optional Doubles and the 34 bundled
//    entries with null carbs/fat decode (M-9). `FoodItem`
//    calories/protein and all four `FoodEntry` macros remain
//    non-optional Doubles. Until they become optional like
//    fiber/sugar/sodium, Quick Log and Custom Food must store 0
//    for blank macros, live lookup must zero-fill missing
//    calories/protein, and a custom food's blank carbs/fat read
//    as listed 0 g in Add Food. No view-layer change can
//    represent "not listed" for macros without this model change
//    (SCHEMA DECISION, flagged for the user).
