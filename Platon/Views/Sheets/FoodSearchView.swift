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
    case customFood(initialName: String, openAddFoodAfterSave: Bool)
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
    /// The in-flight live-lookup request for the current query, if
    /// any: a new query cancels it so stale requests never pile up
    /// behind typing.
    @State private var liveLookupTask: Task<Void, Never>?
    /// Session-only cache of live-lookup results by folded query:
    /// repeat searches never re-hit the network. Successes only
    /// (including empty successes); failures are never cached.
    @State private var liveLookupCache: [String: [FoodItem]] = [:]
    /// Monotonic generation of `runSearch` invocations: a detached
    /// bundled scan that finishes after a newer search started is
    /// stale and must not publish, even if its query string happens
    /// to match the current query again.
    @State private var searchGeneration = 0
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
                date: date,
                onSelect: { openFoodDetailReplacingCurrent($0) },
                onAddCustom: { navPath = foodSearchPathReplacingTop(navPath, .customFood(initialName: "", openAddFoodAfterSave: false)) }
            )
        case .aiScan:
            AIScanPage()
        case .describe:
            DescribePage(onSelect: { openFoodDetailReplacingCurrent($0) })
        case .quickLog:
            QuickLogPage(meal: meal, date: date)
        case .customFood(let initialName, let openAddFoodAfterSave):
            CustomFoodPage(
                meal: meal, date: date, initialName: initialName,
                openAddFoodAfterSave: openAddFoodAfterSave,
                onCreated: { custom in
                    // H-32 mirror (Patch 91.15): the create page
                    // is replaced by the new food's Add Food
                    // detail, so Back returns to search. The
                    // page only calls this when the flag is set
                    // (no-result search entry); the barcode
                    // entry passes the same closure but never
                    // calls it — see `saveCustomFood`.
                    navPath = foodSearchPathReplacingTop(navPath, .addFood(customFoodItem(custom)))
                }
            )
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
                        // The ONE search field (PlatonSearchField in
                        // Design.swift) — the local pill-field helper
                        // that duplicated it was removed in Patch 28.
                        // Typing still searches debounced via the
                        // onChange below; Return also runs it.
                        PlatonSearchField(placeholder: "Search foods", text: $query)
                            .onSubmit(runSearch)
                            .onChange(of: query) { _, _ in
                                justLoggedMessage = nil
                                scheduleSearch()
                            }
                        if liveLookupStatus == .unavailable {
                            Text("Live lookup unavailable — showing the built-in database only")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.faint)
                        }
                        if let justLoggedMessage {
                            Text(justLoggedMessage)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.faint)
                        }
                        if trimmedQuery.isEmpty {
                            if recentItems.isEmpty {
                                Text("Search the built-in food database, or use a tile above.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(PlatonColor.faint)
                            } else {
                                recentsList
                            }
                        } else if results.isEmpty {
                            PlatonEmptyState(message: emptyResultsMessage, systemImage: "magnifyingglass")
                            // A genuine not-found (live lookup ran
                            // and found nothing) offers the
                            // custom-food entry point, prefilled
                            // with the searched name. The same
                            // button shows when live lookup was
                            // unavailable (UM-11 / P-20
                            // DEVIATION, assistant-decided): an
                            // offline search for an absent food
                            // must not dead-end.
                            // Hydration mirror (Patch 91.15,
                            // user-directed): the create entry
                            // renders ONLY after a search with
                            // no results, in the hydration
                            // "+ Create custom ..." wording and
                            // compact-secondary construction —
                            // the reference shows its
                            // "Create custom food" button
                            // unconditionally at the top of the
                            // food pane (index.html L3790), so
                            // the gating is a deliberate
                            // deviation. The searched-name
                            // prefill is kept: the reference
                            // opens the form empty
                            // (`openCustomForm(null)`, L33186),
                            // but the native prefill is the
                            // established behaviour this button
                            // existed to preserve. The button
                            // stays hidden while live lookup is
                            // still pending: hydration has no
                            // live lookup, and offering creation
                            // before the lookup resolves would
                            // pre-empt a food the lookup was
                            // about to return.
                            if liveLookupStatus == .notFound || liveLookupStatus == .unavailable {
                                Button {
                                    pushDestination(.customFood(initialName: trimmedQuery, openAddFoodAfterSave: true))
                                } label: {
                                    Text("+ Create custom food")
                                        .frame(maxWidth: .infinity)
                                }
                                .platonCompactSecondary()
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
                .platonSheetTopChrome(title: "Add to \(meal.label)", paintsField: false)
                // Header (Patch 91.15): the system navigation
                // bar + Cancel/Custom-food toolbar pills are
                // gone. The shared `.sheet-top` chrome carries
                // the 36pt back circle (the old Cancel action,
                // `dismiss()`, verbatim — the chrome's default
                // back) + the centered title, exactly as every
                // pushed page in this flow and as the reference
                // `.sheet-top` (index.html L3750: 36px back
                // circle, centered title, trailing spacer).
                // `paintsField: false`: this page sits inside
                // the sheet, whose opaque `sheetBg` already
                // governs. The chrome is on the shared root
                // VStack, so it serves the Food and Meals tabs
                // alike; the title stays centered via the
                // chrome's 36pt trailing slot.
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
        // D10: `.foodtile` — 4-column grid, 9pt gaps, radius 16,
        // surface fill, 12/600 label, min-height 76, gap 7,
        // padding 13/4/11. Labels are the v.126 HTML labels
        // (Barcode / AI Scan / Describe / Quick Log), not
        // invented. The AI Scan subtitle line is kept (honest
        // labelling); every tile reserves it so heights match.
        HStack(spacing: 9) {
            SearchTile(title: "Barcode", systemImage: "barcode.viewfinder") { pushDestination(.barcode) }
            SearchTile(title: "AI Scan", systemImage: "camera.viewfinder", subtitle: "Not yet available") { pushDestination(.aiScan) }
            SearchTile(title: "Describe", systemImage: "text.bubble") { pushDestination(.describe) }
            SearchTile(title: "Quick Log", systemImage: "bolt.fill") { pushDestination(.quickLog) }
        }
    }

    /// Toggles the favorite state for one searchable food: the
    /// star button on a search/Describe row (see
    /// `SearchResultRow`). The favorite key is the food's own
    /// `foodKey`, so favouriting here lifts the same food in
    /// every ranked list.
    private func toggleFavorite(for item: FoodItem) {
        let key = item.foodKey
        if let record = favorites.first(where: { $0.foodKey == key }) {
            modelContext.delete(record)
        } else {
            modelContext.insert(FavoriteFood(foodKey: key))
        }
        try? modelContext.save()
    }

    /// One result row: tap the food to open Add Food (confirm
    /// screen whenever the amount/unit is not already known);
    /// a "Log" button appears only when a last-used amount exists
    /// for the food and converts exactly. The row itself is the
    /// shared `SearchResultRow` helper (UM-32), also used by
    /// Describe rows, so the two lists cannot drift.
    private func foodRow(_ item: FoodItem) -> some View {
        SearchResultRow(
            item: item,
            isFavorite: favoriteKeys.contains(item.foodKey),
            onTap: { openFoodDetail(item) },
            onToggleFavorite: { toggleFavorite(for: item) },
            quickLogServing: quickLogServing(for: item),
            onQuickLog: { serving in quickLog(item, serving: serving) }
        )
    }

    private var recentsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                // D29: the shared header is now 16/700 (verified —
                // not double-applied). Its 12pt top padding plus
                // the parent stack's 12pt gap gives the reference
                // 24pt top margin; row spacing is 10.
                // V-21: heading→first-row rendered 12 (header
                // bottom padding) + 10 (stack spacing) = 22;
                // `.foodsec` margin-bottom is 14 (source L799).
                // Compensate locally with −8 on the header —
                // the shared header is NOT changed.
                PlatonSectionHeader(title: "Recents")
                    .padding(.top, 12)
                    .padding(.bottom, -8)
                ForEach(recentItems, id: \.id) { item in
                    foodRow(item)
                }
            }
        }
    }

    private var foodResultsList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(results, id: \.id) { item in
                    foodRow(item)
                }
            }
        }
    }

    private var savedMealsList: some View {
        Group {
            if savedMeals.isEmpty {
                // D34: text-only empty pattern (16/500 faint,
                // padding 30/12/10), no icon block.
                // Patch 91.17 (Item 5): the trailing Spacer pins
                // this branch to the top. Without an expanding
                // child, the root VStack collapses to content
                // height and floats down (vertically centered)
                // in the NavigationStack's full-height area —
                // the Food tab's ScrollView expands and pins
                // its header to the top, but this short branch
                // did not, so the whole Meals tab (header +
                // picker + note) sat a third of the way down
                // the screen. The reference keeps the note
                // in-flow at the top of the pane (index.html
                // L3797–3801, `.sheet-note` 26px top margin,
                // L785). The D34 wording/padding are unchanged;
                // the populated branch already expands via its
                // ScrollView and is untouched.
                VStack {
                    Text("No saved meals yet.")
                        .font(.system(size: PlatonType.body, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(EdgeInsets(top: 30, leading: 12, bottom: 10, trailing: 12))
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(savedMeals) { meal in
                            // D30: `.librow` geometry, built
                            // locally — the shared PlatonCardRow
                            // is now the `.set-row` variant
                            // (subtitle muted 14/500), which
                            // differs on subtitle size/color.
                            // No `.lm1`/`.lm2` meta: excluded
                            // (§10), flagged. The whole row is
                            // the tap zone, as before.
                            Button {
                                mealPendingRelog = meal
                            } label: {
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
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)
                                .background(PlatonColor.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    /// Search as the user types (debounced 0.3s), so results appear
    /// without waiting for the Return key and the live lookup is not
    /// fired on every keystroke. A new keystroke also retires the
    /// previous query's live lookup immediately: its request must
    /// not keep running behind typing.
    private func scheduleSearch() {
        searchTask?.cancel()
        liveLookupTask?.cancel()
        liveLookupTask = nil
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            runSearch()
        }
    }

    /// Runs the search for the current query. SPEED-FIRST: the
    /// bundled scan runs off the main thread and the results
    /// publish the moment it returns; live lookup never blocks
    /// either — it merges in afterward, or not at all.
    private func runSearch() {
        // Reset the live-lookup status on EVERY new query, so a
        // failure banner never sticks across queries.
        liveLookupStatus = .idle
        let searched = trimmedQuery
        // A lookup started for an earlier query is retired: its
        // request must not keep running, and its results must not
        // land on this query.
        liveLookupTask?.cancel()
        liveLookupTask = nil
        searchGeneration += 1
        let generation = searchGeneration
        guard !searched.isEmpty else {
            // An empty query shows recents/hint text, never the
            // results list: no scan, no lookup.
            results = []
            return
        }
        let favoriteSet = Set(favoriteKeys)
        let often = oftenLoggedNames
        // Custom foods live in SwiftData, not the bundled database:
        // snapshot them on the main thread (small N) so the detached
        // scan below never touches @Query state.
        let customsSnapshot = customFoods.map { customFoodItem($0) }
        // The bundled scan (23k items + sort) runs detached, off
        // the main thread: typing must never wait on filtering.
        // The `await` suspends without blocking; publishing back
        // to `results` resumes on the main actor. The generation
        // guard discards scans overtaken by a newer search.
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                FoodDatabase.search(searched, favorites: favoriteSet, oftenLogged: often)
            }.value
            guard generation == searchGeneration, searched == trimmedQuery else { return }
            // Merge the custom foods matching the query so foods
            // the user created are findable again instead of
            // write-only. Their position comes from the ranking
            // order below, not from being merged in front: custom
            // foods must not outrank favorites. Exact-duplicate
            // custom records merge once; distinct records sharing
            // a name/brand are all kept (see `mergeCustomFoods`).
            // Matching is folded like the bundled search, so
            // diacritics do not hide a custom food.
            let q = normalizedSearchText(searched)
            let customs = customsSnapshot
                .filter {
                    normalizedSearchText($0.name).contains(q)
                        || normalizedSearchText($0.brand ?? "").contains(q)
                }
            let newCustoms = mergeCustomFoods(customs, into: found)
            results = orderSearchResults(found + newCustoms, query: searched, favoriteKeys: favoriteSet)
            startLiveLookup(for: searched, favorites: favoriteSet)
        }
    }

    /// Fires the live Open Food Facts lookup for one query. The
    /// bundled results are already on screen: this only ever ADDS
    /// live items afterward, and a failure only sets the honest
    /// fallback message, never fabricates results. The request is
    /// cancellable (a new query retires it) and its results are
    /// cached per query for the session, so a repeat search never
    /// re-hits the network.
    private func startLiveLookup(for searchedQuery: String, favorites favoriteSet: Set<String>) {
        let cacheKey = normalizedSearchText(searchedQuery)
        // Cache hit: merge immediately, no network, no pending flicker.
        if let cached = liveLookupCache[cacheKey] {
            applyLiveResults(cached, for: searchedQuery, favorites: favoriteSet)
            return
        }
        liveLookupStatus = .pending
        liveLookupTask = Task {
            let live = await OpenFoodFactsService.search(searchedQuery)
            // Retired (a newer query cancelled this task) or stale
            // (the query moved on): never touch this query's list.
            guard !Task.isCancelled, searchedQuery == trimmedQuery else { return }
            switch live {
            case .success(let items):
                // Cache successes only, including empty successes
                // (a known miss stays a known miss for the session);
                // failures are never cached, so a retry can succeed.
                liveLookupCache[cacheKey] = items
                applyLiveResults(items, for: searchedQuery, favorites: favoriteSet)
            case .failure:
                liveLookupStatus = .unavailable
            }
        }
    }

    /// Merges live-lookup items into the current results: dedupe
    /// against what is already shown, then re-apply the user's
    /// ranking order so live generics and favorites tier with
    /// bundled results. Within a tier the existing order is
    /// preserved, so bundled results stay ahead of live ones.
    /// "Not found" (the lookup succeeded but returned nothing) is
    /// only meaningful when nothing else matched; a successful
    /// merge leaves no stale pending status.
    private func applyLiveResults(_ items: [FoodItem], for searchedQuery: String, favorites favoriteSet: Set<String>) {
        guard searchedQuery == trimmedQuery else { return }
        if items.isEmpty {
            liveLookupStatus = results.isEmpty ? .notFound : .idle
            return
        }
        let deduped = dedupeLiveResults(items, against: results)
        results = orderSearchResults(results + deduped, query: searchedQuery, favoriteKeys: favoriteSet)
        liveLookupStatus = .idle
    }
}

/// One search/Describe result row: the ONE shared row helper
/// for this file (UM-32, Patch 31), used by both `foodRow` and
/// the Describe rows, so the two lists cannot drift apart.
///
/// Tap precedence (UH-4): the star is a real Button inside
/// the icon tile (a 24×24 badge, see below) and a SIBLING of
/// the row-tap Button, never nested inside it. A star tap
/// toggles the favorite and never opens Add Food; a tap
/// anywhere else on the row opens Add Food and never toggles
/// the star. The optional Log button is a third sibling
/// control with the same precedence. The star is always shown
/// (filled, surface-3 when not a favorite, link when it is).
/// Device confirmation of the precedence remains outstanding.
/// Full-width tap zone (UM-7): the row-tap label fills the
/// card width, so tapping the middle/right of a row opens Add
/// Food; only the star and Log controls keep their own taps.
/// One search/Describe result row: the ONE shared row helper
/// for this file (UM-32, Patch 31), used by both `foodRow` and
/// the Describe rows, so the two lists cannot drift apart.
///
/// D11 rebuild (V-12, Patch 67): `.foodrow` geometry +
/// two-sided layout — surface fill, radius 18, padding
/// 11/12/11/8; 44x44 radius-13 foodicon with the 24x24
/// `.favbtn` badge INSIDE it (absolute −9px, surface circle,
/// 13px filled star, surface-3 off / link on); name 16/600,
/// brand-only subline 12/500 faint; right meta 14/600 tabular
/// + 12/500 faint; 24x24 radio circle, 2px faint border.
/// Text-to-meta gap is 10 (`.foodmain` gap 10). The star is a
/// badge on the icon in the reference, and here too — the
/// leading-sibling control is gone, tap precedence preserved
/// (badge Button is a sibling of the row-tap Button, inside
/// the icon tile). The subline is brand-only, empty when
/// unbranded, never the source.
///
/// Tap precedence (UH-4): the star is a real Button inside
/// the icon tile and a SIBLING of the row-tap Button, never
/// nested inside it. A star tap toggles the favorite and never
/// opens Add Food; a tap anywhere else on the row opens Add
/// Food and never toggles the star. The optional Log button is
/// a third sibling control with the same precedence. The star
/// is always shown (filled, surface-3 when not a favorite,
/// link when it is). Device confirmation of the precedence
/// remains outstanding.
private struct SearchResultRow: View {
    var item: FoodItem
    var isFavorite: Bool
    var onTap: () -> Void
    var onToggleFavorite: () -> Void
    /// Last-used serving for the one-tap Log button, or nil
    /// when no Log button applies (Describe rows).
    var quickLogServing: LastUsedServing? = nil
    var onQuickLog: ((LastUsedServing) -> Void)? = nil

    /// Brand-only subline (V-09/V-12): `food.brand`, empty
    /// when unbranded, never the source.
    private var sublineText: String {
        item.brand ?? ""
    }

    var body: some View {
        HStack(spacing: 8) {
            // `.foodicon`: 44x44, radius 13, `--bg` fill, muted
            // glyph, with the `.favbtn` badge INSIDE it (V-12):
            // absolute top/left −9px, 24x24 surface circle,
            // 13px filled star, surface-3 when off, link when on
            // (`.foodicon .favbtn`, source L801; base colour
            // L770–774; the 13px size is the nested rule — the
            // 17px SVG is constrained by it). The SF fork.knife
            // stands in for the reference cloche SVG (no cloche
            // SF Symbol exists) — glyph rendering is device-only.
            // The badge Button sits in this tile, a sibling of
            // the row-tap Button below, never nested in it.
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 13)
                    .fill(PlatonColor.bg)
                    .frame(width: 44, height: 44)
                Image(systemName: "fork.knife")
                    .font(.system(size: 22))
                    .foregroundStyle(PlatonColor.muted)
                Button(action: onToggleFavorite) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(isFavorite ? PlatonColor.accent : PlatonColor.surface3)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(PlatonColor.surface))
                        .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFavorite ? "Unstar \(item.name)" : "Star \(item.name)")
                .offset(x: -9, y: -9)
            }
            Button(action: onTap) {
                // `.foodmain`: text-to-meta gap 10 (source
                // L775–778); the outer HStack keeps the
                // `.foodrow` gap of 8.
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(2)
                        if !sublineText.isEmpty {
                            Text(sublineText)
                                .font(.system(size: PlatonType.footnote, weight: .medium))
                                .foregroundStyle(PlatonColor.faint)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(item.calories.cleanNumber) Cal • \(item.protein.cleanNumber) P")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(1)
                        Text("\(item.serving.cleanNumber) \(item.servingUnit)")
                            .font(.system(size: PlatonType.footnote, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Decorative radio circle (reference: non-interactive).
            Circle()
                .strokeBorder(PlatonColor.faint, lineWidth: 2)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            if let quickLogServing, let onQuickLog {
                Button("Log") { onQuickLog(quickLogServing) }
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .accessibilityLabel("Log \(item.name), \(quickLogServing.amount.cleanNumber) \(quickLogServing.unit)")
            }
        }
        .padding(.top, 11)
        .padding(.trailing, 12)
        .padding(.bottom, 11)
        .padding(.leading, 8)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct SearchTile: View {
    let title: String
    let systemImage: String
    var subtitle: String? = nil
    let action: () -> Void

    var body: some View {
        // `.foodtile`: radius 16, surface fill, 12/600 label,
        // min-height 76, gap 7, padding 13/4/11. Every tile
        // reserves the subtitle line (blank when there is no
        // subtitle) so the AI Scan tile is no taller than the
        // others. The 22pt icon stands in for the reference
        // 22x22 stroke-2 SVG glyphs — device-only.
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: systemImage).font(.system(size: 22))
                Text(title).font(.system(size: PlatonType.footnote, weight: .semibold))
                Text(subtitle ?? " ")
                    .font(.system(size: PlatonType.micro))
                    .foregroundStyle(PlatonColor.faint)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 13)
            .padding(.horizontal, 4)
            .padding(.bottom, 11)
            .frame(minHeight: 76)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

// PATCH28: the local pill search field that duplicated
// `PlatonSearchField` (Design.swift) is deleted. Both search
// affordances in this file (food search, Describe) use the
// shared field directly; no second search-field style exists
// in this file.

// MARK: - Barcode

private struct BarcodePage: View {
    var meal: Meal
    var date: Date
    var onSelect: (FoodItem) -> Void
    /// Opens the custom-food page in the parent (for a barcode
    /// the live lookup genuinely did not find), replacing this
    /// page on the stack. Nil when the parent offers no such path.
    var onAddCustom: (() -> Void)? = nil

    @State private var barcode = ""
    @State private var message: String?
    @State private var found: FoodItem?
    @State private var barcodeNotFound = false
    @State private var scanning = true
    @State private var scanSession = 0
    @State private var cameraDenied = false
    /// Live-lookup in progress (UN-2g): the Look up button is
    /// disabled and a progress indicator shows while the
    /// network lookup runs, and a second tap cannot fire a
    /// duplicate lookup.
    @State private var isLookingUp = false

    var body: some View {
        // Scroll container (UN-2m): the 260pt scanner plus the
        // fields must work at the largest accessibility size.
        // No field background: this page is pushed inside the
        // sheet flow, whose opaque sheet background governs
        // (the chrome wrapper does not repaint it).
        // No Cancel toolbar item (UM-22): pushed page, the
        // chrome bar's back circle is the exit.
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Target meal/date restated (UN-2k), as Add Food
                // does: this page logs into the meal/day the
                // search was opened for.
                Text("Logging to \(meal.label) · \(date, style: .date)")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.faint)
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
                    // D20: aspect 4/3, radius 18, black
                    // background, guide-box overlay (below).
                    .frame(maxWidth: .infinity)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(BarcodeGuideOverlay())
                    Text("Point the camera at the barcode.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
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
                Text("Or type or paste the barcode digits:")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                // `.scanrow`: `.pinput.grow` barcode input + a
                // `.mealpick` Look up button (surface, radius
                // 10, link 700, padding 10/14; gap 9 — the
                // `.scanrow` override governs over surface-2).
                // The input is the grow variant — full width,
                // left-aligned — so it is composed here from the
                // quoted values rather than the fixed-84pt
                // PlatonPInput. Code39 barcodes carry letters,
                // so the keyboard must accept letters, not digits
                // only; no autocapitalisation/correction.
                HStack(spacing: 9) {
                    TextField("", text: $barcode, prompt: Text("Barcode digits").foregroundStyle(PlatonColor.faint))
                        .keyboardType(.default)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .foregroundStyle(PlatonColor.accent)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Button("Look up") { lookUp() }
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .foregroundStyle(PlatonColor.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .opacity(barcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLookingUp ? 0.45 : 1)
                        .disabled(barcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLookingUp)
                }
                if isLookingUp {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Looking up…")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.faint)
                    }
                }
                if let message {
                    Text(message)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.faint)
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
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .platonSheetTopChrome(title: "Barcode", paintsField: false)
    }

    private func lookUp() {
        // Trim the entered code, and look it up through
        // FoodDatabase.lookupBarcode (which trims and compares
        // against stored barcodes) instead of scanning the whole
        // database inline. The live fallback receives the trimmed
        // code, and the service now distinguishes "not found"
        // from "unavailable", so each gets its own message.
        // Double-tap safe (UN-2g): a lookup already running
        // cannot be started again.
        guard !isLookingUp else { return }
        let code = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        if let bundled = FoodDatabase.lookupBarcode(code) {
            found = bundled
            message = nil
            barcodeNotFound = false
            return
        }
        isLookingUp = true
        // @MainActor Task (Patch 91.17, Item 12 — barcode crash):
        // this lookup runs from TWO contexts with different
        // actor isolation. The manual "Look up" button runs on
        // the main actor, so a plain Task inherited it and its
        // post-await @State writes were safe. The CAMERA callback
        // arrives through the AVFoundation delegate closure
        // (`BarcodeScannerView.Coordinator`, a nonisolated
        // NSObject) on DispatchQueue.main — the main THREAD,
        // but not the MainActor — so a plain Task inherited NO
        // actor, resumed on the global executor after the
        // network await, and mutated @State (`found`, `message`,
        // `barcodeNotFound`, `isLookingUp`) off the main actor:
        // the crash on scan, for any barcode missing from the
        // bundled database (the bundled-hit path above returns
        // synchronously and never enters this Task). The
        // @MainActor Task hops back to the main actor after the
        // await, so every write below runs where SwiftUI state
        // must run. The lookup itself, the scanner UI, the
        // camera permission flow, and the dismiss-once/stop
        // semantics are unchanged; duplicate callbacks were
        // already impossible (`didReport` in the coordinator +
        // the `isLookingUp` guard above).
        Task { @MainActor in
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
            isLookingUp = false
        }
    }
}

/// D20 guide box (V-16, Patch 67): `.scanguide` inset
/// `24% 11%` means 24% top/bottom, 11% left/right → left
/// 11%, width 78%, top 24%, height 52% (landscape box; the
/// axes were swapped before this fix). 2.5pt white .92
/// border, radius 14, with 30% dimming around it.
/// SwiftUI shadows have no spread, so the dimming is an
/// even-odd cutout fill instead of the reference
/// `box-shadow: 0 0 0 999px rgba(0,0,0,.30)` (flagged
/// approximation). Camera-preview rendering itself is
/// device-only.
private struct BarcodeGuideOverlay: View {
    var body: some View {
        GeometryReader { geo in
            let guide = CGRect(
                x: geo.size.width * 0.11,
                y: geo.size.height * 0.24,
                width: geo.size.width * 0.78,
                height: geo.size.height * 0.52
            )
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    path.addRoundedRect(in: guide, cornerSize: CGSize(width: 14, height: 14))
                }
                .fill(Color.black.opacity(0.30), style: FillStyle(eoFill: true))
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.white.opacity(0.92), lineWidth: 2.5)
                    .frame(width: guide.width, height: guide.height)
                    .position(x: guide.midX, y: guide.midY)
            }
        }
        .allowsHitTesting(false)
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
    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("AI Scan is not yet available — on-device only.")
                .font(.system(size: PlatonType.title3, weight: .semibold))
            Text("Photo-based food recognition is not available yet. When it arrives it will run on-device only — no photos will leave the device. Use search, barcode entry, or Quick Log instead.")
                .font(.system(size: PlatonType.body))
            Spacer()
        }
        .padding(PlatonLayout.margin)
        .platonSheetTopChrome(title: "AI Scan", paintsField: false)
        // No Close toolbar item (UM-22): pushed page, the
        // chrome bar's back circle returns to search.
    }
}

private struct DescribePage: View {
    var onSelect: (FoodItem) -> Void

    @Environment(\.modelContext) private var modelContext
    @Query private var favorites: [FavoriteFood]
    @Query private var customFoods: [CustomFood]
    @State private var description = ""
    @State private var results: [FoodItem] = []
    @State private var didSearch = false
    /// Debounce for search-as-you-type (see the textarea below).
    @State private var searchTask: Task<Void, Never>?

    /// Star toggle for a Describe row, mirroring
    /// `FoodSearchView.toggleFavorite(for:)` (this page is a
    /// separate struct with its own context/query).
    private func toggleFavorite(for item: FoodItem) {
        let key = item.foodKey
        if let record = favorites.first(where: { $0.foodKey == key }) {
            modelContext.delete(record)
        } else {
            modelContext.insert(FavoriteFood(foodKey: key))
        }
        try? modelContext.save()
    }

    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            // `.describebar` (D21): label + textarea, NO Search
            // button — typing searches (debounced 0.3s, like the
            // main search); the results list stays. The textarea
            // height (96pt, ~3 lines) is assistant-chosen: no
            // reference height is quoted (flagged).
            VStack(alignment: .leading, spacing: 8) {
                Text("Describe what you ate — matches come from the food database only.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $description)
                        .font(.system(size: PlatonType.body))
                        .foregroundStyle(PlatonColor.text)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(minHeight: 96)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    if description.isEmpty {
                        Text("e.g. two eggs and toast")
                            .font(.system(size: PlatonType.body))
                            .foregroundStyle(PlatonColor.faint)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
            }
            .onChange(of: description) { _, newValue in
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    results = []
                    didSearch = false
                    return
                }
                searchTask?.cancel()
                searchTask = Task {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled else { return }
                    search()
                }
            }
            if didSearch && results.isEmpty && !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No foods matched all those words. Try fewer words.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.faint)
            }
            // Shared `SearchResultRow` (UM-32): the same row
            // helper the main search list uses — star badge, name,
            // brand-only subline — with the same tap
            // precedence (UH-4) and full-width tap zone (UM-7).
            // There is no quick-Log button here (rows open Add
            // Food). Ranking and row content are unchanged.
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(results, id: \.id) { item in
                        SearchResultRow(
                            item: item,
                            isFavorite: favoriteKeys.contains(item.foodKey),
                            onTap: {
                                // No dismiss here: the parent replaces
                                // this page with Add Food on the stack.
                                onSelect(item)
                            },
                            onToggleFavorite: { toggleFavorite(for: item) }
                        )
                    }
                }
            }
            Spacer()
        }
        .padding(PlatonLayout.margin)
        .platonSheetTopChrome(title: "Describe", paintsField: false)
        // No Cancel toolbar item (UM-22): pushed page, the
        // chrome bar's back circle returns to search.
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
    /// Focus for the Add Food keyboard pattern (UM-9): the
    /// keyboard Done button resigns whichever field is focused.
    @FocusState private var fieldFocused: Bool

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
        // ScrollView (UM-9): Quick Log previously could not
        // scroll, so the keyboard could cover the Log button
        // and lower fields. Keyboard Done toolbar + interactive
        // dismissal copied from Add Food. No field background:
        // pushed inside the sheet flow. No Cancel toolbar item
        // (UM-22): pushed page, the chrome bar's back circle is
        // the exit.
        ScrollView {
            VStack(spacing: PlatonLayout.gap) {
                // Target meal/date restated (UN-2k), as Add Food
                // does.
                Text("Logging to \(meal.label) · \(date, style: .date)")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.faint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PlatonTextInput(placeholder: "Food name", text: $name)
                    .focused($fieldFocused)
                PlatonTextInput(placeholder: "Calories (required)", text: $caloriesText, keyboardType: .decimalPad)
                    .focused($fieldFocused)
                PlatonTextInput(placeholder: "Protein (g)", text: $proteinText, keyboardType: .decimalPad)
                    .focused($fieldFocused)
                PlatonTextInput(placeholder: "Carbs (g)", text: $carbsText, keyboardType: .decimalPad)
                    .focused($fieldFocused)
                PlatonTextInput(placeholder: "Fat (g)", text: $fatText, keyboardType: .decimalPad)
                    .focused($fieldFocused)
                if let message = quickLogErrorMessage {
                    Text(message)
                        .font(.system(size: PlatonType.sub, weight: .semibold))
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
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        .platonSheetTopChrome(title: "Quick Log", paintsField: false)
        // No keyboard Done toolbar (Patch 91.7, user-directed):
        // the keyboard dismisses by scroll-drag, tapping another
        // field, the back circle, or the Log button.
    }
}

private struct CustomFoodPage: View {
    var meal: Meal
    var date: Date
    /// Name prefilled when opened from a not-found search; empty
    /// for the barcode path (the toolbar path was removed in
    /// Patch 91.15).
    var initialName: String = ""
    /// No-result-search entry only (Patch 91.15, H-32 mirror):
    /// "Save" continues to the new food's Add Food detail
    /// instead of dismissing. The barcode entry leaves this
    /// false and dismisses as before.
    var openAddFoodAfterSave: Bool = false
    /// H-32 replacement for the no-result entry: called with
    /// the inserted record instead of dismissing, when
    /// `openAddFoodAfterSave` is set and the save did not
    /// already log an entry. Always supplied by the parent;
    /// never called when the flag is false.
    var onCreated: ((CustomFood) -> Void)? = nil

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
    /// Focus for the Add Food keyboard pattern (UM-9).
    @FocusState private var fieldFocused: Bool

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
                // Target meal/date restated (UN-2k), as Add Food does.
                Text("Logging to \(meal.label) · \(date, style: .date)")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.faint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PlatonTextInput(placeholder: "Name", text: $name).focused($fieldFocused)
                PlatonTextInput(placeholder: "Brand", text: $brand).focused($fieldFocused)
                PlatonTextInput(placeholder: "Serving size", text: $servingAmount, keyboardType: .decimalPad).focused($fieldFocused)
                // `.prow`-style unit row (D19): surface fill,
                // radius 18, padding 14/16, 16/600 label; the unit
                // picker is a menu styled as a `.punit` pill
                // (PlatonUnitPill as the picker's label — the pill
                // itself is a label, not a picker, so the picker
                // is composed around it; menu rendering of the
                // pill label is device-only).
                HStack {
                    Text("Serving unit")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Picker(selection: $servingUnit) {
                        ForEach(unitOptions, id: \.self) { unit in
                            Text(unit).tag(unit)
                        }
                    } label: {
                        PlatonUnitPill(text: servingUnit)
                    }
                    .pickerStyle(.menu)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                PlatonTextInput(placeholder: "Serving weight in grams (leave blank if not listed)", text: $servingWeight, keyboardType: .decimalPad).focused($fieldFocused)
                Text("Serving weight is never guessed. Leave it blank when it is not listed.")
                    .font(.system(size: PlatonType.sub, weight: .medium)).foregroundStyle(PlatonColor.muted)
                PlatonTextInput(placeholder: "Calories", text: $calories, keyboardType: .decimalPad).focused($fieldFocused)
                PlatonTextInput(placeholder: "Protein (g)", text: $protein, keyboardType: .decimalPad).focused($fieldFocused)
                PlatonTextInput(placeholder: "Carbs (g)", text: $carbs, keyboardType: .decimalPad).focused($fieldFocused)
                PlatonTextInput(placeholder: "Fat (g)", text: $fat, keyboardType: .decimalPad).focused($fieldFocused)
                PlatonTextInput(placeholder: "Fiber (g)", text: $fiber, keyboardType: .decimalPad).focused($fieldFocused)
                PlatonTextInput(placeholder: "Sugar (g)", text: $sugar, keyboardType: .decimalPad).focused($fieldFocused)
                PlatonTextInput(placeholder: "Sodium (mg)", text: $sodium, keyboardType: .decimalPad).focused($fieldFocused)
                if isDuplicateCustomFood {
                    Text("A custom food with this name and brand already exists. Find it in search instead of creating a duplicate.")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.danger)
                }
                if let message = customFoodErrorMessage {
                    Text(message)
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.danger)
                }
                // "Save" keeps the food for later without
                // logging it; "Save & log" is the previous
                // behaviour (record + entry). Both validate
                // identically. From the no-result search entry
                // (Patch 91.15, H-32 mirror), "Save" continues
                // to the new food's Add Food detail instead of
                // dismissing — see `saveCustomFood`; "Save &
                // log" still dismisses, since it already logged.
                Button("Save") { saveCustomFood(logEntry: false) }
                    .platonSecondary()
                    .disabled(customFoodErrorMessage != nil || isDuplicateCustomFood)
                Button("Save & log") { saveCustomFood(logEntry: true) }
                    .platonPrimary()
                    .disabled(customFoodErrorMessage != nil || isDuplicateCustomFood)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        .platonSheetTopChrome(title: "Custom food", paintsField: false)
        // No Cancel item (UM-22): pushed page, the chrome bar's
        // back circle is the exit. No keyboard Done toolbar
        // (Patch 91.7, user-directed): the keyboard dismisses by
        // scroll-drag, tapping another field, the back circle,
        // or the Save buttons.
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
    /// custom food in search ranking. When `openAddFoodAfterSave`
    /// is set, a non-logging save reports the record through
    /// `onCreated` instead of dismissing (H-32 mirror, Patch
    /// 91.15); a logging save always dismisses.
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
        // H-32 mirror (Patch 91.15): from the no-result search
        // entry, a non-logging save hands the record to
        // `onCreated` instead of dismissing, so the parent
        // replaces this page with the Add Food detail (Back
        // returns to search) — the food equivalent of
        // hydration's create → detail page. A logging save
        // always dismisses: the entry already exists, and
        // opening the detail next would risk a double log.
        // The barcode entry never sets the flag, so it
        // dismisses exactly as before.
        if !logEntry, openAddFoodAfterSave, let onCreated {
            onCreated(custom)
        } else {
            dismiss()
        }
    }
}

// MARK: - Pure helpers (unit-tested in NutritionHydrationTests.swift)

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

/// Custom foods not already present in `existing`, deduped
/// among themselves ONLY when every stored field matches
/// (SN-3a): `FoodItem.id` is derived from barcode or
/// "name|brand", so two distinct barcode-less custom foods
/// sharing a name and brand derive the same id and used to
/// collapse to the first. The merge key here is the whole
/// `FoodItem` value (all fields, via `Hashable`), so distinct
/// records differing in any field — serving, calories,
/// brand, barcode — are all kept, and only exact duplicates
/// merge. A custom whose id already appears in `existing`
/// (bundled) is still excluded. True record identity would
/// need a stored id on `CustomFood` (a Models.swift change,
/// out of scope here); two records identical in every field
/// are indistinguishable rows in any case.
func mergeCustomFoods(_ customs: [FoodItem], into existing: [FoodItem]) -> [FoodItem] {
    let existingIDs = Set(existing.map(\.id))
    var seen: Set<FoodItem> = []
    var kept: [FoodItem] = []
    for item in customs where !existingIDs.contains(item.id) {
        if seen.insert(item).inserted {
            kept.append(item)
        }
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
