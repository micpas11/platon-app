import SwiftUI
import SwiftData
import UIKit

enum FoodSearchTab: String, CaseIterable {
    case food
    case meals
    // Patch 345 (user, Dec 20): Recipes is its own tab in Add
    // Food, beside Food and Meals, like the reference.
    case recipes

    var label: String {
        switch self {
        case .food: return "Food"
        case .meals: return "Meals"
        case .recipes: return "Recipes"
        }
    }
}

/// The food/drink list filter (Patch 116, F53). The dead
/// "Smart" label + filter icon on the paired-foods header
/// became the Menu this enum backs. Shared with the beverage
/// picker (`BeverageSearchView`, HydrationView.swift), which
/// offers the same four options with the same meanings.
/// Session @State only — never persisted (flagged choice:
/// the filter resets to Smart every time the sheet opens).
enum FoodSearchFilter: String, CaseIterable {
    case smart
    case favorites
    case custom
    case all

    var label: String {
        switch self {
        case .smart: return "Smart"
        case .favorites: return "Favorites"
        case .custom: return "Custom"
        case .all: return "All"
        }
    }

    /// The Menu row icon, as in the user's reference
    /// screenshots: sparkles, star, grid, list.
    var systemImage: String {
        switch self {
        case .smart: return "sparkles"
        case .favorites: return "star"
        case .custom: return "square.grid.2x2"
        case .all: return "list.bullet"
        }
    }

    /// Whether `item` passes this filter. Smart and All pass
    /// everything: Smart keeps the ranked ordering, and All
    /// is the same rows in plain alphabetical order (the sort
    /// lives at each list's render/compute site, Patch 280
    /// D22). Favorites keeps only foods whose key is starred;
    /// Custom keeps only user-created foods — source "Custom food", which
    /// no bundled row carries, so the two sets never overlap
    /// by construction.
    func passes(_ item: FoodItem, favorites: Set<String>) -> Bool {
        switch self {
        case .smart, .all:
            return true
        case .favorites:
            // Patch 206 (F180): legacy/padded stored keys count.
            return favorites.contains { foodKeysAreEquivalent($0, item.foodKey) }
        case .custom:
            return item.source == "Custom food"
        }
    }

    /// Drink-picker version of `passes` (Patch 117): favorites
    /// are name-keyed stars, Custom is the custom-drink flag.
    func passesDrink(name: String, isCustom: Bool, favorites: Set<String>) -> Bool {
        switch self {
        case .smart, .all:
            return true
        case .favorites:
            // Patch 280 (D22): folded match, same as starring.
            return favorites.contains { drinkNamesMatchFolded($0, name) }
        case .custom:
            return isCustom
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
/// Patch 345: the Recipes tab is back as its own tab (user,
/// Dec 20), now that recipes actually arrive by CSV import and
/// the Nutrition Recipes page can log them. It lists stored
/// recipes with per-serving Cal/protein; tapping one opens the
/// shared Log Recipe page. Creating/editing recipes in-app is
/// still not a feature, and the empty state says so plainly.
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
    case quickLog
    case customFood(initialName: String, openAddFoodAfterSave: Bool, prefill: LabelPrefill?)
    case addFood(FoodItem)
    /// Patch 92 (C): the multi-log summary for the session-only
    /// selection queue. No payload: the queue lives in
    /// `FoodSearchView` state, so the summary reads it live.
    case itemLog
    /// Patch 92 (E): a saved meal opened for review + logging,
    /// by persistent id (the @Model object itself is looked up
    /// from the parent's @Query, mirroring NutritionView's
    /// `.renameMeal(PersistentIdentifier)`).
    case addMeal(PersistentIdentifier)
    /// Patch 345: a recipe opened for servings + logging from
    /// the Recipes tab, by persistent id.
    case addRecipe(PersistentIdentifier)
    /// Patch 92 (E pencil): the shared saved-meal editor,
    /// prefilled with an existing meal, by persistent id.
    case editSavedMeal(PersistentIdentifier)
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

/// Patch 243: what the scanner hands back on dismissal.
enum ScannerHandoff {
    case select(FoodItem)
    case addCustom(LabelPrefill)
    /// Patch 416: meal-photo foods kept in the scanner,
    /// priced into the Item Log review on dismissal.
    case mealEstimate([String])
}

/// Patch 363: thread-safe one-way cancel flag shared with
/// the detached bundled search.
final class SearchCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

struct FoodSearchView: View {
    var meal: Meal
    var date: Date = Date()
    /// Pick mode (Patch 92.1, F4): when set, this sheet picks
    /// foods INTO a meal under construction instead of logging
    /// them. The queue flow is the picker: circles queue,
    /// the summary's final button calls this with the queued
    /// portions (instead of logging), and the sheet dismisses.
    /// Nil (the default) is the normal log flow. The Meals tab
    /// is hidden in pick mode — saved meals cannot be picked.
    var onPickItems: (([QueuedFood]) -> Void)? = nil
    /// Patch 323: called with the meal a successful log landed
    /// in, just before this sheet dismisses, so Nutrition can
    /// expand that meal section on return. Nil in pick mode
    /// and for callers that do not show meal sections. Never
    /// called on cancel or a failed save.
    var onLogged: ((Meal) -> Void)? = nil
    /// Patch 570 (#15/#14): true when this search is PUSHED
    /// inside a host stack (the saved-meal editor's food
    /// picker) instead of presented as its own sheet. The
    /// root exit is then a back chevron that pops to the
    /// editor; as a sheet root it is X/Cancel. Everything
    /// else — its own stack and destinations — is
    /// identical either way.
    var isPushed: Bool = false
    /// Patch 570 (#15): explicit one-level exit for the
    /// pushed picker (root back + pick summary), clearing
    /// only the editor's picker binding — `dismiss()` can
    /// clear the outer destination too (Patch 402). Nil
    /// as a sheet: `dismiss()` dismisses the sheet.
    var onExit: (() -> Void)? = nil

    private func exitSearch() {
        if let onExit { onExit() } else { dismiss() }
    }

    /// True while this sheet is picking foods for a meal
    /// under construction (see `onPickItems`).
    private var isPickMode: Bool { onPickItems != nil }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var favorites: [FavoriteFood]
    // Patch 469 (user, Dec 22, 2026): newest saved meal at
    // the top, not alphabetical/insertion order.
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var savedMeals: [SavedMeal]
    @Query(sort: \Recipe.name) private var recipes: [Recipe]
    @Query private var customFoods: [CustomFood]
    @Query(sort: \FoodEntry.date, order: .reverse) private var recentEntries: [FoodEntry]

    @State private var tab: FoodSearchTab = .food
    /// The active list filter (Patch 116, F53). Default Smart
    /// (ranked, unfiltered). Session-only: it resets every
    /// time this sheet opens and is never persisted (flagged).
    /// Patch 283: it applies to the browse lists AND typed
    /// search results, reversing Patch 121 (F58).
    @State private var listFilter: FoodSearchFilter = .smart
    /// Patch 120 (N-08): the Smart Suggestions switch, shared
    /// with Nutrition's Display Settings (same @AppStorage key).
    /// OFF hides the Often-logged section entirely.
    @AppStorage("nutrition.display.smartSuggestions") private var showSmartSuggestions = true
    @State private var query = ""
    @State private var results: [FoodItem] = []
    @State private var searchTask: Task<Void, Never>?
    /// Patch 363: cancel flag for the in-flight bundled
    /// search, so a new keystroke stops the work itself, not
    /// just the debounce — stale searches used to run to
    /// completion behind the database lock, queueing the
    /// current query behind them. (A detached task does not
    /// inherit the outer task's cancellation, hence a flag.)
    @State private var searchCancelFlag: SearchCancelFlag?
    /// Patch 120 (N-18): the inline Describe bar's state. The
    /// pushed Describe page is gone; the bar lives on this root
    /// page below the tiles. Patch 335: Describe is a meal
    /// estimate, not a search — the typed meal is parsed into
    /// items with portions, each matched against the on-device
    /// database, and the result opens the Item Log review
    /// (totals, editable portions, meal picker) before anything
    /// logs. No microphone (Patch 334), no server: parsing and
    /// matching run entirely on this device.
    @State private var describeExpanded = false
    @State private var describeText = ""
    /// True while a meal estimate is being matched.
    @State private var describeEstimating = false
    /// Plain-language outcome shown under the bar when an
    /// estimate matched nothing (partial matches are named on
    /// the review page instead).
    @State private var describeEstimateMessage: String?
    /// Components of the last estimate that matched no food,
    /// carried into the review page so they are never silently
    /// dropped. Cleared with the queue.
    @State private var describeUnmatched: [String] = []
    /// True when the queue holds a Describe estimate, so the
    /// review page says the items are estimated and to check
    /// them. Cleared with the queue.
    @State private var queueIsDescribeEstimate = false
    /// Monotonic generation of `runSearch` invocations: a detached
    /// bundled scan that finishes after a newer search started is
    /// stale and must not publish, even if its query string happens
    /// to match the current query again.
    @State private var searchGeneration = 0
    /// Patch 280 (N5): true from keystroke until the local search
    /// for the current query lands. Old rows stay visible (Patch
    /// 120.2, user call) but untappable, and the empty state
    /// shows Searching instead of a premature No Results.
    @State private var isSearchPending = false
    /// Patch 208: live Open Food Facts results for the current
    /// query, ranked and guarded by `OpenFoodFactsService`,
    /// appended directly below the local ranked list in one
    /// continuous list — no header, no visual separation (user
    /// correction, Dec 13, 2026). Local results render first
    /// and untouched; his favorited/most-logged/custom foods
    /// outrank everything live. Empty until the fetch lands,
    /// and empty on any network/API failure (silently
    /// local-only). `liveQuery` is the query these rows belong
    /// to, so a stale landing can never show under a newer
    /// query even before the generation guard runs.
    @State private var liveResults: [FoodItem] = []
    @State private var liveQuery = ""
    @State private var liveSearchTask: Task<Void, Never>?
    /// Patch 295: live lookup state for the current query —
    /// pending/failure are shown plainly instead of being
    /// silently identical to "no live matches".
    @State private var liveSearchPending = false
    @State private var liveSearchFailed = false
    /// Patch 713: live fatsecret restaurant/branded results
    /// for the current query, blended into the SAME ranked
    /// list by relevance (Michael, Dec 31, 2026: one list,
    /// no source distinction; "Burger King Whopper" puts
    /// the Whopper first). Empty while unconfigured (no
    /// proxy URL — the shipped default), offline, or on
    /// failure. Same query/generation guards as the Open
    /// Food Facts live rows.
    @State private var fatSecretResults: [FoodItem] = []
    @State private var fatSecretQuery = ""
    @State private var fatSecretSearchTask: Task<Void, Never>?
    @State private var fatSecretSearchPending = false
    @State private var fatSecretSearchFailed = false
    /// Patch 295: built-in database health, checked when the
    /// search page appears and when a search runs. A failed
    /// database must not read as "No results".
    @State private var databaseAvailable = true
    /// Push destinations inside this flow's single NavigationStack
    /// (PATCH24-MENU): one sheet per flow, detail pages push, never
    /// a second sheet. Empty means the search page itself is showing.
    @State private var navPath: [FoodSearchDestination] = []
    /// Patch 243: the omni-scanner presents as a full-screen
    /// cover, NOT a NavigationStack push. Patch 242 logs proved
    /// the pushed destination view was dropped on the
    /// idle -> checking phase change with no navPath write and
    /// no back action — visual pop, path still [.barcode],
    /// next tap re-presented the scanner (AnyNavigationPath
    /// destination-identity family, Dec 13, 2026). A cover has
    /// no destination identity to desync: phase changes inside
    /// it cannot pop anything. Handoffs stash a pending action
    /// and run it from the cover's onDismiss, so dismissal and
    /// the follow-up push never share a transaction.
    @State private var showingScanner = false
    @State private var pendingScannerHandoff: ScannerHandoff?
    /// Saved meal awaiting relog confirmation (tap a row to
    /// confirm, instead of logging immediately with no check).
    /// REMOVED in Patch 92 (E): tapping a saved meal now opens
    /// the Add Meal screen, which is itself the confirmation
    /// (items + servings shown before anything logs). The
    /// relog field-restoration semantics live on in
    /// `logSavedMeal(_:to:)`.
    /// One-line confirmation after a one-tap quick log, cleared
    /// when the query changes. REMOVED in Patch 92 (B): the
    /// one-tap Log button is gone (the circle queues instead),
    /// so nothing sets this message anymore.
    /// Patch 92 (C): the session-only multi-log selection
    /// queue. @State only — never persisted, never a model
    /// change. Survives search clears and Food/Meals tab
    /// switches (it lives on this view, above both tabs);
    /// cleared only by the final log, by removing every item,
    /// or by dismissing the sheet.
    @State private var queuedItems: [QueuedFood] = []
    /// Patch 264: a queue/saved-meal log save failed — plain
    /// message instead of silently staying put (Patch 150 kept
    /// the queue; nothing said why).
    @State private var showSaveFailedAlert = false
    @State private var showEmptyMealAlert = false // Patch 280 (N11)

    /// Patch 206 (F185): browse-list cache. `recentItems` /
    /// `pairedItems` ran SQL lookups on EVERY body evaluation.
    /// This reference box memoizes them against a signature of
    /// their inputs; mutating it during body does not trigger
    /// an update (it is not observed), and any input change
    /// changes the signature and recomputes. Flagged approach.
    @State private var browseCache = BrowseListCache()
    /// Patch 261: history-bundle cache (expanded favorites +
    /// boost + often-logged), same memo-box pattern.
    @State private var historyCache = FoodSearchHistoryCache()

    /// The query with surrounding whitespace removed. A
    /// whitespace-only query is empty: it shows recents/hint text
    /// and never searches.
    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Patch 208: the live rows that may render right now —
    /// only for the current query, deduped against the CURRENT
    /// local results at render time. The landing-time dedupe
    /// in `rankLiveCandidates` runs against the local list as
    /// it stood when the fetch returned; re-checking here
    /// closes the race where live lands first and the local
    /// list then publishes a twin underneath it.
    private var visibleLiveResults: [FoodItem] {
        guard !liveResults.isEmpty,
              liveQuery == trimmedQuery, !trimmedQuery.isEmpty else { return [] }
        // Patch 713: also dedupe against the fatsecret rows
        // blended above, so one food never shows twice from
        // two live sources.
        return OpenFoodFactsService.dedupeLiveItems(
            liveResults, excludingLocal: results + visibleFatSecretResults)
    }

    /// Patch 713: the fatsecret rows that may render right
    /// now — current query only, deduped against the local
    /// list at render time (same race guard as
    /// `visibleLiveResults`).
    private var visibleFatSecretResults: [FoodItem] {
        guard !fatSecretResults.isEmpty,
              fatSecretQuery == trimmedQuery, !trimmedQuery.isEmpty else { return [] }
        return OpenFoodFactsService.dedupeLiveItems(fatSecretResults, excludingLocal: results)
    }

    /// Patch 713: local + fatsecret in one relevance order.
    /// The merge is the existing custom-foods merge
    /// (`mergeRankedResults`): strong before fuzzy,
    /// favorites first within strong, exact-name pin among
    /// non-favorites, then log-count boost / often-logged —
    /// current ranking logic untouched, fatsecret rows
    /// simply compete in it. With no fatsecret rows the
    /// local order returns exactly as before.
    private var blendedTypedResults: [FoodItem] {
        let restaurant = visibleFatSecretResults
        guard !restaurant.isEmpty else { return results }
        let bundle = historyBundle
        return mergeRankedResults(
            bundled: results, customs: restaurant,
            favorites: bundle.expandedFavoriteKeys,
            boost: bundle.logCountBoost,
            oftenLogged: bundle.oftenLoggedKeys,
            query: trimmedQuery)
    }

    private var favoriteKeys: [String] {
        favorites.map(\.foodKey)
    }

    /// Patch 261: the search-history bundle — expanded
    /// favorite keys, log-count boost, often-logged keys —
    /// built in ONE history pass and cached by signature.
    /// Before, each was a computed property scanning the whole
    /// food history (boost and often separately), rebuilt on
    /// every search keystroke, and `expandedFavoriteKeys` was
    /// rebuilt for EVERY rendered row via `foodRow`.
    /// Signature: history count + newest entry, the favorite
    /// keys themselves, and custom name/brand/barcode (small
    /// sets) — any log/star/custom edit that can change the
    /// bundle changes the signature. Same flagged caveat as
    /// the browse memo: an in-place history edit changing
    /// neither count nor newest entry serves the cached
    /// bundle until the next input change.
    private var historyBundle: FoodSearchHistoryBundle {
        let newest = recentEntries.first
        let signature = [
            String(recentEntries.count),
            newest.map { "\($0.persistentModelID.hashValue)-\($0.date.timeIntervalSince1970)" } ?? "-",
            favoriteKeys.sorted().joined(separator: ","),
            customFoods.map { "\($0.name)|\($0.brand ?? "")|\($0.barcode ?? "")" }.joined(separator: ","),
        ].joined(separator: "|")
        if historyCache.signature == signature, let cached = historyCache.bundle {
            return cached
        }
        // Expanded favorites (Patch 206, F180/F154): canonical
        // barcode, and both custom forms when either is
        // starred — so a legacy star lifts the brand-form
        // custom in the engine and the rows.
        var expanded = Set<String>()
        for key in favoriteKeys {
            expanded.insert(key)
            expanded.insert(canonicalFoodKey(key))
            if let legacy = legacyCustomName(of: key) { expanded.insert(legacy) }
        }
        for custom in customFoods {
            let item = customFoodItem(custom)
            let legacy = legacyCustomFoodKey(name: custom.name)
            if expanded.contains(legacy) || expanded.contains(item.foodKey) {
                expanded.insert(legacy)
                expanded.insert(item.foodKey)
            }
        }
        // One history pass for boost counts + often-logged
        // counts/recency (canonical keys; Quick Log entries
        // with no key boost/promote nothing).
        var counts: [String: Int] = [:]
        var latest: [String: Date] = [:]
        for entry in recentEntries {
            guard let key = entry.foodKey, !key.isEmpty else { continue }
            let canonical = canonicalFoodKey(key)
            counts[canonical, default: 0] += 1
            if latest[canonical] == nil { latest[canonical] = entry.date }
        }
        // Often-logged (Patch 206, W2-12): 20 most-logged
        // foodKeys, frequency then recency, from the RAW
        // counts (no legacy adjustment, as before).
        let often = counts.keys.sorted { a, b in
            if counts[a] != counts[b] { return (counts[a] ?? 0) > (counts[b] ?? 0) }
            return (latest[a] ?? .distantPast) > (latest[b] ?? .distantPast)
        }.prefix(20).map { $0 }
        // Boost: a custom's legacy-key logs also boost its
        // brand-form key (Patch 206, F154/F180).
        var boost = counts
        for custom in customFoods {
            let item = customFoodItem(custom)
            let legacy = legacyCustomFoodKey(name: custom.name)
            if legacy != item.foodKey, let legacyCount = counts[legacy] {
                boost[item.foodKey, default: 0] += legacyCount
            }
        }
        let bundle = FoodSearchHistoryBundle(
            expandedFavoriteKeys: expanded,
            logCountBoost: boost,
            oftenLoggedKeys: often
        )
        historyCache.signature = signature
        historyCache.bundle = bundle
        return bundle
    }

    // Patch 116 (F53): the active filter applied to the
    // browse lists — paired foods and Recents — and, since
    // Patch 283, to typed search results too. Filtering is
    // render-time only: the search engine is untouched, so
    // changing the filter never re-runs a search and the
    // shown rows update instantly. Patch 283 reverses
    // Patch 121 (F58), which had taken the filter control
    // off the search state and left typed results
    // unfiltered; the user approved filtering typed results
    // again, with the control visible on the Search Results
    // header while typing. (Describe is a meal estimate
    // since Patch 335 and has no list to filter.)
    // Smart/All pass everything; see
    // `FoodSearchFilter.passes`.
    private var filteredPairedItems: [FoodItem] {
        // Patch 261: favorite keys once per list, not per row.
        let keys = historyBundle.expandedFavoriteKeys
        let filtered = pairedItems.filter { listFilter.passes($0, favorites: keys) }
        // Patch 280 (D22): All = plain alphabetical, Smart =
        // ranked order — the two are no longer identical.
        return listFilter == .all ? filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } : filtered
    }

    private var filteredRecentItems: [FoodItem] {
        let keys = historyBundle.expandedFavoriteKeys
        let filtered = recentItems.filter { listFilter.passes($0, favorites: keys) }
        return listFilter == .all ? filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } : filtered
    }

    /// Typed local results under the active filter (Patch
    /// 283). Smart passes the ranked list untouched;
    /// Favorites/Custom keep only passing rows, in ranked
    /// order; All passes everything in plain alphabetical
    /// order, with the live rows folded into the same
    /// alphabetical list (so `visibleTypedLiveResults` is
    /// empty under All and nothing renders twice). Own
    /// favorite/custom matches ranked past the 100-row merge
    /// cap are retained in `results` by `runSearch`, so the
    /// Favorites/Custom filters cannot lose them to the cap.
    private var visibleTypedResults: [FoodItem] {
        switch listFilter {
        case .smart:
            // Patch 713: fatsecret rows blended by relevance.
            return blendedTypedResults
        case .all:
            return (blendedTypedResults + visibleLiveResults).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .favorites, .custom:
            let keys = historyBundle.expandedFavoriteKeys
            return blendedTypedResults.filter { listFilter.passes($0, favorites: keys) }
        }
    }

    /// Typed live (Open Food Facts) results under the active
    /// filter (Patch 283): the segment below the local list,
    /// filtered the same way. Empty under All, where the
    /// live rows already ride inside `visibleTypedResults`.
    private var visibleTypedLiveResults: [FoodItem] {
        switch listFilter {
        case .smart:
            return visibleLiveResults
        case .all:
            return []
        case .favorites, .custom:
            let keys = historyBundle.expandedFavoriteKeys
            return visibleLiveResults.filter { listFilter.passes($0, favorites: keys) }
        }
    }

    /// True when typed matches exist but the active
    /// Favorites/Custom filter hides every one (Patch 283):
    /// the empty state then says so and offers to clear the
    /// filter, instead of claiming no food was found.
    private var typedResultsAreFilterHidden: Bool {
        (listFilter == .favorites || listFilter == .custom)
            && (!results.isEmpty || !visibleLiveResults.isEmpty)
            && visibleTypedResults.isEmpty
            && visibleTypedLiveResults.isEmpty
    }

    /// Signature of everything the browse lists read (Patch
    /// 206, F185): entry count + newest entry identity/date,
    /// queue contents, custom/favorite counts. An edit that
    /// changes none of these cannot change the lists' rows.
    private var browseSignature: String {
        let newest = recentEntries.first
        return [
            String(recentEntries.count),
            newest.map { "\($0.persistentModelID.hashValue)-\($0.date.timeIntervalSince1970)" } ?? "-",
            // Patch 349: Recents rows show each food's last
            // logged portion, so an in-place portion edit must
            // bust the cache even when count/newest are unchanged.
            recentEntries.prefix(40).map {
                // Patch 454: fiber/sugar/sodium are optional;
                // `?? -1` (same sentinel as the custom-food
                // signature below) keeps nil distinct from a
                // listed 0 without the debug-description
                // interpolation warnings.
                "\($0.foodName)|\($0.brand ?? "")|\($0.foodKey ?? "")|\($0.meal.rawValue)|\($0.servingAmount)|\($0.servingUnit)|\($0.calories)|\($0.protein)|\($0.carbs)|\($0.fat)|\($0.fiber ?? -1)|\($0.sugar ?? -1)|\($0.sodium ?? -1)"
            }.joined(separator: ";"),
            queuedItems.map(\.item.id).joined(separator: ","),
            // Patch 331: custom-food CONTENT, not just count —
            // an in-sheet value edit served stale Recents.
            customFoods.map {
                "\($0.name)|\($0.brand ?? "")|\($0.barcode ?? "")|\($0.servingAmount)|\($0.servingUnit)|\($0.calories)|\($0.protein)|\($0.carbs)|\($0.fat)|\($0.fiber ?? -1)|\($0.sugar ?? -1)|\($0.sodium ?? -1)"
            }.joined(separator: ";"),
            // Patch 443: favorite KEYS, not count — swapping one
            // favorite for another kept the count and served stale.
            favoriteKeys.sorted().joined(separator: ","),
            meal.rawValue,
        ].joined(separator: "|")
    }

    /// In-list section label: the shared
    /// section header (Patch 206, F222). The typed-results
    /// Previously Logged / Other Results split is REMOVED
    /// (Patch 206, F154): it partitioned the engine's ranked
    /// order by history, so a favorited-but-never-logged food
    /// fell below every previously logged match and same-name
    /// variants were promoted by name — both against the
    /// Dec 11 rule that his own foods rank first, always. The
    /// results list now renders the one ranked order flat.
    /// The note under a browse header when the active filter
    /// hides every row. Only reachable for Favorites/Custom:
    /// Smart and All pass everything, so they can never empty
    /// a non-empty list.
    private var filterEmptyBrowseNote: String {
        switch listFilter {
        case .favorites:
            return "No favorites yet. Tap the star on any food to save it here."
        case .custom:
            return "No custom foods yet."
        case .smart, .all:
            return ""
        }
    }

    /// The list-filter control (Patch 116, F53): a Menu whose
    /// label shows the ACTIVE filter name + the filter icon, as
    /// in the reference screenshots (which show "Favorites"
    /// with the icon when Favorites is active). One control,
    /// used on the paired-foods header, the Recents header,
    /// and — since Patch 283 reversed Patch 121 (F58) — the
    /// Search Results header, so it stays visible and
    /// reachable while typing. The state is sheet-wide, so a
    /// choice made in any one place applies everywhere. The
    /// label keeps the old header's
    /// exact type and colour (sub/semibold, muted); only the
    /// dead label became a control, so the header geometry is
    /// unchanged.
    private var filterControl: some View {
        Menu {
            Picker("Filter", selection: $listFilter) {
                ForEach(FoodSearchFilter.allCases, id: \.self) { option in
                    Label(option.label, systemImage: option.systemImage).tag(option)
                }
            }
        } label: {
            HStack(spacing: PlatonLayout.gapRow) {
                Text(listFilter.label)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                Image(systemName: "slider.horizontal.3")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Filter foods")
        // Patch 682: "Smart" alone said nothing — VoiceOver
        // hears the active filter and what Smart means.
        .accessibilityValue(listFilter.label)
        .accessibilityHint("Smart ranks your usual foods first. Favorites and Custom narrow the list; All is alphabetical.")
    }

    /// "Search results" header (Patch 116, F53): the title,
    /// pinned above the results list, outside the ScrollView,
    /// so it stays put while the results scroll. Patch 120
    /// (N-15): the list-head sub "From your food database"
    /// under the title. Patch 283 (reversing Patch 121, F58):
    /// the filter control is back on this header at the
    /// trailing edge, because the active filter now applies
    /// to typed results — it must stay visible while typing,
    /// including over the empty state, so a filter that hides
    /// every match is never stranded out of reach.
    /// Patch 735: loading skeleton for food search — plain
    /// placeholder rows under a Searching line, distinct
    /// from empty / no-results / error. No shimmer timer:
    /// it shows only while a search is actually pending.
    private var searchSkeleton: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Searching for \"\(trimmedQuery)\"…")
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
            ForEach(0..<4, id: \.self) { _ in
                HStack(spacing: PlatonLayout.gap) {
                    Circle()
                        .fill(PlatonColor.surfaceSecondary)
                        .frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: PlatonLayout.space6) {
                        Capsule()
                            .fill(PlatonColor.surfaceSecondary)
                            .frame(maxWidth: 180, minHeight: 14)
                        Capsule()
                            .fill(PlatonColor.surfaceSecondary)
                            .frame(maxWidth: 110, minHeight: 12)
                    }
                    Spacer(minLength: 0)
                }
                .padding(PlatonLayout.gap)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchResultsHeader: some View {
        HStack(spacing: PlatonLayout.gapRow) {
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                Text("Search results")
                    .platonFont(PlatonType.body, weight: .bold)
                    .tracking(PlatonType.trackingSection)
                    .foregroundStyle(PlatonColor.text)
                // Patch 363: stale rows stay visible while the
                // new query searches (Patch 120.2), but the
                // header says so instead of passing them off
                // as this query's results.
                HStack(spacing: PlatonLayout.space7) {
                    // Patch 572: food search spins while it
                    // works, like drink search always did —
                    // the pending state was static text.
                    if isSearchPending || liveSearchPending || fatSecretSearchPending {
                        SwiftUI.ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                    }
                    Text(isSearchPending || liveSearchPending || fatSecretSearchPending ? "Searching…" : "From your food database")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            Spacer()
            filterControl
        }
        .onChange(of: isSearchPending) { wasPending, isPending in
            // Patch 572: VoiceOver hears the search land —
            // results replacing the spinner were silent.
            if wasPending, !isPending, !trimmedQuery.isEmpty {
                let count = visibleTypedResults.count + visibleTypedLiveResults.count
                PlatonFeedback.announce(
                    count == 0
                        ? "No results for \(trimmedQuery)."
                        : "\(count) result\(count == 1 ? "" : "s") for \(trimmedQuery).")
            }
        }
    }

    /// Empty-state message for a non-empty query with no results.
    /// Patch 208: shown only when BOTH the local list and the
    /// live results are empty; while a live fetch is still in
    /// flight the empty state may show briefly, then the live
    /// rows replace it when they land. Offline or on API
    /// failure the live list stays empty and this state is
    /// exactly the pre-208 one.
    /// Patch 283 (reversing Patch 121, F58): filter-aware —
    /// when matches exist but the active Favorites/Custom
    /// filter hides them all, the message names the filter
    /// instead of claiming the food was not found, and
    /// Patch 535: the empty state's action pill offers
    /// the way out ("Show all results").
    /// A genuine no-match keeps the original wording.
    private var emptyResultsMessage: String {
        switch listFilter {
        case .favorites where typedResultsAreFilterHidden:
            return "No favorites match \"\(trimmedQuery)\"."
        case .custom where typedResultsAreFilterHidden:
            return "No custom foods match \"\(trimmedQuery)\"."
        default:
            return "No foods found for \"\(query)\"."
        }
    }

    /// Helpful empty-state guidance (Patch 117, approved search
    /// plan): shown under "No results" for every empty query,
    /// under any filter. It points at the Barcode tile above
    /// for barcode lookup and at the create-custom button
    /// below. Patch 208: live text search already ran by the
    /// time this shows (or failed silently offline), so the
    /// guidance never promises another lookup.
    private var searchEmptyGuidance: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space6) {
            Text("Check the spelling, or try fewer words.")
            Text("You can also scan the barcode with the Scan tile above.")
            Text("Still can't find it? Add it as a custom food below.")
        }
        .platonFont(PlatonType.sub, weight: .medium)
        .foregroundStyle(PlatonColor.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Patch 706: a Quick Log saved with a blank name logs
    /// as "Quick log" with no foodKey (Patch 120). It names
    /// no food, so it never earns a Recents row — re-logging
    /// it would just re-log an unnamed calorie blob. A named
    /// Quick Log (any other name, still no foodKey) is a
    /// real recent and stays. The day's entry itself is
    /// untouched; only the Recents display skips it.
    private func isBlankNameQuickLog(_ entry: FoodEntry) -> Bool {
        (entry.foodKey ?? "").isEmpty
            && entry.foodName.trimmingCharacters(
                in: .whitespacesAndNewlines).lowercased() == "quick log"
    }

    private var oftenLoggedNames: [String] {
        // Most recent distinct food names, for the Recents list
        // resolution only. Ranking promotion is by foodKey
        // (`oftenLoggedKeys`, Patch 206 W2-12).
        // Patch 511 (speed): Set membership + stop at 20 —
        // the old Array.contains scan walked the whole
        // history to keep 20 names. Same names, same order.
        // Patch 706: blank-name Quick Log entries are skipped
        // so they cannot spend one of the 20 name slots.
        var seen = Set<String>()
        var names: [String] = []
        for entry in recentEntries where !isBlankNameQuickLog(entry) {
            if seen.insert(entry.foodName).inserted {
                names.append(entry.foodName)
                if names.count >= 20 { break }
            }
        }
        return names
    }

    /// A stored custom food as a searchable `FoodItem`, with the
    /// same "Custom food" source the favorites key formula uses.
    /// Its key is the canonical barcode when it has one, else
    /// "Custom food:<name>|<brand>" (Patch 206, F180).
    private func customFoodItem(_ custom: CustomFood) -> FoodItem {
        FoodItem(
            name: custom.name, brand: custom.brand,
            serving: custom.servingAmount, servingUnit: custom.servingUnit,
            calories: custom.calories, protein: custom.protein,
            carbs: custom.carbs, fat: custom.fat,
            fiber: custom.fiber, sugar: custom.sugar, sodium: custom.sodium,
            barcode: custom.barcode, source: "Custom food",
            servingWeightGrams: custom.servingWeightGrams,
            cholesterol: custom.cholesterol, vitaminC: custom.vitaminC,
            vitaminD: custom.vitaminD, vitaminB12: custom.vitaminB12,
            calcium: custom.calcium, iron: custom.iron,
            magnesium: custom.magnesium, potassium: custom.potassium,
            zinc: custom.zinc
        )
    }

    /// Patch 214 (user video, Dec 13, 2026): the user's OWN
    /// foods as one merge pool for typed + Describe search —
    /// custom foods, cached live foods (Patch 208), and foods
    /// reconstructed from log history. Before this, typed
    /// search merged customs only: a live food he had already
    /// logged (Beef Short Rib Lasagna, Giovanni Roma Rana —
    /// not in the bundled database) was unfindable by typing
    /// unless the live fetch happened to re-surface it, even
    /// though it sat in his Recents. His foods rank first,
    /// always — that includes foods only his history knows.
    /// Priority on duplicate id: custom > cached live >
    /// history (the history row carries the logged portion's
    /// macros; the cache carries the product's own serving).
    /// History rows dedupe by foodKey, most recent entry wins;
    /// entries without a foodKey (Quick Log) name no food and
    /// are skipped. Snapshot on the main thread, like the
    /// customs snapshot it replaces.
    private func ownFoodsSnapshot() -> [FoodItem] {
        var seenIDs = Set<String>()
        var pool: [FoodItem] = []
        for item in customFoods.map({ customFoodItem($0) })
            + Array(LiveFoodCache.itemsByFoodKey().values) {
            if seenIDs.insert(item.id).inserted {
                pool.append(item)
            }
        }
        var seenKeys = Set<String>()
        for entry in recentEntries {
            guard let key = entry.foodKey, !key.isEmpty,
                  seenKeys.insert(canonicalFoodKey(key)).inserted else { continue }
            let item = historyFoodItem(entry, foodKey: key)
            if seenIDs.insert(item.id).inserted {
                pool.append(item)
            }
        }
        return pool
    }

    /// A logged entry rebuilt as a FoodItem at its logged
    /// portion (Patch 214): name/brand/macros/serving exactly
    /// as logged, barcode/source recovered from the stored
    /// foodKey. Nothing invented — Add Food scales from this
    /// portion like any listed serving.
    private func historyFoodItem(_ entry: FoodEntry, foodKey: String) -> FoodItem {
        let isBarcodeKey = !foodKey.contains(":")
        // A barcode key alone does not prove the source (bundled
        // and live foods both key by barcode), so the honest
        // label is "Logged food" unless the key carries one.
        let source = isBarcodeKey
            ? "Logged food"
            : String(foodKey.split(separator: ":", maxSplits: 1).first ?? "Logged food")
        return FoodItem(
            name: entry.foodName, brand: entry.brand,
            serving: entry.servingAmount, servingUnit: entry.servingUnit,
            calories: entry.calories, protein: entry.protein,
            carbs: entry.carbs, fat: entry.fat,
            fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
            barcode: isBarcodeKey ? foodKey : nil, source: source,
            // Patch 331: the entry's grams are per LISTED
            // serving, but this item's serving is the LOGGED
            // amount — pairing them priced the wrong grams.
            // Unknown here, so nil (mass conversion honestly
            // unavailable) unless the logged unit is grams.
            servingWeightGrams: entry.servingUnit.lowercased() == "g"
                ? entry.servingAmount : nil,
            cholesterol: entry.cholesterol, vitaminC: entry.vitaminC,
            vitaminD: entry.vitaminD, vitaminB12: entry.vitaminB12,
            calcium: entry.calcium, iron: entry.iron,
            magnesium: entry.magnesium, potassium: entry.potassium,
            zinc: entry.zinc
        )
    }

    /// Recents: foods logged most recently, most recent first,
    /// resolved to bundled/custom records by name. A clearly
    /// labelled section of its own, never mixed into the
    /// favorites -> generics -> rest ranking tiers. Name-only
    /// matching can surface the wrong same-name variant (see
    /// N20). Patch 208: a logged live food resolves FIRST from
    /// the on-device live cache by its stored foodKey, so it
    /// renders as itself offline instead of vanishing (the
    /// pre-208 gap) or resolving to a same-name bundled
    /// variant. With an empty cache this is exactly the old
    /// name resolution.
    private var recentItems: [FoodItem] {
        // Patch 206 (F185): memoized per browse signature.
        let signature = browseSignature
        if browseCache.signature == signature, let cached = browseCache.recent {
            return cached
        }
        let items = computeRecentItems()
        browseCache.signature = signature
        browseCache.recent = items
        browseCache.paired = nil
        return items
    }

    private func computeRecentItems() -> [FoodItem] {
        // Patch 295: resolve by the entry's stored foodKey
        // FIRST — live cache, then a custom food with an
        // equivalent key, then the bundled row for that key.
        // Name-only resolution (the old path) surfaced the
        // wrong same-name variant. A resolved row whose brand
        // contradicts the logged brand is also the wrong
        // variant (source:name keys carry no brand), so the
        // exact logged portion stands in instead — nothing
        // invented, macros exactly as logged.
        let bundledByName = FoodDatabase.lookupItemsByNames(oftenLoggedNames)
        // Patch 399: resolve every recent's foodKey in one
        // batched catalogue pass instead of one 500,000-row
        // scan per entry on the main thread.
        // Patch 511 (speed): only the keys the loop below can
        // actually reach — the first 20 distinct identities,
        // the same selection the loop makes — instead of
        // every key in the whole history. Same rows shown.
        var candidateIdentities = Set<String>()
        var candidateKeys: [String] = []
        // Patch 706: blank-name Quick Log entries take no
        // candidate slot (see isBlankNameQuickLog).
        for entry in recentEntries where !isBlankNameQuickLog(entry) {
            let identity = entry.foodKey.flatMap { $0.isEmpty ? nil : canonicalFoodKey($0) }
                ?? "name:\(entry.foodName.lowercased())"
            guard candidateIdentities.insert(identity).inserted else { continue }
            if candidateIdentities.count > 20 { break }
            if let key = entry.foodKey, !key.isEmpty {
                candidateKeys.append(key)
            }
        }
        let bundledByKey = FoodDatabase.lookupItemsByFoodKeys(candidateKeys)
        let liveCache = LiveFoodCache.itemsByFoodKey()
        let customItems = customFoods.map { customFoodItem($0) }
        func brandMatches(_ item: FoodItem, _ entry: FoodEntry) -> Bool {
            let logged = (entry.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let resolved = (item.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return logged.isEmpty || resolved.isEmpty || logged == resolved
        }
        var seen = Set<String>()
        var seenIdentities = Set<String>()
        // Patch 706: display identity — folded name + brand.
        // The same food can sit in history under two
        // foodKeys (Dec 30 simulation: "Test Snack" logged
        // under two keys), and each key resolved to its own
        // row, so Recents showed it twice. Identity dedupe
        // above cannot catch that; the rows a person sees
        // are identical, so the second one is dropped here.
        // Same name with a different brand is a different
        // food and still shows as its own row.
        var seenDisplay = Set<String>()
        var items: [FoodItem] = []
        // Patch 349: the last logged portion per resolved row,
        // so the Recents row reads what was actually logged
        // (6 g / 34 Cal) instead of the listed serving
        // (1 portion / 170 Cal) the detail page never prefills.
        var portions: [String: RecentLoggedPortion] = [:]
        for entry in recentEntries where !isBlankNameQuickLog(entry) {
            // 20 distinct foods in recency order, distinct by
            // foodKey when the entry carries one (two variants
            // of one name are two recents), else by name.
            let identity = entry.foodKey.flatMap { $0.isEmpty ? nil : canonicalFoodKey($0) }
                ?? "name:\(entry.foodName.lowercased())"
            guard seenIdentities.insert(identity).inserted else { continue }
            if seenIdentities.count > 20 { break }
            var resolved: FoodItem?
            if let key = entry.foodKey, !key.isEmpty {
                // Patch 425: the edited copy wins over the
                // live cache and bundled row. Dec 21 video:
                // Turtle Shells edited to add brand ShopRite
                // showed ShopRite/My foods right after Save,
                // then reopening from Recents showed the
                // brandless Open Food Facts row — the live
                // cache resolved first and the saved edit
                // looked lost. A user correction outranks
                // every catalogue copy of the same food.
                resolved = customItems.first { foodKeysAreEquivalent($0.foodKey, key) }
                    ?? liveCache[canonicalFoodKey(key)]
                    ?? bundledByKey[key]
                if let candidate = resolved, !brandMatches(candidate, entry) {
                    resolved = nil
                }
                if resolved == nil {
                    resolved = historyFoodItem(entry, foodKey: key)
                }
            } else {
                // No key (Quick Log): exact name+brand custom,
                // else a bundled row only when its brand does
                // not contradict the logged one, else the
                // logged portion itself.
                resolved = customItems.first {
                    $0.name == entry.foodName && brandMatches($0, entry)
                } ?? bundledByName[entry.foodName].flatMap {
                    brandMatches($0, entry) ? $0 : nil
                } ?? historyFoodItem(entry, foodKey: "Logged food:\(entry.foodName)")
            }
            // Patch 706: most recent row wins; a later entry
            // resolving to the same displayed name + brand is
            // a duplicate row, whatever key it carried.
            let displayIdentity = resolved.map {
                "\($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(($0.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
            }
            if let resolved, let displayIdentity,
               seen.insert(resolved.id).inserted,
               seenDisplay.insert(displayIdentity).inserted {
                items.append(resolved)
                portions[resolved.id] = RecentLoggedPortion(
                    calories: entry.calories, protein: entry.protein,
                    amount: entry.servingAmount, unit: entry.servingUnit
                )
            }
        }
        browseCache.recentPortions = portions
        return items
    }

    /// Pushes a destination on top of the search page.
    /// Patch 92 (F): duplicate-top guard — a destination equal
    /// to the current top is never appended. Two identical
    /// consecutive path values (e.g. a double-tap on the Barcode
    /// tile during the push transition) are a known
    /// `NavigationColumnState.boundPathChange` assertion source;
    /// one user action writes the path at most once.
    private func pushDestination(_ destination: FoodSearchDestination) {
        guard navPath.last != destination else {
            return
        }
        navPath = foodSearchPathPushing(navPath, destination)
    }

    /// Replaces the current top page with `destination`, with the
    /// same duplicate-top guard as `pushDestination` (a replace
    /// onto an identical top is a no-op).
    private func replaceTop(with destination: FoodSearchDestination) {
        guard navPath.last != destination else {
            return
        }
        navPath = foodSearchPathReplacingTop(navPath, destination)
    }

    /// Patch 452 (user, Dec 22, 2026): the last measurement +
    /// portion this food was logged at, from log history —
    /// for EVERY row, not only Recents (Patch 349). Search,
    /// paired, and live rows used to show and queue the listed
    /// serving, so re-logging meant re-typing the amount and
    /// re-picking the unit every time. Newest entry wins;
    /// identity is the canonical foodKey, with a name+brand
    /// fallback for entries logged without a key (Quick Log).
    /// Memoized on the browse signature so rows never rescan
    /// history per render. No history = nil = listed serving,
    /// never a guessed portion.
    private func lastLoggedPortion(for item: FoodItem) -> RecentLoggedPortion? {
        // Patch 453: cheap history token, not the full
        // browse signature — this runs once per rendered row,
        // and building the signature (40 entries + every
        // custom food, string-joined) per row was the
        // per-keystroke / per-tap lag. Portions derive from
        // history alone: an append changes count/newest, and
        // in-place history edits cannot happen while this
        // sheet is open (a reopened sheet starts a fresh
        // cache), so count + newest identity is exact here.
        let newest = recentEntries.first
        let signature = "\(recentEntries.count)|\(newest.map { "\($0.persistentModelID.hashValue)-\($0.date.timeIntervalSince1970)" } ?? "-")"
        if browseCache.lastPortionSignature != signature {
            var byKey: [String: RecentLoggedPortion] = [:]
            var byNameBrand: [String: RecentLoggedPortion] = [:]
            for entry in recentEntries {
                guard entry.servingAmount.isFinite, entry.servingAmount > 0,
                      !entry.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { continue }
                let portion = RecentLoggedPortion(
                    calories: entry.calories, protein: entry.protein,
                    amount: entry.servingAmount, unit: entry.servingUnit
                )
                if let key = entry.foodKey, !key.isEmpty {
                    let canonical = canonicalFoodKey(key)
                    if byKey[canonical] == nil { byKey[canonical] = portion }
                    if let legacy = legacyCustomName(of: canonical), byKey[legacy] == nil {
                        byKey[legacy] = portion
                    }
                }
                // Name+brand only for keyless entries: a keyed
                // entry must never lend its portion to a
                // same-name different-variant row.
                if entry.foodKey?.isEmpty ?? true {
                    let nameBrand = "\(entry.foodName.lowercased())|\((entry.brand ?? "").lowercased())"
                    if byNameBrand[nameBrand] == nil { byNameBrand[nameBrand] = portion }
                }
            }
            browseCache.lastPortionsByKey = byKey
            browseCache.lastPortionsByNameBrand = byNameBrand
            browseCache.lastPortionSignature = signature
        }
        if let portion = browseCache.lastPortionsByKey[canonicalFoodKey(item.foodKey)] {
            return portion
        }
        if let legacy = legacyCustomName(of: canonicalFoodKey(item.foodKey)),
           let portion = browseCache.lastPortionsByKey[legacy] {
            return portion
        }
        let nameBrand = "\(item.name.lowercased())|\((item.brand ?? "").lowercased())"
        return browseCache.lastPortionsByNameBrand[nameBrand]
    }

    /// Opens the Add Food detail page from a search row. Popping
    /// Add Food returns here with the query intact.
    private func openFoodDetail(_ item: FoodItem) {
        // Patch 452: seed the detail page's last-used store
        // from history, so it prefills the last measurement +
        // portion even when that log came through repeat,
        // saved meals, Describe, or import — paths that never
        // wrote the last-used map Add Food reads.
        if let portion = lastLoggedPortion(for: item) {
            storeLastUsedServing(
                foodKey: item.foodKey,
                serving: LastUsedServing(amount: portion.amount, unit: portion.unit),
                in: .standard
            )
        }
        pushDestination(.addFood(item))
    }

    /// Patch 243: runs the scanner's stashed handoff after the
    /// cover finishes dismissing. Add/custom push onto the
    /// search stack (Back returns to search).
    private func runPendingScannerHandoff() {
        guard let handoff = pendingScannerHandoff else { return }
        pendingScannerHandoff = nil
        switch handoff {
        case .select(let item):
            // Patch 452: same last-portion seeding as a row tap.
            openFoodDetail(item)
        case .addCustom(let prefill):
            pushDestination(.customFood(initialName: prefill.name, openAddFoodAfterSave: false, prefill: prefill))
        case .mealEstimate(let queries):
            estimateMealPhoto(queries: queries)
        }
    }

    // MARK: - Patch 92 (C): multi-log selection queue

    /// Toggles one food in the selection queue (Patch 92, C):
    /// tapping a row's circle adds the food at the portion
    /// shown in the row meta — Patch 452: the last logged
    /// measurement + portion when there is one, else the
    /// listed serving — and tapping the circle of a queued
    /// food removes it again. Identity is the food's `id`
    /// (barcode, else "name|brand") — the pre-existing id
    /// collision for same-name barcode-less variants applies
    /// here too, flagged.
    private func toggleQueued(_ item: FoodItem, lastPortion: RecentLoggedPortion? = nil) {
        if let index = queuedItems.firstIndex(where: { $0.item.id == item.id }) {
            queuedItems.remove(at: index)
        } else {
            // Patch 208: queueing a live food caches it
            // on-device (it is about to be logged), so it
            // renders in Recents offline afterward.
            LiveFoodCache.store(item)
            // Patch 349: queueing from Recents queues the last
            // logged portion the row shows, not the listed
            // serving — row, queue, and detail prefill agree.
            if let lastPortion, lastPortion.amount.isFinite, lastPortion.amount > 0 {
                queuedItems.append(QueuedFood(
                    item: item, amountText: exactNumberText(lastPortion.amount), unit: lastPortion.unit
                ))
            } else {
                let amount = item.serving.isFinite && item.serving > 0 ? exactNumberText(item.serving) : ""
                queuedItems.append(QueuedFood(item: item, amountText: amount, unit: item.servingUnit))
            }
        }
    }

    private func removeQueued(id: UUID) {
        queuedItems.removeAll { $0.id == id }
        if queuedItems.isEmpty {
            queueIsDescribeEstimate = false
            describeUnmatched = []
        }
    }

    /// Foods logged together with the queued foods, derived
    /// from the user's own log history (see `pairedFoodItems`
    /// for the exact derivation). Empty when the queue is
    /// empty — and empty when no co-occurrence data exists
    /// (Patch 92.1, F2: no meal-frequency fallback).
    private var pairedItems: [FoodItem] {
        guard !queuedItems.isEmpty else { return [] }
        // Patch 206 (F185): memoized per browse signature.
        let signature = browseSignature
        if browseCache.signature == signature, let cached = browseCache.paired {
            return cached
        }
        let items = computePairedItems()
        browseCache.signature = signature
        browseCache.paired = items
        return items
    }

    private func computePairedItems() -> [FoodItem] {
        // Patch 115: resolve only the keys this history can
        // name (barcode + name-part lookups, no full scan).
        // `pairedFoodItems` resolves keys from this history
        // only, so resolving every distinct history key (plus
        // the queued keys) covers every resolution it performs.
        let historyKeys = Set(recentEntries.map { $0.foodKey ?? "Logged food:\($0.foodName)" })
        // Patch 208: cached live foods join the resolution set
        // (by foodKey, like Recents), so a live food logged
        // together with a queued food can be suggested offline.
        var bundled = FoodDatabase.lookupItemsByKeys(Array(historyKeys.union(queuedItems.map(\.item.foodKey))))
        let bundledIDs = Set(bundled.map(\.id))
        bundled += LiveFoodCache.itemsByFoodKey().values.filter { !bundledIDs.contains($0.id) }
        return pairedFoodItems(
            queuedKeys: Set(queuedItems.map(\.item.foodKey)),
            queuedNames: Set(queuedItems.map(\.item.name)),
            history: recentEntries,
            meal: meal,
            bundled: bundled,
            customs: customFoods.map { customFoodItem($0) }
        )
    }

    /// Writes one entry per queued food at its edited portion
    /// and closes the flow: the queue clears and the sheet
    /// dismisses (the same landing as the old one-tap relog).
    /// Values scale exactly as Add Food scales them; the stored
    /// serving weight stays the food's per-listed-serving weight
    /// verbatim (the Add Food convention), and the edited
    /// amount/unit becomes the food's last-used serving, so a
    /// later Add Food prefill matches what was queued.
    /// Patch 545: next sortOrder after the target meal's
    /// current max on the captured day, so batch logs keep
    /// pick order and append (all-zero same-date ties
    /// scrambled before).
    private func nextSortOrder(meal: Meal) -> Double {
        let interval = Calendar.current.dateInterval(of: .day, for: date)
        let start = interval?.start ?? Calendar.current.startOfDay(for: date)
        let end = interval?.end
            ?? Calendar.current.date(byAdding: .day, value: 1, to: start)
            ?? start
        let existing = (try? modelContext.fetch(FetchDescriptor<FoodEntry>())) ?? []
        return (existing
            .filter { $0.meal == meal && $0.date >= start && $0.date < end }
            .map(\.sortOrder).max() ?? 0) + 1
    }

    private func logQueuedItems(_ items: [QueuedFood], to targetMeal: Meal) {
        // Patch 150 (F102): last-used servings are collected
        // here and written only after the save below succeeds,
        // so a failed save records no phantom portions.
        var loggedServings: [(foodKey: String, serving: LastUsedServing)] = []
        var nextOrder = nextSortOrder(meal: targetMeal)
        for queued in items {
            guard let amount = queued.parsedAmount,
                  let scale = queued.scale else { continue }
            let item = queued.item
            let entry = FoodEntry(
                date: date, meal: targetMeal, foodName: item.name, brand: item.brand,
                calories: scale * item.calories, protein: scale * item.protein,
                carbs: item.carbs.map { scale * $0 } ?? 0,
                fat: item.fat.map { scale * $0 } ?? 0,
                fiber: item.fiber.map { scale * $0 },
                sugar: item.sugar.map { scale * $0 },
                sodium: item.sodium.map { scale * $0 },
                servingAmount: amount, servingUnit: queued.unit,
                servingWeightGrams: item.servingWeightGrams,
                foodKey: item.foodKey,
                cholesterol: item.cholesterol.map { scale * $0 },
                vitaminC: item.vitaminC.map { scale * $0 },
                vitaminD: item.vitaminD.map { scale * $0 },
                vitaminB12: item.vitaminB12.map { scale * $0 },
                calcium: item.calcium.map { scale * $0 },
                iron: item.iron.map { scale * $0 },
                magnesium: item.magnesium.map { scale * $0 },
                potassium: item.potassium.map { scale * $0 },
                zinc: item.zinc.map { scale * $0 }
            )
            entry.sortOrder = nextOrder
            nextOrder += 1
            modelContext.insert(entry)
            loggedServings.append((
                foodKey: item.foodKey,
                serving: LastUsedServing(amount: amount, unit: queued.unit)
            ))
        }
        // Patch 150 (F102): a failed save keeps the queue and
        // stays on the summary — it neither clears the queue
        // nor dismisses as if the items logged. Patch 206
        // (F153): the pending entries roll back, so retrying
        // the log cannot duplicate them.
        guard modelContext.platonSave() else {
            showSaveFailedAlert = true
            return
        }
        for logged in loggedServings {
            storeLastUsedServing(foodKey: logged.foodKey, serving: logged.serving, in: .standard)
        }
        // Patch 422: dismiss BEFORE clearing the queue.
        // Clearing first re-rendered the still-visible
        // review empty for a frame — dashed totals, the
        // title flipping Review meal -> Item log, and a
        // bogus "one portion can't be converted" line
        // (Dec 21 video ghost). The clear rides the next
        // runloop turn, after the sheet is gone; the
        // next presentation starts from fresh state
        // either way.
        onLogged?(targetMeal)
        dismiss()
        DispatchQueue.main.async {
            queuedItems = []
            queueIsDescribeEstimate = false
            describeUnmatched = []
        }
    }

    /// Logs a saved meal (Patch 92, E), restoring every field
    /// the snapshot carries — the exact semantics of the old
    /// `relogSavedMeal`, at ×1 (Patch 92.1, F5: the Servings
    /// multiplier is removed; the sheet dismisses, as the
    /// relog confirmation did).
    private func logSavedMeal(_ savedMeal: SavedMeal, to targetMeal: Meal) {
        // Patch 280 (N11): empty/undecodable meal must not
        // dismiss as a successful log.
        guard !savedMeal.snapshotEntries.isEmpty else {
            showEmptyMealAlert = true
            return
        }
        var nextOrder = nextSortOrder(meal: targetMeal)
        for item in savedMeal.snapshotEntries {
            let entry = FoodEntry(
                date: date, meal: targetMeal, foodName: item.name, brand: item.brand,
                calories: item.calories, protein: item.protein,
                carbs: item.carbs, fat: item.fat,
                fiber: item.fiber,
                sugar: item.sugar,
                sodium: item.sodium,
                servingAmount: item.servingAmount, servingUnit: item.servingUnit,
                servingWeightGrams: item.servingWeightGrams,
                foodKey: item.foodKey,
                cholesterol: item.cholesterol, vitaminC: item.vitaminC,
                vitaminD: item.vitaminD, vitaminB12: item.vitaminB12,
                calcium: item.calcium, iron: item.iron,
                magnesium: item.magnesium, potassium: item.potassium,
                zinc: item.zinc
            )
            entry.sortOrder = nextOrder
            nextOrder += 1
            modelContext.insert(entry)
        }
        // Patch 150 (F102): a failed save does not dismiss as
        // if the meal logged — the Add Meal screen stays open.
        // Patch 206 (F153): pending entries roll back on
        // failure, so a retry cannot duplicate the meal.
        guard modelContext.platonSave() else {
            showSaveFailedAlert = true
            return
        }
        onLogged?(targetMeal)
        dismiss()
    }

    /// The pushed page for one stack destination. The scanner
    /// is not one of these (Patch 243 cover); its handoffs push
    /// from `runPendingScannerHandoff`.
    @ViewBuilder
    private func destinationView(for destination: FoodSearchDestination) -> some View {
        switch destination {
        case .quickLog:
            // Patch 705: Log returns to the Nutrition day
            // view, like a single Add Food save (Patch 99).
            // The page's own dismiss() only popped one
            // typed level, back to this search page, so the
            // exit is owned here at the sheet root:
            // expand the meal, then leave the whole sheet
            // (exitSearch is dismiss() as a sheet, and the
            // one-level pop if ever pushed).
            QuickLogPage(meal: meal, date: date, onLogged: {
                onLogged?(meal)
                exitSearch()
            })
        case .customFood(let initialName, let openAddFoodAfterSave, let prefill):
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
                    replaceTop(with: .addFood(customFoodItem(custom)))
                },
                // Argument order (Patch 93.4.2): the memberwise
                // init takes `onCreated` before `pickMode`
                // (declaration order in `CustomFoodPage`).
                pickMode: isPickMode,
                prefill: prefill,
                // Patch 323: "Save & log" expands this meal.
                onLogged: { onLogged?(meal) }
            )
        case .addFood(let item):
            // Patch 93.4: in pick mode the detail hands its
            // portion to the picker callback instead of
            // logging — the same terminal dismiss as the queue
            // summary's onPick path, so one tap adds the food
            // to the meal under construction and returns to it.
            AddFoodView(
                food: item, meal: meal, date: date,
                onPick: isPickMode ? { queued in
                    // Patch 280 (N3): circle queue rides along;
                    // detail portion replaces queued same food.
                    var picked = queuedItems.filter { $0.item.id != queued.item.id }
                    picked.append(queued)
                    onPickItems?(picked)
                    dismiss()
                } : nil,
                // Patch 99: a single add from this search sheet
                // returns to the Nutrition tab on save (the
                // circle-queue flow still logs from the summary
                // and dismisses there). AddFoodView only calls
                // this for a fresh non-pick save.
                onLogged: { loggedMeal in
                    onLogged?(loggedMeal)
                    dismiss()
                }
            )
        case .itemLog:
            // Patch 92 (C): the queue summary. "Add foods" pops
            // this page (the summary's own dismiss); the final
            // log is owned here so it can clear the queue and
            // dismiss the sheet. In pick mode (Patch 92.1, F4)
            // the final button hands the queued portions to the
            // meal editor instead, and the sheet dismisses back
            // to it.
            ItemLogSummaryView(
                queuedItems: $queuedItems, meal: meal, date: date,
                onLog: { items, targetMeal in logQueuedItems(items, to: targetMeal) },
                isDescribeEstimate: queueIsDescribeEstimate,
                unmatchedItems: describeUnmatched,
                pickMode: isPickMode,
                onPick: { items in
                    onPickItems?(items)
                    exitSearch()
                }
            )
        case .addMeal(let id):
            // Patch 92 (E): the saved meal is looked up live, so
            // a pencil edit that renames/recomposes it is
            // reflected here on return.
            if let savedMeal = savedMeals.first(where: { $0.persistentModelID == id }) {
                AddSavedMealView(
                    savedMeal: savedMeal, meal: meal, date: date,
                    onEdit: { pushDestination(.editSavedMeal(id)) },
                    onDelete: {
                        // Patch 469: delete the template only;
                        // entries already logged from it stay.
                        // Pop back to the Meals list only when
                        // the checked save lands (a failed save
                        // rolls back and the meal stays).
                        modelContext.delete(savedMeal)
                        if modelContext.platonSaveChecked(), !navPath.isEmpty {
                            navPath.removeLast()
                        }
                    },
                    onLog: { targetMeal in logSavedMeal(savedMeal, to: targetMeal) }
                )
            } else {
                PlatonEmptyState(message: "This saved meal no longer exists.", systemImage: "tray")
                    .platonSheetTopChrome(title: "Add meal", paintsField: false)
            }
        case .addRecipe(let id):
            // Patch 345: shared Log Recipe page, defaulting to
            // the meal this sheet was opened for. Success logs,
            // expands that meal on return, and dismisses.
            if let recipe = recipes.first(where: { $0.persistentModelID == id }) {
                LogRecipePage(
                    recipe: recipe,
                    date: date,
                    onLog: { targetMeal, servings in
                        guard platonLogRecipe(recipe, to: targetMeal, servings: servings, on: date, context: modelContext) else { return false }
                        onLogged?(targetMeal)
                        dismiss()
                        return true
                    },
                    initialMeal: meal
                )
                .platonSheetTopChrome(title: "Log recipe", paintsField: false)
            } else {
                PlatonEmptyState(message: "This recipe no longer exists.", systemImage: "tray")
                    .platonSheetTopChrome(title: "Log recipe", paintsField: false)
            }
        case .editSavedMeal(let id):
            // Patch 92 (E pencil): the (D) editor prefilled with
            // this meal. Saving mutates the stored meal in place
            // (rename/recompose); the editor pops itself, landing
            // back on the Add Meal screen with fresh values.
            if let savedMeal = savedMeals.first(where: { $0.persistentModelID == id }) {
                SavedMealEditorView(
                    initialName: savedMeal.name,
                    initialItems: savedMeal.snapshotEntries,
                    otherNames: savedMeals.filter { $0.persistentModelID != id }.map(\.name),
                    saveButtonTitle: "Save meal",
                    title: "Edit meal",
                    paintsField: false,
                    initialEditingItems: true,
                    meal: meal,
                    date: date,
                    onSave: { name, items in
                        savedMeal.name = name
                        savedMeal.snapshotEntries = items
                        // Patch 150 (F102): the editor dismisses
                        // only when this save succeeds (see
                        // `editorSaveButton` in NutritionView).
                        return modelContext.platonSaveChecked()
                    }
                )
            } else {
                PlatonEmptyState(message: "This saved meal no longer exists.", systemImage: "tray")
                    .platonSheetTopChrome(title: "Edit meal", paintsField: false)
            }
        }
    }

    var body: some View {
        PlatonSheet {
            NavigationStack(path: $navPath) {
                VStack(spacing: PlatonLayout.gap) {
                    // Patch 120 (N-04): the reference order is
                    // search field FIRST, tiles second,
                    // underline tabs third (below). The ONE
                    // search field (PlatonSearchField in
                    // Design.swift) — the local pill-field
                    // helper that duplicated it was removed in
                    // Patch 28. Typing still searches debounced
                    // via the onChange below; Return also runs
                    // it.
                    // Patch 207 (user verdict, Dec 13, 2026):
                    // the field + tiles render on BOTH tabs.
                    // They used to be Food-tab-only, so tapping
                    // Meals removed the whole header block and
                    // the tabs jumped to the top — the whole
                    // screen changed instead of just the list
                    // switching (the Patch 120 tabs comment
                    // always said the field/tiles stay in
                    // place). Typing on the Meals tab switches
                    // to Food, since the search drives the
                    // food list.
                    // Patch 588 (Michael, Dec 27 11:36 PM):
                    // Add Food opens keyboard-DOWN — recents/
                    // tiles first, tap search to type. Reverses
                    // Patch 567 auto-focus here; beverage
                    // followed in 614, exercise in 683.
                    PlatonSearchField(placeholder: "Search for a food", text: $query)
                        .onSubmit(runSearch)
                        .onChange(of: query) { _, newValue in
                            if tab != .food, !newValue.isEmpty {
                                tab = .food
                            }
                            // Patch 120 (N-18): typing in the
                            // main field collapses the inline
                            // Describe bar.
                            if describeExpanded { collapseDescribe() }
                            scheduleSearch()
                        }
                    searchTiles
                    // Patch 120 (N-18): the inline Describe
                    // bar, below the tiles and above the tabs.
                    if describeExpanded {
                        describeBar
                    }

                    // Pick mode (Patch 92.1, F4) has no Meals
                    // tab: saved meals cannot be picked into a
                    // meal under construction. Patch 120 (N-04):
                    // underline tabs replace the segmented Picker
                    // (the reference `.foodtabs`).
                    if !isPickMode {
                        foodSearchTabs
                    }

                    if tab == .food || isPickMode {
                        // Patch 120.1: the "Create custom food"
                        // row no longer sits at the top of the
                        // food pane (Patch 120, N-17). Per
                        // Michael (Dec 9), it renders at the
                        // bottom of the typed-search results
                        // list and the no-results empty state
                        // only, once a query is typed — never
                        // in the empty-query browse state.
                        // Patch 92.1 (F1/F2): the strip shows
                        // whenever anything is queued. The
                        // paired list shows ONLY while the
                        // search box is empty AND paired foods
                        // exist — a typed query always drives
                        // the normal search results (before
                        // 92.1 the queue swallowed typed
                        // queries entirely, so search looked
                        // dead once a circle was tapped). With
                        // no co-occurrence data the paired
                        // section hides entirely and the normal
                        // empty-query content shows under the
                        // strip. Clearing the search or
                        // switching tabs does not clear the
                        // queue. Patch 120 (N-08): the Smart
                        // Suggestions setting OFF hides the
                        // paired section entirely too.
                        if !queuedItems.isEmpty {
                            selectedFoodsStrip
                        }
                        if showSmartSuggestions, !queuedItems.isEmpty, trimmedQuery.isEmpty, !filteredPairedItems.isEmpty {
                            pairedFoodsList
                        } else if trimmedQuery.isEmpty {
                            if recentItems.isEmpty {
                                // Patch 295: a dead database says
                                // so; it is not an empty history.
                                // Patch 735: three empty kinds —
                                // first time (avatar + next step)
                                // vs couldn't load (what failed,
                                // what still works). No-results
                                // below keeps Clear search.
                                if databaseAvailable {
                                    PlatonEmptyState(
                                        icon: "philosopher",
                                        title: "Add your first food",
                                        message: "Search above, scan a barcode, or use a tile — foods you log will show up here."
                                    )
                                } else {
                                    PlatonEmptyState(
                                        icon: "philosopher",
                                        title: "Database unavailable",
                                        message: "The built-in food database couldn't load. Your custom foods and live search still work — try searching, or add a custom food."
                                    )
                                }
                                // Patch 99: pin the hint to the top
                                // (Meals-tab precedent) — without an
                                // expanding child the branch floated
                                // mid-screen on first presentation.
                                Spacer()
                            } else {
                                recentsList
                            }
                        } else if visibleTypedResults.isEmpty && visibleTypedLiveResults.isEmpty {
                            // Patch 117: the Search Results header
                            // stays above the empty state.
                            // Patch 283: the header carries the
                            // filter control, and the active
                            // filter CAN empty this branch —
                            // matches may exist but be hidden
                            // by Favorites/Custom, which the
                            // message + clear button below say
                            // plainly.
                            searchResultsHeader
                            // Patch 100 Delta 3 (beauty #11):
                            // avatar form. The custom-food entry
                            // point below is the existing action
                            // — no destination invented.
                            if isSearchPending || liveSearchPending || fatSecretSearchPending {
                                // Patch 735: loading is its own
                                // kind — skeleton rows, never the
                                // empty state or the avatar.
                                searchSkeleton
                            } else if !databaseAvailable {
                                // Patch 295: database failure is
                                // not "no such food".
                                PlatonEmptyState(icon: "philosopher", title: "Database unavailable", message: "The built-in food database couldn't load, so built-in foods can't be searched right now. Custom foods and live results still work.")
                            } else if liveSearchFailed || fatSecretSearchFailed {
                                // Patch 535: Clear search pill —
                                // clears the query only; the
                                // existing `onChange(of: query)`
                                // schedule runs exactly as it
                                // does for a manual clear.
                                PlatonEmptyState(
                                    icon: "philosopher",
                                    title: "No results",
                                    message: "No local foods found for \"\(trimmedQuery)\", and the live lookup couldn't load — it may exist online. Check your connection and try again.",
                                    actionTitle: "Try again",
                                    action: { scheduleSearch() }
                                )
                            } else {
                                // Patch 535: one action pill —
                                // "Show all results" when the
                                // filter hid every match (the
                                // old clear-filter button, folded
                                // in), otherwise "Clear search"
                                // (query only, same onChange
                                // schedule as a manual clear).
                                PlatonEmptyState(
                                    icon: "philosopher",
                                    title: "No results",
                                    message: emptyResultsMessage,
                                    actionTitle: typedResultsAreFilterHidden ? "Show all results" : "Clear search",
                                    action: {
                                        if typedResultsAreFilterHidden {
                                            listFilter = .smart
                                        } else {
                                            query = ""
                                        }
                                    }
                                )
                            }
                            // Patch 117: helpful empty-state
                            // guidance (approved search plan).
                            // Patch 283: when the filter hid
                            // every match, spelling guidance is
                            // wrong — Patch 535: the empty
                            // state's "Show all results" pill
                            // takes its place.
                            if !isSearchPending, !liveSearchPending, !fatSecretSearchPending, !typedResultsAreFilterHidden {
                                searchEmptyGuidance
                            }
                            // No bundled or custom match: a search
                            // for an absent food must not dead-end
                            // — the row below is the entry point.
                            // Patch 128 (user verdict, Dec 10,
                            // 2026): the "+ Create custom food"
                            // button is removed. It was the only
                            // prefilled path (UM-11 / P-20,
                            // assistant-decided deviation: the
                            // searched name prefilled, kept
                            // against the reference's
                            // `openCustomForm(null)`, L33186).
                            // Patch 128.1 (user decision, Dec 10,
                            // 2026): prefill is RESTORED — the row
                            // below passes the searched name, as
                            // the removed button did. The
                            // hydration-mirror gating stays: the entry renders
                            // ONLY after a search with no
                            // results (Patch 91.15,
                            // user-directed). Patch 115: no live
                            // lookup to wait for, so the row
                            // shows at once.
                            // Patch 120.1: the "Create custom
                            // food" row at the bottom of the
                            // empty state too — Patch 128: the
                            // single affordance here, centered
                            // like the removed pill.
                            // Patch 128.1: prefill restored —
                            // the row passes the searched name,
                            // as the removed pill did.
                            if !isSearchPending, !liveSearchPending, !fatSecretSearchPending { createCustomRow(centered: true, prefillName: trimmedQuery) }
                            // Patch 99: pin the empty state to the
                            // top — same mid-screen float as the
                            // hint branch above.
                            Spacer()
                        } else {
                            // Patch 116: the Search Results header
                            // stays pinned above the scrolling
                            // results. Patch 283: it carries the
                            // filter control, and the results
                            // below are filtered by it.
                            searchResultsHeader
                            foodResultsList
                        }
                    } else if tab == .meals {
                        // Patch 92 (E): tapping a saved meal opens
                        // the Add Meal screen — the confirmation
                        // step the old relog alert used to be.
                        // The alert + `relogSavedMeal` are gone;
                        // the Add Meal screen logs with the same
                        // field restoration (see `logSavedMeal`).
                        savedMealsList
                    } else {
                        recipesList
                    }
                    // No Spacer at this level: the results/recents
                    // ScrollViews take the remaining height
                    // (PATCH24-MENU card lists). The empty branches
                    // above carry their own trailing Spacers
                    // (Patch 99) so they pin to the top instead of
                    // floating mid-screen.
                }
                // Patch 602: no Done pill and no 56pt reserve
                // over this footer — swipe the keyboard down
                // or tap a row (Apple way).
                // Patch 92 (C): the floating "Log items (N)" pill.
                // A bottom safe-area inset (not an overlay): the
                // lists shrink above it, nothing is covered, and
                // it exists only on this root page — pushed pages
                // replace the root and never see it. Hidden on
                // the Meals tab and whenever the queue is empty.
                .safeAreaInset(edge: .bottom) {
                    if tab == .food || isPickMode, !queuedItems.isEmpty {
                        Button(isPickMode ? "Add item\(queuedItems.count == 1 ? "" : "s") (\(queuedItems.count))" : "Log item\(queuedItems.count == 1 ? "" : "s") (\(queuedItems.count))") {
                            pushDestination(.itemLog)
                        }
                        .platonPrimary()
                        .padding(.horizontal, PlatonLayout.margin)
                        .padding(.bottom, PlatonLayout.space12)
                        // Patch 600: pad clear of the
                        // floating tab bar when this page
                        // is pushed (pick mode); 0 in the
                        // sheet host, no blank strip.
                        .platonPushedFooterClearance()
                    }
                }
                .padding(PlatonLayout.margin)
                // Patch 570 (#14): sheet root = X/Cancel;
                // pushed picker page = back chevron.
                .platonSheetTopChrome(title: "Add to \(meal.label)", onBack: exitSearch, paintsField: false, exit: isPushed ? .back : .close("Cancel")) { EmptyView() } // Patch 560.2: explicit empty trailing, as every other guarded-back call site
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
                // Patch 243: scanner cover (see showingScanner).
                .fullScreenCover(isPresented: $showingScanner, onDismiss: runPendingScannerHandoff) {
                    PlatonSheet {
                        OmniScannerPage(
                            meal: meal,
                            date: date,
                            onSelect: { item in
                                pendingScannerHandoff = .select(item)
                                // Patch 556: native cover
                                // dismissal slide (Apple-feel
                                // #1; Patch 399's cut is
                                // retired). Sequencing (Patch
                                // 243) is unchanged: the Add
                                // Food push still waits for
                                // onDismiss.
                                showingScanner = false
                            },
                            onAddCustom: { prefill in
                                pendingScannerHandoff = .addCustom(prefill)
                                showingScanner = false
                            },
                            onMealEstimate: { queries in
                                pendingScannerHandoff = .mealEstimate(queries)
                                showingScanner = false
                            },
                            onBack: { showingScanner = false }
                        )
                    }
                }
                .platonInstantTransition(value: showingScanner) // Patch 324
            }
            .platonInstantTransition(value: navPath) // Patch 332: full path, replace-top cuts too
            // Patch 264: plain save-failure message, on the
            // stack itself so it shows over the pushed queue
            // summary too, not only the root tabs.
            .overlay {
                // Patch 572: "Nothing to log" is a banner,
                // not a modal OK (Patch 565 grammar).
                if showEmptyMealAlert {
                    PlatonFeedbackBanner(
                        message: "Nothing to log — this saved meal has no foods in it, so nothing was logged."
                    ) { showEmptyMealAlert = false }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, PlatonLayout.gap)
                }
                if showSaveFailedAlert {
                    // Patch 565: non-modal banner, items stay live.
                    PlatonFeedbackBanner(
                        message: "Couldn't save — nothing was logged. Your items are still here; tap again to retry."
                    ) { showSaveFailedAlert = false }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, PlatonLayout.gap)
                }
            }
        }
    }

    private var searchTiles: some View {
        // D10: `.foodtile` — 4-column grid, 9pt gaps, radius 16,
        // surface fill, 12/600 label, min-height 76, gap 7,
        // padding 13/4/11. Labels are the v.126 HTML labels
        // (Barcode / AI Scan / Describe / Quick Log), not
        // invented. Patch 120 (N-14): icon + label in link ink,
        // no subtitle reservation (AI Scan's unavailability is
        // explained on its own page), and the Describe tile
        // carries the 2px link outline while its inline bar is
        // open. The Describe tile TOGGLES the inline bar —
        // there is no pushed Describe page anymore (N-18).
        HStack(spacing: PlatonLayout.gapRow) {
            // Patch 225: one Scan tile opens the omni-scanner
            // (Barcode / Label / Meal modes on one camera
            // surface), replacing the Barcode + AI Scan tiles.
            SearchTile(title: "Scan", systemImage: "barcode.viewfinder") { showingScanner = true }
            SearchTile(title: "Describe", systemImage: "text.bubble", isOn: describeExpanded) {
                if describeExpanded {
                    collapseDescribe()
                } else {
                    // Patch 207: opening the bar from the
                    // Meals tab switches to Food, where the
                    // estimate review logs.
                    if tab != .food { tab = .food }
                    describeExpanded = true
                }
            }
            // Quick Log hides in pick mode (Patch 93.4): it
            // inserts a real entry with no detail step, so no
            // pick callback could intercept it.
            if !isPickMode {
                SearchTile(title: "Quick Log", systemImage: "bolt.fill") { pushDestination(.quickLog) }
            }
        }
    }

    /// Patch 120 (N-04): the underline tab row replacing the
    /// segmented Picker — the reference `.foodtabs`. 16/600
    /// labels (muted off, text on), a 2.5px link underline
    /// under the active tab, a 1px full-width bottom border,
    /// 10/4/12 label padding, and 8pt top padding (12pt stack
    /// gap + 8 = the 20pt reference margin-top). The tabs sit
    /// left-aligned; switching tabs moves the underline but
    /// keeps the field/tiles above in place.
    private var foodSearchTabs: some View {
        // Patch 345: three tabs share the width equally, like
        // the reference Food / Meals / Recipes row.
        HStack(spacing: 0) {
            ForEach(FoodSearchTab.allCases, id: \.self) { option in
                let isActive = tab == option
                Button { tab = option } label: {
                    VStack(spacing: 0) {
                        Text(option.label)
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(isActive ? PlatonColor.text : PlatonColor.muted)
                            .padding(.top, PlatonLayout.space10)
                            .padding(.horizontal, PlatonLayout.space4)
                            .padding(.bottom, PlatonLayout.space12)
                        Rectangle()
                            .fill(isActive ? PlatonColor.accent : Color.clear)
                            .frame(height: 2.5)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .frame(maxWidth: .infinity)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(PlatonColor.line).frame(height: 1)
        }
    }

    /// Patch 120 (N-17), repositioned by Patch 120.1: the
    /// "Create custom food" row — the reference `.createcustom`
    /// row — now renders at the BOTTOM of the typed-search
    /// results list and the no-results empty state, only once
    /// a query is typed (never in the empty-query browse
    /// state). Patch 128.1
    /// (user decision, Dec 10, 2026): the empty-state
    /// instance opens the form PREFILLED with the searched
    /// name (the removed pill's behavior, restored) via the
    /// `prefillName` parameter; the results-bottom instance
    /// (default "") opens it EMPTY, as the row always did.
    /// Both instances center the circle + label group,
    /// like the removed pill's centered label (Patch 128
    /// centered the empty state only; Patch 128.2 centers
    /// the results-bottom instance too, per the user's
    /// "center it everywhere" verdict). The 26px gradient plus
    /// circle uses the app's primary-button gradient (nearest
    /// shared token — the reference gradient is unquoted).
    /// The 6pt top padding now gaps the row from the last
    /// result above it (previously the 18pt top-of-pane
    /// margin).
    private func createCustomRow(centered: Bool = false, prefillName: String = "") -> some View {
        Button {
            pushDestination(.customFood(initialName: prefillName, openAddFoodAfterSave: true, prefill: nil))
        } label: {
            HStack(spacing: PlatonLayout.gap) {
                // Patch 128: a leading Spacer balancing the
                // trailing one centers the group in both
                // instances (Patch 128.2: results-bottom too).
                if centered { Spacer() }
                ZStack {
                    Circle()
                        .fill(PlatonGradient.primaryButton)
                        .frame(width: 26, height: 26)
                    Image(systemName: "plus")
                        .platonFont(PlatonType.sub, weight: .bold)
                        .foregroundStyle(PlatonColor.buttonInk)
                }
                Text("Create custom food")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.cardPadV)
            .frame(minHeight: PlatonLayout.hitTarget)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    /// Patch 335: the inline Describe bar — a meal estimate,
    /// BWS-style, built only from the on-device database.
    /// Describe the whole meal ("2 eggs, toast with butter and
    /// a cup of coffee"), tap Estimate meal, and the parsed
    /// items with their portions and macros open in the Item
    /// Log review to check and edit before logging. Nothing
    /// logs from the bar itself, and no text leaves the phone.
    private var describeBar: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            Text("Describe your meal. Each item is estimated from the food database on this device — you review and fix portions before anything logs.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $describeText)
                    .accessibilityLabel("Describe your meal")
                    .platonFont(PlatonType.body)
                    .foregroundStyle(PlatonColor.text)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, PlatonLayout.pillPadH)
                    .padding(.vertical, PlatonLayout.gap)
                    .frame(minHeight: 64)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
                if describeText.isEmpty {
                    Text("e.g. 2 eggs and toast with butter")
                        .platonFont(PlatonType.body)
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.horizontal, PlatonLayout.pillPadH + 5)
                        .padding(.vertical, PlatonLayout.gap + 8)
                        .allowsHitTesting(false)
                }
            }
            if let describeEstimateMessage {
                Text(describeEstimateMessage)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                estimateDescribedMeal()
            } label: {
                // Patch 572: busy grammar (spinner + verb),
                // and the old extra 0.55 opacity over the
                // style's own disabled dim is gone — one dim.
                PlatonBusyLabel(
                    title: "Estimate meal",
                    busyTitle: "Estimating…",
                    isBusy: describeEstimating)
            }
            .platonPrimary()
            .disabled(describeEstimating
                || describeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityHint(describeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Describe your meal first, then estimate it." : "")
        }
        .onChange(of: describeText) { _, _ in
            // A new description invalidates the last outcome.
            describeEstimateMessage = nil
        }
    }

    /// Patch 335: parse the described meal into components,
    /// match each against the user's own foods plus the
    /// bundled database (the same pool and ranking typed
    /// search uses), price each at its described portion, and
    /// open the Item Log review. Matched items join the queue
    /// (nothing already queued is lost); unmatched components
    /// are named on the review page, never silently dropped.
    /// When nothing matches, the bar says so plainly and no
    /// review opens.
    private func estimateDescribedMeal() {
        let text = describeText.trimmingCharacters(in: .whitespacesAndNewlines)
        let components = parseDescribedMeal(text)
        guard !components.isEmpty else {
            describeEstimateMessage = "Describe the meal first — for example, \"2 eggs and toast with butter\"."
            return
        }
        describeEstimating = true
        describeEstimateMessage = nil
        let bundle = historyBundle
        let favoriteSet = bundle.expandedFavoriteKeys
        let boost = bundle.logCountBoost
        let often = bundle.oftenLoggedKeys
        let ownFoods = ownFoodsSnapshot()
        Task {
            let estimate = await Task.detached(priority: .userInitiated) {
                describeMealEstimate(
                    components: components,
                    ownFoods: ownFoods,
                    favorites: favoriteSet,
                    boost: boost,
                    oftenLogged: often
                )
            }.value
            describeEstimating = false
            guard text == describeText.trimmingCharacters(in: .whitespacesAndNewlines),
                  describeExpanded else { return }
            guard !estimate.items.isEmpty else {
                describeEstimateMessage = "Couldn't match any of that to the food database. Try naming each food plainly, or add it as a custom food."
                return
            }
            openEstimateReview(estimate)
        }
    }

    /// Patch 416: meal-photo estimate — the foods kept in
    /// the scanner, priced by the exact matcher Describe
    /// uses (own foods first, bundled database, one listed
    /// serving each: a photo cannot weigh food) and opened
    /// in the same Item Log review. Unmatched foods are
    /// named on the review; when nothing matches, the
    /// Describe bar opens with the reason instead of a
    /// dead end, so the meal can be named by hand.
    private func estimateMealPhoto(queries: [String]) {
        let components = queries.map {
            DescribedMealComponent(text: $0, quantity: nil, unit: nil, foodQuery: $0)
        }
        guard !components.isEmpty else { return }
        if tab != .food { tab = .food }
        let bundle = historyBundle
        let favoriteSet = bundle.expandedFavoriteKeys
        let boost = bundle.logCountBoost
        let often = bundle.oftenLoggedKeys
        let ownFoods = ownFoodsSnapshot()
        Task {
            let estimate = await Task.detached(priority: .userInitiated) {
                describeMealEstimate(
                    components: components,
                    ownFoods: ownFoods,
                    favorites: favoriteSet,
                    boost: boost,
                    oftenLogged: often
                )
            }.value
            guard !estimate.items.isEmpty else {
                describeExpanded = true
                describeEstimateMessage = "The foods recognized in that photo couldn't be matched to the food database. Describe the meal here instead, or search for each food."
                return
            }
            openEstimateReview(estimate)
        }
    }

    /// Merges an estimate (Describe or meal photo) into the
    /// queue — nothing already queued is lost, a repeat food
    /// adds to its queued portion — and opens the Item Log
    /// review. Nothing logs until the review's Log button.
    private func openEstimateReview(_ estimate: DescribeMealEstimateResult) {
        for item in estimate.items {
            LiveFoodCache.store(item.item)
            if let index = queuedItems.firstIndex(where: {
                $0.item.id == item.item.id && $0.unit == item.unit
            }), let existing = queuedItems[index].parsedAmount,
               let added = item.parsedAmount {
                queuedItems[index].amountText = exactNumberText(existing + added)
            } else {
                queuedItems.append(item)
            }
        }
        describeUnmatched = estimate.unmatched
        queueIsDescribeEstimate = true
        pushDestination(.itemLog)
    }

    /// Collapses the inline Describe bar and clears its state
    /// (fresh bar on the next expand). Called by the Describe
    /// tile toggle and by typing in the main search field.
    private func collapseDescribe() {
        describeExpanded = false
        describeText = ""
        describeEstimating = false
        describeEstimateMessage = nil
    }

    /// Toggles the favorite state for one searchable food: the
    /// star button on a search/Describe row (see
    /// `SearchResultRow`). The favorite key is the food's own
    /// `foodKey`, so favouriting here lifts the same food in
    /// every ranked list.
    private func toggleFavorite(for item: FoodItem) {
        // Patch 206 (F180/F153): equivalent stored keys count
        // as this food's star (un-starring removes them all);
        // a failed save rolls the context back in `platonSave`,
        // so no compensating insert/delete is needed — the
        // pre-206 restore compounded pending state.
        let equivalents = favorites.filter { foodKeysAreEquivalent($0.foodKey, item.foodKey) }
        if equivalents.isEmpty {
            modelContext.insert(FavoriteFood(foodKey: canonicalFoodKey(item.foodKey)))
            // Patch 208: a favorited live food is cached
            // on-device so it still renders offline (Recents /
            // Favorites filter) after the network is gone.
            // No-op for bundled/custom items.
            LiveFoodCache.store(item)
        } else {
            for record in equivalents { modelContext.delete(record) }
        }
        if !modelContext.platonSave() {
            showSaveFailedAlert = true
        }
    }

    /// One result row: tap the food to open Add Food (confirm
    /// screen whenever the amount/unit is not already known);
    /// the circle at the row's right edge toggles the food in
    /// the multi-log queue (Patch 92, B/C) — it never logs
    /// immediately. The row itself is the shared
    /// `SearchResultRow` helper (UM-32), also used by Describe
    /// rows, so the two lists cannot drift.
    private func foodRow(_ item: FoodItem, favoriteKeys: Set<String>, lastPortion: RecentLoggedPortion? = nil) -> some View {
        // Patch 452: every row resolves the last logged
        // measurement + portion (Recents passes its own,
        // identical by construction), so the row reads it and
        // the circle queues it — search and paired rows no
        // longer fall back to the listed serving.
        let resolvedPortion = lastPortion ?? lastLoggedPortion(for: item)
        return SearchResultRow(
            item: item,
            lastPortion: resolvedPortion,
            // Patch 295: equivalent keys (padded barcode,
            // legacy custom) count — the exact-match check
            // left the star looking unchanged after a tap.
            // Patch 453: O(1) membership — the expanded set
            // already carries canonical + legacy forms, so
            // exact/canonical/legacy lookups cover every
            // equivalence the old per-row scan over all
            // favorite keys checked (100 rows x favorites,
            // canonicalizing each pair, every render).
            isFavorite: favoriteKeys.contains(item.foodKey)
                || favoriteKeys.contains(canonicalFoodKey(item.foodKey))
                || (legacyCustomName(of: item.foodKey).map { favoriteKeys.contains($0) } ?? false),
            onTap: { openFoodDetail(item) },
            onToggleFavorite: { toggleFavorite(for: item) },
            isQueued: queuedItems.contains { $0.item.id == item.id },
            onToggleQueued: { toggleQueued(item, lastPortion: resolvedPortion) }
        )
    }

    /// Patch 92 (C): the horizontally scrollable strip of queued
    /// foods — list icon at the left, one pill per food (name +
    /// tiny × that quick-removes it). Patch 451: the strip is no
    /// longer the only visible state — a queued food's row circle
    /// fills in too (user, Dec 22, 2026: "I can't even tell an
    /// item has been selected. Little bubble doesn't get
    /// filled"). The strip stays as the summary + quick-remove.
    private var selectedFoodsStrip: some View {
        HStack(spacing: PlatonLayout.gapRow) {
            Image(systemName: "list.bullet")
                .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
                .foregroundStyle(PlatonColor.accent)
                .accessibilityHidden(true)
            // Patch 453: the strip scrolls to the newest chip
            // when one is added — before, a third pick sat
            // clipped at the right edge with its remove x
            // off-screen (Dec 22 video), reading as a glitch.
            ScrollViewReader { proxy in
            // Patch 571 (#23): the one horizontal rail —
            // edge fade, peek, view-aligned snap. It
            // bleeds trailing only: the leading edge sits
            // beside the list icon, not the screen edge.
            PlatonHorizontalRail(bleedLeading: 0) {
                    ForEach(queuedItems) { queued in
                        HStack(spacing: PlatonLayout.space6) {
                            Text(queued.item.name)
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: 200, alignment: .leading)
                            Button {
                                removeQueued(id: queued.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .platonFont(PlatonType.caption, weight: .bold)
                                    .foregroundStyle(PlatonColor.accent)
                                    // Patch 295: 44pt hit target.
                                    // Patch 728: it stays 44x44,
                                    // invisible — only the
                                    // capsule below got thinner.
                                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PlatonPressOpacityStyle())
                            // Patch 728: the x's layout slot
                            // is 20pt wide (negative padding,
                            // the Patch 566 star/trash
                            // precedent), so the visible
                            // capsule hugs the name instead
                            // of carrying a 44pt-wide empty
                            // slot. The 44pt hit frame stays
                            // centred on the glyph: it
                            // reaches 12pt each side, ending
                            // exactly at the capsule's
                            // trailing edge (12pt padding)
                            // and over the last few points
                            // of the name, which is not
                            // itself tappable.
                            .padding(.horizontal, -(PlatonLayout.hitTarget - 20) / 2)
                            .accessibilityLabel("Remove \(queued.item.name) from selection")
                        }
                        .padding(.horizontal, PlatonLayout.margin)
                        // Patch 728: visible capsule 34pt
                        // (was ~60: 44pt x + 8pt padding top
                        // and bottom), centred in a 44pt
                        // layout row. The row must stay 44
                        // or the rail would clip the x's
                        // 44pt hit target to the capsule —
                        // the strip still gives back 16pt
                        // to the results below. No
                        // clipShape: the capsule is the
                        // background shape only, so nothing
                        // clips the invisible hit frame.
                        .frame(height: PlatonLayout.hitTarget)
                        .background {
                            // 44 - 5 - 5 = 34 visible
                            // (the segment-pill precedent).
                            Capsule()
                                .fill(PlatonColor.surfaceSecondary)
                                .padding(.vertical, (PlatonLayout.hitTarget - 34) / 2)
                        }
                        .id(queued.id)
                    }
            }
            .onChange(of: queuedItems.count) { oldCount, newCount in
                // Patch 571 (#23): scroll-to-newest
                // animates on the shared spring instead of
                // cutting (Reduce Motion cuts via
                // PlatonMotion), and only when a pill was
                // added — removing one no longer yanks the
                // strip to the end.
                if newCount > oldCount, let last = queuedItems.last {
                    withAnimation(PlatonMotion.spring) {
                        proxy.scrollTo(last.id, anchor: .trailing)
                    }
                }
            }
            }
        }
    }

    /// Patch 92.1 (F2): the paired-foods list that replaces
    /// search results while the queue is non-empty and the
    /// search box is empty — "Often logged together" with the
    /// "Smart" treatment. The heading is the user's words:
    /// these are foods logged TOGETHER with the queued foods
    /// (same meal instance), never meal-frequency. Patch 116
    /// (F53): the "Smart" label + filter icon is now the real
    /// filter control (`filterControl`): tapping it opens the
    /// Smart / Favorites / Custom / All menu, and the label
    /// shows the active filter. The rows are the same `foodRow`
    /// (circle toggles the queue), so a paired food joins the
    /// queue the same way. This list renders only when the
    /// FILTERED paired rows are non-empty — with no
    /// co-occurrence data, or with the active filter hiding
    /// every row, the section hides entirely; the caller falls
    /// through to the normal empty-query content.
    private var pairedFoodsList: some View {
        let favoriteKeys = historyBundle.expandedFavoriteKeys
        return ScrollView {
            // Patch 363: plain VStack, not LazyVStack — lazy
            // row recycling overlapped row text while
            // scrolling (Patch 344, Meals list; Dec 20 video,
            // Recents/results).
            VStack(spacing: PlatonLayout.gapRow) {
                PlatonSectionHeader(title: "Often logged together") {
                    filterControl
                }
                ForEach(filteredPairedItems, id: \.id) { item in
                    foodRow(item, favoriteKeys: favoriteKeys)
                }
            }
            // Patch 595: Done-pill clearance is the root
            // safe-area inset (see body), not list padding.
        }
    }

    private var recentsList: some View {
        let favoriteKeys = historyBundle.expandedFavoriteKeys
        return ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                // D29: the shared header is now 16/700 (verified —
                // not double-applied). Its 12pt top padding plus
                // the parent stack's 12pt gap gives the reference
                // 24pt top margin; row spacing is 10.
                // V-21: heading→first-row rendered 12 (header
                // bottom padding) + 10 (stack spacing) = 22;
                // `.foodsec` margin-bottom is 14 (source L799).
                // Compensate locally with −8 on the header —
                // the shared header is NOT changed.
                // Patch 116 (F53): the Recents header carries the
                // same filter control as the paired-foods header
                // (trailing-view slot of the shared header — the
                // shared component itself is untouched). When the
                // active filter hides every recent, the header
                // stays with a one-line note, so the control is
                // never stranded out of reach.
                PlatonSectionHeader(title: "Recents") {
                    filterControl
                }
                if filteredRecentItems.isEmpty {
                    Text(filterEmptyBrowseNote)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                ForEach(filteredRecentItems, id: \.id) { item in
                    // Patch 349: Recents rows read the last
                    // logged portion (see computeRecentItems).
                    foodRow(item, favoriteKeys: favoriteKeys, lastPortion: browseCache.recentPortions[item.id])
                }
            }
            // Patch 595: Done-pill clearance is the root
            // safe-area inset (see body), not list padding.
        }
    }

    private var foodResultsList: some View {
        let favoriteKeys = historyBundle.expandedFavoriteKeys
        return ScrollView {
            VStack(spacing: PlatonLayout.gapRow) {
                // Patch 206 (F154): one flat ranked list — the
                // engine order (favorites, boost, often-logged,
                // tier) with customs merged by rank. No history
                // partition demotes a favorite below logged
                // matches. Patch 283: the rows are the typed
                // results under the active filter
                // (`visibleTypedResults`) — ranked under
                // Smart/Favorites/Custom, plain alphabetical
                // under All.
                ForEach(visibleTypedResults, id: \.id) { item in
                    foodRow(item, favoriteKeys: favoriteKeys)
                }
                // Patch 208: live Open Food Facts rows append
                // directly below the local list in the same
                // continuous list — no header, no visual
                // separation (user correction, Dec 13, 2026).
                // They fill in after the local results render;
                // dedupe against local happens in
                // `visibleLiveResults`. When local is empty
                // this section IS the list, and the
                // create-custom row still renders at the
                // bottom, below. Patch 283: filtered by the
                // active filter like the local rows; under
                // All this segment is empty because the live
                // rows already ride in the alphabetical list
                // above.
                ForEach(visibleTypedLiveResults, id: \.id) { item in
                    foodRow(item, favoriteKeys: favoriteKeys)
                }
                // Patch 295: live state is said out loud —
                // still loading, or failed with local rows
                // shown — never silently local-only.
                if liveSearchPending || fatSecretSearchPending {
                    HStack(spacing: PlatonLayout.gapRow) {
                        SwiftUI.ProgressView()
                            .controlSize(.small)
                        Text("Checking live results…")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if liveSearchFailed || fatSecretSearchFailed {
                    Text("Live results couldn't load — showing foods on this device only.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !databaseAvailable {
                    Text("The built-in food database couldn't load — showing your foods and live results only.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Patch 120.1: the "Create custom food" row
                // (Patch 120, N-17) takes the bottom-of-list
                // slot, replacing the Patch 99 compact button
                // — one create affordance at the bottom of the
                // results, opening the form EMPTY, as the row
                // did at the top. A search whose results are
                // not what was wanted must not dead-end. No
                // live-lookup gate: the row shows after any
                // typed search. Patch 128: the prefilled
                // no-results button in the empty branch is
                // removed, leaving only the centered row
                // there; Patch 128.1 restores the prefill
                // through that row (the searched name). In
                // pick mode the bottom slot previously
                // prefilled the query; it now opens empty,
                // like the row always did.
                // Patch 713: fatsecret attribution — the
                // smallest compliant form (official badge,
                // linked), once at the foot of the list and
                // only while fatsecret rows are on screen.
                // Legally required; no other source
                // distinction is shown.
                if visibleTypedResults.contains(where: { $0.source == "fatsecret" }),
                   let badgeURL = FatSecretService.attributionBadgeURL,
                   let linkURL = FatSecretService.attributionLinkURL {
                    Link(destination: linkURL) {
                        AsyncImage(url: badgeURL) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            Text("Nutrition information provided by fatsecret Platform API")
                                .platonFont(PlatonType.caption, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .frame(height: 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityLabel("Nutrition information provided by fatsecret Platform API")
                }
                createCustomRow(centered: true)
            }
            // Patch 595: Done-pill clearance is the root
            // safe-area inset (see body), not list padding.
        }
        // Patch 544: row swaps cut, never cross-fade — typing
        // replaced the list under an implicit animation and
        // old/new rows overlapped mid-keystroke (Dec 26, 2026
        // video; Patch 527 precedent in the exercise picker).
        .transaction(value: visibleTypedResults.map(\.id) + visibleTypedLiveResults.map(\.id)) { transaction in
            transaction.animation = nil
        }
        // Patch 280 (N5): previous query's rows stay visible
        // while searching (Patch 120.2) but cannot be tapped
        // into logging the wrong food. Patch 453: the 0.55
        // opacity dim is gone — it flashed the whole list
        // dim/bright on every keystroke (the glitchy feel in
        // the Dec 22 video); the header already says
        // "Searching…" and disabled still blocks taps.
        .disabled(isSearchPending)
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
                    // Patch 206 (F223): shared empty state; the
                    // Spacer still pins the branch to the top.
                    // Patch 535: proper empty state.
                    PlatonEmptyState(
                        icon: "bookmark",
                        title: "No saved meals yet",
                        message: "Save a meal from the Nutrition tab and it will show up here, ready to log."
                    )
                    .padding(.top, 24)
                    Spacer()
                }
            } else {
                ScrollView {
                    // Patch 344: plain VStack, not LazyVStack —
                    // lazy row recycling compressed rows and
                    // overlapped their text while scrolling the
                    // Meals list (Dec 20 video). Saved meals are
                    // a short list; render them all.
                    VStack(spacing: PlatonLayout.gapRow) {
                        ForEach(savedMeals) { meal in
                            // D30: `.librow` geometry, built
                            // locally — the shared PlatonCardRow
                            // is now the `.set-row` variant
                            // (subtitle muted 14/500), which
                            // differs on subtitle size/color.
                            // No `.lm1`/`.lm2` meta: excluded
                            // (§10), flagged. The whole row is
                            // the tap zone, as before. Patch 92
                            // (E): the tap opens the Add Meal
                            // screen instead of the relog alert.
                            Button {
                                pushDestination(.addMeal(meal.persistentModelID))
                            } label: {
                                HStack(spacing: PlatonLayout.gap) {
                                    VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                                        Text(meal.name)
                                            .platonFont(PlatonType.body, weight: .semibold)
                                            .foregroundStyle(PlatonColor.text)
                                            .lineLimit(1)
                                        Text("\(meal.snapshotEntries.count) \(meal.snapshotEntries.count == 1 ? "item" : "items")")
                                            .platonFont(PlatonType.footnote, weight: .medium)
                                            .foregroundStyle(PlatonColor.muted)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    // Patch 344 (user, Dec 20): macros
                                    // on the right of the meal row,
                                    // Cal over protein, like the
                                    // reference Meals list and the
                                    // saved-meals manage page.
                                    VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                                        Text("\(meal.snapshotEntries.reduce(0) { $0 + $1.calories }.macroWholeNumber) Cal")
                                            .platonFont(PlatonType.sub, weight: .semibold)
                                            .foregroundStyle(PlatonColor.text)
                                            .monospacedDigit()
                                            .lineLimit(1)
                                        Text("\(meal.snapshotEntries.reduce(0) { $0 + $1.protein }.macroWholeNumber)g protein")
                                            .platonFont(PlatonType.footnote, weight: .medium)
                                            .foregroundStyle(PlatonColor.muted)
                                            .monospacedDigit()
                                            .lineLimit(1)
                                    }
                                    Image(systemName: "chevron.right")
                                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                                        .foregroundStyle(PlatonColor.faint)
                                }
                                .padding(.horizontal, PlatonLayout.cardPadH)
                                .padding(.vertical, PlatonLayout.cardPadV)
                                .frame(minHeight: PlatonLayout.rowCardHeight)
                                .background(PlatonColor.surface)
                                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                            }
                            .buttonStyle(PlatonPressOpacityStyle())
                        }
                    }
                }
            }
        }
    }

    /// Patch 345: the Recipes tab list — stored recipes with
    /// per-serving Cal/protein on the right (same row as the
    /// Nutrition Recipes page), tap to pick servings and log.
    /// Plain VStack for the same scroll reason as saved meals.
    private var recipesList: some View {
        Group {
            if recipes.isEmpty {
                VStack {
                    // Patch 535: proper empty state.
                    PlatonEmptyState(
                        icon: "book",
                        title: "No recipes yet",
                        message: "Recipes arrive by CSV import (Settings \u{2192} Import/Export) and will show up here, ready to log. Recipes cannot be created in the app yet."
                    )
                    .padding(.top, 24)
                    Spacer()
                }
            } else {
                ScrollView {
                    VStack(spacing: PlatonLayout.gapRow) {
                        ForEach(recipes) { recipe in
                            recipeRow(recipe)
                        }
                    }
                }
            }
        }
    }

    private func recipeRow(_ recipe: Recipe) -> some View {
        let servings = max(recipe.servings, 1)
        let items = recipe.ingredientItems
        let perServingCalories = items.reduce(0) { $0 + $1.calories } / Double(servings)
        let perServingProtein = items.reduce(0) { $0 + $1.protein } / Double(servings)
        return Button {
            pushDestination(.addRecipe(recipe.persistentModelID))
        } label: {
            HStack(spacing: PlatonLayout.gap) {
                VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                    Text(recipe.name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                        .lineLimit(1)
                    Text(verbatim: "Makes \(servings) " + (servings == 1 ? "serving" : "servings") + " \u{00B7} \(items.count) " + (items.count == 1 ? "ingredient" : "ingredients"))
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                    Text("\(perServingCalories.macroWholeNumber) Cal")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                        .monospacedDigit()
                        .lineLimit(1)
                    Text("\(perServingProtein.macroWholeNumber)g protein")
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.faint)
            }
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.cardPadV)
            .frame(minHeight: PlatonLayout.rowCardHeight)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("\(recipe.name), makes \(servings) serving\(servings == 1 ? "" : "s"). Tap to log.")
    }

    /// Search as the user types (debounced 0.3s), so results appear
    /// without waiting for the Return key. A new keystroke cancels
    /// the pending debounced search so stale searches never pile
    /// up behind typing.
    private func scheduleSearch() {
        isSearchPending = !trimmedQuery.isEmpty
        // Patch 295: live state resets with the keystroke.
        liveSearchPending = trimmedQuery.count >= 2
        liveSearchFailed = false
        // Patch 713: fatsecret state resets with the
        // keystroke too; pending only when configured.
        fatSecretSearchPending = FatSecretService.isConfigured && trimmedQuery.count >= 2
        fatSecretSearchFailed = false
        searchTask?.cancel()
        // Patch 363: cancel the in-flight bundled search too.
        searchCancelFlag?.cancel()
        // Patch 208: a new keystroke also cancels the in-flight
        // live fetch; its landing guard would discard it anyway,
        // but the request itself should not run to completion
        // for a query the user has already typed past.
        liveSearchTask?.cancel()
        fatSecretSearchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            runSearch()
        }
    }

    /// Runs the search for the current query. SPEED-FIRST: the
    /// bundled search runs off the main thread and the results
    /// publish the moment it returns. Patch 208: the live Open
    /// Food Facts fetch starts alongside it (same debounce,
    /// same generation guard) and its guarded rows append
    /// below the local list when they land; failure is silent
    /// and local-only.
    private func runSearch() {
        let searched = trimmedQuery
        databaseAvailable = FoodDatabase.isDatabaseAvailable
        isSearchPending = !searched.isEmpty // Patch 280: Return-key path too
        searchGeneration += 1
        let generation = searchGeneration
        guard !searched.isEmpty else {
            // An empty query shows recents/hint text, never the
            // results list: no search.
            results = []
            isSearchPending = false
            // Patch 208: live rows clear with the query too.
            liveSearchTask?.cancel()
            liveResults = []
            liveQuery = ""
            liveSearchPending = false
            liveSearchFailed = false
            // Patch 713: fatsecret rows clear with the query.
            fatSecretSearchTask?.cancel()
            fatSecretResults = []
            fatSecretQuery = ""
            fatSecretSearchPending = false
            fatSecretSearchFailed = false
            return
        }
        // Patch 120.2 (F56): do NOT clear the previous query's
        // results here. Patch 99 cleared them so stale hits never
        // sat on screen — but the clear flashed the "No results"
        // empty state on every keystroke while the debounced
        // search ran, and the sheet card jumped up and back with
        // each swing. Michael's call (Dec 9) overrides Patch 99:
        // the old results stay visible until the new ones land.
        // The generation guard at the landing assignment still
        // discards searches overtaken by a newer search, so a
        // stale landing can never overwrite fresher results.
        // Accepted tradeoff: a genuinely-empty new query briefly
        // shows the previous query's results (~0.3s debounce)
        // before the empty state lands.
        let bundle = historyBundle
        let favoriteSet = bundle.expandedFavoriteKeys
        let often = bundle.oftenLoggedKeys
        // Patch 117: log-count boost map for the search engine
        // (foodKey → times logged, whole history). Snapshot on
        // the main thread like `often` and the customs below:
        // the detached search never touches @Query state.
        // Patch 206 (W2-12/F180): often-logged promotes by
        // foodKey (frequency, then recency), boost keys are
        // canonical; Quick Log entries (no key) promote
        // nothing.
        let boostCounts = bundle.logCountBoost
        // The user's own foods (Patch 214: customs + cached
        // live foods + log-history reconstructions) live outside
        // the bundled database: snapshot them on the main thread
        // (small N) so the detached search below never touches
        // @Query state.
        let customsSnapshot = ownFoodsSnapshot()
        // Patch 208: live text search, alongside the bundled
        // search and under the same generation guard. Typed
        // food search only — drinks, Describe, and barcode are
        // untouched. Only the query text leaves the device.
        // The landing dedupes against the local list as it
        // stands then, and `visibleLiveResults` re-dedupes at
        // render time, so no ordering of the two landings can
        // show a food twice. Cancellation (new keystroke,
        // cleared query) and every failure land as an empty
        // list: silently local-only, never an error.
        liveSearchTask?.cancel()
        liveSearchPending = searched.count >= 2
        liveSearchFailed = false
        // Patch 713: fatsecret fetch alongside, same
        // generation guard. Unconfigured = no task, no
        // request, search exactly as before.
        fatSecretSearchTask?.cancel()
        fatSecretSearchPending = FatSecretService.isConfigured && searched.count >= 2
        fatSecretSearchFailed = false
        if FatSecretService.isConfigured {
            fatSecretSearchTask = Task {
                let outcome = await FatSecretService.search(query: searched)
                guard !Task.isCancelled,
                      generation == searchGeneration,
                      searched == trimmedQuery else { return }
                fatSecretSearchPending = false
                switch outcome {
                case .success(let items):
                    fatSecretResults = items
                    fatSecretQuery = searched
                case .failure:
                    fatSecretResults = []
                    fatSecretQuery = searched
                    fatSecretSearchFailed = true
                }
            }
        }
        liveSearchTask = Task {
            // Patch 295: failure is distinguishable from an
            // empty success and is shown, not swallowed.
            let outcome = await OpenFoodFactsService.searchLiveFoodsResult(query: searched)
            guard !Task.isCancelled,
                  generation == searchGeneration,
                  searched == trimmedQuery else { return }
            liveSearchPending = false
            switch outcome {
            case .success(let candidates):
                liveResults = OpenFoodFactsService.rankLiveCandidates(
                    candidates, query: searched, excludingLocal: results)
                liveQuery = searched
            case .failure:
                liveResults = []
                liveQuery = searched
                liveSearchFailed = true
            }
        }
        // The bundled search (SQLite tiers + sort) runs detached, off
        // the main thread: typing must never wait on filtering.
        // The `await` suspends without blocking; publishing back
        // to `results` resumes on the main actor. The generation
        // guard discards searches overtaken by a newer search.
        searchCancelFlag?.cancel()
        let cancelFlag = SearchCancelFlag()
        searchCancelFlag = cancelFlag
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                FoodDatabase.search(
                    searched, favorites: favoriteSet,
                    oftenLogged: often, boost: boostCounts,
                    shouldCancel: { cancelFlag.isCancelled }
                )
            }.value
            guard generation == searchGeneration, searched == trimmedQuery else { return }
            // Merge the custom foods matching the query so foods
            // the user created are findable again instead of
            // write-only. Patch 206 (F154): customs merge BY
            // RANK (favorites, boost, often-logged) interleaved
            // with the bundled order, where before they trailed
            // up to 100 bundled rows regardless of history.
            // Exact-duplicate custom records merge once; distinct
            // records sharing a name/brand are all kept (see
            // `mergeCustomFoods`). Matching uses the bundled
            // fold (Patch 206, W2-15: ß/ø/æ included), so
            // diacritics do not hide a custom food. Token
            // matching (Patch 93.4): every word of the query
            // must appear in the name/brand, in any order —
            // the bundled rule — so "breast grilled" finds
            // "Grilled Chicken Breast". The whole-query
            // substring match stays as a fallback.
            let q = foldedSearchText(searched)
            let tokens = descriptionTokens(searched)
            let customs = customsSnapshot
                .filter {
                    matchesDescriptionTokens(name: $0.name, brand: $0.brand, tokens: tokens)
                        || foldedSearchText($0.name).contains(q)
                        || foldedSearchText($0.brand ?? "").contains(q)
                }
            // Patch 228: see Describe merge — own foods dedupe
            // among themselves; an edited database copy
            // replaces its bundled twin in mergeRankedResults.
            let newCustoms = mergeCustomFoods(customs, into: [])
            isSearchPending = false
            let merged = orderSearchResults(
                mergeRankedResults(
                    bundled: found, customs: newCustoms,
                    favorites: favoriteSet, boost: boostCounts, oftenLogged: often,
                    query: searched
                ),
                query: searched, favoriteKeys: favoriteSet
            )
            // Patch 283: the merge caps at 100 rows, so an own
            // favorite/custom match ranked past the cap would
            // vanish before the typed Favorites/Custom filter
            // ever saw it. Retain those own matches past the
            // cap (small N, own foods only); under Smart they
            // simply close the list, under All they sort in
            // alphabetically. Bundled favorites need no such
            // retention — the engine ranks them first.
            let mergedIDs = Set(merged.map(\.id))
            // Patch 680: retention must not re-add an
            // identical-display twin the merge deduped away.
            let mergedDisplayKeys = Set(merged.map { item in
                foodDisplayDedupeKey(name: item.name, brand: item.brand, serving: item.serving, servingUnit: item.servingUnit, calories: item.calories, protein: item.protein)
            })
            let retainedOwn = newCustoms.filter { item in
                !mergedIDs.contains(item.id)
                    && !mergedDisplayKeys.contains(foodDisplayDedupeKey(name: item.name, brand: item.brand, serving: item.serving, servingUnit: item.servingUnit, calories: item.calories, protein: item.protein))
                    && (item.source == "Custom food"
                        || favoriteSet.contains { foodKeysAreEquivalent($0, item.foodKey) })
            }
            results = merged + retainedOwn
        }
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
/// the star. The circle is a third sibling control with the
/// same precedence (Patch 92, B/C: it toggles the selection
/// queue on search rows; decorative on Describe rows). The
/// star is always shown
/// (filled, surface-3 when not a favorite, link when it is).
/// Device confirmation of the precedence remains outstanding.
/// Full-width tap zone (UM-7): the row-tap label fills the
/// card width, so tapping the middle/right of a row opens Add
/// Food; only the star and circle controls keep their own taps.
/// One search/Describe result row: the ONE shared row helper
/// for this file (UM-32, Patch 31), used by both `foodRow` and
/// the Describe rows, so the two lists cannot drift apart.
///
/// D11 rebuild (V-12, Patch 67): `.foodrow` geometry +
/// two-sided layout — surface fill, radius 18, padding
/// 11/12/11/8; 44x44 radius-13 foodicon with the 24x24
/// `.favbtn` badge INSIDE it (absolute −9px, surface circle,
/// 13px filled star, muted off / link on — Patch 150, N-P3-6,
/// the same off-token as Add Food's star); name 16/600,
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
/// Food and never toggles the star. The circle is a third
/// sibling control with the same precedence (Patch 92, B/C).
/// The star
/// is always shown (filled, muted when not a favorite,
/// link when it is). Device confirmation of the precedence
/// remains outstanding.

private struct SearchResultRow: View {
    var item: FoodItem
    /// Patch 349: Recents only — the last logged portion.
    /// When set, the right meta reads that portion's
    /// calories/protein and amount/unit instead of the listed
    /// serving, matching the detail page's prefill. Nil on
    /// every search/paired/Describe row (listed serving).
    var lastPortion: RecentLoggedPortion? = nil
    var isFavorite: Bool
    var onTap: () -> Void
    var onToggleFavorite: () -> Void
    /// Patch 92 (C): whether this food is in the parent's
    /// selection queue.
    var isQueued: Bool = false
    /// Patch 92 (C): queue toggle for the circle. Nil means the
    /// circle is decorative (no queue context); non-nil means
    /// the circle is the queue affordance.
    var onToggleQueued: (() -> Void)? = nil

    /// Brand-only subline (V-09/V-12): `food.brand`, empty
    /// when unbranded, never the source.
    private var sublineText: String {
        item.brand ?? ""
    }

    /// Patch 544: the meta prices the SHOWN portion from the
    /// CURRENT food record, through the same scale the queue
    /// and Item log use — never the stored entry's calories.
    /// The last logged entry can predate a value correction
    /// (Sola bagel logged at 120, record later rewritten to
    /// 173 by the Patch 417 overlay), so the row read 120
    /// while tapping through logged 173 for the same 85 g
    /// (Dec 26, 2026 video). Row, queue, Item log and Add
    /// food now always agree; the stored entry values remain
    /// only as the fallback when the shown portion cannot
    /// convert for this record (never a guessed price).
    private var shownCalories: Double {
        guard let lastPortion else { return item.calories }
        guard let scale = scaleForAmount(
            amount: lastPortion.amount, selectedUnit: lastPortion.unit,
            serving: item.serving, servingUnit: item.servingUnit,
            servingWeightGrams: item.servingWeightGrams,
            gramsPerUnit: gramsPerMassUnit(lastPortion.unit),
            unitWeightsGrams: effectiveUnitWeights(base: item.unitWeightsGrams, foodKey: item.foodKey)
        ) else { return lastPortion.calories }
        return scale * item.calories
    }

    private var shownProtein: Double {
        guard let lastPortion else { return item.protein }
        guard let scale = scaleForAmount(
            amount: lastPortion.amount, selectedUnit: lastPortion.unit,
            serving: item.serving, servingUnit: item.servingUnit,
            servingWeightGrams: item.servingWeightGrams,
            gramsPerUnit: gramsPerMassUnit(lastPortion.unit),
            unitWeightsGrams: effectiveUnitWeights(base: item.unitWeightsGrams, foodKey: item.foodKey)
        ) else { return lastPortion.protein }
        return scale * item.protein
    }

    var body: some View {
        HStack(spacing: PlatonLayout.gapRow) {
            // `.foodicon`: 44x44, radius 13, `--bg` fill, muted
            // glyph, with the `.favbtn` badge INSIDE it (V-12):
            // absolute top/left −9px, 24x24 surface circle,
            // 13px filled star, muted when off, link when on
            // (Patch 150, N-P3-6: the off-colour is `muted`,
            // matching Add Food's star — the same token on both
            // surfaces; the old `surface3` here is gone). The SF
            // fork.knife stands in for the reference cloche SVG
            // (no cloche SF Symbol exists) — glyph rendering is
            // device-only.
            // Patch 92 (A): the glyph is CENTRED in the tile, as
            // the reference's flex-centred `.foodicon` (L800)
            // centres it. The previous `ZStack(alignment:
            // .topLeading)` parked the glyph at the tile's
            // top-leading corner — directly under the badge at
            // offset (−9, −9) — so the star overlapped the glyph
            // on every row. The badge now hangs off the corner
            // via an `.overlay(alignment: .topLeading)` with the
            // same −9pt offset, and the glyph sits in the middle
            // where the badge never reaches. The badge Button
            // sits in this tile, a sibling of the row-tap Button
            // below, never nested in it.
            ZStack {
                // Patch 206 (F221/F237): large tile geometry
                // (46 / radiusS / 21pt glyph). The star badge
                // below keeps its pre-206 form (Patch 206.6):
                // Patch 206 also stripped the badge circle and
                // centred a 20pt naked star on the tile corner,
                // which overflowed the row and clipped against
                // the row above (user screenshot, Dec 13, 2026).
                RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                    .fill(PlatonColor.bg)
                    .frame(width: PlatonLayout.tileLarge, height: PlatonLayout.tileLarge)
                // Patch 234: category emoji in the tile
                // (generic glyphs, no reference artwork);
                // star badge overlay below unchanged.
                Text(foodIconEmoji(forName: item.name))
                    .platonFont(PlatonType.title)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) {
                // Patch 455: corner badge, top-left (mockup A,
                // user pick Dec 22, 2026: "I like A but on the
                // top left"). The 44pt tap frame used to centre
                // the 24pt badge inside itself, and that frame
                // overlays a 38pt tile — so the badge landed
                // dead-centre on the food icon and hid it
                // (user screenshot, Dec 22, 2026). Now the
                // badge is 20pt, aligned to the tap frame's
                // top-leading corner and offset (-3, 0): the
                // container is 44 tall with the 38pt tile
                // centred in it, so the badge sits 3pt outside
                // the tile's top and left edges, on the corner,
                // and the icon shows whole. The invisible 44pt
                // tap target, sibling tap precedence, and
                // always-shown filled star (muted off, accent
                // on) are unchanged; overlay, so row layout
                // does not move. Content draws unclipped
                // (Patch 99.9), so the corner overhang renders
                // whole inside the row's leading/top padding.
                Button(action: onToggleFavorite) {
                    Image(systemName: "star.fill")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(isFavorite ? PlatonColor.accent : PlatonColor.muted)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(PlatonColor.surface))
                        // Patch 544: no per-row shadow — a
                        // shadow on every scrolling row forces
                        // offscreen compositing per row and
                        // left ghost trails while scrolling
                        // results (Dec 26, 2026 video). The
                        // badge circle fill is unchanged.
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget, alignment: .topLeading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain) // Patch 544: scrolling rows never dim (527 precedent)
                .accessibilityLabel(isFavorite ? "Unstar \(item.name)" : "Star \(item.name)")
                .offset(x: -3, y: 0)
            }
            Button(action: onTap) {
                // `.foodmain`: text-to-meta gap 10 (source
                // L775–778); the outer HStack keeps the
                // `.foodrow` gap of 8.
                HStack(spacing: PlatonLayout.space10) {
                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                        Text(item.name)
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(2)
                        if !sublineText.isEmpty {
                            Text(sublineText)
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                        Text("\(shownCalories.macroWholeNumber) Cal • \(shownProtein.macroWholeNumber) P")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(1)
                        Text(lastPortion.map { "\($0.amount.cleanNumber) \($0.unit)" } ?? "\(item.serving.cleanNumber) \(item.servingUnit)")
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineLimit(1)
                    }
                }
                // Patch 120 (N-23): 7pt vertical padding inside
                // the row's 11px outer padding (reference
                // `.foodmain`).
                .padding(.vertical, PlatonLayout.space7)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlatonRowHighlightStyle()) // Patch 567 (#1): opaque wash on touch-down, clears on scroll; never dims
            // Patch 92 (B/C): the circle IS the log affordance.
            // With a queue toggle it is a real Button that adds
            // (or removes) the food; without one it stays the
            // decorative radio circle the reference shows
            // (non-interactive). The green "Log" word is
            // gone from every row: nothing auto-logs on tap
            // anymore. Patch 451: the bubble itself now shows
            // the queued state — volt fill + check when queued,
            // empty faint ring when not, the same selected
            // circle as `PlatonOptionRow` (gold uniformity).
            // Before this the ring never changed and only the
            // chip strip above the list showed the selection,
            // which read as "nothing happened" on the row
            // itself (user video, Dec 22, 2026).
            if let onToggleQueued {
                Button(action: onToggleQueued) {
                    ZStack {
                        Circle()
                            .fill(isQueued ? PlatonColor.volt : Color.clear)
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .strokeBorder(isQueued ? PlatonColor.volt : PlatonColor.faint, lineWidth: 2)
                                    .frame(width: 24, height: 24)
                            )
                        Image(systemName: "checkmark")
                            .platonFont(12, weight: .bold)
                            .foregroundStyle(isQueued ? PlatonColor.voltInk : Color.clear)
                    }
                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain) // Patch 544: scrolling rows never dim (527 precedent)
                .sensoryFeedback(.selection, trigger: isQueued)
                .accessibilityLabel(isQueued ? "Remove \(item.name) from selection" : "Add \(item.name) to selection")
                .accessibilityAddTraits(isQueued ? .isSelected : [])
            } else {
                Circle()
                    .strokeBorder(PlatonColor.faint, lineWidth: 2)
                    .frame(width: 24, height: 24)
                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                    .accessibilityHidden(true)
            }
        }
        .padding(.top, PlatonLayout.space11)
        .padding(.trailing, PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.space11)
        .padding(.leading, PlatonLayout.space8)
        // Patch 99.9: the background shape alone carries the
        // card — the old `.background(color).clipShape(...)`
        // clipped the WHOLE row, slicing the star badge that
        // hangs 9pt off the tile's top-left corner (the badge
        // sits 1pt outside the card's left edge and under its
        // rounded corner). Content now draws unclipped, so
        // the badge circle renders whole.
        .background(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous).fill(PlatonColor.surface))
    }
}

private struct SearchTile: View {
    let title: String
    let systemImage: String
    /// Patch 120 (N-14): the `.foodtile.on` state — a 2px link
    /// outline while the tile's inline surface is open (the
    /// Describe bar). Off by default.
    var isOn: Bool = false
    let action: () -> Void

    var body: some View {
        // `.foodtile`: surface fill, radiusMD. Patch 120
        // (N-14): icon + label in link ink; no subtitle line
        // (AI Scan explains itself on its own page).
        // Patch 728: 56pt tall, uniform across Scan /
        // Describe / Quick Log (was ~68: gap 7, padding
        // 13/11). Icon slot 20, gap 4, padding 8/8, and a
        // 56pt floor — the glyph (tileLargeGlyph) and the
        // label (footnote semibold) keep their locked
        // sizes; only the air around them shrank, giving
        // 12pt back to the results below. One component,
        // so the three tiles cannot drift apart; pick
        // mode's two tiles use the same 56.
        Button(action: action) {
            VStack(spacing: PlatonLayout.space4) {
                Image(systemName: systemImage)
                    .platonFont(PlatonLayout.tileLargeGlyph, maxScale: 1.3)
                    .frame(height: 20)
                Text(title)
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(PlatonColor.accent)
            .padding(.top, PlatonLayout.space8)
            .padding(.horizontal, PlatonLayout.space4)
            .padding(.bottom, PlatonLayout.space8)
            .frame(minHeight: 56)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                    .stroke(PlatonColor.accent, lineWidth: 2)
                    .opacity(isOn ? 1 : 0)
            )
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }
}

// MARK: - Patch 92 (C): Item Log summary

/// The "Item log" summary window (Patch 92, C): totals row,
/// one block per queued food with a Portion editor, an "Add
/// foods" link back to search (queue kept), a meal-selector
/// pill, and the final "Log items (N)" button. Pushed inside
/// the search stack; Back / "Add foods" pops to search with
/// the queue intact (this view's own dismiss). The final log
/// is owned by the parent (`onLog`), which inserts the
/// entries, clears the queue, and dismisses the sheet.
///
/// Totals-row colours are the app's macro tokens (calories
/// blue, protein purple, carbs TEAL, fat PINK — NOT the
/// reference image's green carbs / yellow fat; flagged). The
/// totals show "—" while any item's portion cannot convert,
/// mirroring Add Food's honest "—", and the final button is
/// disabled until every portion converts.
private struct ItemLogSummaryView: View {
    @Binding var queuedItems: [QueuedFood]
    var meal: Meal
    var date: Date
    var onLog: (_ items: [QueuedFood], _ meal: Meal) -> Void
    /// Patch 335: the queue came from a Describe meal
    /// estimate — the review says so and asks for a check
    /// before logging, BWS-style.
    var isDescribeEstimate: Bool = false
    /// Patch 335: described components that matched no food,
    /// named on the review so nothing is silently dropped.
    var unmatchedItems: [String] = []
    /// Pick mode (Patch 92.1, F4): the summary picks foods
    /// INTO a meal under construction instead of logging
    /// them. The meal pill hides (no meal is chosen here),
    /// the title reads "Add foods", and the final button
    /// calls `onPick` instead of `onLog`.
    var pickMode: Bool
    var onPick: (([QueuedFood]) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedMeal: Meal

    init(queuedItems: Binding<[QueuedFood]>, meal: Meal, date: Date, onLog: @escaping (_ items: [QueuedFood], _ meal: Meal) -> Void, isDescribeEstimate: Bool = false, unmatchedItems: [String] = [], pickMode: Bool = false, onPick: (([QueuedFood]) -> Void)? = nil) {
        _queuedItems = queuedItems
        self.meal = meal
        self.date = date
        self.onLog = onLog
        self.isDescribeEstimate = isDescribeEstimate
        self.unmatchedItems = unmatchedItems
        self.pickMode = pickMode
        self.onPick = onPick
        _selectedMeal = State(initialValue: meal)
    }

    private var allConvert: Bool {
        !queuedItems.isEmpty && queuedItems.allSatisfy { $0.scale != nil }
    }

    private var totals: (calories: Double?, protein: Double?, carbs: Double?, fat: Double?) {
        guard allConvert else { return (nil, nil, nil, nil) }
        return (
            queuedItems.reduce(0) { $0 + ($1.scaledCalories ?? 0) },
            queuedItems.reduce(0) { $0 + ($1.scaledProtein ?? 0) },
            queuedItems.reduce(0) { $0 + ($1.scaledCarbs ?? 0) },
            queuedItems.reduce(0) { $0 + ($1.scaledFat ?? 0) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text(pickMode ? "Adding to this meal" : "Logging to \(selectedMeal.label) · \(date, style: .date)")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                NutritionTotalsRow(
                    calories: totals.calories,
                    protein: totals.protein,
                    carbs: totals.carbs,
                    fat: totals.fat
                )
                if isDescribeEstimate {
                    Text("Estimated from your description. Check each item and portion — tap a portion to fix it, or remove an item that isn't right — then log.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !unmatchedItems.isEmpty {
                    VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                        Text("Couldn't match")
                            .platonFont(PlatonType.body, weight: .bold)
                            .foregroundStyle(PlatonColor.text)
                        ForEach(unmatchedItems, id: \.self) { item in
                            Text("• \(item) — tap Add foods below to add it, or add it as a custom food.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle().fill(PlatonColor.line).frame(height: 1)
                ForEach($queuedItems) { queued in
                    summaryBlock(queued: queued)
                    if queued.id != queuedItems.last?.id {
                        Rectangle().fill(PlatonColor.line).frame(height: 1)
                    }
                }
                // Patch 422: an empty queue is not an
                // unconvertible portion — never say so.
                if !queuedItems.isEmpty, !allConvert {
                    Text("One portion can't be converted for its food. Choose a different unit to log.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                Button {
                    dismiss()
                } label: {
                    HStack(spacing: PlatonLayout.space7) {
                        Image(systemName: "pencil")
                            .platonFont(PlatonType.body, weight: .semibold)
                        Text("Add foods")
                            .platonFont(PlatonType.body, weight: .semibold)
                    }
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Add more foods, keeping this selection")
            }
            .padding(PlatonLayout.margin)
        }
        .platonSheetTopChrome(title: pickMode ? "Add foods" : (isDescribeEstimate ? "Review meal" : "Item log"), paintsField: false)
        // Patch 602: no Done pill over the Log-items
        // footer — portion fields dismiss by swipe-down,
        // tapping another field, or logging (Apple way).
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: PlatonLayout.gap) {
                // Pick mode has no meal choice: the foods go
                // to the meal under construction, chosen in
                // the editor, not here.
                if !pickMode {
                    Menu {
                        Picker("Meal", selection: $selectedMeal) {
                            ForEach(Meal.allCases, id: \.self) { meal in
                                Text(meal.label).tag(meal)
                            }
                        }
                    } label: {
                        HStack(spacing: PlatonLayout.space7) {
                            Text(selectedMeal.label)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                            Image(systemName: "chevron.down")
                                .platonFont(PlatonType.micro, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                                .opacity(0.75)
                        }
                        .padding(.horizontal, PlatonLayout.pillPadH)
                        .padding(.vertical, PlatonLayout.space10)
                        .background(PlatonColor.surfaceSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                    }
                }
                Button(pickMode ? "Add item\(queuedItems.count == 1 ? "" : "s") (\(queuedItems.count))" : "Log item\(queuedItems.count == 1 ? "" : "s") (\(queuedItems.count))") {
                    if pickMode {
                        onPick?(queuedItems)
                    } else {
                        onLog(queuedItems, selectedMeal)
                    }
                }
                .platonPrimary()
                .disabled(!allConvert)
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.space12)
            // Patch 600: pad clear of the floating tab
            // bar when pushed; 0 in the sheet host.
            // (Patch 599's Done-pill modifier above the
            // inset is untouched.)
            .platonPushedFooterClearance()
        }
    }

    /// One queued food's block: thumbnail, name, brand, live
    /// right meta, and the Portion editor (amount field + unit
    /// chip, rescaling the meta + totals live).
    private func summaryBlock(queued: Binding<QueuedFood>) -> some View {
        let item = queued.wrappedValue.item
        return VStack(alignment: .leading, spacing: PlatonLayout.space10) {
            HStack(spacing: PlatonLayout.gap) {
                MealItemTile(name: item.name)
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text(item.name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                        .lineLimit(2)
                    if let brand = item.brand, !brand.isEmpty {
                        Text(brand)
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                    if let calories = queued.wrappedValue.scaledCalories,
                       let protein = queued.wrappedValue.scaledProtein {
                        Text("\(cappedInt(calories).formatted()) Cal • \(cappedInt(protein).formatted()) P")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(1)
                    } else {
                        Text("—")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    Text("\(queued.wrappedValue.amountText) \(queued.wrappedValue.unit)")
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                }
                // Patch 335: a wrong estimate (or a wrong queue
                // pick) can be removed right on the review.
                Button {
                    queuedItems.removeAll { $0.id == queued.wrappedValue.id }
                } label: {
                    Image(systemName: "trash")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Remove \(item.name)")
            }
            PortionEditorRow(
                amountText: queued.amountText,
                unit: queued.unit,
                units: portionUnitOptions(servingUnit: item.servingUnit, servingWeightGrams: item.servingWeightGrams, unitWeightsGrams: effectiveUnitWeights(base: item.unitWeightsGrams, foodKey: item.foodKey)),
                // Patch 120 (Q4): the food's listed serving is the
                // scale context — the same context the queued
                // item's own scale uses. Patch 197: the map is
                // the effective map, so custom units reconvert
                // here exactly as in Add Food.
                scaleServing: item.serving,
                scaleServingUnit: item.servingUnit,
                scaleServingWeightGrams: item.servingWeightGrams,
                scaleUnitWeightsGrams: effectiveUnitWeights(base: item.unitWeightsGrams, foodKey: item.foodKey)
            )
        }
    }
}

// MARK: - Patch 92 (E): Add Meal screen

/// A saved meal opened from the Meals tab (Patch 92, E):
/// meal name large, totals row, Meal row, "Meal items"
/// list, and the floating "Add to meal log" pill. The
/// pencil in the chrome opens the (D) editor prefilled
/// with this meal (`onEdit`). Logging writes every item
/// ×1 to the target meal (`onLog`, owned by the parent,
/// which also dismisses the sheet). No Servings: Patch
/// 92.1 (F5) removed the Servings row, scaling, and the
/// invalid-servings state entirely — only the destination
/// Meal pill remains.
///
/// Values are the snapshot's own, unscaled; the unit never
/// changes; the stored serving weight stays verbatim.
private struct AddSavedMealView: View {
    var savedMeal: SavedMeal
    var meal: Meal
    var date: Date
    var onEdit: () -> Void
    var onDelete: () -> Void
    var onLog: (_ targetMeal: Meal) -> Void

    @State private var targetMeal: Meal
    /// Patch 469: delete confirmation for the trash button.
    @State private var showingDeleteConfirmation = false

    init(savedMeal: SavedMeal, meal: Meal, date: Date, onEdit: @escaping () -> Void, onDelete: @escaping () -> Void, onLog: @escaping (_ targetMeal: Meal) -> Void) {
        self.savedMeal = savedMeal
        self.meal = meal
        self.date = date
        self.onEdit = onEdit
        self.onDelete = onDelete
        self.onLog = onLog
        _targetMeal = State(initialValue: meal)
    }

    private var totals: (calories: Double, protein: Double, carbs: Double, fat: Double) {
        let items = savedMeal.snapshotEntries
        return (
            items.reduce(0) { $0 + $1.calories },
            items.reduce(0) { $0 + $1.protein },
            items.reduce(0) { $0 + $1.carbs },
            items.reduce(0) { $0 + $1.fat }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text(savedMeal.name)
                    .platonFont(PlatonType.title2, weight: .bold)
                    .tracking(PlatonType.trackingCardTitle)
                    .foregroundStyle(PlatonColor.text)
                Rectangle().fill(PlatonColor.line).frame(height: 1)
                NutritionTotalsRow(
                    calories: totals.calories,
                    protein: totals.protein,
                    carbs: totals.carbs,
                    fat: totals.fat
                )
                // Meal row: `.prow` + `.mealpick` menu (the
                // Add Food edit-only Meal row construction).
                HStack(spacing: PlatonLayout.gap) {
                    Text("Meal")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Menu {
                        Picker("Meal", selection: $targetMeal) {
                            ForEach(Meal.allCases, id: \.self) { meal in
                                Text(meal.label).tag(meal)
                            }
                        }
                    } label: {
                        HStack(spacing: PlatonLayout.space7) {
                            Text(targetMeal.label)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                            Image(systemName: "chevron.down")
                                .platonFont(PlatonType.micro, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                                .opacity(0.75)
                        }
                        .padding(.horizontal, PlatonLayout.pillPadH)
                        .padding(.vertical, PlatonLayout.space10)
                        .background(PlatonColor.surfaceSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                    }
                }
                .padding(.horizontal, PlatonLayout.cardPadH)
                .padding(.vertical, PlatonLayout.cardPadV)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                Rectangle().fill(PlatonColor.line).frame(height: 1)
                Text("Meal items")
                    .platonFont(PlatonType.body, weight: .bold)
                    .foregroundStyle(PlatonColor.text)
                ForEach(savedMeal.snapshotEntries) { item in
                    HStack(spacing: PlatonLayout.gap) {
                        MealItemTile(name: item.name)
                        VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                            Text(item.name)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                                .lineLimit(2)
                            if let brand = item.brand, !brand.isEmpty {
                                Text(brand)
                                    .platonFont(PlatonType.footnote, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                            Text("\(cappedInt(item.calories).formatted()) Cal")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.text)
                                .lineLimit(1)
                            Text("\(item.servingAmount.cleanNumber) \(item.servingUnit)")
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                }
            }
            .padding(PlatonLayout.margin)
        }
        .platonSheetTopChrome(title: "Add meal", paintsField: false) {
            // Patch 469 (user, Dec 22, 2026): trash beside
            // the pencil — there was no way to delete a meal
            // from here (only the buried manage page).
            HStack(spacing: PlatonLayout.space2) {
                // Patch 566 (Apple-feel #15): trash and edit
                // answer on 44pt targets; negative padding
                // keeps their layout slots (and the title's
                // centring) exactly as the 31.5pt frames had
                // them.
                Button { showingDeleteConfirmation = true } label: {
                    Image(systemName: "trash")
                        .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.danger)
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .padding(.horizontal, -(PlatonLayout.hitTarget - PlatonLayout.iconButtonSize) / 2)
                .accessibilityLabel("Delete \(savedMeal.name)")
                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .padding(.horizontal, -(PlatonLayout.hitTarget - PlatonLayout.iconButtonSize) / 2)
                .accessibilityLabel("Edit \(savedMeal.name)")
            }
        }
        // Patch 728: on an overlay dialog host with the
        // scoped accent tint — Cancel reads Apple's
        // blue; tinting the page would re-tint
        // everything under it.
        .overlay {
            Color.clear.platonDialogHost()
                .tint(PlatonColor.accent)
                .confirmationDialog(
                    "Delete \(savedMeal.name)?",
                    isPresented: $showingDeleteConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("Delete meal", role: .destructive) { onDelete() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("The saved meal is removed. Foods already logged from it stay as they are.")
                }
        }
        .safeAreaInset(edge: .bottom) {
            Button("Add to meal log") {
                onLog(targetMeal)
            }
            .platonPrimary()
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.space12)
            // Patch 600: pad clear of the floating tab
            // bar when pushed; 0 in the sheet host.
            .platonPushedFooterClearance()
        }
    }
}

// PATCH28: the local pill search field that duplicated
// `PlatonSearchField` (Design.swift) is deleted. Both search
// affordances in this file (food search, Describe) use the
// shared field directly; no second search-field style exists
// in this file.

// MARK: - Scanner
//
// Patch 225: the Barcode page, its camera scanner, and the
// AI Scan stub moved into OmniScannerView.swift as one
// omni-scanner surface (Barcode / Label / Meal).

// MARK: - Quick Log and Custom Food

/// One reference `.prow` labelled form row (Patch 120, N-10/N-11):
/// surface fill, radiusS, card padding, 16/600 label left, the
/// shared field right (Patch 206, F227), optional unit suffix.
/// Used by the Quick
/// Log and Custom Food forms only — both live in this file, so
/// the helper stays file-local. All rows on a form share one
/// `FocusState<Bool>` binding, as the forms did with
/// `PlatonTextInput` before.
private struct FoodFormProw: View {
    var label: String
    @Binding var text: String
    var placeholder: String = ""
    var keyboardType: UIKeyboardType = .decimalPad
    var unitSuffix: String? = nil
    var textAlignment: TextAlignment = .trailing
    /// Barcode-style fields: no autocapitalization/correction
    /// (Code39 codes carry letters).
    var disableCorrections: Bool = false
    var focus: FocusState<Bool>.Binding
    /// Patch 220: optional label ink — Quick Log's macro rows
    /// carry their macro colors, like every other macro
    /// surface. Declared after `focus` (Patch 220.1) so call
    /// sites read focus-then-color; default preserves every
    /// existing call site.
    var labelColor: Color = PlatonColor.text
    /// Patch 567 (Apple handling #3): this row's OWN focus.
    /// The shared `focus` binding every row carries cannot
    /// say WHICH field a label tap means (setting it focuses
    /// the first field bound to it), so the row focuses
    /// itself and reports up; clearing the shared binding
    /// (swipe-down / Save, Patch 602 — no Done pill)
    /// resigns whichever row is focused.
    @FocusState private var ownFocus: Bool

    var body: some View {
        // Patch 206 (F227): the field itself is the shared
        // component — `PlatonTextInput` for text rows,
        // `PlatonPInput` for numeric rows (the Add Food portion
        // pairing) — inside the labelled prow card. Focus
        // rides the component exactly as Add Food's fields do.
        HStack(spacing: PlatonLayout.gap) {
            // Patch 567 (#3): the label side of the row
            // focuses the field, like an Apple form row —
            // not only the small box.
            Button {
                ownFocus = true
            } label: {
                Text(label)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(labelColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if keyboardType == .default || keyboardType == .numberPad {
                // Patch 567 (#25): the barcode row takes the
                // number pad in the wide text box (a barcode
                // does not fit the 84pt number box).
                PlatonTextInput(placeholder: placeholder, text: $text, keyboardType: keyboardType, accessibilityName: label)
                    .focused($ownFocus)
                    .textInputAutocapitalization(disableCorrections ? .never : .sentences)
                    .autocorrectionDisabled(disableCorrections)
            } else {
                PlatonPInput(placeholder: placeholder, text: $text, keyboardType: keyboardType, accessibilityName: label)
                    .focused($ownFocus)
            }
            Group {
                if let unitSuffix {
                    Text(unitSuffix)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                } else if keyboardType == .decimalPad { // Patch 567: barcode (numberPad) reserves no suffix slot, as before
                    // Patch 230 (user, Dec 14, 2026): numeric rows
                    // without a suffix (Calories) reserve the same
                    // slot invisibly, so every field box aligns
                    // with the "g" rows below it.
                    Text("g")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(.clear)
                        .accessibilityHidden(true)
                }
            }
            // Patch 295: one suffix slot width ("g"/"mg"/none)
            // so numeric fields align down the form.
            .frame(width: 26, alignment: .leading)
            .frame(minHeight: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .padding(.vertical, PlatonLayout.cardPadV)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        .onChange(of: ownFocus) { _, focused in
            if focused { focus.wrappedValue = true }
        }
        .onChange(of: focus.wrappedValue) { _, shared in
            if !shared { ownFocus = false }
        }
    }
}

private struct QuickLogPage: View {
    var meal: Meal
    var date: Date
    /// Patch 323: reported after a successful log so the
    /// meal section expands on return. Patch 705: the
    /// parent also owns the exit (whole sheet, back to
    /// the Nutrition day view) — this page never calls
    /// dismiss() itself, which only popped one typed
    /// level back to search. Required, so a caller can
    /// never strand the page after a log.
    var onLogged: () -> Void

    // Patch 705: no dismiss environment — the parent owns
    // the exit; the chrome back circle uses its own.
    @Environment(\.modelContext) private var modelContext
    @State private var name = ""
    @State private var caloriesText = ""
    @State private var proteinText = ""
    @State private var carbsText = ""
    @State private var fatText = ""
    /// Focus for the Add Food keyboard pattern (UM-9):
    /// clearing this state resigns whichever field is
    /// focused (Patch 602: no floating Done pill).
    @FocusState private var fieldFocused: Bool
    /// Patch 220.2 (user, Dec 13, 2026): the Name field has
    /// its own focus state — the floating Log button must not
    /// show while typing the name, only over the numeric
    /// fields where logging is the next action.
    @FocusState private var nameFocused: Bool

    /// Patch 150 (F103): keyboard lift state, mirroring Patch
    /// 105's `CustomFoodPage` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var isQuickLogKeyboardUp = false

    /// The floating Log pill's lift: the reported overlap,
    /// with the same 0.5pt threshold Patch 104.3 uses.

    /// Validation message, or nil when the form is valid: the name
    /// defaults to "Quick log" when blank (Patch 120, N-10 — the
    /// default is applied at the call site, so the shared
    /// helper's contract is unchanged), calories must parse to
    /// a value greater than 0, and any macro entered must parse
    /// to a value of 0 or more — negatives and garbage text are
    /// errors, never silently stored as 0. A blank macro stays 0
    /// in storage only because FoodEntry's fields are
    /// non-optional (see the save comment below).
    private var quickLogErrorMessage: String? {
        quickLogValidationError(
            name: effectiveQuickLogName, caloriesText: caloriesText,
            proteinText: proteinText, carbsText: carbsText, fatText: fatText
        )
    }

    /// Patch 120 (N-10): the name is optional — a blank name
    /// logs as "Quick log".
    private var effectiveQuickLogName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Quick log" : trimmed
    }

    var body: some View {
        // ScrollView (UM-9): Quick Log previously could not
        // scroll, so the keyboard could cover the Log button
        // and lower fields. Interactive dismissal copied from
        // Add Food, plus the floating Log pill below
        // (Patch 602: no Done pill, Apple way). No field background: pushed inside the
        // sheet flow. No Cancel toolbar item (UM-22): pushed
        // page, the chrome bar's back circle is the exit.
        ScrollView {
            VStack(spacing: PlatonLayout.gap) {
                // Patch 120 (N-10): the `.formnote` — the
                // reference note, with the meal name bolded —
                // replaces the "Logging to" restatement (N-35,
                // gone). Patch 120 (N-10): the five
                // `PlatonTextInput` fields become labelled
                // `.prow` rows with "g" unit suffixes on the
                // macros, and the button reads "Log it".
                (Text("Log calories and macros straight to ") + Text(meal.label).bold() + Text(" — no food entry needed."))
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                FoodFormProw(label: "Name", text: $name, placeholder: "Quick log", keyboardType: .default, textAlignment: .leading, focus: $nameFocused)
                // Patch 220 (user, Dec 13, 2026): macro rows
                // carry their macro colors, like every other
                // macro surface in the app.
                FoodFormProw(label: "Calories", text: $caloriesText, focus: $fieldFocused, labelColor: PlatonColor.linkLight)
                FoodFormProw(label: "Protein", text: $proteinText, unitSuffix: "g", focus: $fieldFocused, labelColor: PlatonColor.protein)
                FoodFormProw(label: "Carbs", text: $carbsText, unitSuffix: "g", focus: $fieldFocused, labelColor: PlatonColor.carbs)
                FoodFormProw(label: "Fat", text: $fatText, unitSuffix: "g", focus: $fieldFocused, labelColor: PlatonColor.fat)
                // Patch 220: live consistency note — advisory
                // only, never blocks, and calories are NEVER
                // auto-filled from macros (user, Dec 13, 2026).
                if let note = quickLogConsistencyNote {
                    Text(note)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let message = quickLogErrorMessage {
                    Text(message)
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                }
                // Patch 220.2 (user screenshot, Dec 13, 2026):
                // never two Log buttons — the in-flow copy
                // hides (holding its space) while the floating
                // copy rides above the keyboard.
                quickLogButton
                    .opacity(isQuickLogKeyboardUp && fieldFocused ? 0 : 1)
                    .disabled(isQuickLogKeyboardUp && fieldFocused)
                    .accessibilityHidden(isQuickLogKeyboardUp && fieldFocused)
            }
            .padding(PlatonLayout.margin)
        }
        .scrollDismissesKeyboard(.interactively)
        // Patch 571 (#17): Return chains Name -> Calories.
        .platonReturnAdvances()
        .platonSheetTopChrome(title: "Quick Log", paintsField: false)
        // Patch 150 (F103): the keyboard's overlap with this
        // page and whether the keyboard is up at all, reported
        // by `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption. Visibility is driven
        // by keyboard-up (see `isQuickLogKeyboardUp`): the
        // container shrinks to the keyboard's top edge, so the
        // overlap alone reads zero once the keyboard settles.
        // Patch 220: the floating Log button above the
        // keyboard (Patch 150's Done-only pill and the old
        // pill rule are gone — Patch 602, Apple way). The
        // in-flow "Log it" button stays live while the
        // keyboard is up (it is not hidden like Custom
        // Food's in-flow buttons, which have floating
        // copies). `.offset` (not padding) carries the lift, so
        // only the pill's own rect is tappable. Patch 557:
        // the lift tracks the guide 1:1, no added animation.
        // No toolbar of any kind — the Patch 91.7 ban stands.
        // Patch 220 (user, Dec 13, 2026): floating Log button
        // above the keyboard, full width, no Done pill — the
        // Add Food / Add Beverage rule (Patches 212/213)
        // applied to Quick Log. The in-flow button remains
        // for the keyboard-down state.
        .keyboardFloating(isKeyboardUp: $isQuickLogKeyboardUp) { lift in
            if isQuickLogKeyboardUp && fieldFocused {
                quickLogButton
                    .padding(.horizontal, PlatonLayout.margin)
                    .offset(y: -(lift + 12))
                    .transition(.identity) // Patch 364: no cross-fade ghost
            }
        }
        // No keyboard Done toolbar (Patch 91.7, user-directed):
        // the keyboard dismisses by scroll-drag, tapping another
        // field, the back circle, or the Log button
        // (Patch 602: no Done pill).
    }


    /// Patch 220: the Log button, shared by the in-flow form
    /// and the floating copy above the keyboard — logging is
    /// the done action, same rule as Add Food / Add Beverage
    /// (Patches 212/213); the floating Done pill is gone.
    private var quickLogButton: some View {
        Button("Log it") { logQuickEntry() }
            .platonPrimary()
            .disabled(quickLogErrorMessage != nil)
    }

    private func logQuickEntry() {
        guard quickLogErrorMessage == nil,
              let calories = Double(caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)),
              calories >= 0, calories.isFinite, calories <= 1_000_000,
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
            foodName: effectiveQuickLogName,
            calories: calories,
            protein: protein,
            carbs: carbs,
            fat: fat,
            servingAmount: 1, servingUnit: "serving",
            isCustom: true
        )
        modelContext.insert(entry)
        // Patch 150 (F102): a failed save does not
        // dismiss as if the entry logged — the form
        // stays open with its values, so it can be
        // retried.
        guard modelContext.platonSaveChecked() else { return }
        // Patch 705: no dismiss() here — the parent exits
        // the whole sheet to the Nutrition day view (see
        // the .quickLog destination). A failed save above
        // still keeps the form open for retry.
        onLogged()
    }

    /// Patch 220: advisory consistency note. When calories
    /// and ALL THREE macros are entered (Patch 705: a
    /// partial macro set implies only part of the
    /// calories, so comparing it warned falsely — e.g.
    /// 500 Cal with only 30g protein entered read as
    /// "about 120 Cal") and the macros' implied calories
    /// (4/4/9) disagree with the entered calories by more
    /// than max(30, 15%), say so — a typo check, never a
    /// block, and never an auto-fill (user, Dec 13, 2026:
    /// "dont add the auto fill"). An entered 0 counts as
    /// entered; a blank macro silences the note.
    private var quickLogConsistencyNote: String? {
        // Patch 511: finite guard + cappedInt — this note
        // renders while typing, before the 1,000,000-Cal
        // validation can block anything, and a huge typed
        // calorie value trapped in Int(...) here.
        // Patch 705: every macro field must hold entered
        // text (blank = not listed, never a real 0 for
        // this comparison).
        guard [proteinText, carbsText, fatText].allSatisfy({
                  !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              }),
              let calories = Double(caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)),
              calories > 0, calories.isFinite,
              let protein = nonNegativeMacroValue(proteinText),
              let carbs = nonNegativeMacroValue(carbsText),
              let fat = nonNegativeMacroValue(fatText),
              protein + carbs + fat > 0 else { return nil }
        let implied = protein * 4 + carbs * 4 + fat * 9
        guard abs(implied - calories) > max(30, calories * 0.15) else { return nil }
        return "Macros add up to about \(cappedInt(implied).formatted()) Cal — you entered \(cappedInt(calories).formatted()) Cal."
    }

}

/// Patch 227: internal (not private) — AddFoodView presents
/// this same form to edit an existing custom food.
struct CustomFoodPage: View {
    var meal: Meal
    var date: Date
    /// Name field's starting value. Patch 128.1: prefilled
    /// with the searched name from the no-results entry
    /// point (the searched query, restored after Patch 128
    /// removed the prefilled button); empty from the other
    /// entry points (the results-bottom row and the barcode
    /// path, which passes empty — the toolbar path was
    /// removed in Patch 91.15).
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
    /// Pick mode (Patch 93.4): the "Save & log" button hides —
    /// logging from the picker would write a real entry. "Save"
    /// still creates the definition (no log); with
    /// `openAddFoodAfterSave` set it continues to the detail,
    /// which picks instead of logging.
    var pickMode: Bool = false
    /// Patch 225: values read from a nutrition-label photo
    /// (omni-scanner Label mode), applied once on appear to
    /// still-empty fields. Editable; nothing saves itself.
    var prefill: LabelPrefill? = nil
    /// Patch 227: edit mode — the existing record whose
    /// values prefill the form and which Save updates in
    /// place (no duplicate check against itself, no
    /// Save & log). Nil = create, exactly as before.
    var editing: CustomFood? = nil
    /// Patch 227: called after a successful edit save with
    /// the updated record, so the presenting page refreshes.
    var onEdited: ((CustomFood) -> Void)? = nil
    /// Patch 233: called after the record is deleted, so the
    /// presenting Add food page (whose food no longer exists)
    /// pops itself. Past logged entries are untouched — they
    /// carry their own values.
    var onDeleted: (() -> Void)? = nil
    /// Patch 323: called after a successful "Save & log"
    /// (never a plain Save or edit), before dismiss, so the
    /// meal section expands on return to Nutrition.
    var onLogged: (() -> Void)? = nil
    /// Patch 570 (#15): explicit one-level exit when pushed
    /// by a boolean destination (the Add food editor).
    /// `dismiss()` there can clear the OUTER destination
    /// too (Patch 402 evidence); clearing only the host's
    /// editor binding pops exactly this page. Nil (the
    /// food-search stack's typed destination) keeps
    /// `dismiss()`, which pops one typed level.
    var onExit: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allCustomFoods: [CustomFood]

    private func exitPage() {
        if let onExit { onExit() } else { dismiss() }
    }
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
    /// Patch 120 (N-11): the optional barcode digits, stored on
    /// the record (Code39 codes carry letters — no validation,
    /// no numeric keyboard).
    @State private var barcode = ""
    /// Focus for the Add Food keyboard pattern (UM-9).
    /// Patch 583: this shared Bool is a REPORT, never a
    /// field binding. Every `FoodFormProw` owns its focus
    /// and sets this true; clearing it (swipe-down /
    /// Save, Patch 602 — no Done pill) resigns whichever
    /// row is focused (Patch 567).
    @FocusState private var fieldFocused: Bool
    /// Patch 583 (user video, Dec 27, 2026): the Serving
    /// amount's OWN focus, like every prow row. It was
    /// bound straight to the shared `fieldFocused`, so
    /// once Serving was tapped the shared Bool stayed
    /// true and SwiftUI kept re-asserting Serving as the
    /// focused field — tapping Name, Calories, or any
    /// other box did nothing, focus snapped back to
    /// Serving (green selection handles on the "1").
    @FocusState private var servingFocused: Bool
    /// Patch 233: delete confirmation for the trash button.
    @State private var showingDeleteConfirmation = false

    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var isCustomFoodKeyboardUp = false

    /// The floating action pill's lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.

    /// The unit picker uses the same unit set Add Food offers
    /// (the serving unit first, then the mass/volume units), so
    /// a custom food's unit is always one Add Food can convert
    /// from — no free-text synonyms like "grams" vs "g".
    /// Patch 93.3: litres ("l") joins the set, matching the
    /// conversion engine's volume family.
    private var unitOptions: [String] {
        var list = ["serving"]
        for unit in ["g", "oz", "lb", "kg", "ml", "fl oz", "cup", "tbsp", "tsp", "l"] where !list.contains(unit) {
            list.append(unit)
        }
        // Patch 295: the food's own unit is always an option —
        // 43,184 database rows serve by "portion", and a fixed
        // list silently rewrote it to "serving" on Save. The
        // editing/prefill/current unit rides along verbatim.
        for unit in [editing?.servingUnit, prefill?.servingUnit, servingUnit] {
            if let unit, !unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !list.contains(unit) {
                list.append(unit)
            }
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
            // Patch 227: the record being edited is not its
            // own duplicate.
            $0.persistentModelID != editing?.persistentModelID
                && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmedName
                && ($0.brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmedBrand
        }
    }

    /// Validation message, or nil when the form is valid. Serving
    /// size and calories must be greater than 0, serving weight
    /// is blank or a number greater than 0 (never guessed), and
    /// every macro/micro entered must parse to 0 or more —
    /// negatives and garbage text are errors, never silently 0.
    /// Patch 295: another custom food already carrying this
    /// barcode — two records derive one identity, so search
    /// and scan would hide one of them. Blocked at entry.
    private var duplicateBarcodeFood: CustomFood? {
        let code = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return nil }
        return allCustomFoods.first {
            guard $0.persistentModelID != editing?.persistentModelID,
                  let existing = $0.barcode?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !existing.isEmpty else { return false }
            return foodKeysAreEquivalent(existing, code)
        }
    }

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
                // Patch 120 (N-35): the "Logging to" restatement
                // line is gone. Patch 120 (N-11): the
                // `PlatonTextInput` fields become labelled
                // `.prow` rows; Serving is ONE row (amount field
                // + unit Menu pill); Serving weight carries the
                // "Not listed" placeholder and "g" suffix; the
                // macros carry "g", sodium "mg"; a Barcode row
                // (optional, "Barcode digits") is added at the
                // end. The two buttons stay (U-N6 unresolved —
                // whether the reference save also logs is
                // unknown, so collapsing them would guess).
                FoodFormProw(label: "Name", text: $name, keyboardType: .default, textAlignment: .leading, focus: $fieldFocused)
                FoodFormProw(label: "Brand", text: $brand, keyboardType: .default, textAlignment: .leading, focus: $fieldFocused)
                // Serving: one `.prow` row — the amount field
                // plus the unit Menu (`.punit` pill label, as in
                // Add Food), not two separate rows.
                // Patch 318.3: label left, spacer, amount and
                // unit together on the right, as Add Food.
                // Patch 349: inter-box gap = card padding, so
                // the spacing around the boxes reads even.
                HStack(spacing: PlatonLayout.cardPadH) {
                    // Patch 583: label side focuses the
                    // amount, like every prow row (Patch
                    // 567 #3) and Add Food's Portion row.
                    Button {
                        servingFocused = true
                    } label: {
                        Text("Serving")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                    // Patch 206 (F227): shared numeric
                    // field, paired with the unit pill.
                    // Patch 583: its own focus (see
                    // `servingFocused`), never the shared
                    // report Bool.
                    PlatonPInput(text: $servingAmount, accessibilityName: "Serving amount")
                        .focused($servingFocused)
                    Menu {
                        Picker("Unit", selection: $servingUnit) {
                            ForEach(unitOptions, id: \.self) { unit in
                                Text(unit).tag(unit)
                            }
                        }
                    } label: {
                        // Patch 318.4: unit box is the same
                        // 84pt width as the amount box; long
                        // custom units scale/truncate inside it.
                        PlatonUnitPill(text: servingUnit, minWidth: 84)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 84)
                    }
                }
                .padding(.horizontal, PlatonLayout.cardPadH)
                .padding(.vertical, PlatonLayout.cardPadV)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                // Patch 583: same report/resign wiring as
                // `FoodFormProw` — taking focus reports up;
                // clearing the shared Bool (Patch 602: no
                // Done pill) resigns this field too. Losing focus to
                // another box reports nothing, so the new
                // field keeps it.
                .onChange(of: servingFocused) { _, focused in
                    if focused { fieldFocused = true }
                }
                .onChange(of: fieldFocused) { _, shared in
                    if !shared { servingFocused = false }
                }
                FoodFormProw(label: "1 serving =", text: $servingWeight, placeholder: "100", unitSuffix: "g", focus: $fieldFocused)
                Text("Set what one serving weighs — then you can log portions in grams (150 g of a 100 g serving scales the macros). Leave blank if not listed; it is never guessed.")
                    .platonFont(PlatonType.sub, weight: .medium).foregroundStyle(PlatonColor.muted)
                FoodFormProw(label: "Calories", text: $calories, focus: $fieldFocused)
                FoodFormProw(label: "Protein", text: $protein, unitSuffix: "g", focus: $fieldFocused)
                FoodFormProw(label: "Carbs", text: $carbs, unitSuffix: "g", focus: $fieldFocused)
                FoodFormProw(label: "Fat", text: $fat, unitSuffix: "g", focus: $fieldFocused)
                FoodFormProw(label: "Fiber", text: $fiber, unitSuffix: "g", focus: $fieldFocused)
                FoodFormProw(label: "Sugar", text: $sugar, unitSuffix: "g", focus: $fieldFocused)
                FoodFormProw(label: "Sodium", text: $sodium, unitSuffix: "mg", focus: $fieldFocused)
                FoodFormProw(label: "Barcode", text: $barcode, placeholder: "Barcode digits", keyboardType: .numberPad, textAlignment: .leading, disableCorrections: true, focus: $fieldFocused) // Patch 567 (#25)
                if let duplicateBarcodeFood {
                    Text("Another custom food (\(duplicateBarcodeFood.name)) already uses this barcode. Change or clear the barcode, or use that food instead.")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                }
                if isDuplicateCustomFood {
                    Text("A custom food with this name and brand already exists. Find it in search instead of creating a duplicate.")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                }
                if let message = customFoodErrorMessage {
                    Text(message)
                        .platonFont(PlatonType.sub, weight: .semibold)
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
                Button(editing == nil ? "Save" : "Save changes") { saveCustomFood(logEntry: false) }
                    .platonSecondary()
                    // Patch 105: one combined disabled call (a
                    // second `.disabled` would be shadowed) — the
                    // button stays in the layout, invisible and
                    // untappable, while the keyboard is up; the
                    // floating copy above the keyboard is the
                    // live one.
                    .disabled(customFoodErrorMessage != nil || isDuplicateCustomFood || duplicateBarcodeFood != nil || isCustomFoodKeyboardUp)
                    .opacity(isCustomFoodKeyboardUp ? 0 : 1)
                    .accessibilityHidden(isCustomFoodKeyboardUp)
                if !pickMode, editing == nil {
                    Button("Save & log") { saveCustomFood(logEntry: true) }
                        .platonPrimary()
                        .disabled(customFoodErrorMessage != nil || isDuplicateCustomFood || duplicateBarcodeFood != nil || isCustomFoodKeyboardUp)
                        .opacity(isCustomFoodKeyboardUp ? 0 : 1)
                        .accessibilityHidden(isCustomFoodKeyboardUp)
                }
            }
            .padding(PlatonLayout.margin)
        }
        .scrollDismissesKeyboard(.interactively)
        // Patch 571 (#17): Return chains Name -> Brand ->
        // serving amount.
        .platonReturnAdvances()
        // Patch 233 (user, Dec 14, 2026): trash circle in the
        // chrome's trailing slot, top-right of the title like
        // the pencil beside the star — edit mode with a saved
        // record only (an unsaved database-edit draft has
        // nothing to delete yet; Back discards it).
        .platonSheetTopChrome(title: editing == nil ? "Custom food" : "Edit custom food", onBack: exitPage, paintsField: false) {
            if let editing, editing.modelContext != nil {
                Button { showingDeleteConfirmation = true } label: {
                    Image(systemName: "trash")
                        .platonFont(PlatonLayout.tileLargeGlyph, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.danger)
                        .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                        .background(Circle().fill(PlatonColor.surfaceSecondary))
                        .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Delete this food")
            }
        }
        // Patch 728: overlay dialog host + scoped accent
        // tint, as above.
        .overlay {
            Color.clear.platonDialogHost()
                .tint(PlatonColor.accent)
                .confirmationDialog(
                    "Delete \(editing?.name ?? "this food")?",
                    isPresented: $showingDeleteConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("Delete food", role: .destructive) { deleteCustomFood() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("It leaves search and scan. Foods already logged stay as they are.")
                }
        }
        // Patch 105: the keyboard's overlap with this page and
        // whether the keyboard is up at all, reported by
        // `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption. Visibility is driven
        // by keyboard-up (see `isCustomFoodKeyboardUp`): the
        // container shrinks to the keyboard's top edge, so the
        // overlap alone reads zero once the keyboard settles.
        // Patch 105: the floating copy of the primary save
        // action, offset to sit directly above the keyboard
        // — the reported overlap plus a 12pt gap — with the
        // page margin on the sides. Patch 602: no Done pill
        // beside it (Apple way). It exists only while the
        // keyboard is up; with the keyboard down the in-flow
        // buttons are the only ones. `.offset` (not
        // padding) carries the lift, so only the buttons' own
        // rects are tappable. No toolbar of any kind — the
        // Patch 91.7 ban stands.
        .keyboardFloating(isKeyboardUp: $isCustomFoodKeyboardUp) { lift in
            if isCustomFoodKeyboardUp {
                HStack(alignment: .bottom, spacing: PlatonLayout.space10) {
                    floatingCustomFoodButton
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(lift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
                // Patch 557: no lift animation — the pill tracks
                // the keyboard layout guide 1:1 (Patch 257).
            }
        }
        // No Cancel item (UM-22): pushed page, the chrome bar's
        // back circle is the exit. No keyboard Done toolbar
        // (Patch 91.7, user-directed): the keyboard dismisses by
        // scroll-drag, tapping another field, the back circle,
        // or the Save buttons.
        .onAppear {
            // Patch 227: edit mode prefills every field from
            // the record (empty fields only, so a re-appear
            // never overwrites typing).
            if let editing, name.isEmpty {
                name = editing.name
                brand = editing.brand ?? ""
                servingAmount = exactNumberText(editing.servingAmount)
                // Patch 295: verbatim ("portion" stays portion).
                if !editing.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    servingUnit = editing.servingUnit
                }
                servingWeight = editing.servingWeightGrams.map(exactNumberText) ?? ""
                calories = exactNumberText(editing.calories)
                protein = exactNumberText(editing.protein)
                carbs = exactNumberText(editing.carbs)
                fat = exactNumberText(editing.fat)
                fiber = editing.fiber.map(exactNumberText) ?? ""
                sugar = editing.sugar.map(exactNumberText) ?? ""
                sodium = editing.sodium.map(exactNumberText) ?? ""
                barcode = editing.barcode ?? ""
            }
            if name.isEmpty, !initialName.isEmpty {
                name = initialName
            }
            // Patch 225: label-scan prefill, empty fields only.
            if let prefill {
                // Patch 295: found-but-no-nutrition prefill
                // carries name/brand too.
                if name.isEmpty { name = prefill.name }
                if brand.isEmpty { brand = prefill.brand }
                if servingAmount.isEmpty { servingAmount = prefill.servingAmount }
                if !prefill.servingUnit.isEmpty {
                    servingUnit = prefill.servingUnit
                }
                if servingWeight.isEmpty { servingWeight = prefill.servingWeight }
                if calories.isEmpty { calories = prefill.calories }
                if protein.isEmpty { protein = prefill.protein }
                if carbs.isEmpty { carbs = prefill.carbs }
                if fat.isEmpty { fat = prefill.fat }
                if fiber.isEmpty { fiber = prefill.fiber }
                if sugar.isEmpty { sugar = prefill.sugar }
                if sodium.isEmpty { sodium = prefill.sodium }
                if barcode.isEmpty { barcode = prefill.barcode }
            }
        }
    }

    /// The floating primary save action (Patch 105): "Save &
    /// log" in the normal flow, "Save" in pick mode (where
    /// "Save & log" hides) — the same label, style, action,
    /// and validation guard as the in-flow copy. The
    /// secondary in-flow "Save" in the normal flow has no
    /// floating copy; it returns, with its in-flow sibling,
    /// when the keyboard drops. It exists only while the
    /// keyboard is up.
    private var floatingCustomFoodButton: some View {
        Group {
            if pickMode || editing != nil {
                Button(editing == nil ? "Save" : "Save changes") { saveCustomFood(logEntry: false) }
                    .platonSecondary()
                    .disabled(customFoodErrorMessage != nil || isDuplicateCustomFood || duplicateBarcodeFood != nil)
            } else {
                Button("Save & log") { saveCustomFood(logEntry: true) }
                    .platonPrimary()
                    .disabled(customFoodErrorMessage != nil || isDuplicateCustomFood || duplicateBarcodeFood != nil)
            }
        }
    }

    /// Patch 233: delete the edited record (own custom food
    /// or edited database copy — deleting a copy simply
    /// un-overrides, the bundled row shows again). Past
    /// entries keep their logged values. The presenter pops
    /// its Add food page via `onDeleted`; this page dismisses.
    private func deleteCustomFood() {
        guard let editing, editing.modelContext != nil else { return }
        modelContext.delete(editing)
        guard modelContext.platonSaveChecked() else { return }
        onDeleted?()
        exitPage()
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
        guard customFoodErrorMessage == nil, !isDuplicateCustomFood, duplicateBarcodeFood == nil,
              let amount = Double(servingAmount.trimmingCharacters(in: .whitespacesAndNewlines)),
              amount > 0, amount.isFinite, amount <= 1_000_000,
              let caloriesValue = Double(calories.trimmingCharacters(in: .whitespacesAndNewlines)),
              caloriesValue >= 0, caloriesValue.isFinite, caloriesValue <= 1_000_000,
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
        // Patch 120 (N-11): a blank barcode stays nil; a
        // non-blank one is stored verbatim (Code39 letters
        // allowed — no validation, no normalisation).
        let trimmedBarcode = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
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
        // Patch 227: edit mode updates the record in place —
        // no insert, no entry. Past log entries keep their
        // logged portion/macros. Patch 363: their NAME and
        // BRAND follow the edit — adding the missing brand
        // in search (Dec 20 video: Cream of Wheat) left the
        // logged row brandless forever. Identity only; the
        // numbers a day was logged with never move.
        // Patch 228: editing a DATABASE food passes a draft
        // record not yet in the context — inserting it here
        // makes it the user's personal override copy (same
        // name/barcode), which then wins in search and scan.
        // The bundled row is never modified.
        if let editing {
            let oldName = editing.name
            let oldBrand = editing.brand
            let oldBarcode = editing.barcode
            // Patch 511: fetch the entries BEFORE mutating
            // anything, and stop if the fetch fails. The old
            // `(try? fetch) ?? []` swallowed the failure and
            // saved the edit with propagation silently
            // skipped; now the form stays open, untouched,
            // so Save can be retried.
            guard let entries = try? modelContext.fetch(FetchDescriptor<FoodEntry>()) else { return }
            // Patch 387: identity-only edits (name/brand) must
            // not freeze nutrition. Only a real serving or
            // nutrition change marks this copy authoritative
            // over the exact barcode catalogue row on scan.
            let nutritionChanged =
                editing.servingAmount != amount
                || editing.servingUnit != trimmedUnit
                || editing.servingWeightGrams != weightGrams
                || editing.calories != caloriesValue
                || editing.protein != proteinValue
                || editing.carbs != carbsValue
                || editing.fat != fatValue
                || editing.fiber != fiberListed
                || editing.sugar != sugarListed
                || editing.sodium != sodiumListed
            if editing.modelContext == nil {
                modelContext.insert(editing)
            }
            editing.name = trimmedName
            editing.brand = trimmedBrand.isEmpty ? nil : trimmedBrand
            editing.servingAmount = amount
            editing.servingUnit = trimmedUnit
            editing.servingWeightGrams = weightGrams
            editing.calories = caloriesValue
            editing.protein = proteinValue
            editing.carbs = carbsValue
            editing.fat = fatValue
            editing.fiber = fiberListed
            editing.sugar = sugarListed
            editing.sodium = sodiumListed
            editing.barcode = trimmedBarcode.isEmpty ? nil : trimmedBarcode
            if nutritionChanged { editing.nutritionEdited = true }
            // Patch 363: propagate name/brand to logged
            // entries for this food, in the same checked
            // save (a failure rolls both back together).
            // Patch 511: matching is proven provenance only —
            // barcode key (GTIN-normalised) or the old custom
            // key forms. The old name+brand-only match also
            // rewrote unrelated entries that merely shared
            // the name and brand (a Quick Log or bundled
            // "Egg" renamed by editing a custom "Egg"), and
            // rewrote their foodKey. Keyless legacy entries
            // now keep their logged name — history is never
            // rewritten on a name coincidence.
            let newBrand = trimmedBrand.isEmpty ? nil : trimmedBrand
            let oldKeys: Set<String> = [
                addFoodFavoriteKey(barcode: oldBarcode, source: "Custom food", name: oldName, brand: oldBrand),
                "Custom food:\(oldName)",
            ]
            let oldBarcodeNorm = oldBarcode.map { FoodDatabase.normalizedBarcode($0) } ?? ""
            for entry in entries {
                let entryKey = entry.foodKey ?? ""
                let barcodeMatch = !oldBarcodeNorm.isEmpty
                    && !entryKey.contains(":")
                    && FoodDatabase.normalizedBarcode(entryKey) == oldBarcodeNorm
                guard barcodeMatch || oldKeys.contains(entryKey) else { continue }
                entry.foodName = trimmedName
                entry.brand = newBrand
                // Keep the key pointing at the renamed food
                // when it was a custom/brand-form key or the
                // barcode itself changed; a stable barcode
                // key stays as logged.
                if entryKey.contains(":")
                    || FoodDatabase.normalizedBarcode(entryKey) != FoodDatabase.normalizedBarcode(trimmedBarcode) {
                    entry.foodKey = addFoodFavoriteKey(
                        barcode: trimmedBarcode.isEmpty ? nil : trimmedBarcode,
                        source: "Custom food", name: trimmedName, brand: newBrand
                    )
                }
            }
            guard modelContext.platonSaveChecked() else { return }
            onEdited?(editing)
            exitPage()
            return
        }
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
            fiber: fiberListed, sugar: sugarListed, sodium: sodiumListed,
            barcode: trimmedBarcode.isEmpty ? nil : trimmedBarcode,
            nutritionEdited: true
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
                // Patch 206 (F180): the SAME key the searchable
                // item carries — canonical barcode when present,
                // else the brand form — where before every
                // custom logged under the name-only key, so
                // boost/snapshot matching looked under a
                // different key than the star/custom units.
                foodKey: addFoodFavoriteKey(
                    barcode: trimmedBarcode.isEmpty ? nil : trimmedBarcode,
                    source: "Custom food", name: trimmedName,
                    brand: trimmedBrand.isEmpty ? nil : trimmedBrand
                )
            )
            modelContext.insert(entry)
        }
        // Patch 150 (F102): a failed save neither hands the
        // record to `onCreated` nor dismisses as if the food
        // was created/logged — the form stays open with its
        // values, so it can be retried. Patch 206 (F153): the
        // failed save rolls back, so the retry cannot insert a
        // duplicate custom food or entry.
        guard modelContext.platonSaveChecked() else { return }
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
        // Patch 295: in pick mode a created food is handed
        // over for portion-picking even when this entry point
        // did not set openAddFoodAfterSave (scanner/custom
        // entries created the food, then dropped it).
        if !logEntry, (openAddFoodAfterSave || pickMode), let onCreated {
            onCreated(custom)
        } else {
            if logEntry { onLogged?() }
            exitPage()
        }
    }
}

// MARK: - Patch 92 (C): multi-log selection queue

/// One queued food: the food plus its editable portion.
/// Session-only by construction (lives in `FoodSearchView`
/// @State; nothing about it is persisted or modelled).
/// Internal (not private): the meal editor's pick mode
/// receives queued portions across files (Patch 92.1, F4).
struct QueuedFood: Identifiable, Equatable, Sendable {
    var id = UUID()
    var item: FoodItem
    var amountText: String
    var unit: String

    var parsedAmount: Double? {
        let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        // Patch 295: bounded like every other amount entry.
        guard let amount = Double(trimmed), amount.isFinite,
              amount > 0, amount <= 1_000_000 else { return nil }
        return amount
    }

    /// Scale from the edited portion to one listed serving, via
    /// the same exact conversion Add Food uses (never guessed).
    /// Nil when the portion cannot convert for this food.
    /// Patch 197: the map is the effective map (database map
    /// merged with the user's stored custom units for this
    /// food), so a custom unit prices exactly as it does in
    /// Add Food.
    var scale: Double? {
        guard let amount = parsedAmount else { return nil }
        return scaleForAmount(
            amount: amount,
            selectedUnit: unit,
            serving: item.serving,
            servingUnit: item.servingUnit,
            servingWeightGrams: item.servingWeightGrams,
            gramsPerUnit: gramsPerMassUnit(unit),
            unitWeightsGrams: effectiveUnitWeights(base: item.unitWeightsGrams, foodKey: item.foodKey)
        )
    }

    var scaledCalories: Double? { scale.map { $0 * item.calories } }
    var scaledProtein: Double? { scale.map { $0 * item.protein } }
    /// Unlisted carbs/fat contribute 0 to totals (the Add Food
    /// save convention: the entry schema cannot store "not
    /// listed" for macros).
    var scaledCarbs: Double? { scale.map { $0 * (item.carbs ?? 0) } }
    var scaledFat: Double? { scale.map { $0 * (item.fat ?? 0) } }
}

/// Foods logged TOGETHER with the queued foods, derived ONLY
/// from the user's own `FoodEntry` history — no invented
/// pairings, no external data, and (Patch 92.1, F2) NO
/// meal-frequency fallback: when nothing co-occurs with the
/// queued foods, the result is empty and the caller hides the
/// section entirely. The user's rule governs: queue a bagel
/// and cream cheese surfaces because it was logged in the
/// same meal instances as the bagel — not because it is
/// often logged for breakfast.
///
/// Derivation (exact, flagged): entries are grouped into
/// "meal-days" (same calendar day + same meal, target meal
/// only). A history entry counts as a queued food when its
/// stored key is a queued key OR its name is a queued name
/// (name matching covers entries logged before keys were
/// stored, whose key is nil and reads
/// "Logged food:<name>"). For every meal-day containing a
/// queued food, every OTHER food key in that meal-day earns
/// one co-occurrence point. Candidates rank by
/// (1) co-occurrence points, desc; (2) total times logged in
/// the target meal, desc; (3) most recent log in the target
/// meal, desc; (4) key string, ascending (deterministic).
/// Queued foods themselves are excluded. Keys resolve to
/// foods by barcode first, then by name (bundled before
/// custom) — the same name-resolution Recents uses, with the
/// same wrong-variant limitation (N20), flagged.
/// Unresolvable keys are skipped. Capped at 20
/// (assistant-chosen).
func pairedFoodItems(
    queuedKeys: Set<String>,
    queuedNames: Set<String> = [],
    history: [FoodEntry],
    meal: Meal,
    bundled: [FoodItem],
    customs: [FoodItem]
) -> [FoodItem] {
    /// Patch 135 (N-P3-3): the same two equivalences the
    /// lookups use. Bare-barcode keys compare on the
    /// GTIN-normalised form (`FoodDatabase.normalizedBarcode`,
    /// the `lookupBarcode` equivalence); `source:name` keys
    /// compare exactly. Names compare on the folded form
    /// (`foldedSearchText`, the search fold).
    func sameKey(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard !a.contains(":"), !b.contains(":") else { return false }
        let normalizedA = FoodDatabase.normalizedBarcode(a)
        let normalizedB = FoodDatabase.normalizedBarcode(b)
        return !normalizedA.isEmpty && normalizedA == normalizedB
    }
    func historyKey(_ entry: FoodEntry) -> String {
        entry.foodKey ?? "Logged food:\(entry.foodName)"
    }
    // Patch 453: resolution indexes built ONCE. The old
    // resolve() linearly scanned customs+bundled and folded
    // every name on every call, and isQueued ran it per
    // history entry per meal-day — quadratic-plus work on
    // the main thread every time a circle was tapped or the
    // query cleared (the lag in the Dec 22 video). Maps keep
    // first-match semantics exactly: customs before bundled
    // by folded name (Patch 425), (customs + bundled) order
    // by normalized barcode.
    var byFoldedName: [String: FoodItem] = [:]
    for item in bundled {
        let folded = foldedSearchText(item.name)
        if byFoldedName[folded] == nil { byFoldedName[folded] = item }
    }
    var customByFoldedName: [String: FoodItem] = [:]
    for item in customs {
        let folded = foldedSearchText(item.name)
        if customByFoldedName[folded] == nil { customByFoldedName[folded] = item }
    }
    var byBarcode: [String: FoodItem] = [:]
    for item in customs + bundled {
        guard let barcode = item.barcode else { continue }
        let normalized = FoodDatabase.normalizedBarcode(barcode)
        if !normalized.isEmpty, byBarcode[normalized] == nil {
            byBarcode[normalized] = item
        }
    }
    var resolveCache: [String: FoodItem?] = [:]
    func resolveByName(_ key: String) -> FoodItem? {
        let name: String
        if let colon = key.firstIndex(of: ":") {
            name = String(key[key.index(after: colon)...])
        } else {
            name = key
        }
        let foldedName = foldedSearchText(name)
        guard !foldedName.isEmpty else { return nil }
        // Patch 425: edited copy first, as in Recents.
        return customByFoldedName[foldedName] ?? byFoldedName[foldedName]
    }
    func resolve(_ key: String) -> FoodItem? {
        if let cached = resolveCache[key] { return cached }
        let resolved: FoodItem?
        if !key.contains(":") {
            let wanted = FoodDatabase.normalizedBarcode(key)
            if !wanted.isEmpty, let byBarcodeItem = byBarcode[wanted] {
                resolved = byBarcodeItem
            } else {
                resolved = resolveByName(key)
            }
        } else {
            resolved = resolveByName(key)
        }
        resolveCache[key] = resolved
        return resolved
    }
    let foldedQueuedNames = Set(queuedNames.map { foldedSearchText($0) }.filter { !$0.isEmpty })
    /// Whether a history key IS one of the queued foods: by
    /// stored key, or by the resolved food's name.
    var queuedKeyCache: [String: Bool] = [:]
    func isQueuedKey(_ key: String) -> Bool {
        if let cached = queuedKeyCache[key] { return cached }
        let result: Bool
        if queuedKeys.contains(where: { sameKey($0, key) }) {
            result = true
        } else {
            let resolvedName = resolve(key)?.name ?? key
            result = queuedNames.contains(resolvedName)
                || foldedQueuedNames.contains(foldedSearchText(resolvedName))
        }
        queuedKeyCache[key] = result
        return result
    }
    let calendar = Calendar.current
    // Meal-days for the TARGET meal only: same day + same meal.
    var groups: [Date: Set<String>] = [:]
    var queuedDays: Set<Date> = []
    var totalCounts: [String: Int] = [:]
    var latestDates: [String: Date] = [:]
    for entry in history where entry.meal == meal {
        let key = historyKey(entry)
        totalCounts[key, default: 0] += 1
        if let latest = latestDates[key] {
            if entry.date > latest { latestDates[key] = entry.date }
        } else {
            latestDates[key] = entry.date
        }
        let day = calendar.startOfDay(for: entry.date)
        groups[day, default: []].insert(key)
        // Patch 453: queued-day detection in the same pass —
        // the old loop rescanned all history for every
        // meal-day. Key match, or name match for key-less
        // entries, exactly as before.
        if isQueuedKey(key)
            || queuedNames.contains(entry.foodName)
            || foldedQueuedNames.contains(foldedSearchText(entry.foodName)) {
            queuedDays.insert(day)
        }
    }
    var coOccurrence: [String: Int] = [:]
    // A meal-day "contains a queued food" when any entry in it
    // is queued (key or name match). Only the OTHER keys in
    // such meal-days earn points; queued keys never do (they
    // are excluded from candidates below as well).
    for day in queuedDays {
        for key in groups[day, default: []] where !isQueuedKey(key) {
            coOccurrence[key, default: 0] += 1
        }
    }
    // No co-occurrence data: empty. The meal-frequency fallback
    // is REMOVED (Patch 92.1, F2) — the user rejected it.
    guard !coOccurrence.isEmpty else { return [] }
    let rankedKeys = coOccurrence.keys.sorted { a, b in
        if coOccurrence[a] != coOccurrence[b] { return (coOccurrence[a] ?? 0) > (coOccurrence[b] ?? 0) }
        if totalCounts[a] != totalCounts[b] { return (totalCounts[a] ?? 0) > (totalCounts[b] ?? 0) }
        if latestDates[a] != latestDates[b] { return (latestDates[a] ?? .distantPast) > (latestDates[b] ?? .distantPast) }
        return a < b
    }
    var seenIDs = Set<String>()
    var items: [FoodItem] = []
    for key in rankedKeys {
        guard let item = resolve(key), seenIDs.insert(item.id).inserted else { continue }
        items.append(item)
        if items.count == 20 { break }
    }
    return items
}

// MARK: - Pure helpers (unit-tested in NutritionHydrationTests.swift)

/// Displayed search order (Patch 137, F71): the engine owns it.
/// `FoodDatabase.search` / `searchByTokens` already return the
/// merged order — favorites, log-count boost, often-logged,
/// tier, within-tier key — and this function MUST NOT re-sort
/// it. The old view-layer re-sort (match rank, then a
/// favorite/generic tier, then input offset) defeated that
/// order: match rank dominated, so a favorited or heavily
/// logged row sat below an exact-name row, and the Patch 117
/// log-count boost was dropped as an explicit input. The
/// November 29 tier rule this function used to implement is
/// superseded by the P49 design ("my foods first, always,"
/// confirmed Dec 11, 2026): history promotion above tier
/// order is the intended behavior, including outranking exact
/// tier-0 rows. The signature is kept so the two call sites
/// (typed search, Describe) and the existing tests keep
/// compiling; the body is intentionally the identity. Patch
/// 206 (F154): customs no longer trail — `mergeRankedResults`
/// interleaves them by rank BEFORE this identity, so the
/// bundled order among bundled rows is still untouched. The
/// shared `searchMatchRank` helper is untouched: exercise
/// search still uses it.
func orderSearchResults(_ items: [FoodItem], query: String, favoriteKeys: Set<String>) -> [FoodItem] {
    items
}

/// Interleaves the user's own foods (Patch 214 pool: customs,
/// cached live, log history) into the bundled ranked order by
/// the same promotion keys the engine uses (Patch 206, F154):
/// strong before fuzzy, then favorites (Patch 258 — a
/// starred strong match leads ahead of the exact-name pin;
/// exact still leads among non-favorites), plain generic
/// exact (Patch 680 — top of the strong group after
/// favorites, ahead of branded exact rows and boost, in
/// step with the engine), log-count boost, often-logged
/// order; ties keep bundled rows ahead of own foods and
/// each list's own order. Capped at 100 like the engine
/// list: a favorited own food displaces the last bundled
/// row, which is the Dec 11 rule working as intended.
func mergeRankedResults(
    bundled: [FoodItem],
    customs: [FoodItem],
    favorites: Set<String>,
    boost: [String: Int],
    oftenLogged: [String],
    query: String
) -> [FoodItem] {
    // Patch 258: identical rows (same foodKey, e.g. the
    // duplicated Zero Sugar Greek Yogurt in the Dec 15
    // screenshot) show once, first occurrence kept.
    // Patch 680: identical-DISPLAY rows also show once
    // (same folded name + brand + serving + whole Cal/P),
    // even under different barcodes — the duplicate
    // Chicken / Water walls. Runs after ranking at both
    // call sites below, so the best-ranked twin is kept;
    // a row differing in any shown value stays.
    func deduped(_ items: [FoodItem]) -> [FoodItem] {
        var kept: [FoodItem] = []
        var seenDisplay = Set<String>()
        for item in items {
            let displayKey = foodDisplayDedupeKey(
                name: item.name, brand: item.brand,
                serving: item.serving, servingUnit: item.servingUnit,
                calories: item.calories, protein: item.protein)
            guard seenDisplay.insert(displayKey).inserted,
                  !kept.contains(where: { foodKeysAreEquivalent($0.foodKey, item.foodKey) })
            else { continue }
            kept.append(item)
        }
        return kept
    }
    guard !customs.isEmpty else { return deduped(bundled) }
    // Patch 228: a personal edited copy of a database food
    // carries the same id (barcode, else name|brand) — the
    // bundled twin drops out so search shows the user's
    // corrected values, once. The database row itself is
    // unchanged; deleting the copy would restore it.
    let customIDs = Set(customs.map(\.id))
    let bundled = bundled.filter { !customIDs.contains($0.id) }
    let oftenIndex: [String: Int] = Dictionary(
        oftenLogged.enumerated().map { ($0.element, $0.offset) },
        uniquingKeysWith: { first, _ in first }
    )
    let foldedQuery = foldedSearchText(query)
    let queryTokens = descriptionTokens(query)
    struct Rank {
        let weak: Int
        let favorite: Bool
        let plainGenericExact: Bool
        let exact: Int
        let boost: Int
        let often: Int
        let origin: Int
        // Patch 721: kept for the exact-wall interleave
        // below, so names fold once per row, not per check.
        let foldedName: String
    }
    func rank(_ item: FoodItem, origin: Int) -> Rank {
        let key = item.foodKey
        // Patch 713: the exact pin also matches brand+name
        // and name+brand, so "Burger King Whopper" pins the
        // Whopper (name "Whopper", brand "Burger King")
        // exactly as an exact-name local row pins. Same
        // rule, wider key — ranking order unchanged.
        let foldedName = foldedSearchText(item.name)
        let foldedBrand = foldedSearchText(item.brand ?? "")
        let exact = !foldedQuery.isEmpty && (foldedName == foldedQuery
            || (!foldedBrand.isEmpty && (foldedBrand + " " + foldedName == foldedQuery
                || foldedName + " " + foldedBrand == foldedQuery))) ? 0 : 1
        // Patch 217: strong matches (every query token in
        // name+brand) rank above fuzzy partials, even
        // favorited ones.
        let haystack = foldedSearchText(item.name + " " + (item.brand ?? ""))
        let weak = !queryTokens.isEmpty && !queryTokens.allSatisfy { haystack.contains($0) } ? 1 : 0
        let favorite = favorites.contains { foodKeysAreEquivalent($0, key) }
        let boostCount = boost[key] ?? boost[legacyCustomName(of: key) ?? ""] ?? 0
        let often = oftenIndex[key] ?? Int.max
        let plainGenericExact = exact == 0 && isGenericFood(item)
        return Rank(weak: weak, favorite: favorite,
                    plainGenericExact: plainGenericExact, exact: exact,
                    boost: boostCount, often: often, origin: origin,
                    foldedName: foldedName)
    }
    let tagged = bundled.enumerated().map { (item: $0.element, rank: rank($0.element, origin: $0.offset)) }
        + customs.enumerated().map { (item: $0.element, rank: rank($0.element, origin: bundled.count + $0.offset)) }
    let sorted = tagged.sorted { a, b in
        if a.rank.weak != b.rank.weak { return a.rank.weak < b.rank.weak }
        // Patch 258: starred strong match ahead of exact pin.
        if a.rank.favorite != b.rank.favorite { return a.rank.favorite }
        if a.rank.favorite && b.rank.favorite {
            if a.rank.boost != b.rank.boost { return a.rank.boost > b.rank.boost }
            if a.rank.often != b.rank.often { return a.rank.often < b.rank.often }
        }
        // Patch 680: plain generic exact after favorites,
        // ahead of branded exact rows and boost.
        if a.rank.plainGenericExact != b.rank.plainGenericExact { return a.rank.plainGenericExact }
        if a.rank.exact != b.rank.exact { return a.rank.exact < b.rank.exact }
        if a.rank.boost != b.rank.boost { return a.rank.boost > b.rank.boost }
        if a.rank.often != b.rank.often { return a.rank.often < b.rank.often }
        return a.rank.origin < b.rank.origin
    }
    // Patch 721: re-apply the engine's branded exact-name
    // wall diversification (see `exactWallDiversifiedOrder`
    // in FoodDatabase.swift) so merging customs or
    // fatsecret rows cannot rebuild the wall the engine
    // just broke up — this merge re-sorts by exact pin,
    // which would otherwise push the plain generic prefix
    // rows back below every branded exact row. Candidate
    // priority: the user's boost/often order first (their
    // own plain row wins), then origin — bundled rows keep
    // the engine's chosen inserts ahead of alphabetical
    // prefix rows, and customs/fatsecret rows trail
    // bundled ones at equal history. Single-word queries
    // with no plain generic exact row and a >10 branded
    // exact wall only; everything else returns `sorted`
    // untouched, so "Burger King Whopper" and every
    // multi-word search keep the exact pin exactly.
    let plainCandidateIndices = sorted.enumerated()
        .filter { _, tagged in
            tagged.rank.weak == 0 && !tagged.rank.favorite
                && isGenericFood(tagged.item)
                && tagged.rank.foldedName.hasPrefix(foldedQuery + " ")
        }
        .sorted { a, b in
            if a.element.rank.boost != b.element.rank.boost {
                return a.element.rank.boost > b.element.rank.boost
            }
            if a.element.rank.often != b.element.rank.often {
                return a.element.rank.often < b.element.rank.often
            }
            return a.element.rank.origin < b.element.rank.origin
        }
        .map(\.offset)
    let diversified = exactWallDiversifiedOrder(
        sorted,
        foldedQuery: foldedQuery,
        foldedName: { $0.rank.foldedName },
        brand: { $0.item.brand },
        isFavorite: { $0.rank.favorite },
        isWeak: { $0.rank.weak == 1 },
        plainCandidateIndices: plainCandidateIndices
    )
    return Array(deduped(diversified.map(\.item)).prefix(100))
}

/// Memo box for the browse lists (Patch 206, F185). A class in
/// @State: writes during body evaluation do not invalidate
/// the view, and the signature decides freshness.
final class BrowseListCache {
    var signature: String?
    var recent: [FoodItem]?
    /// Patch 349: last logged portion per Recents row id.
    var recentPortions: [String: RecentLoggedPortion] = [:]
    /// Patch 452: last logged portion per canonical foodKey
    /// (and legacy custom key), plus name+brand fallback.
    var lastPortionSignature: String?
    var lastPortionsByKey: [String: RecentLoggedPortion] = [:]
    var lastPortionsByNameBrand: [String: RecentLoggedPortion] = [:]
    var paired: [FoodItem]?
}

/// Patch 349: one food's most recent logged portion, as
/// stored on its FoodEntry — display/queue values for the
/// Recents row, never a substitute for the food record.
struct RecentLoggedPortion {
    var calories: Double
    var protein: Double
    var amount: Double
    var unit: String
}

/// Patch 261: cached search-history bundle (see
/// `FoodSearchView.historyBundle`).
struct FoodSearchHistoryBundle {
    var expandedFavoriteKeys: Set<String>
    var logCountBoost: [String: Int]
    var oftenLoggedKeys: [String]
}

final class FoodSearchHistoryCache {
    var signature: String?
    var bundle: FoodSearchHistoryBundle?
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
/// Patch 443: restored — four tests called this and no
/// definition survived, so the test target did not compile
/// (CI's test step is non-blocking and masked it). Drops a
/// live row whose trimmed/canonical barcode matches an
/// existing row or an earlier kept live row; barcode-less
/// rows dedupe on name+brand+macros identity, so a protein
/// variant of the same name/brand is a different food.
func dedupeLiveResults(_ live: [FoodItem], against existing: [FoodItem]) -> [FoodItem] {
    func barcodeKey(_ item: FoodItem) -> String? {
        guard let barcode = item.barcode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !barcode.isEmpty else { return nil }
        return canonicalFoodKey(barcode)
    }
    func identityKey(_ item: FoodItem) -> String {
        // Patch 443.1: FoodItem carbs/fat are Double? (nil =
        // not listed), so String(...) needs them unwrapped.
        // Nil keys as "-", distinct from a listed 0.
        [foldedSearchText(item.name), foldedSearchText(item.brand ?? ""),
         String(item.calories), String(item.protein),
         item.carbs.map { String($0) } ?? "-",
         item.fat.map { String($0) } ?? "-"].joined(separator: "|")
    }
    var seenBarcodes = Set(existing.compactMap(barcodeKey))
    var seenIdentities = Set(existing.filter { barcodeKey($0) == nil }.map(identityKey))
    var kept: [FoodItem] = []
    for item in live {
        if let key = barcodeKey(item) {
            guard seenBarcodes.insert(key).inserted else { continue }
        } else {
            guard seenIdentities.insert(identityKey(item)).inserted else { continue }
        }
        kept.append(item)
    }
    return kept
}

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
    // Patch 295: bounded — "inf" and absurd magnitudes are
    // rejected, never stored.
    guard let value = Double(trimmed), value.isFinite,
          value >= 0, value <= 1_000_000 else { return nil }
    return value
}

/// Validation message for one optional macro/micro field, or nil
/// when it is blank or a valid non-negative number.
func macroFieldError(_ text: String, fieldName: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    guard let value = Double(trimmed), value.isFinite else {
        return "That \(fieldName.lowercased()) value must be a number, or leave it blank."
    }
    guard value >= 0 else { return "That \(fieldName.lowercased()) value must be 0 or more." }
    guard value <= 1_000_000 else { return "That \(fieldName.lowercased()) value is too large — check the number." }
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
    // Patch 295: zero calories is a real food (diet soda,
    // black coffee); negative/infinite/absurd is not.
    guard let calories = Double(caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)),
          calories.isFinite else {
        return "Enter calories (0 or more)."
    }
    guard calories >= 0 else {
        return "Calories must be 0 or more."
    }
    guard calories <= 1_000_000 else {
        return "Calories are too large — check the number."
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
    guard let serving = Double(servingAmount.trimmingCharacters(in: .whitespacesAndNewlines)),
          serving > 0, serving.isFinite, serving <= 1_000_000 else {
        return "Enter a serving size greater than 0."
    }
    if servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "Enter a serving unit."
    }
    let weightText = servingWeight.trimmingCharacters(in: .whitespacesAndNewlines)
    if !weightText.isEmpty {
        guard let weight = Double(weightText), weight > 0,
              weight.isFinite, weight <= 1_000_000 else {
            return "Serving weight must be greater than 0, or leave it blank."
        }
    }
    // Patch 295: zero-calorie custom foods are valid.
    guard let caloriesValue = Double(calories.trimmingCharacters(in: .whitespacesAndNewlines)),
          caloriesValue >= 0, caloriesValue.isFinite, caloriesValue <= 1_000_000 else {
        return "Enter calories (0 or more)."
    }
    if let error = macroFieldError(proteinText, fieldName: "Protein") { return error }
    if let error = macroFieldError(carbsText, fieldName: "Carbs") { return error }
    if let error = macroFieldError(fatText, fieldName: "Fat") { return error }
    if let error = macroFieldError(fiberText, fieldName: "Fiber") { return error }
    if let error = macroFieldError(sugarText, fieldName: "Sugar") { return error }
    if let error = macroFieldError(sodiumText, fieldName: "Sodium") { return error }
    return nil
}

// MARK: - Patch 335: Describe meal estimate (parse + match)

/// One item parsed out of a described meal: the words as
/// written, the quantity and unit when stated, and the food
/// words left to match against the database. Pure value, so
/// the parser is unit-testable without the bundle.
struct DescribedMealComponent: Equatable, Sendable {
    var text: String
    var quantity: Double?
    var unit: String?
    var foodQuery: String
}

/// The outcome of estimating a described meal: review-ready
/// queued items (food + described portion) and the components
/// that matched nothing, named so the review can show them.
struct DescribeMealEstimateResult: Sendable {
    var items: [QueuedFood]
    var unmatched: [String]
}

/// Splits a described meal into components with portions:
/// "2 eggs, toast with butter and a cup of coffee" becomes
/// 2 × eggs, toast, butter, 1 cup coffee. Quantities may be
/// digits, decimals, fractions ("1/2", "1 1/2", "½"), ranges
/// ("2-3", read as the midpoint — it is an estimate the
/// review can fix), or number words ("two", "a", "half").
/// Units may lead ("200g chicken", "a cup of rice") or trail
/// ("chicken 200g", "rice 1 cup"). Compound dishes whose
/// "and" is part of the name (mac and cheese) stay whole.
/// No quantity stated means quantity nil — the matcher then
/// prices one listed serving, never an invented weight.
func parseDescribedMeal(_ text: String) -> [DescribedMealComponent] {
    var working = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !working.isEmpty else { return [] }
    // Protect compound dishes: their "and" is not a separator.
    let compounds = [
        "macaroni and cheese", "mac and cheese",
        "peanut butter and jelly", "fish and chips",
        "biscuits and gravy", "salt and pepper",
    ]
    for compound in compounds {
        while let range = working.range(of: compound, options: .caseInsensitive) {
            let protected = compound.replacingOccurrences(of: " and ", with: " \u{241F} ")
            working.replaceSubrange(range, with: protected)
        }
    }
    // Split on list punctuation first, then joining words.
    var segments: [String] = []
    for chunk in working.components(separatedBy: CharacterSet(charactersIn: ",;\n+")) {
        segments.append(contentsOf: splitDescribedSegment(chunk))
    }
    return segments.compactMap { parseDescribedComponent($0) }
}

/// Splits one comma-free chunk on " and " / " with " /
/// " plus " / " & " (case-insensitive).
private func splitDescribedSegment(_ chunk: String) -> [String] {
    guard let regex = try? NSRegularExpression(
        pattern: "\\s+(?:and|with|plus|&)\\s+",
        options: [.caseInsensitive]
    ) else { return [chunk] }
    let nsChunk = chunk as NSString
    var parts: [String] = []
    var cursor = 0
    for match in regex.matches(in: chunk, range: NSRange(location: 0, length: nsChunk.length)) {
        parts.append(nsChunk.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
        cursor = match.range.location + match.range.length
    }
    parts.append(nsChunk.substring(from: cursor))
    return parts
}

/// Canonical unit for a written unit word, or nil when the
/// word is not a unit this parser prices.
private func describedCanonicalUnit(_ word: String) -> String? {
    switch word.lowercased() {
    case "g", "gram", "grams", "gr", "gm": return "g"
    case "oz", "ounce", "ounces": return "oz"
    case "lb", "lbs", "pound", "pounds": return "lb"
    case "kg", "kilogram", "kilograms": return "kg"
    case "ml", "milliliter", "milliliters", "millilitre", "millilitres": return "ml"
    case "l", "liter", "liters", "litre", "litres": return "l"
    case "cup", "cups": return "cup"
    case "tbsp", "tablespoon", "tablespoons": return "tbsp"
    case "tsp", "teaspoon", "teaspoons": return "tsp"
    case "slice", "slices": return "slice"
    case "piece", "pieces": return "piece"
    case "serving", "servings": return "serving"
    case "scoop", "scoops": return "scoop"
    case "can", "cans": return "can"
    case "bottle", "bottles": return "bottle"
    case "packet", "packets": return "packet"
    case "bar", "bars": return "bar"
    case "cookie", "cookies": return "cookie"
    case "tortilla", "tortillas": return "tortilla"
    case "patty", "patties": return "patty"
    case "stick", "sticks": return "stick"
    case "container", "containers": return "container"
    case "pouch", "pouches": return "pouch"
    default: return nil
    }
}

/// A quantity written as one token: digits, a decimal, a
/// fraction, a unicode fraction, a range midpoint, or a
/// number word. Nil when the token is not a quantity.
private func describedQuantity(_ token: String) -> Double? {
    let word = token.lowercased()
    let words: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3,
        "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11,
        "twelve": 12, "half": 0.5, "quarter": 0.25,
        "½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3.0, "⅔": 2.0 / 3.0,
    ]
    if let value = words[word] { return value }
    if let slash = word.firstIndex(of: "/") {
        let numerator = Double(word[word.startIndex..<slash])
        let denominator = Double(word[word.index(after: slash)...])
        if let numerator, let denominator, denominator > 0 {
            return numerator / denominator
        }
        return nil
    }
    for separator in ["-", "–"] where word.contains(separator) {
        let parts = word.components(separatedBy: separator)
        if parts.count == 2,
           let low = Double(parts[0]), let high = Double(parts[1]),
           low > 0, high >= low {
            return (low + high) / 2
        }
    }
    return Double(word)
}

/// An amount glued to its unit ("200g", "8oz", "500ml").
private func describedAttachedAmount(_ token: String) -> (quantity: Double, unit: String)? {
    let word = token.lowercased()
    for suffix in ["kg", "ml", "oz", "lb", "g", "l"] where word.hasSuffix(suffix) {
        let numberPart = String(word.dropLast(suffix.count))
        if let quantity = Double(numberPart), quantity > 0,
           let unit = describedCanonicalUnit(suffix) {
            return (quantity, unit)
        }
    }
    return nil
}

/// Parses one segment into a component, or nil when nothing
/// food-like remains ("for breakfast", stray punctuation).
private func parseDescribedComponent(_ segment: String) -> DescribedMealComponent? {
    var cleaned = segment
        .replacingOccurrences(of: "\u{241F}", with: "and")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    while cleaned.hasSuffix(".") { cleaned.removeLast() }
    cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleaned.isEmpty else { return nil }
    var tokens = cleaned.split(separator: " ").map {
        String($0).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:()"))
    }.filter { !$0.isEmpty }
    // Lead-ins that name the occasion, not a food.
    // Single occasion words are NOT lead-ins: "breakfast
    // sausage" is a food. A segment that is only an occasion
    // phrase strips to nothing and parses to nil below.
    let leadIns: [[String]] = [
        ["i", "had"], ["i", "ate"], ["i", "eat"], ["had"], ["ate"],
        ["for", "breakfast"], ["for", "lunch"], ["for", "dinner"],
        ["for", "a", "snack"], ["some"],
    ]
    var stripped = true
    while stripped {
        stripped = false
        for leadIn in leadIns where tokens.count >= leadIn.count
            && Array(tokens.prefix(leadIn.count)).map({ $0.lowercased() }) == leadIn {
            tokens.removeFirst(leadIn.count)
            stripped = true
        }
    }
    guard !tokens.isEmpty else { return nil }

    var quantity: Double?
    var unit: String?

    // Leading quantity (+ optional unit, optional "of").
    if let attached = describedAttachedAmount(tokens[0]) {
        quantity = attached.quantity
        unit = attached.unit
        tokens.removeFirst()
    } else if let leading = describedQuantity(tokens[0]) {
        quantity = leading
        tokens.removeFirst()
        // Mixed fraction: "1 1/2 cups".
        if leading == leading.rounded(), let first = tokens.first,
           first.contains("/"), let fraction = describedQuantity(first),
           fraction < 1 {
            quantity = leading + fraction
            tokens.removeFirst()
        }
        // "half a cup": the article after half/quarter is not
        // a second quantity.
        if (leading == 0.5 || leading == 0.25),
           let first = tokens.first?.lowercased(),
           first == "a" || first == "an" {
            tokens.removeFirst()
        }
    }
    if quantity != nil, tokens.count >= 2,
       tokens[0].lowercased() == "fl",
       describedCanonicalUnit(tokens[1]) == "oz" {
        unit = "fl oz"
        tokens.removeFirst(2)
    } else if quantity != nil, let first = tokens.first,
              let canonical = describedCanonicalUnit(first) {
        unit = canonical
        tokens.removeFirst()
    } else if quantity == nil, let first = tokens.first,
              let canonical = describedCanonicalUnit(first),
              tokens.count > 1 {
        // "cup of rice": a bare unit means one of it.
        quantity = 1
        unit = canonical
        tokens.removeFirst()
    }
    if let first = tokens.first?.lowercased(), first == "of" {
        tokens.removeFirst()
    }

    // Trailing quantity/unit: "chicken 200g", "rice 1 cup",
    // "eggs 2". Only when the lead carried none.
    if quantity == nil, tokens.count >= 2 {
        if let attached = describedAttachedAmount(tokens[tokens.count - 1]) {
            quantity = attached.quantity
            unit = attached.unit
            tokens.removeLast()
        } else if tokens.count >= 3,
                  let trailing = describedQuantity(tokens[tokens.count - 2]),
                  let canonical = describedCanonicalUnit(tokens[tokens.count - 1]) {
            quantity = trailing
            unit = canonical
            tokens.removeLast(2)
        } else if let trailing = describedQuantity(tokens[tokens.count - 1]),
                  tokens[tokens.count - 1].lowercased() != "a",
                  tokens[tokens.count - 1].lowercased() != "an" {
            quantity = trailing
            tokens.removeLast()
        }
    }

    // Articles and occasion tails are not food words.
    while let first = tokens.first?.lowercased(),
          first == "a" || first == "an" || first == "the" || first == "some" {
        tokens.removeFirst()
    }
    let tails: [[String]] = [
        ["for", "breakfast"], ["for", "lunch"], ["for", "dinner"],
        ["for", "a", "snack"],
    ]
    for tail in tails where tokens.count > tail.count
        && Array(tokens.suffix(tail.count)).map({ $0.lowercased() }) == tail {
        tokens.removeLast(tail.count)
    }
    let foodQuery = tokens.joined(separator: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !foodQuery.isEmpty,
          !descriptionTokens(foodQuery).isEmpty else { return nil }
    if let quantity, !(quantity > 0 && quantity.isFinite && quantity <= 10_000) {
        return DescribedMealComponent(
            text: cleaned, quantity: nil, unit: nil, foodQuery: foodQuery
        )
    }
    return DescribedMealComponent(
        text: cleaned, quantity: quantity, unit: unit, foodQuery: foodQuery
    )
}

/// "eggs" → "egg", "berries" → "berry", "tomatoes" →
/// "tomato": the singular the catalogue names use, so an
/// all-tokens match can find them. Only a search attempt —
/// the written form is tried first.
private func singularizedFoodWord(_ word: String) -> String {
    let lower = word.lowercased()
    if lower.hasSuffix("ies"), lower.count > 3 {
        return String(lower.dropLast(3)) + "y"
    }
    if lower.hasSuffix("oes"), lower.count > 3 {
        return String(lower.dropLast(2))
    }
    for suffix in ["ches", "shes", "sses", "xes", "zes"] where lower.hasSuffix(suffix) {
        return String(lower.dropLast(2))
    }
    if lower.hasSuffix("s"), !lower.hasSuffix("ss"),
       !lower.hasSuffix("us"), !lower.hasSuffix("is"),
       lower.count > 2 {
        return String(lower.dropLast())
    }
    return lower
}

/// Search attempts for one component, best first: as written,
/// singularized, then dropping leading descriptive words
/// ("large eggs" → "egg") down to the last word. Known
/// shorthand expands first ("oj", "pb").
private func describedSearchAttempts(_ foodQuery: String) -> [String] {
    var query = foodQuery.lowercased()
    let shorthand: [String: String] = [
        "oj": "orange juice",
        "pb": "peanut butter",
        "pb&j": "peanut butter and jelly sandwich",
    ]
    if let expanded = shorthand[query] { query = expanded }
    var attempts: [String] = []
    func add(_ attempt: String) {
        let trimmed = attempt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, !attempts.contains(trimmed) {
            attempts.append(trimmed)
        }
    }
    add(query)
    let words = query.split(separator: " ").map(String.init)
    add(words.map(singularizedFoodWord).joined(separator: " "))
    if words.count > 1 {
        for drop in 1..<words.count {
            let suffix = Array(words.dropFirst(drop))
            add(suffix.joined(separator: " "))
            add(suffix.map(singularizedFoodWord).joined(separator: " "))
        }
    }
    return attempts
}

/// The review-ready portion for a matched component. A stated
/// amount in a unit the food converts with is priced exactly
/// through the shared scale engine. A count with no unit (or
/// a count unit the food has no verified weight for) prices
/// each as one listed serving — the estimate the review
/// shows and can fix. A mass/volume amount the food cannot
/// convert prices one listed serving rather than guessing a
/// density. No stated quantity prices one listed serving.
private func describedPortion(
    component: DescribedMealComponent,
    item: FoodItem
) -> QueuedFood {
    let serving = item.serving.isFinite && item.serving > 0 ? item.serving : 1
    if let quantity = component.quantity, let unit = component.unit {
        let stated = QueuedFood(
            item: item, amountText: exactNumberText(quantity), unit: unit
        )
        if stated.scale != nil { return stated }
        let countUnits: Set<String> = [
            "slice", "piece", "serving", "scoop", "can", "bottle",
            "packet", "bar", "cookie", "tortilla", "patty",
            "stick", "container", "pouch",
        ]
        if countUnits.contains(unit) {
            return QueuedFood(
                item: item,
                amountText: exactNumberText(quantity * serving),
                unit: item.servingUnit
            )
        }
        return QueuedFood(
            item: item,
            amountText: exactNumberText(serving),
            unit: item.servingUnit
        )
    }
    if let quantity = component.quantity {
        return QueuedFood(
            item: item,
            amountText: exactNumberText(quantity * serving),
            unit: item.servingUnit
        )
    }
    return QueuedFood(
        item: item,
        amountText: exactNumberText(serving),
        unit: item.servingUnit
    )
}

/// Picks the estimate's food for one component from ranked
/// candidates: exact/generic/favorite matches and a portion
/// that converts beat a merely-first branded row, because
/// the review shows ONE item per component, not a list.
private func bestDescribedMatch(
    candidates: [FoodItem],
    component: DescribedMealComponent,
    favorites: Set<String>,
    boost: [String: Int],
    oftenLogged: [String]
) -> FoodItem? {
    guard !candidates.isEmpty else { return nil }
    let queryTokens = descriptionTokens(component.foodQuery)
        .map(singularizedFoodWord)
    let foldedQuery = foldedSearchText(component.foodQuery)
    let singularQuery = queryTokens.joined(separator: " ")
    let oftenIndex: [String: Int] = Dictionary(
        oftenLogged.enumerated().map { ($0.element, $0.offset) },
        uniquingKeysWith: { first, _ in first }
    )
    // Patch 422: energy-density consensus among the
    // exact-name candidates. The catalogue carries
    // mislabeled rows whose name is a plain staple but
    // whose macros are a different food — "Eggs /
    // Generic" is a chocolate-egg product (40 g, 210 Cal,
    // 24 g carbs, 22 g sugar), so "two eggs" priced at
    // 420 Cal while every real egg row sits near
    // 140 Cal/100 g. Exact-name + generic bonuses made
    // the poison row win. A candidate whose Cal/100 g
    // is a wild outlier against its exact-name peers
    // (median of at least three) is penalized out of
    // contention; legitimately dense foods (chocolate,
    // nuts, butter) agree with their own peers and are
    // untouched. Density needs a known serving weight —
    // never guessed.
    func energyDensity(_ item: FoodItem) -> Double? {
        let grams: Double?
        if let weight = item.servingWeightGrams, weight > 0, weight.isFinite {
            grams = weight
        } else if item.serving > 0, item.serving.isFinite {
            switch item.servingUnit.lowercased() {
            case "g", "gram", "grams": grams = item.serving
            case "oz", "ounce", "ounces": grams = item.serving * 28.3495
            case "ml", "milliliter", "milliliters": grams = item.serving
            default: grams = nil
            }
        } else {
            grams = nil
        }
        guard let grams, grams > 0, item.calories.isFinite else { return nil }
        return item.calories / grams * 100
    }
    let peerDensities = candidates
        .filter {
            let foldedName = foldedSearchText($0.name)
            return foldedName == foldedQuery || foldedName == singularQuery
        }
        .compactMap(energyDensity)
        .sorted()
    let peerMedianDensity: Double? = peerDensities.count >= 3
        ? peerDensities[peerDensities.count / 2]
        : nil
    func score(_ item: FoodItem) -> Double {
        var value = 0.0
        let foldedName = foldedSearchText(item.name)
        let nameTokens = descriptionTokens(item.name).map(singularizedFoodWord)
        if foldedName == foldedQuery || foldedName == singularQuery {
            value += 60
        }
        if !queryTokens.isEmpty {
            let covered = queryTokens.filter { nameTokens.contains($0) }.count
            value += 30 * Double(covered) / Double(queryTokens.count)
            let extra = max(0, nameTokens.count - queryTokens.count)
            value -= min(20, Double(extra) * 2)
        }
        if isGenericFood(item) { value += 18 }
        if favorites.contains(where: { foodKeysAreEquivalent($0, item.foodKey) }) {
            value += 25
        } else if let brand = item.brand,
                  !brand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  brand.lowercased() != "generic" {
            value -= 8
        }
        value += min(15, Double(boost[item.foodKey] ?? 0) * 1.5)
        if let often = oftenIndex[item.foodKey] {
            value += max(0, 10 - Double(often))
        }
        if describedPortion(component: component, item: item).scale != nil {
            value += 25
        }
        // Patch 422: wild density outlier vs exact-name
        // peers (see peerMedianDensity) — the mislabeled
        // staple row loses to a real one. Both directions:
        // a near-zero row for a calorie-bearing staple is
        // the same mislabel in reverse.
        if let peerMedianDensity, peerMedianDensity > 0,
           let density = energyDensity(item) {
            if density > peerMedianDensity * 2.2,
               density - peerMedianDensity > 100 {
                value -= 90
            } else if density * 2.2 < peerMedianDensity,
                      peerMedianDensity - density > 100 {
                value -= 90
            }
        }
        return value
    }
    // Stable: equal scores keep the engine's ranked order.
    return candidates.enumerated()
        .max { a, b in
            let scoreA = score(a.element)
            let scoreB = score(b.element)
            if scoreA != scoreB { return scoreA < scoreB }
            return a.offset > b.offset
        }?
        .element
}

/// Estimates a described meal entirely on-device: each
/// component is matched against the user's own foods plus
/// the bundled database with the same pool and ranking typed
/// search uses, then priced at its described portion.
/// Components beyond fifteen, and any that match nothing,
/// come back unmatched by name. No network, no AI service:
/// the numbers are the database's own, scaled.
func describeMealEstimate(
    components: [DescribedMealComponent],
    ownFoods: [FoodItem],
    favorites: Set<String>,
    boost: [String: Int],
    oftenLogged: [String]
) -> DescribeMealEstimateResult {
    var items: [QueuedFood] = []
    var unmatched: [String] = []
    for (index, component) in components.enumerated() {
        guard index < 15 else {
            unmatched.append(component.text)
            continue
        }
        var matched: FoodItem?
        for attempt in describedSearchAttempts(component.foodQuery) {
            let tokens = descriptionTokens(attempt)
            guard !tokens.isEmpty else { continue }
            let bundled = FoodDatabase.searchByTokens(
                attempt, favorites: favorites,
                oftenLogged: oftenLogged, boost: boost
            )
            let foldedAttempt = foldedSearchText(attempt)
            let own = ownFoods.filter {
                matchesDescriptionTokens(name: $0.name, brand: $0.brand, tokens: tokens)
                    || foldedSearchText($0.name).contains(foldedAttempt)
                    || foldedSearchText($0.brand ?? "").contains(foldedAttempt)
            }
            let candidates = mergeRankedResults(
                bundled: bundled,
                customs: mergeCustomFoods(own, into: []),
                favorites: favorites, boost: boost,
                oftenLogged: oftenLogged, query: attempt
            )
            if let best = bestDescribedMatch(
                candidates: Array(candidates.prefix(40)),
                component: component,
                favorites: favorites, boost: boost,
                oftenLogged: oftenLogged
            ) {
                matched = best
                break
            }
        }
        if let matched {
            items.append(describedPortion(component: component, item: matched))
        } else {
            unmatched.append(component.text)
        }
    }
    return DescribeMealEstimateResult(items: items, unmatched: unmatched)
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
