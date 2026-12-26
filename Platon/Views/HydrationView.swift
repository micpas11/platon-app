import SwiftUI
import SwiftData
import UIKit

/// Patch 485 (mockup A): the Hydration hero bottle. The
/// water rises with the day's total toward the goal, with a
/// wave at the surface; aqua under goal, volt at goal (the
/// caller picks the colour). Drawn, no asset — cap, neck,
/// shoulders and body are one outline shape, the water is
/// clipped inside it.
private struct HydrationBottleView: View {
    /// 0...1 of the goal, clamped by the caller.
    var fraction: Double
    var fillColor: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .top) {
                // Bottle glass.
                HydrationBottleShape()
                    .fill(PlatonColor.remainder)
                // Water, clipped to the glass.
                ZStack {
                    HydrationWaterShape(fraction: fraction)
                        .fill(fillColor)
                    if fraction > 0.04 {
                        Circle()
                            .fill(Color.white.opacity(0.75))
                            .frame(width: 6, height: 6)
                            .position(x: w * 0.36, y: h - 12)
                        Circle()
                            .fill(Color.white.opacity(0.75))
                            .frame(width: 4, height: 4)
                            .position(x: w * 0.58, y: h - 20)
                    }
                }
                .clipShape(HydrationBottleShape())
                // Glass highlight down the left side.
                Capsule()
                    .fill(Color.white.opacity(0.35))
                    .frame(width: 7, height: h * 0.52)
                    .position(x: w * 0.20, y: h * 0.56)
                // Cap with ridges.
                ZStack {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(PlatonColor.accent)
                    HStack(spacing: 5) {
                        ForEach(0..<5, id: \.self) { _ in
                            Capsule()
                                .fill(Color.white.opacity(0.55))
                                .frame(width: 2.5, height: 11)
                        }
                    }
                }
                .frame(width: 40, height: 18)
            }
        }
    }
}

/// Bottle outline: neck under the cap, shoulders flaring to
/// the body, rounded bottom corners. Proportions of the
/// frame, so any size draws the same bottle.
private struct HydrationBottleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        // Neck left, under the cap.
        path.move(to: CGPoint(x: w * 0.36, y: h * 0.09))
        // Left shoulder out to the body.
        path.addQuadCurve(
            to: CGPoint(x: w * 0.05, y: h * 0.27),
            control: CGPoint(x: w * 0.34, y: h * 0.20)
        )
        // Left side down to the bottom corner.
        path.addLine(to: CGPoint(x: w * 0.05, y: h - 16))
        path.addQuadCurve(
            to: CGPoint(x: w * 0.05 + 16, y: h),
            control: CGPoint(x: w * 0.05, y: h)
        )
        // Bottom, then the right corner up.
        path.addLine(to: CGPoint(x: w * 0.95 - 16, y: h))
        path.addQuadCurve(
            to: CGPoint(x: w * 0.95, y: h - 16),
            control: CGPoint(x: w * 0.95, y: h)
        )
        // Right side and shoulder back to the neck.
        path.addLine(to: CGPoint(x: w * 0.95, y: h * 0.27))
        path.addQuadCurve(
            to: CGPoint(x: w * 0.64, y: h * 0.09),
            control: CGPoint(x: w * 0.66, y: h * 0.20)
        )
        path.closeSubpath()
        return path
    }
}

/// The water inside the bottle: a sine wave surface at the
/// height the fraction earns. Full (fraction 1) reaches the
/// neck under the cap; empty draws nothing visible.
private struct HydrationWaterShape: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let clamped = min(1, max(0, fraction))
        // The cap and neck stay dry: water tops out just
        // under the cap at the goal.
        let topLimit = h * 0.10
        let surfaceY = topLimit + (1 - clamped) * (h - topLimit)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: surfaceY))
        let steps = 24
        for step in 1...steps {
            let x = w * CGFloat(step) / CGFloat(steps)
            let wave = CGFloat(sin(Double(step) / Double(steps) * Double.pi * 2)) * 2.5
            path.addLine(to: CGPoint(x: x, y: surfaceY + wave))
        }
        path.addLine(to: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: 0, y: h))
        path.closeSubpath()
        return path
    }
}


/// One entry of the bundled drink catalogue. Patch 115: the
/// catalogue itself lives in the SQLite database
/// (`foods.sqlite`, `drinks` table) and loads through
/// `DrinkCatalog` (FoodDatabase.swift) — the SQLite catalogue
/// is the only source (Patch 206, W8-2: the dead JSON
/// catalogues were deleted). This struct documents the entry
/// shape `beverageCatalogEntries` decodes from data, retained
/// because that shape is unit-tested. The ten original
/// entries survive only as the hard-coded fallback
/// (`fallbackBundledDrinks`) for a missing database. `category`
/// is the subline shown under the name (e.g. "Water"); `brand`
/// is absent on the ten original entries, which decode as nil
/// and display exactly as before.
struct BeverageCatalogEntry: Decodable {
    var name: String
    var defaultAmountOz: Double
    var unit: String
    var category: String?
    var brand: String?
}

/// Decodes catalogue-entry data into
/// (name, amountOz, category, brand) tuples, keeping only entries whose
/// unit is ounces with a non-empty name and a positive default
/// amount. A blank brand reads as nil. Returns [] when the data
/// does not decode, so the caller can fall back.
func beverageCatalogEntries(from data: Data) -> [(name: String, amountOz: Double, category: String?, brand: String?)] {
    guard let decoded = try? JSONDecoder().decode([BeverageCatalogEntry].self, from: data) else {
        return []
    }
    return decoded
        .filter { $0.unit.lowercased() == "oz" && !$0.name.isEmpty && $0.defaultAmountOz > 0 }
        .map { entry -> (name: String, amountOz: Double, category: String?, brand: String?) in
            let brand = entry.brand?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (name: entry.name, amountOz: entry.defaultAmountOz, category: entry.category, brand: brand?.isEmpty == true ? nil : brand)
        }
}

private enum BeverageCatalog {
    /// Loads the bundled drink catalogue from the SQLite
    /// database (Patch 115) — the only catalogue source
    /// (Patch 206, W8-2). Falls back to the hard-coded list
    /// (the same ten reference defaults) only when the database
    /// is unavailable or yields no usable entries. The database
    /// values are truth when loadable;
    /// `beverageCatalogEntries` below is retained for its tests.
    /// Patch 295: the fallback is REPORTED (`isFallback`) —
    /// a catalogue/DB failure used to present the ten basic
    /// drinks as if they were the whole list, silently.
    static func load() -> (rows: [(rowid: Int64, name: String, amountOz: Double, category: String?, brand: String?, foldedName: String)], isFallback: Bool) {
        let loaded = DrinkCatalog.loadAllDrinks()
        if !loaded.isEmpty { return (loaded, false) }
        return (fallbackBundledDrinks, true)
    }
}

/// Fallback drink list (the ten reference defaults), used
/// only when the SQLite database is
/// unavailable (Patch 115). Synthetic rowids −1…−10 (Patch
/// 130.1): fixed, stable, and never colliding with real rowids
/// (Patch 157, W3-F12: measured minimum real rowid is 0, not
/// ≥ 1 as this comment previously claimed — one row sits at
/// rowid 0, so the −1…−10 synthetics still cannot collide),
/// so the ten rows keep unique picker identities.
private let fallbackBundledDrinks: [(rowid: Int64, name: String, amountOz: Double, category: String?, brand: String?, foldedName: String)] = [
    (-1, "Water bottle", 10, "Water", nil, "water bottle"),
    (-2, "Water", 12, "Water", nil, "water"),
    (-3, "Sparkling water", 12, "Water", nil, "sparkling water"),
    (-4, "Coffee", 8, "Coffee", nil, "coffee"),
    (-5, "Tea", 8, "Tea", nil, "tea"),
    (-6, "Soda", 12, "Soda", nil, "soda"),
    (-7, "Juice", 8, "Juice", nil, "juice"),
    (-8, "Milk", 8, "Milk", nil, "milk"),
    (-9, "Sports drink", 20, "Sports drink", nil, "sports drink"),
    (-10, "Protein shake", 12, "Shake", nil, "protein shake"),
]

/// Millilitres-per-fluid-ounce lives in the single shared token
/// `PlatonConversion.mlPerFluidOunce` (Design.swift, UN-3) — no
/// local copy, so the ml factor cannot drift between files.

/// Patch 238: one bundled catalogue row with its folded name
/// precomputed at load time (the Patch 206.5 fold, kept).
/// Bundled generic drinks (not the user's personal plan
/// drinks), loaded from the SQLite database (Patch 115) with
/// the fallback above.
private struct BundledDrinkRow: Sendable {
    var rowid: Int64
    var name: String
    var defaultOz: Double
    var category: String?
    var brand: String?
    var foldedName: String
}

/// Patch 238: the whole bundled catalogue as one immutable,
/// Sendable snapshot. Before this, `bundledDrinks` and
/// `bundledDrinkFoldedNames` were lazy file globals: the
/// first picker open (or the first logged-entry edit) paid
/// the ~120,000-row SQLite load AND the ~120,000 name folds
/// synchronously on the main thread, inside the redraw that
/// first touched them. The snapshot is now built once,
/// off-main, by `DrinkCatalogueCache` and handed to views
/// through `@State` (`.task`), so opening Add Beverage never
/// waits on the load; the picker shows a spinner until the
/// snapshot lands, then the same idle list as before.
private struct DrinkCatalogueSnapshot: Sendable {
    var rows: [BundledDrinkRow]
    /// Patch 295: true when the database catalogue failed
    /// to load and `rows` is only the ten basic drinks —
    /// the picker says so instead of passing them off as
    /// the full list.
    var isFallback: Bool = false

    /// Loads + folds the catalogue. Call OFF the main thread
    /// only (`DrinkCatalogueCache` does): both steps walk the
    /// full ~120k-row catalogue.
    static func load() -> DrinkCatalogueSnapshot {
        let loaded = BeverageCatalog.load()
        return DrinkCatalogueSnapshot(rows: loaded.rows.map { drink in
            BundledDrinkRow(
                rowid: drink.rowid,
                name: drink.name,
                defaultOz: drink.amountOz,
                category: drink.category,
                brand: drink.brand,
                foldedName: drink.foldedName
            )
        }, isFallback: loaded.isFallback)
    }
}

/// Patch 238: process-wide catalogue cache. The first caller
/// starts the off-main load; concurrent callers (the Hydration
/// root and the picker can both ask) await the same in-flight
/// task instead of loading twice, and every later caller gets
/// the cached snapshot immediately. The load itself is
/// detached, so cancelling a caller's `.task` (leaving the
/// picker mid-load) never cancels or repeats the load — the
/// snapshot is cached for the next open either way. The
/// SQLite store behind `DrinkCatalog` serializes on its own
/// lock, so the detached load is safe alongside typed search.
/// Patch 239 (user, Dec 14, 2026): warm the cache at app
/// launch so the first Add Beverage open is instant instead
/// of showing the Patch 238 spinner for 1–2s while the
/// 120k-row load runs. Internal (not private) only so
/// MainTabView can call `warmUp()`; the snapshot type and
/// `snapshot()` stay file-private.
actor DrinkCatalogueCache {
    static let shared = DrinkCatalogueCache()

    /// Fire-and-forget prefetch: starts the same off-main
    /// load the picker would start, minutes earlier. If the
    /// picker opens mid-load it awaits the same in-flight
    /// task (spinner only then); if warm-up already landed,
    /// the picker is instant. Idempotent — cached/in-flight
    /// short-circuit in `snapshot()`.
    nonisolated static func warmUp() {
        Task.detached(priority: .utility) {
            _ = await shared.snapshot()
        }
    }

    private var cached: DrinkCatalogueSnapshot?
    private var inFlight: Task<DrinkCatalogueSnapshot, Never>?

    fileprivate func snapshot() async -> DrinkCatalogueSnapshot {
        if let cached { return cached }
        if let inFlight { return await inFlight.value }
        let task = Task.detached(priority: .userInitiated) {
            DrinkCatalogueSnapshot.load()
        }
        inFlight = task
        let loaded = await task.value
        cached = loaded
        inFlight = nil
        return loaded
    }
}

// MARK: - Favorite drinks
//
// ASSISTANT-CHOSEN persistence, flagged: starred drinks are kept
// as a JSON-encoded name list in AppStorage
// ("platonFavoriteDrinkNames"), because no FavoriteDrink SwiftData
// model exists (Models.swift is outside Patch 24 Worker C scope)
// and the catalogue has no favorite field. Names are unique
// across bundled drinks (custom-drink creation no longer rejects
// duplicates, Patch 76 H-34 — two custom drinks may share a name,
// and starring by name stars both; flagged, no fix invented).
// Catalogue entries carry a category (the kind subline);
// custom drinks carry none, so their rows show the "Custom" kind.

/// Decodes the stored favorite-drink name list; any undecodable
/// or malformed value reads as no favorites, never a crash.
func decodeFavoriteDrinkNames(_ json: String) -> [String] {
    guard let data = json.data(using: .utf8),
          let decoded = try? JSONDecoder().decode([String].self, from: data) else { return [] }
    return decoded.filter { !$0.isEmpty }
}

/// Encodes favorite-drink names for AppStorage.
func encodeFavoriteDrinkNames(_ names: [String]) -> String {
    let data = (try? JSONEncoder().encode(names)) ?? Data()
    return String(data: data, encoding: .utf8) ?? "[]"
}

/// Patch 141 (N-P3-10): the folded form used for every
/// drink-favorite and previously-logged name comparison in this
/// file — `foldedSearchText`, the same search fold Patch 135
/// uses for the food side's history matching, so "banana" and
/// "Banana" are the same name here too. Stored favorite strings
/// are never rewritten by this fold: only comparisons fold, so
/// a stored spelling survives verbatim until a toggle or a
/// rename migration replaces it. The food/drink asymmetry
/// stays (food keys on stable barcodes, drinks on display
/// strings); only the case handling is aligned.
func foldedDrinkName(_ name: String) -> String {
    foldedSearchText(name)
}

/// Patch 141 (N-P3-10): folded name equality, with the
/// empty-fold fallback to exact equality so a blank or
/// punctuation-only name can never fold-match every other
/// blank name.
func drinkNamesMatchFolded(_ lhs: String, _ rhs: String) -> Bool {
    let foldedLhs = foldedDrinkName(lhs)
    let foldedRhs = foldedDrinkName(rhs)
    guard !foldedLhs.isEmpty, !foldedRhs.isEmpty else { return lhs == rhs }
    return foldedLhs == foldedRhs
}

/// Toggles one drink name in the favorite list: starring adds it
/// (once), unstarring removes every occurrence. Patch 141
/// (N-P3-10): the match is folded, not exact — tapping the
/// star on "water" when "Water" is already starred unstars
/// it instead of adding a second, differently-cased entry
/// for the same drink. The stored spelling is kept as-is on
/// add.
func toggleFavoriteDrinkName(_ names: [String], name: String) -> [String] {
    if names.contains(where: { drinkNamesMatchFolded($0, name) }) {
        return names.filter { !drinkNamesMatchFolded($0, name) }
    }
    return names + [name]
}

/// Migrates a favorite star across a custom-drink rename (Patch
/// 91.16): the favorites store is name-keyed, so renaming a
/// starred drink without migrating would silently unstar it.
/// When the OLD name was starred, the NEW name takes the star
/// and the old name loses it; renaming onto an already-starred
/// name stars the new name exactly once. When the old name was
/// not starred, or the name did not change, the list is
/// returned unchanged. Patch 141 (N-P3-10): the match is
/// folded, not exact — a stored spelling that drifted in case
/// from the renamed drink ("water" stored, "Water" renamed)
/// still migrates, where the old exact match silently lost
/// the star. A case-only rename ("Water" -> "water") still
/// migrates cleanly, as before.
func migrateFavoriteDrinkName(_ names: [String], from oldName: String, to newName: String) -> [String] {
    guard names.contains(where: { drinkNamesMatchFolded($0, oldName) }), oldName != newName else { return names }
    var updated = names.filter { !drinkNamesMatchFolded($0, oldName) }
    if !updated.contains(where: { drinkNamesMatchFolded($0, newName) }) { updated.append(newName) }
    return updated
}

/// Destinations inside the Hydration tab's single NavigationStack.
/// The beverage picker, drink detail page, and custom-drink form
/// are all pushes — no stacked sheets. The goal editor is NOT a
/// destination: it is a centered dialog over the tab (Patch 45,
/// matching the reference), presented from the goal pill.
private enum HydrationPage: Hashable {
    case beverages(date: Date)
    case logDrink(name: String, defaultOz: Double, isCustom: Bool, date: Date, category: String?, brand: String?)
    case editEntry(PersistentIdentifier)
    /// Create a custom drink for the picker's captured day
    /// (Patch 206, F186): the date rides the destination, so
    /// a foreground day reset cannot mis-stamp the drink the
    /// create flow opens.
    case newDrink(date: Date)
    /// Edit a custom-drink DEFINITION (Patch 91.2): the
    /// PersistentIdentifier of the CustomDrink row. Identity by
    /// ID, never by name — the name itself is editable.
    case editDrink(PersistentIdentifier)
    /// Rename ONE logged entry (Patch 99): the
    /// PersistentIdentifier of the HydrationEntry. For catalog
    /// drinks (and custom drinks whose definition no longer
    /// resolves) — no definition is created or edited.
    case renameEntry(PersistentIdentifier)
}

/// Patch 59: the Hydration-local color/type enums (`HydrationColor` /
/// `HydrationType`, Patch 57/58) are deleted — every value now comes
/// from the shared `PlatonColor` / `PlatonType` tokens, which carry
/// the identical v.126 values (verified literal-for-literal at
/// migration). The goal pill uses `PlatonType.caption` (11) + bold;
/// 12pt elements use `PlatonType.footnote`. `--link` was never
/// duplicated: link-colored elements keep using `PlatonColor.accent`.

struct HydrationView: View {
    @Environment(\.modelContext) private var modelContext
    // Patch 265: fetchLimit 1 — only `profiles.first` (the
    // singleton profile) is read here. `allEntries` below
    // stays unbounded on purpose: the viewed day is
    // @State-driven (a date predicate would need the query
    // rebuilt per day change) and pushed destinations
    // resolve arbitrary entries by id from this array.
    @Query(HydrationView.profileProbeDescriptor) private var profiles: [Profile]

    private static var profileProbeDescriptor: FetchDescriptor<Profile> {
        var descriptor = FetchDescriptor<Profile>()
        descriptor.fetchLimit = 1
        return descriptor
    }
    @Query(sort: \HydrationEntry.date) private var allEntries: [HydrationEntry]
    /// Custom-drink definitions (Patch 91.2): resolves the
    /// `.editDrink` destination, mirroring `.editEntry`'s
    /// resolution via `allEntries` above.
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]
    /// Favorites store (Patch 91.17): the same AppStorage key
    /// the detail page, picker, and edit form use. The parent
    /// owns the AUTHORITATIVE rename migration in the
    /// `.editDrink` onSaved handler below — this view survives
    /// the edit page's pop, so its write cannot be lost with a
    /// dismissed view (see the handler comment for why the
    /// in-form write alone proved insufficient on the phone).
    /// The edit form keeps its own write as the fallback for
    /// callers that present it without `onSaved`; running the
    /// migration twice is a no-op (`migrateFavoriteDrinkName`
    /// returns the list unchanged once the old name is gone).
    @AppStorage("platonFavoriteDrinkNames") private var favoriteNamesJSON = "[]"

    @State private var selectedDate = Date()
    /// Patch 450: true while the pager is sitting on today.
    /// Leaving the app (Home, another app) and coming back
    /// keeps whatever day was being viewed — the day only
    /// defaults back to today on a cold launch, when this
    /// @State is rebuilt. The one exception: if the pager
    /// was ON today and the calendar day rolled over while
    /// away (or while the app sat in front past midnight),
    /// it follows to the new today, so logging never stamps
    /// yesterday by accident (the Patch 100/206 stale-day
    /// bug). A deliberately browsed past day never moves.
    @State private var followingToday = true
    /// Patch 323: session-only expand state. Starts collapsed
    /// on fresh app open (empty @State), remembers the user's
    /// toggle for the session — across tab switches and pushed
    /// pages — and logging a drink expands it on return so the
    /// new entry is visible. Closing the app drops @State, so
    /// the next launch starts collapsed again.
    @State private var drinksExpanded = false
    /// Patch 540: Mail-style multi-select over the viewed
    /// day's logged drinks (shared circle/bar with Nutrition).
    /// Drinks have no meals, so the bulk actions are Copy
    /// and Delete; swipe is off while selecting.
    @State private var selectionMode = false
    @State private var selectedEntryIDs: Set<PersistentIdentifier> = []
    /// Patch 545: long-press reorder mode over the viewed
    /// day's drinks (press and hold only, no menu —
    /// Michael). Draft order is original indices into the
    /// day's entries as captured on entry; Done renumbers
    /// sortOrder 1...n, dates untouched (times travel).
    @State private var reorderDraft: [Int]? = nil
    @State private var reorderBaseIDs: [PersistentIdentifier] = []
    @State private var entryReorderTip = EntryReorderTip()
    @State private var showSaveFailedAlert = false
    // Patch 106 (F26): the day-jump calendar popover, opened by
    // tapping the centre day label.
    @State private var showDayJumpCalendar = false
    @State private var path: [HydrationPage] = []
    /// Reports pushed-ness to MainTabView (Patch 93.3): the
    /// floating tab bar hides on any pushed page. Defaults to
    /// always-false so standalone/preview construction is
    /// unaffected.
    var tabBarHidden: Binding<Bool> = .constant(false)
    /// Goal-editor dialog (Patch 45): a centered dialog over the
    /// tab, matching the reference — not a pushed page.
    @State private var showingGoalDialog = false
    /// Patch 238: the bundled catalogue snapshot, loaded
    /// off-main through `DrinkCatalogueCache` only once a
    /// destination needs it (the picker, or a logged-entry
    /// edit resolving its category/brand agreement) — never
    /// as a lazy global on the main thread, and never just
    /// for opening the Hydration tab.
    @State private var drinkCatalogue: DrinkCatalogueSnapshot?

    /// Whether a pushed page needs the catalogue snapshot
    /// (Patch 238): the beverage picker and the logged-entry
    /// editor. Drives the `.task(id:)` load below.
    private var needsDrinkCatalogue: Bool {
        path.contains { page in
            switch page {
            case .beverages, .editEntry:
                return true
            case .logDrink, .newDrink, .editDrink, .renameEntry:
                return false
            }
        }
    }

    private var profile: Profile? { profiles.first }
    /// Patch 511: a stored goal that is not a finite
    /// positive number (legacy/imported data — the goal
    /// editor itself only saves 1–1000) reads as the 128 oz
    /// default instead of rendering "Goal reached" at 0%
    /// or trapping the percent conversion below. The stored
    /// value is not rewritten; editing the goal saves a
    /// valid one over it.
    private var goalOz: Double {
        guard let stored = profile?.hydrationGoalOz,
              stored.isFinite, stored > 0 else { return 128 }
        return stored
    }

    /// Patch 261: the viewed day computed ONCE per body pass.
    /// Before, `dayEntries` re-scanned the whole hydration
    /// history with `isSameDay` (a Calendar call per entry) on
    /// every access — total, caption, over-rounding, empty
    /// check, row list, count line — and `totalOz` re-reduced
    /// the filtered list each time. Now one day-interval
    /// range-compare pass accumulates entries + total, and the
    /// goal/caption derive from those locals. Values identical.
    private struct DaySnapshot {
        var entries: [HydrationEntry] = []
        var totalOz: Double = 0
        var goalOz: Double = 128
        var ozOverRounded: Double = 0
        var goalCaption: String = ""
    }

    private var daySnapshot: DaySnapshot {
        var snap = DaySnapshot()
        snap.goalOz = goalOz
        let interval = Calendar.current.dateInterval(of: .day, for: selectedDate)
        let dayStart = interval?.start ?? Calendar.current.startOfDay(for: selectedDate)
        let dayEnd = interval?.end
            ?? Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart
        for entry in allEntries where entry.date >= dayStart && entry.date < dayEnd {
            snap.entries.append(entry)
            snap.totalOz += entry.amountOz
        }
        // Patch 545: manual drag order (ordered first by
        // sortOrder, never-ordered after by log time — new
        // logs append, pre-545 days keep time order). Same
        // rule as Nutrition Patch 267.
        snap.entries = Self.ordered(snap.entries)
        // Overage rounded to display precision (Patch 98): the
        // over message shows only for a visible overage — a
        // sub-0.05 oz sliver still reads "Goal reached".
        snap.ozOverRounded = (max(0, snap.totalOz - snap.goalOz) * 10).rounded() / 10
        // Bar caption (Patch 98): over -> "N oz over"; at goal
        // -> "Goal reached"; under -> "N oz to go".
        if snap.ozOverRounded > 0 {
            snap.goalCaption = "\(snap.ozOverRounded.cleanNumber) oz over"
        } else if snap.totalOz >= snap.goalOz {
            snap.goalCaption = "Goal reached"
        } else {
            snap.goalCaption = "\(hydrationOzDisplayText(max(0, snap.goalOz - snap.totalOz))) oz to go"
        }
        return snap
    }

    /// "Today" wording is used only when the displayed day is today.
    private var isToday: Bool { selectedDate.isSameDay(as: Date()) }

    /// No back floor (Patch 93.3.1): the pager goes back as far
    /// as the Nutrition pager does — unbounded. Patch 93.3's
    /// floor (yesterday at minimum, extended to the earliest
    /// logged drink) stopped at the earliest logged day, so a
    /// fresh install with two days of drinks could only go back
    /// two days, while Nutrition pages back freely. Empty past
    /// days stay honestly empty, as before. Days after today
    /// are never reachable (the next chevron disables at today
    /// and `moveDay` refuses future days).

    /// Patch 485.1: the bottle + stats row, extracted from
    /// `body` — the compiler timed out type-checking the
    /// percent-of-goal chip inside the whole tab body
    /// (HydrationView.swift:718). Values are broken into
    /// named, explicitly typed sub-expressions here so this
    /// row type-checks on its own. Layout and values are
    /// exactly Patch 485's.
    private func hydrationBottleStats(_ snap: DaySnapshot) -> some View {
        let goalMet: Bool = snap.totalOz >= snap.goalOz
        // Patch 511: finite-guarded fraction + cappedInt
        // percent — a denormal-tiny stored goal (or a
        // non-finite total from corrupt entries) trapped
        // Int(...) / fed NaN to the bottle. In-range values
        // are identical to before.
        let rawFraction: Double = snap.goalOz > 0
            ? snap.totalOz / snap.goalOz
            : 0
        let fraction: Double = rawFraction.isFinite
            ? min(1, max(0, rawFraction))
            : (rawFraction > 0 ? 1 : 0)
        let percent: Int = snap.goalOz > 0
            ? cappedInt(snap.totalOz / snap.goalOz * 100)
            : 0
        let fillColor: Color = goalMet ? PlatonColor.volt : PlatonColor.aqua
        let chipColor: Color = goalMet ? PlatonColor.volt : PlatonColor.accent
        let captionColor: Color = snap.ozOverRounded > 0
            ? PlatonColor.amber
            : PlatonColor.muted
        let totalText: String = hydrationOzDisplayText(snap.totalOz)
        // Patch 489: the caption split for the right-hand
        // column — same words `goalCaption` carries
        // ("126 oz to go" / "Goal reached" / "6 oz over"),
        // value over unit. The accessibility label below
        // still reads the whole caption.
        let remainingText: String = hydrationOzDisplayText(
            max(0, snap.goalOz - snap.totalOz)
        )
        let captionValueText: String = snap.ozOverRounded > 0
            ? snap.ozOverRounded.cleanNumber
            : (goalMet ? "Goal" : remainingText)
        let captionUnitText: String = snap.ozOverRounded > 0
            ? "oz over"
            : (goalMet ? "reached" : "oz to go")
        // Patch 489: the bottle itself sits dead center in
        // the card (Patch 488 centered the bottle + stats
        // group, which still left the bottle left of
        // center). The bottle is centered in the full card
        // width by the ZStack, and the stats split either
        // side of it — total on the left, to-go and percent
        // on the right, in equal 104pt columns — so the
        // bottle stays at its Patch 485 size (96x180)
        // instead of shrinking to fit stats underneath.
        // Card height and the Drinks position below are
        // unchanged.
        return ZStack {
            HydrationBottleView(
                fraction: fraction,
                fillColor: fillColor
            )
            .frame(width: 96, height: 180)
            .animation(PlatonMotion.spring, value: snap.totalOz)
            // Patch 491: top-aligned columns — the right
            // column carries the percent chip and the left
            // does not, so centre alignment dropped the
            // total (56) below the to-go number (94).
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .center, spacing: 6) {
                    Text(totalText)
                        .font(.system(size: PlatonType.hero, weight: .bold).monospacedDigit())
                        .tracking(PlatonType.trackingHero)
                        .contentTransition(.numericText())
                        .animation(PlatonMotion.spring, value: snap.totalOz)
                        .foregroundStyle(PlatonColor.text)
                    Text("oz")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(PlatonColor.muted)
                }
                .frame(width: 104)
                Spacer()
                VStack(alignment: .center, spacing: 6) {
                    Text(captionValueText)
                        .font(.system(size: PlatonType.hero, weight: .bold).monospacedDigit())
                        .tracking(PlatonType.trackingHero)
                        .contentTransition(.numericText())
                        .animation(PlatonMotion.spring, value: snap.totalOz)
                        .foregroundStyle(PlatonColor.text)
                    // Patch 491 (font mockup A): the unit
                    // matches the left "oz" and Nutrition's
                    // "Cal" at sub size — it sat one step
                    // larger at body size.
                    Text(captionUnitText)
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(captionColor)
                    PlatonChip(
                        text: "\(percent)% of goal",
                        color: chipColor,
                        background: PlatonColor.linkSoft
                    )
                }
                .frame(width: 104)
            }
        }
        // Patch 485.2: fixed and range sizing are separate
        // `frame` overloads — one call cannot mix
        // `maxWidth` with `height` (Xcode: extra argument
        // 'height'). Chained, same 187.5pt area.
        .frame(maxWidth: .infinity)
        .frame(
            height: PlatonLayout.tabHeroCardHeight
                - PlatonLayout.cardPadV * 2
                - PlatonLayout.hitTarget
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(totalText) oz, \(snap.goalCaption)")
    }

    var body: some View {
        // Patch 261: one snapshot per body pass (see DaySnapshot).
        let snap = daySnapshot
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Tab header (Patch 91.12): the shared
                    // `PlatonTabHeader` — the `.large`
                    // navigation title + appearance proxy are
                    // gone; the title is in-content like every
                    // other tab, above (never inside) the
                    // day-swipe region below.
                    // Patch 300: the day pager rides the
                    // header's trailing slot (compact form)
                    // instead of its own row under the title,
                    // so the hero card starts on the same
                    // line as every other tab's first card.
                    // Day-swipe region (Patch 76, H-09): the
                    // swipe gesture covers header + hero, so
                    // a swipe starting on a logged-drink row
                    // still belongs to the row, as in the
                    // reference (touch handlers exempt
                    // `.food` rows).
                    PlatonTabHeader(title: "Hydration") {
                        dayPager
                    }
                    .simultaneousGesture(daySwipeGesture)

                    // Hero wrapper (Patch 76, H-09): the swipe
                    // gesture lives on this wrapper too — pager +
                    // hero only — so a swipe starting on a
                    // logged-drink row belongs to the row, as in
                    // the reference (touch handlers exempt
                    // `.food` rows). Split from the pager wrapper
                    // in Patch 93.4 so the pill can sit between
                    // them; the gesture covers both wrappers.
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        // Hero bar vs goal (reference layout): header row
                        // with the day label + goal pill, huge total,
                        // goal subline, bar, axis labels. Gaps are the
                        // code's
                    // (Patch 58): header→hero 12 (`.card-head`
                    // margin-bottom), hero→subline 6 (`.unit`
                    // margin-top), subline→bar 16 (`.hyd-bar`
                    // margin-top), bar→scale 8 (`.hyd-scale`
                    // margin-top) — hence spacing 0 plus explicit
                    // top paddings, not a uniform VStack spacing.
                    // Patch 484 (mockup A): same hero height as
                    // Nutrition (`tabHeroCardHeight`), so Drinks
                    // starts where Meals starts and flipping
                    // tabs does not jump. This card measured
                    // 261.3pt against Nutrition's 250.3pt on his
                    // phone; the ring below now fits the
                    // shorter card instead of stretching it.
                    PlatonCard(minHeight: PlatonLayout.tabHeroCardHeight) {
                        VStack(alignment: .leading, spacing: 0) {
                            // Patch 300: back-to-today lives
                            // inside the hero (trailing, above
                            // the day/goal row) — it used to
                            // be a row between pager and hero,
                            // which pushed the hero down on
                            // off-today days. The card's top
                            // edge now never moves.
                            if !isToday {
                                HStack {
                                    Spacer()
                                    PlatonBackToTodayButton { selectedDate = Date() }
                                }
                                .padding(.bottom, PlatonLayout.gapRow)
                            }
                            HStack {
                                Text(relativeDayLabel)
                                    .font(.system(size: PlatonType.body, weight: .bold))
                                    .tracking(PlatonType.trackingSection)
                                    .foregroundStyle(PlatonColor.text)
                                Spacer()
                                // Reference form (Patch 45): a LIGHT
                                // pill with blue text — not the solid
                                // blue pill this was. Opens the goal
                                // dialog (an overlay, not a push).
                                Button {
                                    // Patch 295: no profile used to
                                    // make this pill silently dead.
                                    // Create the singleton (as
                                    // MainTabView does at launch)
                                    // and open the editor.
                                    if profile == nil {
                                        _ = ensureProfile(in: modelContext, existing: profiles)
                                    }
                                    showingGoalDialog = true
                                } label: {
                                    // Patch 206 (F228, W3-11): the
                                    // shared chip (same caption-bold
                                    // 9/4 capsule, link-soft fill)
                                    // inside a 44pt hit target; the
                                    // visual chip is smaller than
                                    // the old 32pt pill — veto-flagged.
                                    PlatonChip(text: "Goal \(snap.goalOz.cleanNumber) oz/day · Edit", color: PlatonColor.accent, background: PlatonColor.linkSoft)
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(PlatonPressOpacityStyle())
                            }
                            // Patch 485 (mockup A, his pick):
                            // a water bottle that fills up
                            // replaces the Patch 481/484 ring.
                            // Patch 489: bottle dead center,
                            // stats either side (total left,
                            // oz to go + % of goal right). Same hero
                            // area height, so the card still
                            // matches Nutrition and Drinks
                            // still starts where Meals starts.
                            // Aqua under goal, volt at goal,
                            // same fill rule as the ring.
                            // Patch 485.1: extracted so the huge body
                            // type-checks (line 718 timeout).
                            hydrationBottleStats(snap)
                        }
                    }
                    }
                    .frame(maxWidth: .infinity)
                    .simultaneousGesture(daySwipeGesture)

                    // Drinks log, collapsed by default. Header row
                    // (reference form): "Drinks" + count + chevron
                    // toggles the list; the white circle "+" beside
                    // it is an OVERLAY button (not nested in the
                    // toggle label) opening the same Add Beverage
                    // page the old full-width button opened.
                    // Gaps are the code's (Patch 58):
                    // `.hyd-drinks-head` gap 8px, toggle gap 8px,
                    // header margin-bottom 0, rows gap 9px
                    // (`.swipe + .swipe`), footer margin-top 14px
                    // (inline style) — hence spacing 0 plus
                    // explicit gaps, not a uniform VStack spacing.
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 0) {
                            // Patch 110.1 (F48): the whole pill toggles. The toggle
                            // Button's label spans the full header row and the "+"
                            // lives in an overlay above it, so every tap on the pill
                            // toggles except taps on the "+" circle itself.
                            Button {
                                withAnimation(PlatonMotion.spring) { drinksExpanded.toggle() }
                            } label: {
                                // Patch 307: title/chevron nudged
                                // 2pt in from the card edge (the
                                // "+" moves 2pt in from its edge
                                // below), and the row is explicitly
                                // centre-aligned top-to-bottom.
                                HStack(alignment: .center, spacing: PlatonLayout.gapRow) {
                                    Text("Drinks")
                                        .font(.system(size: PlatonType.body, weight: .bold))
                                        .tracking(PlatonType.trackingSection)
                                        .foregroundStyle(PlatonColor.text)
                                    Image(systemName: "chevron.down")
                                        .rotationEffect(.degrees(drinksExpanded ? 180 : 0))
                                        .font(.system(size: PlatonLayout.glyphChevron, weight: .medium))
                                        .foregroundStyle(PlatonColor.faint)
                                    Spacer()
                                    // Patch 110.1: clear spacer reserving the "+" circle's
                                    // space, so the label layout is unchanged now the "+"
                                    // lives in the overlay below.
                                    Color.clear
                                        .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                                }
                                .padding(.leading, 2)
                                .frame(maxWidth: .infinity, minHeight: PlatonLayout.iconButtonSize, alignment: .leading)
                                // Patch 110.2 (F48): hit shape INSIDE the label — the
                                // Button-level contentShape did not make the Spacer gap
                                // tappable on the phone; the label itself must hit-test
                                // as one full rectangle.
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PlatonPressOpacityStyle())
                            // Patch 307: no extra top inset.
                            // The card's own vertical padding
                            // (cardPadV) is now the space above
                            // the header and, collapsed, below
                            // it too; expanded, the rows' top
                            // padding matches cardPadV — so the
                            // header sits centred top-to-bottom
                            // in both states instead of low.
                            .contentShape(Rectangle())
                            .overlay(alignment: .topTrailing) {
                                HStack(spacing: PlatonLayout.gapRow) {
                                    // Patch 540: Select/Done sits
                                    // left of the + (hidden on an
                                    // empty day). The + keeps its
                                    // exact spot via the offset
                                    // on the whole row below.
                                    if selectionMode || !snap.entries.isEmpty {
                                        Button(selectionMode ? "Done" : "Select") {
                                            if selectionMode {
                                                endSelection()
                                            } else {
                                                drinksExpanded = true
                                                selectedEntryIDs = []
                                                withAnimation(PlatonMotion.spring) {
                                                    selectionMode = true
                                                }
                                            }
                                        }
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                        .foregroundStyle(PlatonColor.accent)
                                        .frame(minHeight: PlatonLayout.hitTarget)
                                        .contentShape(Rectangle())
                                        .buttonStyle(PlatonPressOpacityStyle())
                                        .accessibilityLabel(selectionMode ? "Done selecting" : "Select drinks")
                                        .disabled(reorderDraft != nil)
                                    }
                                Button { path.append(.beverages(date: selectedDate)) } label: {
                                    ZStack {
                                        Circle()
                                            .fill(PlatonColor.surfaceSecondary)
                                            .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                                            .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                                        Image(systemName: "plus")
                                            // 19pt glyph (Patch 91.9): the reference
                                            // `.hyd-add-btn` SVG is 19×19 (L3433);
                                            // the old 16pt body glyph read smaller
                                            // than the meal `+` glyph in the same
                                            // 36pt circle.
                                            .font(.system(size: PlatonLayout.glyphIconButton, weight: .semibold))
                                            .foregroundStyle(PlatonColor.accent)
                                    }
                                    // Patch 206 (W3-11): 44pt hit
                                    // target around the smaller
                                    // circle. Patch 293.2: the hit
                                    // frame is offset by half the
                                    // size difference on both axes
                                    // (below) so the CIRCLE — not
                                    // the hit frame — sits exactly
                                    // over the spacer reserved in
                                    // the header label: flush with
                                    // the rows' trailing edge and
                                    // centred on the "Drinks" title.
                                    // The old fixed 4pt top inset
                                    // assumed a 36pt circle; after
                                    // the 293 scale-down (30pt) it
                                    // left the circle 7pt in from
                                    // the edge and 3pt low.
                                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PlatonPressOpacityStyle())
                                // Patch 540: adding mid-selection
                                // would change the list under
                                // the checks.
                                .disabled(selectionMode || reorderDraft != nil)
                                .opacity(selectionMode || reorderDraft != nil ? 0.35 : 1)
                                .accessibilityLabel("Add a drink")
                                }
                                // Patch 307: circle top aligns with the
                                // header row top, and the circle
                                // sits 2pt in from the trailing
                                // edge (was flush with the rows).
                                .offset(x: (PlatonLayout.hitTarget - PlatonLayout.iconButtonSize) / 2 - 2,
                                        y: -(PlatonLayout.hitTarget - PlatonLayout.iconButtonSize) / 2)
                            }

                            if drinksExpanded {
                                if snap.entries.isEmpty {
                                    // Reference empty state (Patch 45,
                                    // Patch 76 H-11): ONE paragraph
                                    // with a line break
                                    // (`.drink-empty-note`, v.126
                                    // L1156: 14px, line-height 1.5 →
                                    // 21pt line boxes). The 4pt line
                                    // spacing is the addition over
                                    // SwiftUI's default leading that
                                    // lands the 21pt inter-line
                                    // rhythm (see SH-09's deferred
                                    // convention note for the
                                    // ±estimation caveat).
                                    // Patch 100 Delta 3 (beauty #11):
                                    // avatar empty state; the title
                                    // carries the "no drinks" line and
                                    // the message keeps the + action
                                    // direction. The + button lives in
                                    // the log header above — no new
                                    // destination is invented. The
                                    // component's own padding replaces
                                    // the note's 20/8/10 padding.
                                    PlatonEmptyState(icon: "philosopher", title: "No drinks yet", message: "Tap + to add your first beverage.")
                                } else {
                                    // Header-to-first-row gap (Patch
                                    // 91.11, user-directed): the
                                    // reference sets
                                    // `.hyd-drinks-head` margin-bottom
                                    // 0 (v.126 L1520) and the native
                                    // code matched it, so the "+"
                                    // circle's lower quadrant crowded
                                    // the first pill's corner arc. 9pt
                                    // is the reference inter-row value
                                    // (`.swipe + .swipe`, L975) — the
                                    // first row now sits one row-gap
                                    // below the header, like every row
                                    // below its predecessor. The "+"
                                    // button, its 91.8 inset, and the
                                    // header are untouched; the empty
                                    // note keeps its own 20pt top
                                    // padding. Deliberate deviation
                                    // from the reference geometry.
                                    // Patch 364 (ghost sweep):
                                    // plain VStack — lazy recycling
                                    // overlapped rows while
                                    // scrolling (Patch 344/363).
                                    if reorderDraft != nil {
                                        // Patch 545: drag rows in
                                        // place, same shared list
                                        // as exercises (543).
                                        ExerciseReorderDragList(
                                            order: Binding(
                                                get: { reorderDraft ?? [] },
                                                set: { reorderDraft = $0 }),
                                            linked: .constant(
                                                [Bool](repeating: false, count: snap.entries.count)),
                                            rows: snap.entries.map { entry in
                                                ExerciseReorderDraftRow(
                                                    id: UUID(),
                                                    title: entry.drinkName,
                                                    subtitle: entry.date.formatted(date: .omitted, time: .shortened),
                                                    trailingText: "\(hydrationOzDisplayText(entry.amountOz)) oz")
                                            }
                                        )
                                        .padding(.top, PlatonLayout.cardPadV)
                                    } else {
                                    VStack(spacing: PlatonLayout.gapRow) {
                                        ForEach(snap.entries) { entry in
                                            HydrationRow(
                                                entry: entry,
                                                isSelecting: selectionMode,
                                                isSelected: selectedEntryIDs.contains(entry.persistentModelID),
                                                onToggleSelect: { toggleSelection(entry) },
                                                onTap: {
                                                    path.append(.editEntry(entry.persistentModelID))
                                                },
                                                onRequestDelete: {
                                                    deleteDrinkEntry(entry)
                                                }
                                            )
                                            // Patch 545: press and
                                            // hold only — no menu.
                                            // Simultaneous so tap
                                            // and swipe still work;
                                            // only a held press
                                            // enters reorder.
                                            .simultaneousGesture(
                                                LongPressGesture(minimumDuration: 0.45)
                                                    .onEnded { _ in beginReorder() }
                                            )
                                            .platonTipAnchor(
                                                entryReorderTip,
                                                isActive: !selectionMode
                                                    && snap.entries.count > 1
                                                    && entry.persistentModelID == snap.entries.first?.persistentModelID,
                                                arrowEdge: .top
                                            ) {
                                                entryReorderTip.invalidate(reason: .actionPerformed)
                                            }
                                        }
                                    }
                                    }
                                    // Patch 307: matches cardPadV
                                    // above the header, centring it.
                                    .padding(.top, PlatonLayout.cardPadV)
                                }
                                // Reference count line (Patch 45): at
                                // the BOTTOM of the expanded card, not
                                // in the header.
                                Text(snap.entries.count == 1 ? "1 drink logged" : "\(snap.entries.count) drinks logged")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.top, 11)
                            }
                        }
                    }

                    // The Drinks log is the single log for the day:
                    // tap-to-edit, swipe delete. (A second "Log"
                    // section listing the same entries was removed:
                    // the prototype has one log, collapsible here.)
                    // Custom drinks are managed inside beverage search
                    // (create + swipe-to-reveal two-tap delete in the
                    // single list there), not as a section on this tab.
                }
                .padding(PlatonLayout.margin)
                // Patch 211 (user video, Dec 13, 2026): full
                // bottom clearance, like Workout (Patch 209).
                // Patch 206 (F170) cut every tab root to the
                // page margin on the theory that the tab bar's
                // safe-area inset reserves its height; on
                // device it does not reach the scroll content,
                // so the last card on every tab was trapped
                // behind the floating tab bar.
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            // Patch 450: NO reset on foreground return —
            // leaving the app is not closing it, so the
            // viewed day survives the trip (Dec 22 video,
            // Nutrition). Only a cold launch starts on
            // today. Supersedes Patch 206 (F186)'s reset,
            // keeping its stale-stamp protection through
            // `followingToday`: a pager left ON today
            // follows the calendar across midnight, a
            // browsed past day stays put. Pushed pages
            // capture their day in the destination, so this
            // cannot mis-stamp an in-flight log or create.
            .onChange(of: selectedDate) {
                followingToday = selectedDate.isSameDay(as: Date())
                // Patch 540: selection belongs to one day.
                endSelection()
                // Patch 545: reorder draft belongs to one
                // day too — leaving discards it.
                reorderDraft = nil
                reorderBaseIDs = []
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                if followingToday, !selectedDate.isSameDay(as: Date()) {
                    selectedDate = Date()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                if followingToday, !selectedDate.isSameDay(as: Date()) {
                    selectedDate = Date()
                }
            }
            // Patch 323: no onAppear reset. It fired on every
            // reappear — including popping back from Add
            // Beverage — re-collapsing the Drinks log the user
            // had just added to. Collapsed-on-launch comes from
            // the false initial state; the toggle then sticks
            // for the session (mirrors Nutrition Patch 256).
            // Patch 238: load the drink catalogue off-main the
            // first time a pushed page needs it. Until it lands,
            // the picker shows its spinner and the entry editor
            // shows no category/brand subtitle; both fill in
            // when the snapshot publishes. Cached afterwards.
            .task(id: needsDrinkCatalogue) {
                guard needsDrinkCatalogue, drinkCatalogue == nil else { return }
                let snapshot = await DrinkCatalogueCache.shared.snapshot()
                guard !Task.isCancelled else { return }
                drinkCatalogue = snapshot
            }
            .navigationDestination(for: HydrationPage.self) { page in
                switch page {
                case .beverages(let date):
                    // Titles live in each page's `.sheet-top` row
                    // (Patch 67, D-39) — no `.platonPageTitle` here:
                    // the system navigation bar is hidden on these
                    // pushed pages.
                    BeverageSearchView(
                        date: date,
                        onCreateCustomDrink: { path.append(.newDrink(date: date)) },
                        onOpenDrink: { name, oz, isCustom, category, brand in
                            path.append(.logDrink(name: name, defaultOz: oz, isCustom: isCustom, date: date, category: category, brand: brand))
                        }
                    )
                case .logDrink(let name, let oz, let isCustom, let date, let category, let brand):
                    BeverageDetailPage(
                        drinkName: name,
                        defaultOz: oz,
                        isCustom: isCustom,
                        date: date,
                        goalOz: snap.goalOz,
                        category: category,
                        brand: brand,
                        // Patch 323: expand Drinks on return so
                        // the drink just logged is visible.
                        onLogged: {
                            drinksExpanded = true
                            path.removeAll()
                        },
                        onEditDrink: { id in path.append(.editDrink(id)) }
                    )
                case .editEntry(let id):
                    if let entry = allEntries.first(where: { $0.persistentModelID == id }) {
                        // Patch 93.4: pass the catalogue category
                        // ONLY when every bundled row sharing the
                        // name agrees on it — 59 names span
                        // several categories, and the first
                        // name-match could label the entry with a
                        // category it never came from. No
                        // agreement (or no match) means no
                        // subtitle, never a possibly-wrong one.
                        // Patch 238: from the off-main snapshot;
                        // empty until it lands (no subtitle,
                        // never a guessed one), then the same
                        // agreement rule as before.
                        let entryRows = drinkCatalogue?.rows.filter { $0.name == entry.drinkName } ?? []
                        let entryCategories = entryRows.map(\.category)
                        let entryCategory = Set(entryCategories).count == 1 ? entryCategories.first ?? nil : nil
                        // Patch 206 (W3-8): same agreement rule
                        // for the brand, so the edit page can
                        // show "Brand · Category" like the
                        // picker row did — never a guessed one.
                        let entryBrands = entryRows.map(\.brand)
                        let entryBrand = Set(entryBrands).count == 1 ? entryBrands.first ?? nil : nil
                        BeverageDetailPage(
                            drinkName: entry.drinkName,
                            defaultOz: entry.amountOz,
                            isCustom: entry.isCustomDrink,
                            date: entry.date,
                            goalOz: snap.goalOz,
                            category: entryCategory,
                            brand: entryBrand,
                            entry: entry,
                            onEditDrink: { id in path.append(.editDrink(id)) },
                            onRenameEntry: { id in path.append(.renameEntry(id)) }
                        )
                    } else {
                        // The entry was deleted while this page was
                        // in the stack: say so instead of showing a
                        // stale editor for a missing entry.
                        PlatonEmptyState(message: "This drink entry no longer exists.", systemImage: "drop")
                            .platonSheetTopChrome(title: "Edit drink")
                    }
                case .newDrink(let date):
                    // Post-create navigation (Patch 76, H-32):
                    // creating a drink opens its detail page —
                    // the reference `createDrink` closes create
                    // and calls `openDrinkDetail(bev)`. The top
                    // of the path is replaced (the create page
                    // itself), so Back returns to the picker.
                    NewDrinkPage(onCreated: { name, amountOz in
                        guard !path.isEmpty else { return }
                        path[path.count - 1] = .logDrink(name: name, defaultOz: amountOz, isCustom: true, date: date, category: nil, brand: nil)
                    })
                case .editDrink(let id):
                    // Edit a custom-drink definition (Patch 91.2):
                    // the form reuses NewDrinkPage in edit mode.
                    // Resolved here, like `.editEntry` above.
                    if let drink = customDrinks.first(where: { $0.persistentModelID == id }) {
                        NewDrinkPage(editingDrink: drink, onSaved: { oldName, name, amountOz in
                            guard !path.isEmpty else { return }
                            // Patch 295 (save-failure class):
                            // the logged-entry rename below
                            // runs BEFORE the pop/migration,
                            // and a failed save keeps this
                            // edit page open (draft intact,
                            // alert visible) instead of
                            // popping and leaving the entry
                            // under its old name with only a
                            // behind-the-stack alert. A retry
                            // re-runs the whole handler.
                            if path.count >= 2, case .editEntry(let entryID) = path[path.count - 2],
                               let entry = allEntries.first(where: { $0.persistentModelID == entryID }),
                               entry.drinkName != name {
                                entry.drinkName = name
                                guard modelContext.platonSaveChecked() else { return }
                            }
                            // Favorite migration, AUTHORITATIVE
                            // site (Patch 91.17): the edit form
                            // reports the pre-mutation old name
                            // alongside the new one, and the
                            // migration runs HERE, in this
                            // surviving root view, BEFORE the pop
                            // — in both modes identically. The
                            // 91.16 claim that the in-form write
                            // "covers renames launched from BOTH
                            // modes" was DISPROVED by the phone
                            // (Dec 2, 2026): renaming via the
                            // logged-entry flow lost the star
                            // while the add-drink flow kept it,
                            // although both run the same edit
                            // branch. The only code-level
                            // difference between the modes is the
                            // post-save refresh: log mode REBUILDS
                            // the detail page (fresh store read),
                            // edit-entry mode keeps the covered
                            // page alive and relies on it
                            // observing the store change made from
                            // the about-to-be-popped edit page.
                            // The exact framework-level propagation
                            // failure cannot be proven from static
                            // code; what CAN be proven is that a
                            // write issued here, by the view that
                            // owns the stack and survives the pop,
                            // reaches every observer in both modes.
                            // The form's own write stays as the
                            // fallback (and for non-stack callers);
                            // a second run is a no-op.
                            favoriteNamesJSON = encodeFavoriteDrinkNames(migrateFavoriteDrinkName(decodeFavoriteDrinkNames(favoriteNamesJSON), from: oldName, to: name))
                            path.removeLast()
                            // Refresh the detail page beneath (log
                            // mode only): the detail holds the name
                            // and amount as primitives, so a rename
                            // would otherwise leave it stale. The
                            // replacement rebuilds it with fresh
                            // values (fresh @State, amount
                            // prefilled from the new default).
                            if let top = path.last, case .logDrink(_, _, let isCustom, let date, let category, let brand) = top, isCustom {
                                path[path.count - 1] = .logDrink(name: name, defaultOz: amountOz, isCustom: true, date: date, category: category, brand: brand)
                            }
                            // Patch 91.16 entry rename: moved above the pop (Patch 295), now guarded.
                        })
                    } else {
                        // The drink was deleted while this page was
                        // in the stack: say so instead of showing a
                        // stale editor for a missing definition.
                        PlatonEmptyState(message: "This drink no longer exists.", systemImage: "drop")
                            .platonSheetTopChrome(title: "Edit drink")
                    }
                case .renameEntry(let id):
                    // Rename ONE logged entry (Patch 99): the
                    // entry-only rename for catalog drinks. The
                    // write runs HERE, in the surviving root
                    // view (Patch 91.17) — the form only
                    // collects the name. Patch 206 (W3-6): NO
                    // favorite migration here — the definition
                    // is untouched, so the star stays on the
                    // original drink; only a definition rename
                    // (`.editDrink` above) migrates it. The
                    // covered detail page reads the entry's live
                    // name, so it refreshes without rebuilding
                    // and the typed amount/unit draft survives.
                    if let entry = allEntries.first(where: { $0.persistentModelID == id }) {
                        RenameDrinkEntryPage(currentName: entry.drinkName) { newName in
                            guard !path.isEmpty else { return }
                            let oldName = entry.drinkName
                            if newName != oldName {
                                entry.drinkName = newName
                                // Patch 295: stay on the rename
                                // page when the save fails —
                                // popping anyway lost the typed
                                // name behind the alert.
                                guard modelContext.platonSaveChecked() else { return }
                            }
                            path.removeLast()
                        }
                    } else {
                        PlatonEmptyState(message: "This drink entry no longer exists.", systemImage: "drop")
                            .platonSheetTopChrome(title: "Rename drink")
                    }
                }
            }
            // Patch 93.3: hide the floating tab bar on any
            // pushed page — the path signal, reported to
            // MainTabView. Also onAppear, so returning to this
            // tab with a pushed page (or at root) reports the
            // current depth, not a stale one.
            .onChange(of: path) { _, _ in tabBarHidden.wrappedValue = !path.isEmpty }
            .onAppear { tabBarHidden.wrappedValue = !path.isEmpty }
        }
        .platonInstantTransition(value: path) // Patch 332: full path, same-count swaps cut too
        // Goal dialog (Patch 45): an overlay over the tab, not a
        // pushed destination — the reference shows it as a
        // centered dialog. Leaving the tab dismisses it.
        .overlay {
            if showingGoalDialog, let profile {
                HydrationGoalDialog(profile: profile) { showingGoalDialog = false }
            }
        }
        // Patch 540: bulk-action bar above the tab bar while
        // selecting; bulk delete ends selection first so it
        // never stacks with the Patch 533 undo pill.
        .overlay(alignment: .bottom) {
            if selectionMode {
                PlatonSelectionActionBar(selectedCount: selectedEntryIDs.count) {
                    PlatonSelectionBarButton(
                        title: "Copy", systemImage: "plus.square.on.square",
                        isEnabled: !selectedEntryIDs.isEmpty
                    ) { copySelectedEntries() }
                    PlatonSelectionBarButton(
                        title: "Delete", systemImage: "trash",
                        isDestructive: true,
                        isEnabled: !selectedEntryIDs.isEmpty
                    ) { deleteSelectedEntries() }
                }
                .padding(.bottom, PlatonLayout.bottomClearance + PlatonLayout.gap)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(PlatonMotion.spring, value: selectionMode)
        // Patch 545: floating Done while reordering, same
        // pill as exercise in-place mode (543).
        .overlay(alignment: .bottom) {
            if reorderDraft != nil {
                ExerciseReorderDonePill(minWidth: 120, minHeight: 44) {
                    commitReorder()
                }
                .padding(.bottom, PlatonLayout.bottomClearance + PlatonLayout.gap)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(PlatonMotion.spring, value: reorderDraft == nil)
        .overlay {
            if showSaveFailedAlert {
                PlatonPopDialog(title: "Couldn't save", onClose: { showSaveFailedAlert = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("That didn't save, so nothing changed. Tap again to retry.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("OK") { showSaveFailedAlert = false }
                            .platonPopStart()
                            .padding(.top, 11)
                    }
                }
            }
        }
        .onDisappear {
            showingGoalDialog = false
        }
    }

    /// Patch 545 ordering rule, stated once (mirrors
    /// Nutrition's Patch 267 rule): sortOrder > 0 first
    /// ascending, then never-ordered by log date.
    private static func ordered(_ entries: [HydrationEntry]) -> [HydrationEntry] {
        entries.sorted { a, b in
            let aOrdered = a.sortOrder > 0
            let bOrdered = b.sortOrder > 0
            if aOrdered != bOrdered { return aOrdered }
            if aOrdered, a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
            return a.date < b.date
        }
    }

    /// Patch 545: enter reorder mode from a long-press.
    /// Captures the day's current order as the draft base;
    /// swipe/select step aside while it is up.
    private func beginReorder() {
        let entries = daySnapshot.entries
        guard entries.count > 1, reorderDraft == nil, !selectionMode else { return }
        entryReorderTip.invalidate(reason: .actionPerformed)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        reorderBaseIDs = entries.map(\.persistentModelID)
        withAnimation(PlatonMotion.spring) {
            reorderDraft = Array(entries.indices)
        }
    }

    /// Patch 545: Done commits the draft — renumber the
    /// day 1...n in draft order. Dates never change, so
    /// each drink keeps its logged time wherever it sits.
    /// Unchanged draft writes nothing. Checked save;
    /// failure keeps the mode up and says so plainly.
    private func commitReorder() {
        guard let draft = reorderDraft else { return }
        let byID = Dictionary(
            allEntries.map { ($0.persistentModelID, $0) },
            uniquingKeysWith: { first, _ in first })
        let orderedEntries = draft.compactMap { index -> HydrationEntry? in
            guard reorderBaseIDs.indices.contains(index) else { return nil }
            return byID[reorderBaseIDs[index]]
        }
        guard orderedEntries.count == reorderBaseIDs.count else {
            reorderDraft = nil
            reorderBaseIDs = []
            return
        }
        let unchanged = orderedEntries.enumerated().allSatisfy {
            $0.element.sortOrder == Double($0.offset + 1)
        }
        if !unchanged {
            for (offset, entry) in orderedEntries.enumerated() {
                entry.sortOrder = Double(offset + 1)
            }
            guard modelContext.platonSaveChecked() else {
                showSaveFailedAlert = true
                return
            }
        }
        withAnimation(PlatonMotion.spring) {
            reorderDraft = nil
            reorderBaseIDs = []
        }
    }

    /// Relative day label for the pager centre and the hero
    /// header: "Today" / "Yesterday" for the two nearest pager
    /// days, otherwise the weekday name. Pure formatting of the
    /// existing selected date; no state change. (Patch 76, H-08;
    /// range extended Patch 93.3: the reference `relLabel` keeps
    /// "2 days ago"/weekday fallbacks for other surfaces, and
    /// the weekday name is the fallback here for older days.)
    private var relativeDayLabel: String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: selectedDate)).day ?? 0
        switch days {
        case 0: return "Today"
        case -1: return "Yesterday"
        default: return selectedDate.formatted(.dateTime.weekday(.wide))
        }
    }

    /// Short date under the pager label, e.g. "Sun, Nov 29".
    private var shortDayDate: String {
        selectedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// Patch 206 (F225): the shared `PlatonDayPager` — the
    /// local clone (13pt chevrons, spacing 1) is gone. Centre
    /// tap still opens the day-jump calendar (Patch 106, F26);
    /// the popover attaches to the pager. Patch 300: compact
    /// header-slot form; back-to-today renders inside the
    /// hero card (see body), not as a pager row.
    private var dayPager: some View {
        PlatonDayPager(
            title: relativeDayLabel,
            dateText: shortDayDate,
            canGoNext: !isToday,
            compact: true,
            onPrev: { moveDay(by: -1) },
            onNext: { moveDay(by: 1) },
            onTitleTap: { showDayJumpCalendar = true }
        )
        .popover(isPresented: $showDayJumpCalendar, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
            DayJumpCalendarPopover(selectedDate: selectedDate) { day in
                showDayJumpCalendar = false
                jumpToDay(day)
            }
            .presentationCompactAdaptation(.popover)
            .presentationBackground(PlatonColor.sheetBg) // Patch 364: opaque, no ghost-through
        }
    }

    /// Day pager (Patch 76, H-08; back floor removed Patch
    /// 93.3.1): back as far as the Nutrition pager goes —
    /// unbounded. `moveDay` refuses only future days; there
    /// is no "Tomorrow" state.
    /// Patch 533: deletes one logged drink immediately
    /// (Patch 76, H-24, no confirmation) and offers Undo on
    /// the shared pill for five seconds. The snapshot is
    /// every stored field, captured BEFORE the delete; Undo
    /// re-inserts those exact values — same date (so the log
    /// order and the day total recompute identically on
    /// delete and undo; both are @Query-derived), name,
    /// amount and custom flag. The restored row is a new
    /// SwiftData record (new persistent id; the model has no
    /// app-level UUID to preserve) — nothing references a
    /// drink entry by id across a delete. Patch 520: rows
    /// glide on the shared spring both ways. A failed delete
    /// save rolls back (Patch 206, F153) with the shared
    /// save-failure alert, the row glides back, and NO pill
    /// is offered — there is nothing to undo.
    // MARK: - Patch 540 multi-select

    private func endSelection() {
        selectedEntryIDs = []
        if selectionMode {
            withAnimation(PlatonMotion.spring) { selectionMode = false }
        }
    }

    private func toggleSelection(_ entry: HydrationEntry) {
        selectedEntryIDs = platonToggledSelection(
            selectedEntryIDs, toggling: entry.persistentModelID)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Picked drinks in log order on the viewed day.
    private var pickedEntries: [HydrationEntry] {
        daySnapshot.entries.filter {
            selectedEntryIDs.contains($0.persistentModelID)
        }
    }

    /// Bulk Copy: exact duplicates (same day, time, amount) —
    /// drinks have no meal to copy to, so Copy means "log
    /// these again". One checked save for the batch.
    private func copySelectedEntries() {
        let picked = pickedEntries
        guard !picked.isEmpty else { return }
        // Patch 545: copies append after the day's last
        // ordered drink, in pick order.
        var nextOrder = (daySnapshot.entries.map(\.sortOrder).max() ?? 0)
        withAnimation(PlatonMotion.spring) {
            for entry in picked {
                nextOrder += 1
                let copy = HydrationEntry(
                    date: entry.date, drinkName: entry.drinkName,
                    amountOz: entry.amountOz,
                    isCustomDrink: entry.isCustomDrink
                )
                copy.sortOrder = nextOrder
                modelContext.insert(copy)
            }
        }
        guard modelContext.platonSaveChecked() else {
            showSaveFailedAlert = true
            return
        }
        endSelection()
    }

    /// Bulk Delete: immediate, one checked save, Patch 533
    /// undo pill restores the whole batch exactly.
    private func deleteSelectedEntries() {
        let picked = pickedEntries
        guard !picked.isEmpty else { return }
        let context = modelContext
        let snapshots = picked.map {
            (date: $0.date, name: $0.drinkName,
             amountOz: $0.amountOz, isCustomDrink: $0.isCustomDrink,
             sortOrder: $0.sortOrder)
        }
        var saved = false
        withAnimation(PlatonMotion.spring) {
            for entry in picked { modelContext.delete(entry) }
            saved = modelContext.platonSaveChecked()
        }
        guard saved else {
            showSaveFailedAlert = true
            return
        }
        let count = picked.count
        endSelection()
        PlatonUndoCenter.shared.show(
            message: count == 1 ? "Deleted 1 drink" : "Deleted \(count) drinks"
        ) {
            for snapshot in snapshots {
                let restored = HydrationEntry(
                    date: snapshot.date, drinkName: snapshot.name,
                    amountOz: snapshot.amountOz,
                    isCustomDrink: snapshot.isCustomDrink
                )
                restored.sortOrder = snapshot.sortOrder
                context.insert(restored)
            }
            return context.platonSaveChecked()
        }
    }

    private func deleteDrinkEntry(_ entry: HydrationEntry) {
        let context = modelContext
        let name = entry.drinkName
        let date = entry.date
        let amountOz = entry.amountOz
        let isCustomDrink = entry.isCustomDrink
        let sortOrder = entry.sortOrder
        var saved = false
        withAnimation(PlatonMotion.spring) {
            modelContext.delete(entry)
            saved = modelContext.platonSaveChecked()
        }
        guard saved else { return }
        PlatonUndoCenter.shared.show(message: "Deleted \(name)") {
            let restored = HydrationEntry(
                date: date, drinkName: name,
                amountOz: amountOz, isCustomDrink: isCustomDrink
            )
            restored.sortOrder = sortOrder
            context.insert(restored)
            return context.platonSaveChecked()
        }
    }

    private func moveDay(by offset: Int) {
        guard let moved = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) else { return }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: moved)).day ?? 0
        guard days <= 0 else { return }
        selectedDate = moved
    }

    /// Patch 106 (F26): jump straight to a day picked in the
    /// day-jump calendar popover. Same landing as a chevron tap:
    /// normalized to start of day, never past today. The day's
    /// entries follow automatically — `dayEntries` filters by
    /// `selectedDate`, exactly as chevron taps do — and there is
    /// no scroll proxy on this tab to reset.
    private func jumpToDay(_ day: Date) {
        let target = Calendar.current.startOfDay(for: day)
        guard target <= Calendar.current.startOfDay(for: Date()) else { return }
        selectedDate = target
    }

    /// Horizontal day-swipe (Patch 76, H-09): the reference
    /// `hydView` touch handlers (v.126 L6736+) step the day when
    /// a swipe exceeds 56pt horizontally and 1.4x the vertical
    /// movement; left steps toward today, right toward
    /// yesterday. Attached (as a simultaneous gesture, so
    /// vertical scrolling still works) to the pager + hero
    /// wrapper only — swipes starting on a logged-drink row
    /// belong to the row, as in the reference.
    private var daySwipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > 56, abs(dx) > abs(dy) * 1.4 {
                    moveDay(by: dx < 0 ? 1 : -1)
                }
            }
    }
}

/// One logged-drink row: drink name + logged time on the left,
/// amount on the right, swipe left to reveal Delete.
///
/// This row deliberately does NOT use the shared `SwipeableRow`
/// (Design.swift): that component offsets its content left by the
/// actions width inside a clipped stack, so when the row is swiped
/// open the leading name/time block is pushed outside the visible
/// bounds and only the amount remains — the blank-gradient row in
/// the Nov 29 screenshot (the gradient is `PlatonField`, painted
/// as the row background). Design.swift is outside this patch's
/// scope, so the row is implemented here.
///
/// Geometry (Patch 76, H-06): the Delete slot COLLAPSES at rest
/// — the row is full-width (name at the left 14pt padding,
/// amount at the right 14pt padding) and only grows the 76pt
/// slot while dragging or open, tracking the finger via
/// the shared `SwipeRowHost` (Patch 110 — the grow-slot form,
/// so the name/time block is never pushed out of bounds).
/// The old UM-12 reserved-slot design kept
/// a permanent 76pt dead band; it is gone. The name is
/// single-line (truncating tail) so a long custom name can never
/// wrap and jump the row height mid-gesture. The row sits on the
/// reference's opaque `--surface-solid` card (Patch 57).
///
/// Delete is immediate (Patch 76, H-24): tapping Delete deletes
/// the entry at once, with no confirmation — the reference
/// deletes immediately. Tap-when-open closes: tapping the row
/// while Delete is open closes Delete instead of opening the
/// editor — the only way to reach the editor is tapping a
/// closed row. The whole pill is tappable (Patch 91): the tap
/// lives on the hosted content, not just the name/amount.
private struct HydrationRow: View {
    var entry: HydrationEntry
    /// Patch 540: multi-select rendering — check circle,
    /// tap toggles, no swipe host.
    var isSelecting: Bool = false
    var isSelected: Bool = false
    var onToggleSelect: () -> Void = {}
    var onTap: () -> Void
    /// Delete action (Patch 76, H-24): the row owns no dialog —
    /// tapping Delete deletes immediately (see the call site).
    var onRequestDelete: () -> Void

    @State private var isDeleteOpen = false
    @State private var isLeadingOpen = false

    /// Swipe width (Patch 91.4): the shared
    /// `PlatonLayout.swipeActionWidth` — the one app-wide
    /// swipe-action button width. The log-row slot, the
    /// picker-row slot, and the Nutrition buttons all use it.
    private let deleteWidth: CGFloat = PlatonLayout.swipeActionWidth

    var body: some View {
        if isSelecting {
            // Patch 540: selection row — same card content,
            // tap toggles, no swipe host.
            HStack {
                PlatonSelectionCircle(isSelected: isSelected)
                    .frame(minHeight: PlatonLayout.hitTarget)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.drinkName)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(entry.date, style: .time)
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                Text("\(hydrationOzDisplayText(entry.amountOz)) oz")
                    .font(.system(size: PlatonType.sub, weight: .semibold).monospacedDigit())
                    .foregroundStyle(PlatonColor.text)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.vertical, 11)
            .padding(.horizontal, PlatonLayout.pillPadH)
            .frame(maxWidth: .infinity)
            .background(PlatonColor.surfaceSolid)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { onToggleSelect() }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(entry.drinkName), \(isSelected ? "selected" : "not selected")")
            .accessibilityAddTraits(.isButton)
        } else {
            swipeBody
        }
    }

    private var swipeBody: some View {
        // Patch 110 (F21): the swipe engine is the shared
        // hand-built UIKit `SwipeRowHost` (Design.swift) — the
        // row's SwiftUI `DragGesture` is gone (its recogniser
        // arbitrated against the ScrollView below the SwiftUI
        // layer and stuck vertical flicks through five gating
        // rounds). The look is unchanged: `growSlot` layout —
        // the Delete slot grows from zero width beside the
        // content, the button keeps its full slot width and
        // slides in from the trailing edge, clipped to the live
        // slot width. Tap-when-open closes, tap-when-closed
        // opens the editor, exactly as before; both tap
        // handlers below read the settled `isDeleteOpen` state
        // the host reports. No SwiftUI state is written during
        // a drag. The 0.2s settle keeps its 0.05s delay; the
        // tap-close keeps no delay.
        // Patch 534: the shared swipe language — swipe
        // RIGHT reveals Edit (the row's existing tap action,
        // opening the editor), swipe LEFT reveals Delete; a
        // full swipe either way fires that action. Delete
        // keeps the Patch 533 Undo pill from the caller's
        // `deleteDrinkEntry`.
        SwipeRowHost(
            actionsWidth: deleteWidth,
            layout: .growSlot,
            settleRule: .hydration,
            settleDuration: 0.2,
            settleDelay: 0.05,
            cornerRadius: PlatonLayout.radiusS,
            isOpen: $isDeleteOpen,
            leadingActionsWidth: deleteWidth,
            isLeadingOpen: $isLeadingOpen,
            leadingActions: AnyView(
                Color.clear
                    .overlay(alignment: .leading) {
                        PlatonSwipeActionButton(
                            title: "Edit",
                            systemImage: "pencil",
                            width: deleteWidth
                        ) {
                            isLeadingOpen = false
                            onTap()
                        }
                        .disabled(!isLeadingOpen)
                        .accessibilityLabel("Edit \(entry.drinkName)")
                    }
                    .clipped()
                    .onTapGesture {
                        if isLeadingOpen {
                            withAnimation(PlatonMotion.spring) { isLeadingOpen = false }
                        }
                    }
            ),
            onFullSwipeLeading: onTap,
            onFullSwipeTrailing: onRequestDelete
        ) {
            // `.fs` / `.fp` margin-top 1px (v.126 L946/L949 — Patch
            // 67, V-92): both stacks below space their two lines by
            // 1pt, not 2pt. Nothing else on this row changes.
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.drinkName)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    // Log time (user preference, Nov 30, 2026 — keep):
                    // the reference shows the drink kind here, but
                    // the user wants the time. Kept everywhere,
                    // including pushed pages.
                    Text(entry.date, style: .time)
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                // Single amount (Patch 91.4, user-directed): the
                // reference shows the amount twice (bold over
                // grey), but both lines read the same ounces-only
                // value — redundant. Top line only. FLAGGED
                // EXTENSION: applied to log rows too, matching the
                // picker fix; revert here if picker-only was meant.
                // Trailing clearance stays the existing 14pt
                // horizontal padding — already clear of the edge.
                Text("\(hydrationOzDisplayText(entry.amountOz)) oz")
                    .font(.system(size: PlatonType.sub, weight: .semibold).monospacedDigit())
                    .foregroundStyle(PlatonColor.text)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.vertical, 11)
            .padding(.horizontal, PlatonLayout.pillPadH)
            .frame(maxWidth: .infinity)
            // Surface fill (was the outer row's background): the
            // host clips to the row shape, so the fill must live
            // on the content — otherwise the slot area would show
            // the card behind the row.
            .background(PlatonColor.surfaceSolid)
            // Whole-pill tap (Patch 91): the tap lives on the
            // hosted content (with a matching content shape) so
            // every part of the pill opens the editor — not just
            // the name/amount. Tap-when-open still closes Delete
            // instead. The delete slot's own tap below keeps its
            // close behavior; both read the same state, so a tap
            // on the slot while open only ever closes.
            // Single animation path (Patch 91): the old
            // `.animation(value: isDeleteOpen)` modifier animated
            // every change a SECOND time on top of the explicit
            // `withAnimation` blocks — the "double take" stutter.
            // It is gone; all `isDeleteOpen` changes already run
            // inside `withAnimation`, which is now the only path.
            .contentShape(Rectangle())
            .onTapGesture {
                if isDeleteOpen || isLeadingOpen {
                    withAnimation(PlatonMotion.spring) {
                        isDeleteOpen = false
                        isLeadingOpen = false
                    }
                } else {
                    onTap()
                }
            }
            .accessibilityHint("Swipe right to edit, swipe left to delete")
        } actions: {
            // Delete slot (Patch 76, H-06): zero width at rest,
            // so the content beside it is full-width; it grows to
            // the 76pt slot only while dragging or open, tracking
            // the host's revealed width. The host sets this
            // view's frame; no width modifier here.
            Color.clear
                .overlay(alignment: .trailing) {
                    // The one Delete block (Patch 91.7): the
                    // shared `PlatonSwipeDeleteButton` — trash
                    // icon over the label, white ink, `deleteFill`
                    // fill (reference `.swipe-act`, v.126
                    // L983–989). Fixed-width slide-in (Patch 91.4):
                    // the button keeps its full slot width and slides in from
                    // the trailing edge as the slot grows — the old
                    // frame-width-equals-slot-width form squeezed
                    // and clipped the icon and label mid-drag (the
                    // reported "weird animation"). The composite
                    // `.clipped()` below trims the button to the
                    // live slot width.
                    PlatonSwipeDeleteButton(width: deleteWidth, action: onRequestDelete)
                        .disabled(!isDeleteOpen)
                }
                .clipped()
                .onTapGesture {
                    // Tap-when-open closes (see header comment).
                    if isDeleteOpen {
                        withAnimation(PlatonMotion.spring) { isDeleteOpen = false }
                    }
                }
        }
    }
}

/// Amount + unit row for the custom-drink form (UM-16, Patch 59
/// D-19, Patch 67 V-99): the reference `.prow` + `.pinput` +
/// `.punit` pattern — a surface row (radius 18, padding 14/16)
/// with an "Amount" label, an 84pt surface-2 amount field
/// (`PlatonPInput`), and a surface-2 unit pill (`Menu`
/// presentation, `.punit` values). There is NO separate "Unit"
/// label and no segmented picker. The `.prow` container matches
/// the detail page's D-14 row. At accessibility text sizes the
/// pill drops to its own row instead of squeezing the amount
/// field (assistant-chosen threshold: `isAccessibilitySize`,
/// kept from the old row).
private struct HydrationAmountUnitRow: View {
    @Binding var amountText: String
    @Binding var unit: String
    var amountPlaceholder: String
    var units: [String]
    /// Focus passthrough for the amount field (Patch 76, H-34):
    /// the create page focuses the field when its quantity is
    /// invalid. Applied to the amount field below. Typed as a
    /// FocusState binding (Patch 77): `.focused()` requires
    /// `FocusState<Bool>.Binding`, and the single call site passes
    /// `$amountFocused` from a `@FocusState` — a plain
    /// `Binding<Bool>` compiles at neither end.
    var amountFocused: FocusState<Bool>.Binding

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // `.prow` chrome (Patch 67, V-99): surface fill, radius
        // 18, padding 14/16 — the same container as the detail
        // page's Amount row (D-14). The label and field/pill
        // layout below is the `.prow` space-between form.
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    amountLabel
                    PlatonPInput(placeholder: amountPlaceholder, text: $amountText)
                        .focused(amountFocused)
                    unitMenu
                }
            } else {
                HStack(spacing: PlatonLayout.gap) {
                    amountLabel
                    Spacer()
                    PlatonPInput(placeholder: amountPlaceholder, text: $amountText)
                        .focused(amountFocused)
                    unitMenu
                }
            }
        }
        .padding(.vertical, PlatonLayout.cardPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    /// `.prow` label, matching the detail page's Amount label
    /// (D-14): 16/600 in the text color.
    private var amountLabel: some View {
        Text("Amount")
            .font(.system(size: PlatonType.body, weight: .semibold))
            .foregroundStyle(PlatonColor.text)
            .fixedSize(horizontal: true, vertical: false)
    }

    /// `.punit` pill selector (Menu presentation): surface-2 fill,
    /// radius 10, link 16/700, padding 10/12 — the same values as
    /// `PlatonUnitPill`, composed inline. No chevron (Patch 76,
    /// H-20): the reference `.punit` select renders none
    /// (`appearance: none`, v.126 L908–909).
    private var unitMenu: some View {
        Menu {
            ForEach(units, id: \.self) { unitOption in
                Button(unitOption) {
                    // Unit reconvert (Patch 93.4, mirroring the
                    // detail page's H-15 handler): convert the
                    // displayed number so the ounce value is
                    // preserved (12 oz → 354.88 ml). Assigning
                    // the unit with the number untouched
                    // REINTERPRETED the amount (12 ml logged as
                    // 12 oz, up to ~34× too much). The unit is
                    // assigned after converting from the old one.
                    // Patch 295: reconvert even when over
                    // the cap — skipping the conversion
                    // reinterpreted the number in the new
                    // unit (12,000 oz became 12,000 ml).
                    // The preserved amount then fails
                    // validation honestly, with a message.
                    if let current = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)), current.isFinite, current > 0 {
                        let oz = hydrationAmountInOz(current, unit: unit)
                        if oz.isFinite {
                            amountText = trim2String(hydrationAmountFromOz(oz, unit: unitOption))
                        }
                    }
                    unit = unitOption
                }
            }
        } label: {
            Text(unit)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.accent)
                .padding(.horizontal, PlatonLayout.gap)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(PlatonColor.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
        }
        .accessibilityLabel("Unit, \(unit)")
    }
}


/// Drink detail page (Patch 45, Patch 48, Patch 59): the reference
/// drink detail page. Reached two ways — tapping a drink in the
/// picker (log mode) and tapping a logged entry (edit mode). Both
/// modes carry the `.dname` hero name in the body (20/700, Patch 59
/// D-11 — the reference shows it in both modes) above the subline,
/// the `.d2-oz-big` total, the `.prow` Amount row, the goal line,
/// and Log Beverage / Save Changes. Amount editing lives HERE, not
/// on the picker rows. Back closes unconditionally (Patch 76,
/// H-24): the reference has no draft check on back/Escape/backdrop.
private struct BeverageDetailPage: View {
    var drinkName: String
    var defaultOz: Double
    var isCustom: Bool
    var date: Date
    var goalOz: Double
    /// Catalogue category (nil for custom drinks and for names
    /// no longer in the catalogue).
    var category: String? = nil
    /// Catalogue brand (Patch 206, W3-8): carried from the
    /// picker row so the detail subtitle keeps the brand that
    /// distinguished the row. Nil for customs (their brand
    /// resolves from the definition) and unbranded rows.
    var brand: String? = nil
    /// Nil in log mode; the entry being edited in edit mode.
    var entry: HydrationEntry? = nil
    /// Log mode only: pops the whole stack back to the tab.
    var onLogged: (() -> Void)? = nil
    /// Edit-definition navigation (Patch 91.2): pushes the
    /// drink-definition editor for the resolved custom drink.
    /// Passed by both destinations; nil only if a future
    /// caller presents this page outside the stack.
    var onEditDrink: ((PersistentIdentifier) -> Void)? = nil
    /// Entry-only rename (Patch 99): pushes the rename page
    /// for the entry being edited. Passed by the edit-entry
    /// destination only; nil in log mode.
    var onRenameEntry: ((PersistentIdentifier) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @AppStorage("platonFavoriteDrinkNames") private var favoriteNamesJSON = "[]"
    /// Custom drinks by name (Patch 91.1): resolves the brand for
    /// the subtitle in both log and edit modes, without changing
    /// the navigation payload. Same `sort: \CustomDrink.name` as
    /// the picker, so the first match is the same row the picker
    /// dedupe keeps when names duplicate.
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]

    @State private var amountText = ""
    @State private var unit = "oz"
    @State private var didPrefillAmount = false
    /// Patch 206 (F187): the exact text the prefill wrote, so
    /// `typedOz` can tell an untouched field from an edit.
    @State private var prefilledAmountText = ""

    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var isBeverageKeyboardUp = false

    /// The floating pills' lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.
    /// Prefill guard (Patch 93.4): the `onAppear` prefill below
    /// runs once per page lifetime. Without it, returning from
    /// the pencil flow in edit-entry mode — where the covered
    /// page survives and observes the store change — re-fired
    /// `onAppear` and wiped the typed amount/unit draft. Fresh
    /// pages (new identity) still prefill on first appear.

    /// Reference unit order (Patch 76, H-16): `DRINK_UNIT_ORDER`
    /// (v.126 L34211) is oz / fl oz / ml / cup / L. The native
    /// value string stays "cups" (label "cups", H-16: not itself
    /// a finding); "fl oz" converts at 1×, "L" at 33.8140227×.
    private let units = ["oz", "fl oz", "ml", "cups", "L"]
    private var isEditMode: Bool { entry != nil }
    /// Live display name (Patch 91.16): in edit-entry mode the
    /// entry's stored name is the source of truth. A rename saved
    /// through the pencil mutates the originating entry (see the
    /// `.editDrink` onSaved handler in the parent), and @Model
    /// observation refreshes this page — hero, star, pencil, and
    /// brand subtitle — without rebuilding it. In log mode there
    /// is no entry, so the pushed-in name stands.
    private var effectiveDrinkName: String { entry?.drinkName ?? drinkName }
    private var favoriteNames: [String] { decodeFavoriteDrinkNames(favoriteNamesJSON) }
    /// Patch 141 (N-P3-10): folded match, like the picker
    /// stamping below — a star stored under another casing of
    /// this drink's name still shows filled here.
    private var isStarred: Bool { favoriteNames.contains { drinkNamesMatchFolded($0, effectiveDrinkName) } }

    /// Subtitle (Patch 67, V-96; Patch 76, H-22; Patch 91):
    /// the reference sets the subtitle to `kind + " · usually " +
    /// qty + " " + unit` (v.126 L34430/L34593), but the user
    /// directed the "usually" segment removed as redundant (Dec
    /// 1, 2026 — deliberate deviation, both modes): the kind
    /// alone, or nothing when there is no kind. Sizes stay:
    /// 16/medium, muted, 4pt gap (`.dbrand`).
    /// Custom drinks (Patch 91.1): the brand when set, else
    /// "Custom" — the same rule as the picker kind. The brand
    /// is editable via the pencil (Patch 91.2); a custom drink
    /// deleted after logging falls back to "Custom" here.
    private var subtitleText: String? {
        if isCustom {
            return customBrand ?? "Custom"
        }
        // Patch 206 (W3-8): "Brand · Category", the picker
        // row's subtitle, deduped when they match folded
        // ("Milk · Milk" reads "Milk").
        let brandText = (brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let categoryText = (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !brandText.isEmpty, !categoryText.isEmpty {
            return drinkNamesMatchFolded(brandText, categoryText) ? brandText : "\(brandText) · \(categoryText)"
        }
        if !brandText.isEmpty { return brandText }
        return categoryText.isEmpty ? nil : categoryText
    }

    /// The stored custom-drink definition for this name, if
    /// any (Patch 91.2): first in @Query order wins when
    /// duplicate names exist — the same tie-break as the
    /// picker dedupe. Nil for bundled drinks, and for custom
    /// drinks deleted after logging: nothing to edit then, so
    /// the pencil hides.
    private var resolvedCustomDrink: CustomDrink? {
        guard isCustom else { return nil }
        return customDrinks.first(where: { $0.name == effectiveDrinkName })
    }

    /// Brand of the stored custom drink of this name, if any
    /// (Patch 91.1): blank/whitespace-only brands read as nil.
    private var customBrand: String? {
        let brand = resolvedCustomDrink?.brand?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return brand.isEmpty ? nil : brand
    }

    /// The typed amount converted to ounces, or nil when the
    /// text is not a finite positive number within the cap
    /// (Patch 206, F144). Patch 206 (F187): while the field
    /// still holds the exact prefill text in ounces, the
    /// stored/default value itself is returned — an untouched
    /// Save/Log writes the exact amount, never the rounded
    /// prefill (350 ml logged as 11.834 oz no longer becomes
    /// 11.8, and a 1 ml entry opens valid instead of "0.0").
    private var typedOz: Double? {
        if unit == "oz", !prefilledAmountText.isEmpty,
           amountText.trimmingCharacters(in: .whitespacesAndNewlines) == prefilledAmountText,
           defaultOz.isFinite, defaultOz > 0, defaultOz <= hydrationMaxAmountOz {
            return defaultOz
        }
        guard let amount = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)), amount.isFinite, amount > 0 else { return nil }
        let converted = hydrationAmountInOz(amount, unit: unit)
        guard converted.isFinite, converted > 0, converted <= hydrationMaxAmountOz else { return nil }
        return converted
    }
    private var isAmountValid: Bool { typedOz != nil }

    /// Patch 295: why Log/Save is disabled — it used to
    /// disable silently (hero "0", no reason). Nil when
    /// valid; the untouched-prefill state is valid by
    /// construction, so this only fires on a typed draft.
    private var amountErrorText: String? {
        guard typedOz == nil else { return nil }
        let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Enter an amount greater than 0." }
        guard let amount = Double(trimmed), amount.isFinite else {
            return "That amount can't be read — type it like 12 or 12.5."
        }
        if amount <= 0 { return "Enter an amount greater than 0." }
        return "That amount is too large — the most you can log at once is \(hydrationOzDisplayText(hydrationMaxAmountOz)) oz."
    }
    /// Total-line echo (Patch 76, H-13): the reference
    /// `updateDrinkDetail` (v.126 L34409+) shows the
    /// ounce-converted value. The reference suffix was "oz
    /// total" (`<small>oz total</small>`, v.126 L4624) — the
    /// user directed its removal (Patch 91.5): the hero reads
    /// number + unit only ("20 oz"), a deliberate deviation
    /// superseding the Patch 48 "{unit} total" judgment call.
    /// A typed-but-invalid draft shows "0" (the reference
    /// `d2-oz` when `oz === null`); an untouched field shows
    /// the default in ounces, as before. Nil only when neither
    /// exists (a legacy custom drink with no usable default),
    /// when the body shows the prompt instead.
    private var totalNumberText: String? {
        if let oz = typedOz {
            return hydrationOzDisplayText(oz)
        }
        if !amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "0"
        }
        if defaultOz.isFinite, defaultOz > 0 {
            return hydrationOzDisplayText(defaultOz)
        }
        return nil
    }
    /// Unit text (Patch 76, H-13): always "oz" — never the
    /// picked unit. The reference "total" word after it was
    /// removed by user direction (Patch 91.5).
    private var totalUnitText: String { "oz" }

    /// Converted-amount note REMOVED (Patch 91, user-directed):
    /// the "= X oz toward your goal" / "qty unit = X oz" line was
    /// redundant — the hero total already shows the converted
    /// ounces. The helper and its call site are gone; `trim2String`
    /// lives at file scope below (Patch 93.4.1: it is used by two
    /// views in this file, so it cannot stay a private method of
    /// this one).

    var body: some View {
        // Shared `.sheet-top` chrome (Patch 158, W6-08: the
        // local HydrationSheetTopBar is deleted — this page uses
        // `platonSheetTopChrome`, Patch 73). The title lives
        // in the top bar — "Add beverage" in log mode, "Edit
        // Beverage" in edit mode (v.126 L34422–34431). The back
        // circle is also the V-97 fix: surface-2 fill, no shadow.
        // Back closes unconditionally (Patch 76, H-24).
        VStack(spacing: 0) {
            ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // `.dname` hero (Patch 59, D-11): 20/700, −0.02em
                // tracking, 22pt top margin, in BOTH modes — the
                // reference shows the hero in the detail sheet
                // regardless of mode. Subtitle sits 4pt below
                // (inner stack spacing); line-height 1.2 is the
                // default rendering — SwiftUI has no line-height
                // modifier, so none is forced.
                VStack(alignment: .leading, spacing: 4) {
                    Text(effectiveDrinkName)
                        .font(.system(size: PlatonType.title2, weight: .bold))
                        .tracking(PlatonType.trackingValue)
                        .foregroundStyle(PlatonColor.text)
                        .padding(.top, 15)
                    if let subtitleText {
                        Text(subtitleText)
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                // `.d2-oz-big` total (Patch 59, D-13): 34/700,
                // −0.02em tracking, line-height 1; Patch 370 —
                // separated by the stack's uniform `gap` only.
                // Unit 16/600
                // muted, no "total" word (Patch 91.5,
                // user-directed). The "Enter an amount" fallback
                // below is untouched (§10 gap — no reference
                // prompt state).
                if let totalNumberText {
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text(totalNumberText)
                            .font(.system(size: PlatonType.hero, weight: .bold))
                            .tracking(PlatonType.trackingHero)
                            .foregroundStyle(PlatonColor.text)
                        Text(totalUnitText)
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    }
                } else {
                    Text("Enter an amount")
                        .font(.system(size: PlatonType.title3, weight: .bold))
                        .foregroundStyle(PlatonColor.muted)
                }
                // Amount row (Patch 59, D-14; Patch 76, H-15/H-16/
                // H-19/H-20): the reference `.prow` — surface fill,
                // radius 18, padding 14/16, 16/600 label — with an
                // 84pt `.pinput` field (`PlatonPInput`: surface-2,
                // radius 10, link 16/700 centered, padding 10/4,
                // no placeholder) and a `.punit` pill selector
                // (surface-2, radius 10, link 16/700, padding
                // 10/12, no chevron). The Menu reconverts the
                // typed amount on unit change (H-15); `typedOz`
                // converts via hydrationAmountInOz. The Log button
                // stays in flow below (§10 gap — pinning has no
                // reference value for a pushed page).
                HStack(spacing: PlatonLayout.gap) {
                    Text("Amount")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer()
                    // No placeholder (Patch 76, H-19): the
                    // reference `#d2-portion` (v.126 L4628) has
                    // none.
                    PlatonPInput(text: $amountText)
                    Menu {
                        ForEach(units, id: \.self) { unitOption in
                            Button(unitOption) {
                                // Unit reconvert (Patch 76, H-15):
                                // the reference `d2Unit` change
                                // handler (v.126 L34495–34500)
                                // converts the displayed number so
                                // the ounce value is preserved
                                // (12 oz → 354.88 ml). The unit is
                                // assigned after converting from
                                // the old one, as in the reference.
                                // Patch 295: reconvert even
                                // over the cap (see
                                // HydrationAmountUnitRow).
                                if let current = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)), current.isFinite, current > 0 {
                                    let oz = hydrationAmountInOz(current, unit: unit)
                                    if oz.isFinite {
                                        amountText = trim2String(hydrationAmountFromOz(oz, unit: unitOption))
                                    }
                                }
                                unit = unitOption
                            }
                        }
                    } label: {
                        // No chevron (Patch 76, H-20): the
                        // reference `.punit` select renders none.
                        Text(unit)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.accent)
                            .padding(.horizontal, PlatonLayout.gap)
                            .padding(.vertical, 10)
                            .frame(minHeight: 44)
                            .background(PlatonColor.surfaceSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                    }
                    .accessibilityLabel("Unit, \(unit)")
                }
                .padding(.vertical, PlatonLayout.cardPadV)
                .padding(.horizontal, PlatonLayout.cardPadH)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                if let amountErrorText {
                    Text(amountErrorText)
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.danger)
                }
                beverageSaveButton
                    // Patch 105: one combined disabled call (a
                    // second `.disabled` would be shadowed) — the
                    // button stays in the layout, invisible and
                    // untappable, while the keyboard is up, so the
                    // content size never jumps; the floating copy
                    // above the keyboard is the live one.
                    .disabled(!isAmountValid || isBeverageKeyboardUp)
                    .opacity(isBeverageKeyboardUp ? 0 : 1)
                    .accessibilityHidden(isBeverageKeyboardUp)
                // `.logwrap` (Patch 76, H-21): Patch 370 — the
                // stack's uniform `gap` separates the button;
                // no top padding of its own. Sticky pinning has
                // no reference value for a pushed page (U-H2)
                // and is not added.
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        }
        .platonSheetTopChrome(title: isEditMode ? "Edit beverage" : "Add beverage", onBack: { dismiss() }) {
            // Trailing cluster (Patch 59, D-16; Patch 91.2):
            // the `.favtoggle` star stays outermost trailing
            // (v.126 L4611–4618): 36pt circle, 1pt glass-line
            // border, surface-2 fill, 21pt star, on-state link
            // color, off-state muted. The pencil (Patch 91.2,
            // custom drinks only) leads it in the same 36pt
            // circle chrome, 21pt pencil in muted — size and
            // color assistant-chosen (flagged): no reference
            // value exists for editing a drink definition.
            // It hides when no stored definition resolves (a
            // custom drink deleted after logging) — UNLESS an
            // entry is being edited (Patch 99): then the
            // pencil renames just that entry (see below). The
            // two circles widen the trailing cluster; the
            // shared ZStack bar (Patch 158) keeps the title
            // truly centred regardless of their width.
            HStack(spacing: 0) {
                // Patch 99: the pencil shows in edit-entry
                // mode for EVERY entry, not only custom
                // drinks. A resolvable definition still
                // edits the definition (91.2 behavior,
                // unchanged); an entry without one (a
                // catalog drink, or a custom drink whose
                // definition was deleted) renames just
                // this entry — no definition is created.
                if resolvedCustomDrink != nil || entry != nil {
                    Button {
                        if let drink = resolvedCustomDrink {
                            onEditDrink?(drink.persistentModelID)
                        } else if let entry {
                            onRenameEntry?(entry.persistentModelID)
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(PlatonColor.surfaceSecondary)
                                .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                                .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                            Image(systemName: "pencil")
                                .font(.system(size: PlatonLayout.tileLargeGlyph, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                        }
                        // Patch 206 (W3-11): 44pt hit target,
                        // 36pt circle visual unchanged.
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Edit \(effectiveDrinkName)")
                }
                Button { toggleStar() } label: {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.surfaceSecondary)
                            .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                            .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                        Image(systemName: isStarred ? "star.fill" : "star")
                            .font(.system(size: PlatonLayout.tileLargeGlyph, weight: .semibold))
                            .foregroundStyle(isStarred ? PlatonColor.accent : PlatonColor.muted)
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel(isStarred ? "Unstar \(effectiveDrinkName)" : "Star \(effectiveDrinkName)")
            }
        }
        // Patch 105: the keyboard's overlap with this page and
        // whether the keyboard is up at all, reported by
        // `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption. Visibility is driven
        // by keyboard-up (see `isBeverageKeyboardUp`): the
        // container shrinks to the keyboard's top edge, so the
        // overlap alone reads zero once the keyboard settles.
        // The shared chrome above hides the system navigation
        // bar (Patch 158, W6-08). No keyboard
        // Done toolbar (Patch 91.7, user-directed): the decimal
        // pad has no return key, so the keyboard dismisses by
        // scroll-drag, tapping another field, the back circle,
        // or the Log/Save button.
        .onAppear {
            // Prefill once per page lifetime (Patch 93.4: the
            // `didPrefillAmount` guard): re-appearing after the
            // pencil flow must not discard a typed draft.
            // Patch 206 (F187): `trim2String`, not the
            // 1-decimal `cleanNumber` — 11.834 oz prefills
            // "11.83" and 0.0338 oz prefills "0.0338" (never
            // "0.0"), and `typedOz` returns the exact stored
            // value while the field is untouched, so Save
            // cannot silently rewrite the amount. A drink
            // with no usable default opens empty, so the user
            // must type an amount. The original unit is not
            // preserved (entries store ounces only), so the
            // unit picker restarts at ounces — assigned
            // explicitly here, not left to fresh @State.
            guard !didPrefillAmount else { return }
            didPrefillAmount = true
            prefilledAmountText = (defaultOz.isFinite && defaultOz > 0) ? trim2String(defaultOz) : ""
            amountText = prefilledAmountText
            unit = "oz"
        }
        // Patch 331: editing the drink's default replaced the
        // path payload but this page's @State survived, so the
        // field showed the old amount while Log wrote the new
        // default. Untouched prefill follows the new default.
        .onChange(of: defaultOz) { _, newDefault in
            guard didPrefillAmount, unit == "oz",
                  amountText.trimmingCharacters(in: .whitespacesAndNewlines) == prefilledAmountText
            else { return }
            prefilledAmountText = (newDefault.isFinite && newDefault > 0) ? trim2String(newDefault) : ""
            amountText = prefilledAmountText
        }
        // Patch 105: the floating copy of the Log/Save button
        // plus the Done pill, offset to sit directly above the
        // keyboard — the reported overlap plus a 12pt gap —
        // with the page margin on the sides. Both exist only
        // while the keyboard is up; with the keyboard down the
        // in-flow button is the only one. `.offset` (not
        // padding) carries the lift, so only the buttons' own
        // rects are tappable. No toolbar of any kind — the
        // Patch 91.7 ban stands. Short-content note: this page
        // is short, so on taller viewports the in-flow button
        // may already sit above the keyboard; the floating copy
        // still appears while typing, for one consistent rule.
        .keyboardFloating(isKeyboardUp: $isBeverageKeyboardUp) { lift in
            if isBeverageKeyboardUp {
                // Patch 212 (user, Dec 13, 2026): no Done pill
                // beside Log Beverage — "logging the drinks is
                // the done button". The floating copy is the
                // Log/Save button alone, full width.
                beverageSaveButton
                    .disabled(!isAmountValid)
                    .padding(.horizontal, PlatonLayout.margin)
                    .offset(y: -(lift + 12))
                    .transition(.identity) // Patch 364: no cross-fade ghost
                    // Patch 252: lift animation scoped to the floating
                    // button(s) — container-level animation (Patch 104.3/105)
                    // cross-faded scroll content while the keyboard settled,
                    // ghosting/duplicating rows and the in-flow button
                    // (user videos Dec 15, 2026; same root as Patch 129).
                    .animation(PlatonMotion.keyboard, value: lift)
            }
        }
    }

    /// The Log/Save button (Patch 105): the log-or-save action
    /// and styling, shared verbatim between the in-flow copy
    /// and the floating copy. The disabled state is applied
    /// per copy (the in-flow copy also hides while the
    /// keyboard is up).
    private var beverageSaveButton: some View {
        Button(isEditMode ? "Save changes" : "Log beverage") {
            saveOrLog()
        }
        .platonPrimary()
    }

    private func toggleStar() {
        favoriteNamesJSON = encodeFavoriteDrinkNames(toggleFavoriteDrinkName(favoriteNames, name: effectiveDrinkName))
    }

    private func saveOrLog() {
        guard let oz = typedOz else { return }
        if let entry {
            entry.amountOz = oz
            guard modelContext.platonSaveChecked() else { return }
            dismiss()
        } else {
            modelContext.insert(HydrationEntry(date: hydrationLogDate(for: date), drinkName: effectiveDrinkName, amountOz: oz, isCustomDrink: isCustom))
            guard modelContext.platonSaveChecked() else { return }
            if let onLogged {
                onLogged()
            } else {
                dismiss()
            }
        }
    }
}

/// Patch 238: picker list limits. Idle keeps the Patch 219
/// 100-row cap; typed results, previously UNCAPPED (a broad
/// query handed SwiftUI every match — thousands of rows to
/// diff), now display at most 100, mirroring the food
/// search's 100-row cap and the idle list. The engine rows
/// taken into the merge/dedupe/partition are capped at 500
/// first, so that work stays bounded while the displayed
/// top 100 is the same list the old pipeline produced,
/// except when more than 400 of the top 500 engine rows are
/// hidden by same-name custom drinks (then the list can run
/// short of 100 instead of pulling deeper rows up).
private enum DrinkPickerLimits {
    static let idleRows = 100
    static let typedDisplayedRows = 100
    static let typedEngineRows = 500
    /// Typed-search debounce (Patch 238): keystrokes inside
    /// this window never reach SQLite; only the settled
    /// query searches, off-main.
    static let searchDebounceNanoseconds: UInt64 = 200_000_000
}

/// Patch 238: one picker row as plain Sendable values, the
/// form the off-main idle/typed computations produce.
/// `PickerDrink` itself carries the `CustomDrink` model
/// object, so it is materialized on the main actor from
/// these rows (custom rows resolve their model by `id`;
/// a custom deleted mid-computation simply drops out).
private struct ResolvedDrinkRow: Sendable {
    var id: String
    var name: String
    var defaultOz: Double
    var kind: String
    var isCustom: Bool
    var category: String?
    var brand: String?
    var isStarred: Bool
    var foldedName: String
}

/// Patch 238: everything the idle list depends on, as one
/// Hashable key for `.task(id:)`. The idle list recomputes
/// (off-main) only when one of these changes — a redraw
/// alone never rescans the catalogue. `historySignature`
/// is count + newest/oldest entry identity: while the
/// picker is open, history can only grow by logging, which
/// pops the picker, so an in-place rename of a middle
/// entry cannot strand a stale boost/section set here.
private struct DrinkIdleKey: Hashable {
    var catalogueLoaded: Bool
    var favoriteNamesJSON: String
    var filter: FoodSearchFilter
    var customSignature: [String]
    var historySignature: String
}

/// Beverage picker (web "Add beverage" page pattern, Patch 59):
/// a pushed page with a pill search field, `.foodrow` drink rows
/// in ONE list (Patch 76, H-26: the reference has a single
/// `#drink-list`; custom drinks join it in place), and
/// "+ Create custom drink". Tapping a row (Patch 45) opens the
/// drink detail page, where the amount and unit are edited before
/// anything is logged. There is NO per-row amount field, Unit
/// picker, or Log pill on the row (removed in Patch 24).
/// Custom-drink create + two-tap delete live here too (create
/// pushes NewDrinkPage in the same stack). The starred shortcut
/// section was removed (Patch 59, D-02, decision 3): starring
/// still exists on every row and on the detail page; only the
/// starred shortcut section is gone. The "Quick picks" list-head
/// title is likewise a decided removal (decision 1): the single
/// list shows no head when idle and "Results" while searching
/// (H-26).
private struct PickerDrink: Identifiable {
    /// Stable row identity: bundled rows by SQLite rowid (Patch
    /// 130.1 — name + brand is NOT unique: 8,420 shipped rows
    /// share a (name, brand) pair, which made ForEach drop rows;
    /// rowids are immutable in the shipped read-only database),
    /// custom rows by object identity.
    var id: String
    var name: String
    var defaultOz: Double
    /// Kind subline + search text: the catalogue category for
    /// bundled drinks; the brand when set, else "Custom", for
    /// custom drinks (Patch 91.1).
    var kind: String
    var isCustom: Bool
    var drink: CustomDrink?
    /// Category passed to the detail page (nil for customs).
    var category: String?
    /// Brand of a bundled catalogue drink (Patch 93): nil for the
    /// ten fallback entries (no brand) and for
    /// custom drinks (their brand, when set, is already `kind`).
    var brand: String?
    /// Row subtitle (Patch 93; Patch 141, F105): brand AND
    /// category when a bundled drink carries both — "Sprite ·
    /// Water" — so a Water-filed soda is visible as misfiled
    /// instead of hiding its category behind the brand. Brand
    /// alone when there is no category, `kind` alone when
    /// there is no brand, nil when neither. No data is
    /// re-mapped and no category is changed: display only.
    /// Searching covers name + kind + brand + category (see
    /// `visibleDrinks`: FTS tiers for bundled rows, the same
    /// substring haystack for custom rows), so a category
    /// search still finds branded drinks of that category.
    var subtitle: String? {
        let brandText = (brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let kindText = kind.trimmingCharacters(in: .whitespacesAndNewlines)
        // Patch 206 (W3-8): dedupe brand == category folded,
        // so shipped rows like brand Water / category Water
        // read "Water", never "Water · Water".
        if !brandText.isEmpty, !kindText.isEmpty {
            return drinkNamesMatchFolded(brandText, kindText) ? brandText : "\(brandText) · \(kindText)"
        }
        if !brandText.isEmpty { return brandText }
        return kindText.isEmpty ? nil : kindText
    }
    /// Whether this row is starred (Patch 93.1, H1): stamped
    /// by the off-main list computations (Patch 238) and
    /// restamped by `visibleDrinks` from the current
    /// favorites, so a star tap fills before the reorder
    /// lands. Name-keyed, like the star itself: same-name
    /// rows share the star.
    var isStarred: Bool = false
    /// The row name's folded form (Patch 206.5), stamped by
    /// the list computations from the snapshot's precomputed
    /// catalogue folds (bundled rows) or a one-off fold
    /// (custom/typed rows), so the star stamp and the boost
    /// stamp never re-fold a name.
    var foldedName: String = ""
}
private struct BeverageSearchView: View {
    var date: Date
    var onCreateCustomDrink: () -> Void
    /// Row tap (Patch 45): opens the drink detail page instead of
    /// logging immediately — name, default ounces, custom flag,
    /// catalogue category and brand (nil for custom drinks;
    /// brand added Patch 206, W3-8).
    var onOpenDrink: (String, Double, Bool, String?, String?) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]
    /// Drink-log history (Patch 117): for the Previously Logged
    /// section and the log-count boost. Newest first, matching
    /// the food sheet's `recentEntries` ordering.
    @Query(sort: \HydrationEntry.date, order: .reverse) private var hydrationHistory: [HydrationEntry]

    @AppStorage("platonFavoriteDrinkNames") private var favoriteNamesJSON = "[]"
    @State private var query = ""
    /// The active list filter (Patch 117, F53 drinks parity):
    /// the same four options as the food menu, session-only.
    /// Patch 283 (reversing Patch 121, F58): it applies to
    /// the idle (browse) list AND typed search results. The
    /// control shows on the browse list the moment the picker
    /// opens (`drinkBrowseHeader`, the title-less row Patch
    /// 121 added) and stays visible on the Results header
    /// while typing (`drinkResultsHeader`). Under Favorites
    /// / Custom both lists show only the matching rows;
    /// under Smart the ranked order stands, under All the
    /// rows are plain alphabetical.
    @State private var drinkFilter: FoodSearchFilter = .smart

    // Patch 238: the picker no longer computes its list
    // inside `body`. The catalogue snapshot, the capped idle
    // slice, and the capped typed results are all produced
    // off-main and published into @State; `visibleDrinks`
    // only restamps stars / drops deleted customs over at
    // most 100 rows per redraw.
    /// The bundled catalogue snapshot (nil until the off-main
    /// load lands; the idle list shows a spinner meanwhile).
    @State private var catalogue: DrinkCatalogueSnapshot?
    /// The precomputed capped idle list for `idleDrinksKey`.
    @State private var idleDrinks: [PickerDrink] = []
    /// The key `idleDrinks` was computed for; a mismatch with
    /// the current key means a recompute is in flight (the
    /// previous list stays visible, restamped, meanwhile).
    @State private var idleDrinksKey: DrinkIdleKey?
    /// The capped typed results for `typedResultsQuery`.
    /// While a newer query debounces/searches, the previous
    /// results stay visible (the food picker's Patch 120.2
    /// rule — no empty-state flash per keystroke); the
    /// generation + query guards below keep a stale landing
    /// from ever overwriting fresher results.
    @State private var typedDrinks: [PickerDrink] = []
    /// The settled query `typedDrinks` answers; nil when no
    /// typed search has settled (idle, or first search still
    /// pending — the empty note + create row wait for a
    /// settled search, never showing on a pending one).
    @State private var typedResultsQuery: String?
    /// Patch 283: whether the settled typed search matched
    /// anything BEFORE the active filter was applied in
    /// `computeTypedDrinks`. The stored `typedDrinks` is
    /// already filtered, so this is what lets the empty
    /// state tell "the filter hid every match" apart from a
    /// genuine no-match.
    @State private var typedHadMatchesBeforeFilter = false
    /// The trimmed query currently debouncing or searching.
    @State private var pendingSearchQuery: String?
    @State private var searchTask: Task<Void, Never>?
    /// Patch 377: cancel flag for the detached drink search
    /// (mirrors FoodSearch Patch 363).
    @State private var searchCancelFlag: SearchCancelFlag?
    @State private var searchGeneration = 0
    /// The favorites/customs/history/filter signature the
    /// settled typed results were computed under (Patch 238;
    /// filter added Patch 283), so
    /// returning from a pushed page can tell whether a star
    /// toggle or custom edit over there stranded the shown
    /// ordering and a rerun is owed.
    @State private var typedInputsSignature: String?
    /// Folded names ever logged (Patch 117, F54; Patch 141
    /// folded form), cached in @State by the idle refresh
    /// (Patch 238) instead of re-folding the whole history
    /// on every redraw. Empty folds never match. See
    /// `drinkResultsList` for why the Previously Logged
    /// section holds one row per folded name.
    @State private var previouslyLoggedDrinkNames: Set<String> = []

    private var favoriteNames: [String] { decodeFavoriteDrinkNames(favoriteNamesJSON) }

    /// The raw favorite set (exact names, as the drink
    /// engine and `passesDrink` compare — Patch 141).
    private var favoriteSet: Set<String> { Set(decodeFavoriteDrinkNames(favoriteNamesJSON)) }

    /// The folded favorite set, for stamping `isStarred`
    /// only (Patch 141): a star stored under another casing
    /// of a row's name still fills that row.
    private var foldedFavoriteSet: Set<String> {
        Set(favoriteSet.map { foldedDrinkName($0) }.filter { !$0.isEmpty })
    }

    /// Identity + display fields of the custom drinks, for
    /// the idle key and the typed-rerun trigger. Small N,
    /// computed per evaluation like the old custom-row map.
    private var customSignature: [String] {
        customDrinks.map { drink in
            "\(ObjectIdentifier(drink))|\(drink.name)|\(drink.defaultAmountOz)|\(customDrinkKind(drink))"
        }
    }

    /// History identity for the idle key (see `DrinkIdleKey`).
    private var historySignature: String {
        "\(hydrationHistory.count)|\(hydrationHistory.first?.persistentModelID.hashValue ?? 0)|\(hydrationHistory.last?.persistentModelID.hashValue ?? 0)"
    }

    /// The current idle-list inputs as one task key.
    private var idleKey: DrinkIdleKey {
        DrinkIdleKey(
            catalogueLoaded: catalogue != nil,
            favoriteNamesJSON: favoriteNamesJSON,
            filter: drinkFilter,
            customSignature: customSignature,
            historySignature: historySignature
        )
    }

    /// Whether a typed search for the current text has not
    /// settled yet (debouncing or searching off-main).
    /// Patch 283: a same-query rerun (filter/star/custom
    /// change) also counts while it is in flight, so an
    /// empty list mid-rerun shows the spinner instead of a
    /// premature no-match note.
    private var isTypedSearchPending: Bool {
        !trimmedQuery.isEmpty
            && (typedResultsQuery != trimmedQuery || pendingSearchQuery == trimmedQuery)
    }

    /// The current typed-search inputs as one signature
    /// (see `typedInputsSignature`).
    private var currentTypedInputsSignature: String {
        "\(favoriteNamesJSON)|\(customSignature)|\(historySignature)|\(drinkFilter.rawValue)"
    }

    /// Search text trimmed, as the reference trims before
    /// filtering (`renderDrinkList`, v.126 L34436).
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Picker kind for a custom drink (Patch 91.1): the brand
    /// when set (trimmed, non-empty), else "Custom".
    private func customDrinkKind(_ drink: CustomDrink) -> String {
        let brand = drink.brand?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return brand.isEmpty ? "Custom" : brand
    }

    /// The single merged drink list (Patch 76, H-25/H-26/H-27):
    /// bundled catalogue rows + custom drinks in one list.
    /// Patch 238: this is now a cheap read of the precomputed
    /// @State lists — the idle slice (`refreshIdleDrinks`) and
    /// the typed results (`runTypedSearch`) are computed
    /// off-main and capped (see `DrinkPickerLimits`), where
    /// before every redraw rescanned the ~120k catalogue for
    /// the idle list and every keystroke ran the SQLite drink
    /// search synchronously, uncapped, on the main thread.
    /// The only per-redraw work left is over the ≤100 shown
    /// rows: restamping `isStarred` from the current
    /// favorites (so a star tap fills instantly, before the
    /// off-main reorder lands) and dropping a custom row
    /// whose definition was just deleted. Patch 283: typed
    /// rows are ALSO filtered here at render time (Favorites
    /// by the just-restamped star, Custom by the custom
    /// flag, All alphabetical), so a filter change or star
    /// toggle shows instantly; `computeTypedDrinks` applies
    /// the same filter before its 100-row cap and the rerun
    /// backfills deeper matches a moment later. The idle
    /// list arrives already filtered/sorted from
    /// `computeIdleDrinks` and passes through untouched.
    private var visibleDrinks: [PickerDrink] {
        let base = trimmedQuery.isEmpty ? idleDrinks : typedDrinks
        let foldedFavorites = foldedFavoriteSet
        let stamped = base.compactMap { row -> PickerDrink? in
            var row = row
            if row.isCustom {
                guard let drink = row.drink,
                      customDrinks.contains(where: { $0 === drink }) else { return nil }
            }
            row.isStarred = !row.foldedName.isEmpty && foldedFavorites.contains(row.foldedName)
            return row
        }
        guard !trimmedQuery.isEmpty else { return stamped }
        switch drinkFilter {
        case .smart:
            return stamped
        case .all:
            return stamped.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .favorites:
            return stamped.filter(\.isStarred)
        case .custom:
            return stamped.filter(\.isCustom)
        }
    }

    /// True when typed matches exist but the active
    /// Favorites/Custom filter hides every one (Patch 283):
    /// either the stored rows render to nothing under the
    /// filter, or the settled search matched before
    /// filtering and stored nothing. The empty state then
    /// names the filter and offers to clear it, instead of
    /// claiming no beverage matched.
    private var typedDrinksAreFilterHidden: Bool {
        (drinkFilter == .favorites || drinkFilter == .custom)
            && !trimmedQuery.isEmpty
            && visibleDrinks.isEmpty
            && (!typedDrinks.isEmpty || typedHadMatchesBeforeFilter)
    }

    /// Log-count boost map for the drink engine (Patch 117):
    /// drink name → times logged, whole history. Names are the
    /// drink identity (favorites are name-keyed too). Patch
    /// 238: read only when scheduling a computation (idle
    /// refresh / typed search), never per redraw.
    private var drinkBoostCounts: [String: Int] {
        var counts: [String: Int] = [:]
        for entry in hydrationHistory {
            counts[entry.drinkName, default: 0] += 1
        }
        return counts
    }

    /// The boost map keyed by folded name (Patch 206 F154),
    /// for stamping/ordering rows by their precomputed
    /// folded names.
    private func foldedBoostCounts(_ boost: [String: Int]) -> [String: Int] {
        Dictionary(boost.map { (foldedDrinkName($0.key), $0.value) }, uniquingKeysWith: +)
    }

    /// Custom drinks as Sendable row snapshots for the
    /// off-main computations (Patch 238). Kind is the brand
    /// when set, else "Custom" (Patch 91.1).
    private func customDrinkSnapshots(foldedFavorites: Set<String>) -> [ResolvedDrinkRow] {
        customDrinks.map { drink in
            let folded = foldedDrinkName(drink.name)
            return ResolvedDrinkRow(
                id: "custom-\(ObjectIdentifier(drink))",
                name: drink.name,
                defaultOz: drink.defaultAmountOz,
                kind: customDrinkKind(drink),
                isCustom: true,
                category: nil,
                brand: nil,
                isStarred: !folded.isEmpty && foldedFavorites.contains(folded),
                foldedName: folded
            )
        }
    }

    /// Materializes computed rows into picker rows on the
    /// main actor (Patch 238), resolving each custom row's
    /// model object by id. A custom deleted while the
    /// computation ran drops out here (its key change already
    /// scheduled the recompute that reveals any bundled twin).
    private func pickerDrinks(from resolved: [ResolvedDrinkRow]) -> [PickerDrink] {
        resolved.compactMap { row in
            let drink: CustomDrink?
            if row.isCustom {
                guard let found = customDrinks.first(where: { "custom-\(ObjectIdentifier($0))" == row.id }) else {
                    return nil
                }
                drink = found
            } else {
                drink = nil
            }
            return PickerDrink(id: row.id, name: row.name, defaultOz: row.defaultOz, kind: row.kind, isCustom: row.isCustom, drink: drink, category: row.category, brand: row.brand, isStarred: row.isStarred, foldedName: row.foldedName)
        }
    }

    /// Recomputes the capped idle list off-main (Patch 238),
    /// driven by `.task(id: idleKey)`: it runs when the
    /// catalogue lands or favorites / filter / customs /
    /// history change, and a key change cancels the previous
    /// run (the detached scan itself is short; its result is
    /// discarded by the cancellation check before publishing).
    /// Also refreshes the cached previously-logged name set.
    /// The previous idle list stays visible meanwhile.
    @MainActor
    private func refreshIdleDrinks(key: DrinkIdleKey) async {
        previouslyLoggedDrinkNames = Set(
            hydrationHistory.map { foldedDrinkName($0.drinkName) }.filter { !$0.isEmpty }
        )
        guard let catalogue else { return }
        let favorites = favoriteSet
        let foldedFavorites = foldedFavoriteSet
        let foldedBoost = foldedBoostCounts(drinkBoostCounts)
        let customs = customDrinkSnapshots(foldedFavorites: foldedFavorites)
        let filterRawValue = drinkFilter.rawValue
        let resolved = await Task.detached(priority: .userInitiated) {
            Self.computeIdleDrinks(
                catalogue: catalogue,
                customRows: customs,
                favoriteSet: favorites,
                foldedFavoriteSet: foldedFavorites,
                foldedBoost: foldedBoost,
                filterRawValue: filterRawValue
            )
        }.value
        guard !Task.isCancelled, key == idleKey else { return }
        idleDrinks = pickerDrinks(from: resolved)
        idleDrinksKey = key
    }

    /// The idle list computation (Patch 238), off-main: the
    /// exact Patch 219 list — starred head, then
    /// previously-logged (boost) head, each boost-desc /
    /// catalogue-offset-asc, then catalogue rest, then
    /// customs; browse filter (Patch 121); custom-hides-
    /// bundled dedupe (Patch 91.1, duplicate customs collapse
    /// to their first row in list order); 100-row cap — but
    /// materializing only the rows that survive to the cap.
    /// The catalogue scan collects lightweight (offset,
    /// boost) head entries and at most 100 rest offsets, so
    /// a name starred/logged across hundreds of catalogue
    /// rows (e.g. every "Kombucha") never builds hundreds of
    /// row values only to be cut by the cap; the filter /
    /// dedupe / cap walk then resolves rows lazily in exact
    /// list order and stops at 100 survivors. The rest cap
    /// keeps its Patch 219 meaning: the first 100 non-head
    /// catalogue rows are the rest candidates, customs always
    /// join the rest, and rows the filter/dedupe drops are
    /// not backfilled from deeper in the catalogue.
    private nonisolated static func computeIdleDrinks(
        catalogue: DrinkCatalogueSnapshot,
        customRows: [ResolvedDrinkRow],
        favoriteSet: Set<String>,
        foldedFavoriteSet: Set<String>,
        foldedBoost: [String: Int],
        filterRawValue: String
    ) -> [ResolvedDrinkRow] {
        let filter = FoodSearchFilter(rawValue: filterRawValue) ?? .smart
        func isFavorite(folded: String) -> Bool {
            !folded.isEmpty && foldedFavoriteSet.contains(folded)
        }
        // Lightweight head/rest entries: catalogue offsets
        // (customs offset after the catalogue, as before) and
        // custom indices. No row values are built here.
        var starred: [(offset: Int, boost: Int, customIndex: Int?)] = []
        var boosted: [(offset: Int, boost: Int, customIndex: Int?)] = []
        var restOffsets: [Int] = []
        var restCustomIndices: [Int] = []
        for (offset, row) in catalogue.rows.enumerated() {
            let boost = foldedBoost[row.foldedName] ?? 0
            if isFavorite(folded: row.foldedName) {
                starred.append((offset: offset, boost: boost, customIndex: nil))
            } else if boost > 0 {
                boosted.append((offset: offset, boost: boost, customIndex: nil))
            } else if restOffsets.count < DrinkPickerLimits.idleRows {
                restOffsets.append(offset)
            }
        }
        for (index, row) in customRows.enumerated() {
            // Customs always materialize as candidates: the
            // Custom browse filter must find them even when
            // the catalogue rest cap filled first.
            let boost = foldedBoost[row.foldedName] ?? 0
            let offset = catalogue.rows.count + index
            if row.isStarred {
                starred.append((offset: offset, boost: boost, customIndex: index))
            } else if boost > 0 {
                boosted.append((offset: offset, boost: boost, customIndex: index))
            } else {
                restCustomIndices.append(index)
            }
        }
        func headOrder(
            _ lhs: (offset: Int, boost: Int, customIndex: Int?),
            _ rhs: (offset: Int, boost: Int, customIndex: Int?)
        ) -> Bool {
            if lhs.boost != rhs.boost { return lhs.boost > rhs.boost }
            return lhs.offset < rhs.offset
        }
        // Exact list order as (offset, customIndex) entries:
        // starred head, boosted head, catalogue rest, custom
        // rest. Bundled entries carry their catalogue offset
        // in both slots' meaning: customIndex nil = bundled
        // row at `offset`.
        let ordered: [(offset: Int, customIndex: Int?)] =
            starred.sorted(by: headOrder).map { (offset: $0.offset, customIndex: $0.customIndex) }
            + boosted.sorted(by: headOrder).map { (offset: $0.offset, customIndex: $0.customIndex) }
            // Patch 280 (D3): own drinks before catalogue rest
            // so a new custom is visible in idle browse.
            + restCustomIndices.map { (offset: catalogue.rows.count + $0, customIndex: $0) }
            + restOffsets.map { (offset: $0, customIndex: nil) }
        // Custom names that pass the browse filter hide
        // same-name bundled rows (Patch 91.1) — computed from
        // the customs alone, since every custom is an idle
        // candidate; identical to reading them off the
        // filtered list, including customs past the cap.
        // Patch 511: dedupe keys are FOLDED names, not
        // lowercased — "Café" and "Cafe" are one drink to
        // starring and duplicate validation, but both rows
        // showed here. Empty fold falls back to the
        // lowercased name so punctuation-only names never
        // collapse together.
        let customNames = Set(
            customRows
                .filter { filter.passesDrink(name: $0.name, isCustom: true, favorites: favoriteSet) }
                .map { $0.foldedName.isEmpty ? $0.name.lowercased() : $0.foldedName }
        )
        var seenCustomNames: Set<String> = []
        var idle: [ResolvedDrinkRow] = []
        idle.reserveCapacity(DrinkPickerLimits.idleRows)
        for entry in ordered {
            if idle.count >= DrinkPickerLimits.idleRows { break }
            if let customIndex = entry.customIndex {
                let row = customRows[customIndex]
                guard filter.passesDrink(name: row.name, isCustom: true, favorites: favoriteSet) else { continue }
                if !customNames.isEmpty {
                    let key = row.foldedName.isEmpty ? row.name.lowercased() : row.foldedName
                    guard seenCustomNames.insert(key).inserted else { continue }
                }
                idle.append(row)
            } else {
                let row = catalogue.rows[entry.offset]
                guard filter.passesDrink(name: row.name, isCustom: false, favorites: favoriteSet) else { continue }
                let key = row.foldedName.isEmpty ? row.name.lowercased() : row.foldedName
                if !customNames.isEmpty, customNames.contains(key) { continue }
                idle.append(resolvedBundledDrink(
                    rowid: row.rowid,
                    name: row.name,
                    defaultOz: row.defaultOz,
                    category: row.category,
                    brand: row.brand,
                    foldedName: row.foldedName,
                    foldedFavoriteSet: foldedFavoriteSet
                ))
            }
        }
        // Patch 280 (D22): All = alphabetical, Smart = ranked.
        return filter == .all ? idle.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } : idle
    }

    /// One bundled row in resolved form. Identity is the
    /// SQLite rowid (Patch 130.1 — name + brand is not
    /// unique); kind is the catalogue category (Patch 91.1).
    private nonisolated static func resolvedBundledDrink(
        rowid: Int64,
        name: String,
        defaultOz: Double,
        category: String?,
        brand: String?,
        foldedName: String,
        foldedFavoriteSet: Set<String>
    ) -> ResolvedDrinkRow {
        ResolvedDrinkRow(
            id: "bundled-\(rowid)|\(name)|\(brand ?? "")",
            name: name,
            defaultOz: defaultOz,
            kind: category ?? "",
            isCustom: false,
            category: category,
            brand: brand,
            isStarred: !foldedName.isEmpty && foldedFavoriteSet.contains(foldedName),
            foldedName: foldedName
        )
    }

    /// Schedules the typed search for the current text
    /// (Patch 238): 200ms debounce, cancelling whatever was
    /// pending, so fast typing never queues a SQLite search
    /// per keystroke. Clearing the field settles back to the
    /// idle list immediately and invalidates any in-flight
    /// search. Text that only changed in surrounding
    /// whitespace (same trimmed query already settled or
    /// pending) schedules nothing.
    private func scheduleTypedSearch() {
        let trimmed = trimmedQuery
        // Patch 511: the same-query guard runs BEFORE
        // cancelling. Cancelling first wedged the picker:
        // type "water", add a trailing space inside the
        // debounce — the pending task was cancelled, then
        // the guard returned because the trimmed query was
        // unchanged, so nothing ever searched: spinner (or
        // stale results) forever and the Create-custom row
        // never appeared. A whitespace-only change now
        // leaves the pending/settled search untouched.
        if !trimmed.isEmpty,
           trimmed == typedResultsQuery || trimmed == pendingSearchQuery {
            return
        }
        searchTask?.cancel()
        searchCancelFlag?.cancel()
        searchTask = nil
        if trimmed.isEmpty {
            searchGeneration += 1
            pendingSearchQuery = nil
            typedResultsQuery = nil
            typedDrinks = []
            typedHadMatchesBeforeFilter = false
            return
        }
        pendingSearchQuery = trimmed
        searchGeneration += 1
        let generation = searchGeneration
        searchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: DrinkPickerLimits.searchDebounceNanoseconds)
            guard !Task.isCancelled, generation == searchGeneration, trimmed == trimmedQuery else { return }
            await runTypedSearch(query: trimmed, generation: generation)
        }
    }

    /// Re-runs the typed search immediately, without the
    /// debounce (Patch 238), when its inputs change under a
    /// settled/pending query — a star toggle, a custom-drink
    /// create/edit/delete, a history change, or (Patch 283)
    /// a filter change must re-rank/re-filter the shown
    /// results exactly as the old per-redraw computation
    /// did. The previous results stay visible (stars
    /// restamped, render-filtered) until the new ones land.
    private func rerunTypedSearchIfNeeded() {
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else { return }
        searchTask?.cancel()
        searchCancelFlag?.cancel()
        searchTask = nil
        pendingSearchQuery = trimmed
        searchGeneration += 1
        let generation = searchGeneration
        searchTask = Task { @MainActor in
            guard !Task.isCancelled, generation == searchGeneration, trimmed == trimmedQuery else { return }
            await runTypedSearch(query: trimmed, generation: generation)
        }
    }

    /// Runs one typed search off-main and publishes it
    /// (Patch 238), guarded by generation + query so a
    /// search overtaken by newer typing (or a rerun) can
    /// never land. The detached engine call itself is not
    /// interruptible — the SQLite store serializes it — but
    /// the debounce means it only ever runs for settled
    /// text, and its result is discarded if stale.
    @MainActor
    private func runTypedSearch(query: String, generation: Int) async {
        let inputsSignature = currentTypedInputsSignature
        let favorites = favoriteSet
        let foldedFavorites = foldedFavoriteSet
        let boost = drinkBoostCounts
        let foldedBoost = foldedBoostCounts(boost)
        let customs = customDrinkSnapshots(foldedFavorites: foldedFavorites)
        let filterRawValue = drinkFilter.rawValue
        searchCancelFlag?.cancel()
        let cancelFlag = SearchCancelFlag()
        searchCancelFlag = cancelFlag
        let computed = await Task.detached(priority: .userInitiated) {
            Self.computeTypedDrinks(
                query: query,
                customRows: customs,
                favoriteSet: favorites,
                foldedFavoriteSet: foldedFavorites,
                boost: boost,
                foldedBoost: foldedBoost,
                filterRawValue: filterRawValue,
                shouldCancel: { cancelFlag.isCancelled }
            )
        }.value
        guard generation == searchGeneration, query == trimmedQuery else { return }
        typedDrinks = pickerDrinks(from: computed.rows)
        typedHadMatchesBeforeFilter = computed.hadMatchesBeforeFilter
        typedResultsQuery = query
        typedInputsSignature = inputsSignature
        pendingSearchQuery = nil
    }

    /// The typed-search computation (Patch 238), off-main:
    /// the same pipeline as before — tiered FTS5 drink
    /// search for bundled rows (Patch 115, favorites/boost
    /// riding the engine), folded substring filter for
    /// customs (Patch 206 W3-9), custom-hides-bundled dedupe
    /// (Patch 91.1), then favorites-first / boost / stable
    /// partition (Patch 206 F154) — with the Patch 238 caps
    /// (see `DrinkPickerLimits`). Patch 283 (reversing
    /// Patch 121): the active filter applies here too,
    /// BEFORE the display cap, so Favorites/Custom matches
    /// past the first 100 ranked rows are backfilled instead
    /// of lost; All returns plain alphabetical order. Also
    /// reports whether anything matched before filtering,
    /// for the filter-aware empty state.
    private nonisolated static func computeTypedDrinks(
        query: String,
        customRows: [ResolvedDrinkRow],
        favoriteSet: Set<String>,
        foldedFavoriteSet: Set<String>,
        boost: [String: Int],
        foldedBoost: [String: Int],
        filterRawValue: String,
        shouldCancel: (@Sendable () -> Bool)? = nil
    ) -> (rows: [ResolvedDrinkRow], hadMatchesBeforeFilter: Bool) {
        let filter = FoodSearchFilter(rawValue: filterRawValue) ?? .smart
        let searched = DrinkCatalog.searchDrinks(query, favorites: favoriteSet, boost: boost, shouldCancel: shouldCancel)
        let q = foldedSearchText(query)
        let matchingCustoms = customRows.filter { row in
            let haystack = row.name + " " + row.kind + " " + (row.brand ?? "") + " " + (row.category ?? "")
            return q.isEmpty ? haystack.lowercased().contains(query.lowercased()) : foldedSearchText(haystack).contains(q)
        }
        // Patch 280 (D4): matching customs lead, never buried
        // past the display cap behind bundled rows.
        let rows: [ResolvedDrinkRow] = matchingCustoms + searched.prefix(DrinkPickerLimits.typedEngineRows).map { drink in
            resolvedBundledDrink(
                rowid: drink.rowid,
                name: drink.name,
                defaultOz: drink.amountOz,
                category: drink.category,
                brand: drink.brand,
                foldedName: drink.foldedName,
                foldedFavoriteSet: foldedFavoriteSet
            )
        }
        // Dedupe (Patch 91.1): a custom hides the catalogue
        // row of the same name; duplicate customs collapse
        // to the first in list order. Patch 283: only a
        // custom that PASSES the active filter hides its
        // bundled twin (the idle computation's rule) — an
        // unstarred custom must not hide a starred bundled
        // row from the Favorites filter.
        // Patch 511: folded dedupe keys, matching the idle
        // list and duplicate validation ("Café" == "Cafe");
        // empty fold falls back to the lowercased name.
        let customNames = Set(
            rows
                .filter { $0.isCustom && filter.passesDrink(name: $0.name, isCustom: true, favorites: favoriteSet) }
                .map { $0.foldedName.isEmpty ? $0.name.lowercased() : $0.foldedName }
        )
        let deduped: [ResolvedDrinkRow]
        if customNames.isEmpty {
            deduped = rows
        } else {
            var seenCustomNames: Set<String> = []
            deduped = rows.filter { row in
                let key = row.foldedName.isEmpty ? row.name.lowercased() : row.foldedName
                if row.isCustom {
                    guard !seenCustomNames.contains(key) else { return false }
                    seenCustomNames.insert(key)
                    return true
                }
                return !customNames.contains(key)
            }
        }
        // Patch 283: the active filter, before the cap.
        // Smart/All pass everything; All then sorts plain
        // alphabetical (Patch 280 D22) and caps, with no
        // favorites/boost partition.
        let hadMatchesBeforeFilter = !deduped.isEmpty
        let filtered = deduped.filter {
            filter.passesDrink(name: $0.name, isCustom: $0.isCustom, favorites: favoriteSet)
        }
        if filter == .all {
            let alphabetical = filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return (Array(alphabetical.prefix(DrinkPickerLimits.typedDisplayedRows)), hadMatchesBeforeFilter)
        }
        // Partition (Patch 206 F154 / 206.5): starred rows
        // (boost desc, then pre-sort offset), then unstarred
        // boosted rows (boost desc, then offset), then the
        // rest in engine order — then the Patch 238 display
        // cap.
        var starred: [(offset: Int, row: ResolvedDrinkRow, boost: Int)] = []
        var boosted: [(offset: Int, row: ResolvedDrinkRow, boost: Int)] = []
        var rest: [ResolvedDrinkRow] = []
        for (offset, row) in filtered.enumerated() {
            let rowBoost = foldedBoost[row.foldedName] ?? 0
            if row.isStarred {
                starred.append((offset: offset, row: row, boost: rowBoost))
            } else if rowBoost > 0 {
                boosted.append((offset: offset, row: row, boost: rowBoost))
            } else {
                rest.append(row)
            }
        }
        func headOrder(
            _ lhs: (offset: Int, row: ResolvedDrinkRow, boost: Int),
            _ rhs: (offset: Int, row: ResolvedDrinkRow, boost: Int)
        ) -> Bool {
            if lhs.boost != rhs.boost { return lhs.boost > rhs.boost }
            return lhs.offset < rhs.offset
        }
        let ordered = starred.sorted(by: headOrder).map(\.row)
            + boosted.sorted(by: headOrder).map(\.row)
            + rest
        return (Array(ordered.prefix(DrinkPickerLimits.typedDisplayedRows)), hadMatchesBeforeFilter)
    }

    /// The drink-picker filter control (Patch 117): the same
    /// Menu as the food menu's `filterControl`, duplicated
    /// locally — the food control is private to its view, and
    /// this picker needs its own binding. Same labels, icons,
    /// type, and colour. Patch 283 (reversing Patch 121,
    /// F58): hosted by the browse header AND the Results
    /// header, so it stays visible while typing.
    private var drinkFilterControl: some View {
        Menu {
            Picker("Filter", selection: $drinkFilter) {
                ForEach(FoodSearchFilter.allCases, id: \.self) { option in
                    Label(option.label, systemImage: option.systemImage).tag(option)
                }
            }
        } label: {
            HStack(spacing: PlatonLayout.gapRow) {
                Text(drinkFilter.label)
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: PlatonLayout.glyphChevron, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Filter beverages")
    }

    /// "Results" header (Patch 117): the shared section
    /// header; Patch 370 — no `topPadding`, the parent
    /// stack's uniform `gap` separates it. Patch 283
    /// (reversing
    /// Patch 121, F58): the filter Menu is back on this
    /// header at the trailing edge, because the active
    /// filter now applies to typed results — it must stay
    /// visible while typing, including over the empty state.
    private var drinkResultsHeader: some View {
        PlatonSectionHeader(title: "Results") {
            drinkFilterControl
        }
    }

    /// Browse-list header row (Patch 121, F58): the filter
    /// control at the trailing edge, with NO title — the idle
    /// picker keeps its decided no-headers look (Patch 76,
    /// H-26: the "Quick picks" head is a decided removal), so
    /// the row is only the control, right-aligned. It renders
    /// while the search box is empty, the moment the picker
    /// opens. (Veto-flagged placement: a title-less trailing
    /// row, rather than a titled section header.)
    private var drinkBrowseHeader: some View {
        HStack {
            Spacer()
            drinkFilterControl
        }
    }

    /// "Create custom drink" row (Patch 121, F57): the drink
    /// mirror of the food sheet's `createCustomRow` (Patch
    /// 120.1) — same 26px gradient circle + accent label on a
    /// surface card. The food row is private to its view, so
    /// this is a local duplicate (flagged duplication — the
    /// two rows must stay in step by hand). It opens the empty
    /// create form (`onCreateCustomDrink` → `.newDrink`,
    /// which takes no prefill — the drink form always opens
    /// empty). It renders at the bottom of typed results and
    /// in the typed no-match empty state only — never on the
    /// idle list (user rule, reaffirmed Dec 13, 2026; Patch
    /// 206.4 removed the Patch 206 F189 idle-list and
    /// filtered-empty instances). Patch 128 (user verdict, Dec 10,
    /// 2026): the "+ Create custom drink" button is removed,
    /// so this row is the single affordance in the empty
    /// state; the `centered` variant centers the circle +
    /// label group like the removed pill's centered label,
    /// and both instances render centered (Patch 128
    /// centered the empty state only; Patch 128.2 centers
    /// the results-bottom instance too, per the user's
    /// "center it everywhere" verdict).
    private func createCustomDrinkRow(centered: Bool = false) -> some View {
        Button {
            onCreateCustomDrink()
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
                        .font(.system(size: PlatonType.sub, weight: .bold))
                        .foregroundStyle(PlatonColor.buttonInk)
                }
                Text("Create custom drink")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.accent)
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.cardPadV)
            .frame(minHeight: 44)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    /// In-list section label for the picker (Patch 117;
    /// Patch 206 F222: the shared `PlatonSectionHeader`).
    /// Its built-in bottom gap adds to the list spacing —
    /// veto-flagged geometry delta.
    private func drinkSectionHeader(_ title: String) -> some View {
        PlatonSectionHeader(title: title)
    }

    /// Patch 535: the drink picker's proper empty state —
    /// title, one plain line, and one action pill. A typed
    /// search names the unmatched search and offers Clear
    /// search (query only; the existing `onChange(of: query)`
    /// schedule runs exactly as for a manual clear, so empty
    /// and results still never co-show). When the active
    /// Favorites/Custom filter hid every match (Patch 283),
    /// the title names the filter instead of claiming no
    /// beverage matched, and the pill is "Show all results"
    /// (one tap back to Smart, which passes every match in
    /// ranked order; the filter change reruns the typed
    /// search, backfilling the full list — the old
    /// clear-filter button, folded into the pill). Idle
    /// (no query) the filter hid every browse row, so the
    /// title/message say which list is empty and there is
    /// no pill — the search field and filter control above
    /// are already the way out. Drinks are bundled-only, so
    /// no "search online" is promised; the create-custom
    /// row below stays the add-custom path.
    private var emptyDrinkTitle: String {
        if trimmedQuery.isEmpty {
            switch drinkFilter {
            case .favorites: return "No favorite beverages yet"
            case .custom: return "No custom beverages yet"
            case .smart, .all: return "No beverages to show yet"
            }
        }
        switch drinkFilter {
        case .favorites where typedDrinksAreFilterHidden:
            return "No favorite beverages match that search"
        case .custom where typedDrinksAreFilterHidden:
            return "No custom beverages match that search"
        default:
            return "No beverages match \"\(trimmedQuery)\""
        }
    }

    private var emptyDrinkMessage: String {
        if trimmedQuery.isEmpty {
            switch drinkFilter {
            case .favorites:
                return "Tap the star on any beverage to save it here."
            case .custom:
                return "Custom drinks you create will show up here."
            case .smart, .all:
                // Patch 279 (QA D28): never a blank empty state.
                return "Search above, or create a custom drink."
            }
        }
        return typedDrinksAreFilterHidden
            ? "Show all results to see every match."
            : "Check the spelling, or try fewer words."
    }

    private var emptyDrinkActionTitle: String? {
        if trimmedQuery.isEmpty { return nil }
        return typedDrinksAreFilterHidden ? "Show all results" : "Clear search"
    }

    /// One picker row (Patch 117): extracted so the Previously
    /// Logged / Other Results sections share the exact row
    /// construction the flat list used. `.foodrow` rows stack
    /// at 10pt (D-04); Lazy (Patch 93.1, H1): rows build as
    /// scrolled — the LazyVStacks below preserve that.
    private func drinkRow(_ row: PickerDrink) -> some View {
        DrinkRowView(
            name: row.name,
            defaultOz: row.defaultOz,
            isCustom: row.isCustom,
            drink: row.drink,
            isStarred: row.isStarred,
            subtitle: row.subtitle,
            onStar: { toggleStar(row.name) },
            onRequestDelete: { drink in
                // Immediate delete (Patch 76, H-24; arm removed
                // Patch 91.3): tapping the Delete block deletes
                // at once, with no confirmation — the reference
                // has no dialog.
                modelContext.delete(drink)
                modelContext.platonSaveChecked()
            },
            onOpenDetail: { onOpenDrink(row.name, row.defaultOz, row.isCustom, row.category, row.brand) }
        )
    }

    /// The picker list, sectioned while searching (Patch 117,
    /// F54 drinks parity). Reads a single `visibleDrinks`
    /// evaluation (Patch 238: a cheap read of the precomputed
    /// capped lists, so the empty check, the sections, and
    /// the rows all read the same rows). Idle (no query): the
    /// flat list, no sections, no section header — exactly as
    /// before (the browse filter row renders in the body,
    /// outside this list); while the catalogue/idle slice is
    /// still loading and nothing is shown yet, a spinner
    /// stands in instead of a false empty note. Searching:
    /// Previously Logged first (when any), then Other Results
    /// (heading only when the first section is present), else
    /// — only once the search has settled — the empty note
    /// when nothing matches; a pending search with no
    /// previous results to keep on screen shows the spinner,
    /// never a premature no-match. Patch 121 (F57): the
    /// create-custom row closes the typed list, after both
    /// sections.
    private var drinkResultsList: some View {
        let drinks = visibleDrinks
        let logged = previouslyLoggedDrinkNames
        // Patch 141 (W3-F9): folded-name partition, one row per
        // folded name in Previously Logged. Folded matching
        // alone cannot stop the flood — every one of the 632
        // bundled "Kombucha" rows folds to the same name, so
        // matching on the folded name would still put all of
        // them on top. The first row per folded name (the
        // favorites-first search order's best variant) takes
        // the top section; the remaining same-name rows fall
        // to Other Results, in search order. Idle (no query):
        // no sections, as before.
        var prev: [PickerDrink] = []
        var rest: [PickerDrink] = []
        var seenLoggedNames: Set<String> = []
        for row in drinks {
            // Patch 219: the row already carries its folded
            // name (Patch 206.5 stamp) — folding again here
            // re-folded every idle catalogue name per redraw.
            let folded = row.foldedName
            // Patch 283: under All the typed list is one plain
            // alphabetical list, so the Previously Logged /
            // Other Results partition dissolves (every row
            // falls to `rest`, no section headers).
            if drinkFilter != .all, !trimmedQuery.isEmpty, !folded.isEmpty, logged.contains(folded), seenLoggedNames.insert(folded).inserted {
                prev.append(row)
            } else {
                rest.append(row)
            }
        }
        // Patch 238: loading states. Idle with no list yet
        // (catalogue load / first idle slice in flight, or a
        // filter change away from an empty list) and a
        // pending typed search with no previous results both
        // show the spinner; a pending search WITH previous
        // results keeps them on screen below.
        let isIdleLoading = trimmedQuery.isEmpty && drinks.isEmpty && idleDrinksKey != idleKey
        return Group {
            if isIdleLoading || (isTypedSearchPending && drinks.isEmpty) {
                drinkLoadingSpinner
            } else if drinks.isEmpty {
                // Patch 121 (F58): the idle list is filtered,
                // so an empty idle list means the filter hid
                // every row — the browse note, not the search
                // note. Patch 283: a typed empty list is a
                // settled search (pending searches and reruns
                // take the spinner branch above) that either
                // genuinely matched nothing or matched only
                // rows the active filter hides —
                // the Patch 535 empty state tells the two
                // apart and its pill covers the second.
                // Patch 130 (F62): the empty-state create row
                // lives here now (moved from the body, where it
                // sat below this list in the old scrolling
                // VStack): same gate (typed search, no matches
                // — the row never shows while the search box is
                // empty), same single `visibleDrinks` evaluation
                // (`drinks.isEmpty` here — the body's duplicate
                // evaluation is gone), same centered row opening
                // the empty form, separated from the note by
                // this VStack's uniform `gap` (Patch 370: the
                // row carries no top padding of its own). The
                // Patch 128 / 121
                // history of this row lives on
                // `createCustomDrinkRow`'s doc comment.
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Patch 535: proper empty state (see
                    // `emptyDrinkTitle`); its pill is Clear
                    // search, or Show all results when the
                    // filter hid every match.
                    PlatonEmptyState(
                        icon: trimmedQuery.isEmpty ? "drop" : "magnifyingglass",
                        title: emptyDrinkTitle,
                        message: emptyDrinkMessage,
                        actionTitle: emptyDrinkActionTitle,
                        action: {
                            if typedDrinksAreFilterHidden {
                                drinkFilter = .smart
                            } else {
                                query = ""
                            }
                        }
                    )
                    // Patch 206.4 (user verdict, Dec 13, 2026):
                    // the create row shows only after a search —
                    // typed no-match here, bottom of typed
                    // results below. Patch 206 (F189) also put
                    // it in every empty state and atop the idle
                    // list; both are removed, restoring the
                    // pre-206 gate.
                    if !trimmedQuery.isEmpty {
                        createCustomDrinkRow(centered: true)
                    }
                }
            } else if trimmedQuery.isEmpty {
                VStack(spacing: PlatonLayout.gapRow) {
                    ForEach(drinks) { row in
                        drinkRow(row)
                    }
                }
            } else {
                VStack(spacing: PlatonLayout.gapRow) {
                    if !prev.isEmpty {
                        drinkSectionHeader("Previously logged")
                        ForEach(prev) { row in
                            drinkRow(row)
                        }
                    }
                    if !rest.isEmpty {
                        if !prev.isEmpty {
                            drinkSectionHeader("Other results")
                        }
                        ForEach(rest) { row in
                            drinkRow(row)
                        }
                    }
                    // Patch 121 (F57): the create-custom row at
                    // the bottom of the typed results, after
                    // both sections — the drink mirror of the
                    // food sheet's bottom-of-list row.
                    createCustomDrinkRow(centered: true)
                }
            }
        }
    }

    /// Patch 238: the picker's loading spinner (catalogue
    /// load / pending search with nothing to show yet).
    /// `SwiftUI.`-qualified: the app has its own
    /// `ProgressView` tab type.
    private var drinkLoadingSpinner: some View {
        HStack {
            Spacer()
            SwiftUI.ProgressView()
            Spacer()
        }
        .padding(.vertical, PlatonLayout.gap)
    }

    private func toggleStar(_ name: String) {
        favoriteNamesJSON = encodeFavoriteDrinkNames(toggleFavoriteDrinkName(favoriteNames, name: name))
    }

    var body: some View {
        // Shared `.sheet-top` chrome (Patch 158, W6-08:
        // `platonSheetTopChrome`, Patch 73 — the local
        // HydrationSheetTopBar is deleted); the back circle
        // here is the fix for the page's missing back control —
        // the page previously showed only the system chevron.
        // Title "Add beverage" matches the destination title this
        // replaces (v.126 L4596).
        VStack(spacing: 0) {
            // Patch 130 (F62): the search field + header are PINNED
            // above the scrolling list (food-picker composition).
            // Before, the field + header lived INSIDE this
            // ScrollView's content VStack, so the whole page
            // scrolled as one unit: the field scrolled off the
            // top, rows clipped half-sliced under the
            // background-less top bar, and the LazyVStack —
            // nested inside the VStack over the uncapped list —
            // left a blank hole mid-list that filled only as
            // further scrolling forced more layout passes
            // (video, Dec 10, 2026: "coffee"). Now only the list
            // scrolls, and the LazyVStacks are the ScrollView's
            // direct content (via the transparent Group), as on
            // the food picker. At-rest geometry is unchanged:
            // the pinned block carries the old content top
            // margin, and the scroll contentMargins below carry
            // the old gap + side margin + bottom clearance.
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Placeholder per the reference ("Search
                // beverages"). The magnifier is the accent blue:
                // the shared search field now defaults to the
                // link-colored magnifier (Phase 1, D-09); the
                // explicit accent pass-through here is redundant
                // but harmless, and is left as-is.
                PlatonSearchField(placeholder: "Search beverages", text: $query, iconColor: PlatonColor.accent)

                // Single list (Patch 76, H-26): no section
                // headers when idle (the "Quick picks" head is a
                // decided removal). Patch 283 (reversing
                // Patch 121, F58): the filter control shows on
                // the idle browse list the moment the picker
                // opens (`drinkBrowseHeader`, control only, no
                // title) AND on the "Results" header while
                // searching, because the active filter applies
                // to typed results too.
                if trimmedQuery.isEmpty {
                    drinkBrowseHeader
                } else {
                    drinkResultsHeader
                }
                // Patch 295: catalogue failure is named, not
                // passed off as the full list (see
                // DrinkCatalogueSnapshot.isFallback).
                if catalogue?.isFallback == true {
                    Text("The full drink list couldn't load, so only basic drinks are shown. Your custom drinks still work — try reopening the app.")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.danger)
                }
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, PlatonLayout.margin)
            ScrollView {
                // Patch 117: the sectioned list / empty note
                // (the list reads a single `visibleDrinks`
                // evaluation).
                drinkResultsList
            }
            // Scroll-content insets (Patch 130): the old inner
            // VStack's padding, carried as scrollable insets so
            // the at-rest layout is unchanged — gap above the
            // first row, side margin, bottom clearance.
            // `.contentMargins` is iOS 17+ (target 17.0); first
            // use in the codebase — see the companion.
            .contentMargins(.top, PlatonLayout.gap, for: .scrollContent)
            .contentMargins(.horizontal, PlatonLayout.margin, for: .scrollContent)
            .contentMargins(.bottom, PlatonLayout.bottomClearance, for: .scrollContent)
        }
        // Patch 158 (W6-08): the shared chrome paints the
        // glass field background, matching the Hydration root
        // and the other pushed pages.
        .platonSheetTopChrome(title: "Add beverage", onBack: { dismiss() }) { EmptyView() }
        // "+ Create custom drink" lives inside the scroll content
        // above (Patch 85) — the pinned footer never rendered on
        // a real iPhone.
        // Patch 238: catalogue load + idle slice, off-main.
        // The catalogue task publishes the cached snapshot
        // (instant after the first load); the idle task
        // recomputes only when its key changes.
        .task {
            guard catalogue == nil else { return }
            let snapshot = await DrinkCatalogueCache.shared.snapshot()
            guard !Task.isCancelled else { return }
            catalogue = snapshot
        }
        .task(id: idleKey) {
            await refreshIdleDrinks(key: idleKey)
        }
        // Patch 238: debounced typed search; input changes
        // under a typed query rerun it immediately.
        .onChange(of: query) { _, _ in
            scheduleTypedSearch()
        }
        .onChange(of: favoriteNamesJSON) { _, _ in
            rerunTypedSearchIfNeeded()
        }
        .onChange(of: customSignature) { _, _ in
            rerunTypedSearchIfNeeded()
        }
        .onChange(of: historySignature) { _, _ in
            rerunTypedSearchIfNeeded()
        }
        // Patch 283: a filter change under a typed query
        // reruns the search so the pre-cap filtering in
        // `computeTypedDrinks` backfills deeper matches; the
        // render-time filter in `visibleDrinks` already shows
        // the instant subset meanwhile. Idle recomputes via
        // `idleKey`, which already carries the filter.
        .onChange(of: drinkFilter) { _, _ in
            rerunTypedSearchIfNeeded()
        }
        .onAppear {
            // Returning from a pushed page: if a search was
            // pending when the page covered the picker, or
            // favorites/customs/history changed over there,
            // rerun now (previous results stay visible).
            guard !trimmedQuery.isEmpty else { return }
            if isTypedSearchPending || typedInputsSignature != currentTypedInputsSignature {
                pendingSearchQuery = nil
                rerunTypedSearchIfNeeded()
            }
        }
        .onDisappear {
            // A pushed page covers the picker (or it pops):
            // cancel pending search work and invalidate any
            // in-flight landing; `onAppear` reschedules if
            // the query still needs results.
            searchTask?.cancel()
            searchCancelFlag?.cancel()
        searchCancelFlag?.cancel()
            searchTask = nil
            pendingSearchQuery = nil
            searchGeneration += 1
        }
        // Patch 453: search Done pill (was missing here).
        .platonSearchDonePill()
    }
}

/// One drink row in the beverage picker (Patch 59, D-04–D-07,
/// D-26): the reference `.foodrow` — star, name, kind subline,
/// trailing amounts — no amount field, no Unit picker, no Log
/// pill. The subline is the catalogue category for bundled
/// drinks and the brand when set, else "Custom", for custom
/// drinks (Patch 76, H-22: the reference shows `bev.kind` on
/// every row; Patch 91.1 brand rule). The trailing shows
/// the existing amount twice, per the reference: 14/600 tabular
/// over 12/500 faint. Custom rows carry a swipe-to-reveal Delete
/// pill (Patch 91.1): the reference shows it unconditionally,
/// but the user directed the reveal — see the row body.
/// The row is built LOCALLY, not from the shared `PlatonCardRow`:
/// the shared row is the `.set-row` variant (radius 18, padding
/// 14/16, min-height 56, subtitle 14/500 muted, amber star),
/// which cannot express `.foodrow` (radius 18, padding
/// 11/12/11/8, subtitle 12/500 faint, link star) — the values
/// differ, so a shared-row call would render the wrong row.
/// Tapping the row (Patch 45) opens the drink detail page, where
/// the amount and unit are edited before anything is logged —
/// the old tap-to-log-and-return behaviour is gone. A legacy
/// custom drink with a non-positive default opens the detail
/// page with an empty amount instead of logging 0 oz (the row
/// says so below, as before).
private struct DrinkRowView: View {
    var name: String
    var defaultOz: Double
    var isCustom: Bool
    var drink: CustomDrink?
    var isStarred: Bool
    /// Kind subline: the catalogue category for bundled drinks,
    /// the brand when set, else "Custom", for custom drinks.
    var subtitle: String? = nil
    var onStar: () -> Void
    var onRequestDelete: (CustomDrink) -> Void
    var onOpenDetail: () -> Void

    /// Swipe-reveal state (Patch 91.1): mirrors HydrationRow —
    /// the Delete slot is collapsed at rest and opens on a
    /// horizontal-dominant drag. Single animation path (Patch
    /// 91): every `isDeleteOpen` change runs inside
    /// `withAnimation`; there is no `.animation(value:)` modifier.
    /// The drag itself is owned by the shared `SwipeRowHost`
    /// (Patch 110, F21) — no drag offset state lives here.
    @State private var isDeleteOpen = false
    @State private var isLeadingOpen = false

    /// Patch 534: full-swipe-left Delete exists only where
    /// the Delete block does (custom rows); bundled rows
    /// never arm that side.
    private var fullSwipeDeleteAction: (() -> Void)? {
        guard isCustom, let drink else { return nil }
        return { onRequestDelete(drink) }
    }

    /// Delete slot width (Patch 91.4): the shared
    /// `PlatonLayout.swipeActionWidth` — the same Delete block as
    /// the main tab (user-directed, Dec 1, 2026), and the same
    /// width as every swipe-action button in the app.
    private let deleteWidth: CGFloat = PlatonLayout.swipeActionWidth

    /// Whether the drink has a usable default amount: invalid
    /// defaults open the detail page with an empty amount.
    private var logOz: Double? {
        guard defaultOz.isFinite, defaultOz > 0 else { return nil }
        return defaultOz
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // `.foodmain` (Patch 76, H-35): 10pt gap between the
            // text block and the meta block, 7pt vertical padding
            // on each stack (v.126 L775–776).
            // Swipe-to-reveal Delete (Patch 91.1, engine Patch
            // 110, F21): the content HStack and the Delete slot
            // are the shared `SwipeRowHost`'s content and actions,
            // mirroring HydrationRow (H-06 + Patch 91) — the slot
            // is zero-width at rest and grows only while dragging
            // or open, so the pill is never visible on load. The
            // reveal is a deliberate deviation: the reference
            // shows `.bev-del` on custom rows unconditionally
            // (v.126 L1106/L34462). Bundled rows have no slot at
            // all (`actionsWidth` 0), so a drag moves nothing —
            // the host still gates vertical drags for scrolling.
            // Patch 534: the shared swipe language — swipe
            // RIGHT reveals Star/Unstar (the row's existing
            // star toggle, on every row), swipe LEFT reveals
            // Delete (custom rows only, as before); a full
            // swipe either way fires that action.
            SwipeRowHost(
                actionsWidth: isCustom && drink != nil ? deleteWidth : 0,
                layout: .growSlot,
                settleRule: .hydration,
                settleDuration: 0.2,
                settleDelay: 0.05,
                cornerRadius: PlatonLayout.radiusS,
                isOpen: $isDeleteOpen,
                leadingActionsWidth: deleteWidth,
                isLeadingOpen: $isLeadingOpen,
                leadingActions: AnyView(
                    Color.clear
                        .overlay(alignment: .leading) {
                            PlatonSwipeActionButton(
                                title: isStarred ? "Unstar" : "Star",
                                systemImage: isStarred ? "star.slash" : "star.fill",
                                width: deleteWidth
                            ) {
                                isLeadingOpen = false
                                onStar()
                            }
                            .disabled(!isLeadingOpen)
                            .accessibilityLabel(isStarred ? "Unstar \(name)" : "Star \(name)")
                        }
                        .clipped()
                        .onTapGesture {
                            if isLeadingOpen {
                                withAnimation(PlatonMotion.spring) { isLeadingOpen = false }
                            }
                        }
                ),
                onFullSwipeLeading: onStar,
                onFullSwipeTrailing: fullSwipeDeleteAction
            ) {
                HStack(spacing: 10) {
                    // `.favbtn`: 44×44 hit area (Patch 206, W3-11); starred = link color,
                    // unstarred = surface-3. Glyph size unchanged
                    // (20pt — the `.foodrow` favbtn glyph size has no
                    // reference value; §10 gap, not changed).
                    Button(action: onStar) {
                        Image(systemName: isStarred ? "star.fill" : "star")
                            .font(.system(size: PlatonLayout.tileStandardGlyph))
                            .foregroundStyle(isStarred ? PlatonColor.accent : PlatonColor.surface3)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel(isStarred ? "Unstar \(name)" : "Star \(name)")
                    VStack(alignment: .leading, spacing: 1) {
                        // Patch 295: cap wrapping — long
                        // catalogue names ran 3–4 lines and
                        // squeezed the trailing amount.
                        Text(name)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(2)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: PlatonType.footnote, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 7)
                    // Trailing amount (Patch 91.1/91.4): the Delete
                    // pill no longer shares this stack — it lives in
                    // the swipe-reveal slot beside the content
                    // HStack. Single amount only (Patch 91.4,
                    // user-directed — the reference doubles it, but
                    // both lines read the same value). 8pt trailing
                    // clearance (Patch 91.4, assistant-chosen):
                    // the amount previously sat flush on the row's
                    // trailing edge and read as cropped.
                    Text("\(hydrationOzDisplayText(defaultOz)) oz")
                        .font(.system(size: PlatonType.sub, weight: .semibold).monospacedDigit())
                        .foregroundStyle(PlatonColor.text)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.vertical, 7)
                }
                .padding(.top, 11)
                .padding(.bottom, 11)
                .padding(.leading, 8)
                .padding(.trailing, 8)
                // Surface fill (was the outer row's background):
                // the host clips to the row shape, so the fill
                // must live on the content.
                .background(PlatonColor.surface)
                .contentShape(Rectangle())
                .onTapGesture {
                    // Tap-when-open closes the reveal instead of
                    // opening the detail page (mirrors HydrationRow):
                    // the only way to reach the detail page is tapping
                    // a closed row.
                    if isDeleteOpen || isLeadingOpen {
                        withAnimation(PlatonMotion.spring) {
                            isDeleteOpen = false
                            isLeadingOpen = false
                        }
                    } else {
                        onOpenDetail()
                    }
                }
                .accessibilityHint("Swipe right to star or unstar, swipe left to delete")
            } actions: {
                // Delete slot (Patch 91.1; block rebuilt Patch
                // 91.3): zero width at rest, so the content beside
                // it is full-width; it grows to the 76pt slot only
                // while dragging or open (mirrors HydrationRow,
                // H-06). The block is the SAME Delete block as the
                // main tab's swipe Delete (user-directed, Dec 1,
                // 2026, correcting the 91.2 reading): trash icon
                // over the label, salmon `deleteFill` fill, white
                // ink, full row height, clipped to the row shape.
                // Tapping deletes IMMEDIATELY (H-24) — the
                // two-step arm from Patches 59/91.1 is gone; the
                // picker/log arm inconsistency is unified. The
                // reveal stays a deliberate deviation: the
                // reference shows `.bev-del` on custom rows
                // unconditionally (v.126 L1106/L34462). The host
                // sets this view's frame; no width modifier here.
                if isCustom, let drink {
                    Color.clear
                        .overlay(alignment: .trailing) {
                            // The one Delete block (Patch 91.7):
                            // the shared `PlatonSwipeDeleteButton`,
                            // mirroring HydrationRow exactly,
                            // including the Patch 91.4 fixed-width
                            // slide-in: the button keeps its full
                            // slot width and the composite
                            // `.clipped()` below trims it to the
                            // live slot width, so the icon/label
                            // never squeeze mid-drag.
                            PlatonSwipeDeleteButton(width: deleteWidth, action: { onRequestDelete(drink) })
                            .disabled(!isDeleteOpen)
                            .accessibilityLabel("Delete \(name)")
                        }
                        .clipped()
                }
            }
            if logOz == nil {
                // Patch 93.4: the old wording claimed the drink
                // "cannot be logged" — false. Tapping the row
                // opens the detail page, where typing an amount
                // logs it. Only the default is unusable.
                Text("This drink has no usable default amount. Tap it and type an amount to log it, or delete it and create it again with an amount greater than 0.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.danger)
            }
        }
    }
}

/// Daily-goal editor as a centered dialog (Patch 45): the
/// reference shows it floating over a dimmed tab, with an X to
/// close — not a pushed page. Save behaviour (Patch 76, H-29):
/// the reference accepts 1–1000 oz with no error element;
/// invalid input refocuses the field instead of saving.
/// Patch 142 (F104): an invalid Save ALSO shows the range
/// message below the field, so the refocus is no longer
/// silent, and the dialog carries the Patch 105 floating
/// Done pill (see `goalDonePill`).
private struct HydrationGoalDialog: View {
    var profile: Profile
    var onDismiss: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var goalText: String = ""
    @FocusState private var goalFieldFocused: Bool
    /// Patch 142 (F104): shown by an invalid Save, alongside
    /// the refocus, instead of the silent refocus alone.
    /// Cleared when the typed text changes.
    @State private var showsGoalRangeError = false

    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the keyboard's height
    /// against this dialog's full-tab overlay frame, and
    /// whether the keyboard is up; visibility/lift is driven
    /// by keyboard-up, never by the lift (the container
    /// shrinks to the keyboard's top edge in sheet flows, so
    /// the steady-state overlap reads zero).
    @State private var dialogKeyboardHeight: CGFloat = 0
    @State private var isDialogKeyboardUp = false

    /// The dialog's lift: HALF the reported keyboard height.
    /// The dialog is centered in the tab, so lifting by the
    /// full keyboard height would push the card's header off
    /// the top of small phones; half the height re-centers the
    /// card in the visible space above the keyboard, with the
    /// Save button clearing the keyboard's top edge. Same
    /// 0.5pt threshold Patch 104.3 uses. Device-only check:
    /// whether the card sits well on a small phone (see the
    /// fix log).
    private var dialogKeyboardLift: CGFloat {
        dialogKeyboardHeight > 0.5 ? dialogKeyboardHeight / 2 : 0
    }

    /// Patch 142 (F104): the floating Done pill's lift — the
    /// FULL reported keyboard height, the Patch 105 pattern
    /// the beverage and new-drink pages use, not
    /// the dialog card's half-height lift above. The pill is
    /// an overlay on the full-tab frame, so the full height
    /// puts it directly above the keyboard, with the same
    /// 0.5pt threshold Patch 104.3 uses.
    private var dialogDonePillLift: CGFloat {
        dialogKeyboardHeight > 0.5 ? dialogKeyboardHeight : 0
    }

    /// The floating Done pill (Patch 142, F104; Patch 206
    /// F169: the shared `PlatonDonePill`). The
    /// goal field binds the view's focus state, so the pill
    /// clears it; it never saves. Shown only while the
    /// keyboard is up, by the overlay on the dialog's outer
    /// frame below. No ScrollView is added: the Patch 105
    /// pattern in this file needs none — the pill is an
    /// overlay, and the dialog's content is one field plus
    /// Save — and the shared dialog carries no ScrollView.
    private var goalDonePill: some View {
        PlatonDonePill {
            goalFieldFocused = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// Reference bound (Patch 76, H-29): 1–1000 oz
    /// (`saveHydGoal`, v.126 L34546–34551). Fractional ounces
    /// at or above 1 stay allowed; cleanNumber displays them.
    /// Patch 206 (F188): the lower bound is `>= 1`, matching
    /// the dialog's own message and the CSV clamp — sub-1
    /// goals (including ones rounding to a stored 0) reject.
    private var goalValue: Double? {
        guard let value = Double(goalText.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite, value >= 1, value <= 1000 else { return nil }
        return value
    }

    var body: some View {
        ZStack {
            // Shared `.pop` dialog (Patch 59, D-21–D-25): card,
            // header, close control, backdrop scrim, and the Save
            // geometry all come from `PlatonPopDialog` /
            // `PlatonPopStartButtonStyle` — no hand-rolled card,
            // backdrop color, or header. The shared dialog
            // carries no ScrollView, so the keyboard-lift
            // behavior of the old GeometryReader/ScrollView
            // centering is gone; Save visibility above the
            // keyboard on small phones, and keyboard dismissal
            // with no scroll view to drag, are device-only
            // checks (see fix log).
            PlatonPopDialog(
                title: "Daily goal",
                subtitle: "How much you aim to drink each day",
                onClose: onDismiss
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    // Goal field container: surface-2,
                    // radiusMD, card padding, 16pt top margin;
                    // unit muted 16/600.
                    HStack(spacing: PlatonLayout.gapRow) {
                        Spacer()
                        // Patch 206 (F227): the shared numeric
                        // field replaces the local 34pt wt-field
                        // input — veto-flagged size change.
                        PlatonPInput(placeholder: "128", text: $goalText, width: 140)
                            .focused($goalFieldFocused)
                        Text("oz")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        Spacer()
                    }
                    .padding(PlatonLayout.cardPadH)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
                    .padding(.top, PlatonLayout.cardPadH)
                    .onChange(of: goalText) { _, _ in showsGoalRangeError = false }
                    // Patch 142 (F104): the range message an
                    // invalid Save shows, instead of silently
                    // refocusing. Exact wording, shown only
                    // after an invalid Save until the text
                    // changes. Same sub size + danger ink as
                    // the file's other inline message.
                    if showsGoalRangeError {
                        Text("Enter a goal between 1 and 1000 oz")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.danger)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.top, PlatonLayout.gap)
                    }
                    Button("Save goal") {
                        if let value = goalValue {
                            // Reference rounds to 1 decimal
                            // (`saveHydGoal`: Math.round(v*10)/10).
                            profile.hydrationGoalOz = (value * 10).rounded() / 10
                            if modelContext.platonSaveChecked() {
                                onDismiss()
                            }
                        } else {
                            // Invalid input: show the range
                            // message (Patch 142, F104) AND
                            // refocus the field (Patch 76,
                            // H-29/H-31). Select-all has no
                            // SwiftUI API and is not
                            // replicated — flagged in the fix log.
                            showsGoalRangeError = true
                            goalFieldFocused = true
                        }
                    }
                    .platonPopStart()
                    .padding(.top, PlatonLayout.cardPadV)
                }
            }
            // Patch 105: lift the WHOLE dialog — card and scrim
            // together — while the keyboard is up, by half the
            // keyboard's height (see `dialogKeyboardLift`):
            // the full height would push the header off small
            // phones. Patch 142 (F104) adds the floating Done
            // pill as an overlay on the outer frame below —
            // it sits above the keyboard, clear of the lifted
            // card — without changing this lift. The scrim's
            // bottom band rides behind the keyboard, which is
            // taller than the lift. No toolbar of any kind —
            // the Patch 91.7 ban stands; the dialog has no
            // ScrollView, so dismissal is scrim tap, the close
            // control, Save, or the Done pill. The offset sits
            // on the dialog only, never on the outer ZStack:
            // the reader's host must not move, or the measured
            // overlap would chase its own lift.
            .offset(y: isDialogKeyboardUp ? -dialogKeyboardLift : 0)
            // Patch 105: the lift animates with a fixed 0.25s
            // ease-out, matching Patch 104.3.
            .animation(PlatonMotion.keyboard, value: dialogKeyboardLift)
        }
        // Patch 105: the keyboard's height against this
        // dialog's full-tab overlay frame and whether the
        // keyboard is up at all, reported by
        // `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption.
        .background(KeyboardOverlapReader(overlap: $dialogKeyboardHeight, isKeyboardUp: $isDialogKeyboardUp))
        // Patch 142 (F104): the floating Done pill, following
        // the Patch 105 pattern in this file exactly — it
        // exists only while the keyboard is up, sits directly
        // above the keyboard (the reported overlap plus a 12pt
        // gap, with the page margin on the side), and carries
        // the fixed 0.25s ease-out of Patch 104.3. Only the
        // Done pill floats: the in-flow Save stays in the card.
        // `.offset` (not padding) carries the lift, so only
        // the pill's own rect is tappable — the scrim beneath
        // keeps its tap-to-dismiss. No toolbar of any kind —
        // the Patch 91.7 ban stands.
        .overlay(alignment: .bottom) {
            if isDialogKeyboardUp {
                HStack {
                    Spacer()
                    goalDonePill
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(dialogDonePillLift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
                .animation(PlatonMotion.keyboard, value: dialogDonePillLift)
            }
        }
        .onAppear {
            goalText = profile.hydrationGoalOz.cleanNumber
            // Reference focuses + selects the input after 60ms
            // (`openHydGoalPop`, v.126 L34540+).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { goalFieldFocused = true }
        }
    }
}

/// Custom-drink creation, pushed from the beverage picker in the
/// same stack (was a sheet stacked over the picker sheet). Back
/// closes unconditionally (Patch 76, H-24): the reference create
/// handler has no draft check. Create stores the drink and opens
/// its detail page (Patch 76, H-32), via `onCreated`.
/// Rename ONE logged drink entry (Patch 99): the entry-only
/// rename for catalog drinks (and custom drinks whose
/// definition no longer resolves). No definition is created
/// or edited, no other entry sharing the old name changes,
/// and the entry's amount and time are untouched — only its
/// stored name. The write runs in the parent (the surviving
/// root view, Patch 91.17 pattern); this page only collects
/// the name. Patch 206 (W3-6): the favorite star is NOT
/// migrated — it stays on the original drink.
/// Pushed page: the back circle is Cancel (writes nothing).
private struct RenameDrinkEntryPage: View {
    var currentName: String
    var onSaved: (String) -> Void

    @State private var nameText: String

    init(currentName: String, onSaved: @escaping (String) -> Void) {
        self.currentName = currentName
        self.onSaved = onSaved
        _nameText = State(initialValue: currentName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Patch 206 (F227): shared text input (the old
            // `platonField()` now carries the same geometry).
            PlatonTextInput(placeholder: "Drink name", text: $nameText)
            Text("Only this logged entry is renamed. Other entries with the old name keep it, and no drink definition is changed.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            if nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Patch 295: say why Save is disabled.
                Text("Enter a name to save.")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.danger)
            }
            Button("Save changes") {
                onSaved(nameText.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            .platonPrimary()
            .disabled(nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Spacer()
        }
        .padding(PlatonLayout.margin)
        .platonSheetTopChrome(title: "Rename drink")
    }
}

private struct NewDrinkPage: View {
    @Query(sort: \CustomDrink.name) private var allCustomDrinks: [CustomDrink]
    @State private var validationMessage: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    /// Favorites store (Patch 91.16): the same AppStorage key
    /// the detail page and picker use. A rename migrates the
    /// star from the old name to the new one at the same save —
    /// see the edit branch below. This in-form write is the
    /// fallback (Patch 91.17): the parent's onSaved handler
    /// re-runs the migration from the surviving root view.
    @AppStorage("platonFavoriteDrinkNames") private var favoriteNamesJSON = "[]"

    @State private var newDrinkName = ""
    @State private var newDrinkAmount = ""
    @State private var newDrinkUnit = "oz"
    /// Optional brand (Patch 91.1): shown in place of "Custom"
    /// wherever the drink's kind renders. Never required, never
    /// validated — blank stays nil.
    @State private var newDrinkBrand = ""
    /// Patch 206 (F187): edit-mode prefill text, for the
    /// untouched-save exact-value check.
    @State private var prefilledAmountText = ""
    /// Focus-first validation (Patch 76, H-34): the reference
    /// focuses the offending field instead of showing an error
    /// element. No error text, no disabled state.
    @FocusState private var nameFocused: Bool
    @FocusState private var amountFocused: Bool
    /// Patch 206 (W3-7): the Brand field's focus, so the Done
    /// pill can dismiss its keyboard too.
    @FocusState private var brandFocused: Bool

    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var isNewDrinkKeyboardUp = false

    /// The floating pills' lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.

    /// Post-create navigation (Patch 76, H-32): the parent
    /// replaces this page in the path with the new drink's
    /// detail page. Nil only if a future caller presents this
    /// page without a path (then Create dismisses).
    var onCreated: ((String, Double) -> Void)? = nil

    /// Edit mode (Patch 91.2): the drink being edited, nil
    /// when creating. The edit surface reuses this form — no
    /// second form exists. The reference has no
    /// drink-definition editing; every edit-mode string is
    /// assistant-chosen (flagged): top-bar "Edit drink", hero
    /// "Edit drink", button "Save changes".
    var editingDrink: CustomDrink? = nil
    /// Edit-mode save (Patch 91.2): the parent pops this page
    /// and refreshes the detail page beneath. Nil in create
    /// mode. Reports (oldName, newName, amountOz) (Patch 91.17):
    /// the parent migrates the favorite star from the
    /// pre-mutation old name — the form captures it before
    /// mutating, so the parent never has to guess it from a
    /// re-evaluated destination closure.
    var onSaved: ((String, String, Double) -> Void)? = nil

    /// Edit mode: reusing this form to edit an existing
    /// definition (Patch 91.2).
    private var isEditing: Bool { editingDrink != nil }

    init(editingDrink: CustomDrink? = nil, onCreated: ((String, Double) -> Void)? = nil, onSaved: ((String, String, Double) -> Void)? = nil) {
        self.editingDrink = editingDrink
        self.onCreated = onCreated
        self.onSaved = onSaved
        // Prefill from the definition (edit mode only): the name
        // and brand verbatim, the amount in ounces with unit
        // "oz" — definitions store ounces only, so no other unit
        // is faithful (flagged). A non-positive default opens
        // empty, mirroring the detail page's onAppear.
        _newDrinkName = State(initialValue: editingDrink?.name ?? "")
        var prefilledAmount = ""
        if let oz = editingDrink?.defaultAmountOz, oz.isFinite, oz > 0 {
            // Patch 206 (F187): trim2String prefill, and the
            // exact stored value is kept on an untouched save
            // (see `saveNewDrink`).
            prefilledAmount = trim2String(oz)
        }
        _newDrinkAmount = State(initialValue: prefilledAmount)
        _prefilledAmountText = State(initialValue: prefilledAmount)
        _newDrinkUnit = State(initialValue: "oz")
        _newDrinkBrand = State(initialValue: editingDrink?.brand?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }

    /// Reference unit order (Patch 76, H-16): `DRINK_UNIT_ORDER`
    /// (v.126 L34211). The value string stays "cups".
    private let units = ["oz", "fl oz", "ml", "cups", "L"]

    var body: some View {
        // Shared `.sheet-top` chrome (Patch 158, W6-08:
        // `platonSheetTopChrome`, Patch 73 — the local
        // HydrationSheetTopBar is deleted); the top-bar
        // title is "Custom drink" (v.126 L5345 `.sheet-title`,
        // Patch 76, H-33), while the hero below is "New drink"
        // (V-98). In edit mode (Patch 91.2) the title is "Edit
        // Drink" and the hero "Edit drink" (assistant-chosen,
        // flagged). Back closes unconditionally (H-24).
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: PlatonLayout.gap) {
                    // `.dname` hero + `.dbrand` subline (Patch 67,
                    // V-98): hero "New drink" (static HTML L5347),
                    // 20/700, −0.02em tracking, 22pt top margin;
                    // subline "It joins your beverage list for
                    // quick logging." (HTML L5348), 16/500 muted,
                    // 4pt below the hero.
                    VStack(alignment: .leading, spacing: 4) {
                        Text(isEditing ? "Edit drink" : "New drink")
                            .font(.system(size: PlatonType.title2, weight: .bold))
                            .tracking(PlatonType.trackingValue)
                            .foregroundStyle(PlatonColor.text)
                        Text(validationMessage ?? (isEditing ? "Update the name, amount, or brand for this drink." : "It joins your beverage list for quick logging."))
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 15)
                    // `.prow` "Name" label row (Patch 67, V-98):
                    // label "Name" + `.pinput` field (HTML
                    // L5349–5352), matching the detail page's
                    // D-14 row construction. The field values stay:
                    // 180pt, left-aligned, padding 10/12,
                    // surface-2, radius 10, link 16/700. The
                    // glass `PlatonCard` wrapper is gone: the
                    // reference rows are standalone `.prow`
                    // surface rows, not children of a glass card.
                    HStack(spacing: PlatonLayout.gap) {
                        Text("Name")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        // Placeholder text is the reference's
                        // "e.g. Lemon water" (V-98).
                        // Patch 206 (F227): shared text input;
                        // geometry/ink follow the component
                        // (veto-flagged vs the old local field).
                        PlatonTextInput(placeholder: "e.g. Lemon water", text: $newDrinkName)
                            .frame(width: 180)
                            .focused($nameFocused)
                    }
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                    // `.prow` "Brand" label row (Patch 91.1):
                    // mirrors the Name row construction exactly
                    // (label + 180pt field). Optional: no
                    // validation — blank saves as nil (focus
                    // tracked since Patch 206, W3-7). Placeholder
                    // "e.g. PepsiCo" is assistant-chosen (flagged):
                    // no reference value exists for this field.
                    HStack(spacing: PlatonLayout.gap) {
                        Text("Brand")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        PlatonTextInput(placeholder: "e.g. PepsiCo", text: $newDrinkBrand)
                            .frame(width: 180)
                            .focused($brandFocused)
                    }
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                    // Amount row (Patch 67, V-99): the `.prow`
                    // container + "Amount" label live inside
                    // `HydrationAmountUnitRow`; placeholder "12"
                    // (HTML L5355). The row reconverts on unit
                    // change (Patch 76, H-15) and carries no
                    // chevron (H-20); its unit set is the
                    // reference order (H-16).
                    HydrationAmountUnitRow(amountText: $newDrinkAmount, unit: $newDrinkUnit, amountPlaceholder: "12", units: units, amountFocused: $amountFocused)
                newDrinkSaveButton
                    // Patch 105: the button stays in the
                    // layout, invisible and untappable,
                    // while the keyboard is up, so the
                    // content size never jumps; the floating
                    // copy above the keyboard is the live
                    // one. No disabled state exists on this
                    // form (H-34 focus-first validation), so
                    // the keyboard-up hide is the only
                    // `.disabled` call here.
                    .disabled(isNewDrinkKeyboardUp)
                    .opacity(isNewDrinkKeyboardUp ? 0 : 1)
                    .accessibilityHidden(isNewDrinkKeyboardUp)
                // `.logwrap` (Patch 76, H-21): Patch 370 — the
                // stack's uniform `gap` separates the button;
                // no top padding of its own, as on the detail
                // page.
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        }
        .platonSheetTopChrome(title: isEditing ? "Edit drink" : "Custom drink", onBack: { dismiss() }) { EmptyView() }
        // Patch 105: the keyboard's overlap with this page and
        // whether the keyboard is up at all, reported by
        // `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption. Visibility is driven
        // by keyboard-up (see `isNewDrinkKeyboardUp`): the
        // container shrinks to the keyboard's top edge, so the
        // overlap alone reads zero once the keyboard settles.
        // The shared chrome above hides the system navigation
        // bar (Patch 158, W6-08). No keyboard
        // Done toolbar (Patch 91.7, user-directed): the keyboard
        // dismisses by scroll-drag, tapping another field, the
        // back circle, or the Create/Save button.
        // Patch 105: the floating copy of the Create/Save
        // button plus the Done pill, offset to sit directly
        // above the keyboard — the reported overlap plus a 12pt
        // gap — with the page margin on the sides. Both exist
        // only while the keyboard is up; with the keyboard down
        // the in-flow button is the only one. `.offset` (not
        // padding) carries the lift, so only the buttons' own
        // rects are tappable. No toolbar of any kind — the
        // Patch 91.7 ban stands. Short-content note: this page
        // is short, so on taller viewports the in-flow button
        // may already sit above the keyboard; the floating copy
        // still appears while typing, for one consistent rule.
        .keyboardFloating(isKeyboardUp: $isNewDrinkKeyboardUp) { lift in
            if isNewDrinkKeyboardUp {
                HStack(alignment: .bottom, spacing: 10) {
                    newDrinkSaveButton
                    newDrinkDonePill
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(lift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
                // Patch 252: lift animation scoped to the floating
                // button(s) — container-level animation (Patch 104.3/105)
                // cross-faded scroll content while the keyboard settled,
                // ghosting/duplicating rows and the in-flow button
                // (user videos Dec 15, 2026; same root as Patch 129).
                .animation(PlatonMotion.keyboard, value: lift)
            }
        }
    }
    /// The Create/Save action (Patch 105): the in-flow
    /// button's action, extracted verbatim into a method so
    /// the in-flow copy and the floating copy share it
    /// exactly — focus-first validation (H-34), edit-mode
    /// mutation with the favorites-star migration, and
    /// create-mode insert plus post-create navigation.
    private func saveNewDrink() {
        // Focus-first validation (Patch 76, H-34):
        // the reference create handler focuses the
        // name field when empty and the portion field
        // for a bad quantity — no error element, no
        // disabled state, no duplicate rejection.
        // Edit mode (Patch 91.2) validates the same
        // way: renaming onto an existing name is
        // allowed (H-34 stands); the picker dedupe
        // decides what lists.
        let trimmedName = newDrinkName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Patch 280 (N6/D6): duplicate/validation actually runs,
        // with a plain message — duplicates were saved then
        // hidden by picker dedupe.
        let otherNames = allCustomDrinks.filter { $0 !== editingDrink }.map(\.name)
        if let error = customDrinkValidationError(name: trimmedName, amountText: newDrinkAmount, existingNames: otherNames, unit: newDrinkUnit) {
            validationMessage = error
            if trimmedName.isEmpty || error.contains("already exists") { nameFocused = true } else { amountFocused = true }
            return
        }
        validationMessage = nil
        guard !trimmedName.isEmpty else {
            nameFocused = true
            return
        }
        guard let parsedOz = hydrationLogOunces(typedAmountText: newDrinkAmount, defaultOz: 0, unit: newDrinkUnit) else {
            amountFocused = true
            return
        }
        // Patch 206 (F187): an untouched edit-mode amount
        // keeps the exact stored default — a rename-only save
        // never rewrites it from the rounded prefill.
        let amountOz: Double
        if let drink = editingDrink, newDrinkUnit == "oz",
           newDrinkAmount.trimmingCharacters(in: .whitespacesAndNewlines) == prefilledAmountText,
           drink.defaultAmountOz.isFinite, drink.defaultAmountOz > 0,
           drink.defaultAmountOz <= hydrationMaxAmountOz {
            amountOz = drink.defaultAmountOz
        } else {
            amountOz = parsedOz
        }
        // Brand is optional (Patch 91.1): trimmed,
        // blank saves as nil, never an error.
        let trimmedBrand = newDrinkBrand.trimmingCharacters(in: .whitespacesAndNewlines)
        if let drink = editingDrink {
            // Edit mode (Patch 91.2): mutate the
            // existing definition — never insert a
            // duplicate, never change custom to
            // bundled or vice versa. The parent pops
            // this page and refreshes the detail
            // beneath; no dismiss here, mirroring the
            // create flow's path replacement.
            // Rename (Patch 91.16): capture the old
            // name BEFORE mutating — the favorites
            // store is name-keyed, so the star must
            // migrate from the old name to the new
            // one at this same save, or the renamed
            // drink silently unstars in the picker.
            // `migrateFavoriteDrinkName` no-ops when
            // the old name was not starred or the
            // name did not change. This in-form write
            // is the FALLBACK (Patch 91.17): the
            // parent's onSaved handler re-runs the
            // same migration from this surviving
            // root view, because the phone disproved
            // that this write alone reaches the
            // kept-alive detail page in the
            // logged-entry flow. A second run is a
            // no-op; the old name is also reported
            // through onSaved so the parent migrates
            // from the exact pre-mutation value.
            let oldName = drink.name
            drink.name = trimmedName
            drink.defaultAmountOz = amountOz
            drink.brand = trimmedBrand.isEmpty ? nil : trimmedBrand
            guard modelContext.platonSaveChecked() else { return }
            favoriteNamesJSON = encodeFavoriteDrinkNames(migrateFavoriteDrinkName(decodeFavoriteDrinkNames(favoriteNamesJSON), from: oldName, to: trimmedName))
            if let onSaved {
                onSaved(oldName, trimmedName, amountOz)
            } else {
                dismiss()
            }
        } else {
            modelContext.insert(CustomDrink(name: trimmedName, defaultAmountOz: amountOz, brand: trimmedBrand.isEmpty ? nil : trimmedBrand))
            guard modelContext.platonSaveChecked() else { return }
            // Post-create navigation (H-32): the path
            // replacement IS the navigation — calling
            // dismiss() as well would pop the detail
            // page the replacement opens.
            if let onCreated {
                onCreated(trimmedName, amountOz)
            } else {
                dismiss()
            }
        }
    }

    /// The Create/Save button (Patch 105): the label,
    /// action, and styling, shared verbatim between the
    /// in-flow copy and the floating copy. No disabled
    /// state (H-34); the in-flow copy adds the
    /// keyboard-up hide per copy.
    private var newDrinkSaveButton: some View {
        Button(isEditing ? "Save changes" : "Create drink") {
            saveNewDrink()
        }
        .platonPrimary()
    }

    /// The floating Done pill (Patch 105; Patch 206 F169:
    /// shared `PlatonDonePill`, W3-7: clears Name, Amount,
    /// AND Brand focus); it never saves.
    private var newDrinkDonePill: some View {
        PlatonDonePill {
            nameFocused = false
            amountFocused = false
            brandFocused = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

}

// MARK: - Pure helpers (unit-tested in NutritionHydrationTests.swift)

/// The date a drink log is stamped with: the selected day
/// combined with the current time of day. HydrationEntry carries
/// a single date field (no separate logged-at timestamp), so the
/// entry date is the selected day at "now" o'clock.
func hydrationLogDate(for date: Date) -> Date {
    let calendar = Calendar.current
    let day = calendar.startOfDay(for: date)
    let now = Date()
    let time = calendar.dateComponents([.hour, .minute, .second], from: now)
    return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day) ?? now
}


/// The amount in ounces a drink-row Log would insert, or nil when the
/// amount is not positive. A typed amount (non-nil text) is parsed
/// and converted from its unit; invalid, zero, or negative text
/// never falls back to the default. With no typed amount, the
/// drink's default is used only when it is itself positive, so a
/// legacy custom drink with a 0/negative default can never be
/// logged by tapping Log untouched.
/// Patch 206 (F144): the largest drink amount that may be
/// logged or stored as a default — 10,000 oz (~295 L), far
/// beyond any real drink, so a pasted or fat-fingered
/// many-digit amount can never be logged (or reach a
/// conversion that traps). Validation rejects above this;
/// nothing already stored is rewritten.
let hydrationMaxAmountOz: Double = 10_000

func hydrationLogOunces(typedAmountText: String?, defaultOz: Double, unit: String) -> Double? {
    if let typedAmountText {
        let text = typedAmountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Double(text), amount.isFinite, amount > 0 else { return nil }
        let converted = hydrationAmountInOz(amount, unit: unit)
        guard converted.isFinite, converted > 0, converted <= hydrationMaxAmountOz else { return nil }
        return converted
    }
    guard defaultOz.isFinite, defaultOz > 0, defaultOz <= hydrationMaxAmountOz else { return nil }
    return defaultOz
}

/// Converts one amount in `unit` to ounces, using the shared
/// `PlatonConversion.mlPerFluidOunce` token (UN-3). The logged-entry
/// editor and `hydrationLogOunces` both route through this helper,
/// so the ml factor cannot drift between them. Units are the
/// reference `DRINK_UNIT_ORDER` (Patch 76, H-16): oz, fl oz (both
/// 1×), ml, cups (8×), L (33.8140227× — the reference literal,
/// v.126 L34209; no shared token exists for it).
func hydrationAmountInOz(_ amount: Double, unit: String) -> Double {
    switch unit {
    case "ml": return amount / PlatonConversion.mlPerFluidOunce
    case "cups": return amount * 8
    case "L": return amount * 33.8140227
    default: return amount
    }
}

/// Inverse of `hydrationAmountInOz` (Patch 76, H-15): converts an
/// ounce value into `unit` so a unit change on the detail page
/// reconverts the displayed number instead of reinterpreting it
/// (the reference `d2Unit` change handler, v.126 L34495–34500).
/// Unknown units fall through unchanged, as in `hydrationAmountInOz`.
func hydrationAmountFromOz(_ ounces: Double, unit: String) -> Double {
    switch unit {
    case "ml": return ounces * PlatonConversion.mlPerFluidOunce
    case "cups": return ounces / 8
    case "L": return ounces / 33.8140227
    default: return ounces
    }
}

/// Patch 142 (F106): display text for a logged amount in
/// ounces. Surface-local on purpose — `cleanNumber` in
/// Design.swift is NOT touched (gated behind the separate
/// Patch 178.2), so this helper lives in this file only and
/// is used only at the amount-display sites in this file. Values
/// of 1 oz or more read exactly as `cleanNumber` (whole
/// numbers bare, otherwise one decimal); values under 1 oz
/// read with two decimals, so a logged 1 ml (0.0338 oz)
/// reads "0.03", never "0.0". Display only: storage stays
/// ounces and reconversion is untouched. Non-finite values
/// read "—", like `cleanNumber`. Patch 206 (F187): editable
/// prefills use `trim2String` and an untouched save writes
/// the exact stored value (see `BeverageDetailPage`), so a
/// save never writes a rounded value.
func hydrationOzDisplayText(_ oz: Double) -> String {
    guard oz.isFinite else { return "—" }
    if oz > 0, oz < 1 { return String(format: "%.2f", oz) }
    return oz.cleanNumber
}

/// Reference `trim2` (v.126 L31780): plain string
/// ("354.88", "12"). File scope (Patch 93.4.1): used by
/// both `BeverageDetailPage` and `HydrationAmountUnitRow`,
/// so it cannot be a private method of one view.
/// Patch 206 (F144, W3-10): trap-guarded like `cleanNumber`
/// (a ~19-digit typed amount trapped in `Int(...)` on a unit
/// switch; non-finite reads the inert "—"), and small
/// values keep ~3 significant figures instead of rounding
/// to 2 decimals — 1 ml switched to oz reads "0.0338", not
/// "0.03", and a sub-0.005 value never zeroes out and
/// destroys the typed amount. Values ≥ 1 keep the exact
/// 2-decimal reference form.
func trim2String(_ value: Double) -> String {
    guard value.isFinite else { return "—" }
    if value == 0 { return "0" }
    let magnitude = abs(value)
    let decimals = magnitude >= 1 ? 2 : min(8, max(2, Int(ceil(-log10(magnitude))) + 3))
    var text = String(format: "%.*f", decimals, value)
    if text.contains(".") {
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
    }
    return text
}

/// Whether the logged-entry editor holds unsaved changes
/// (UM-18): the typed amount, converted from its unit,
/// differs from the stored ounces by more than the prefill
/// rounding (Patch 206: `trim2String`, so a stored
/// 16.8999… oz reopens as "16.9" and must not count as
/// changed), or the text is non-empty but unparseable (a
/// typed-but-invalid draft is still worth guarding). A unit
/// change alone counts when it changes the converted value.
/// `unit` is the picker's current value; the editor always
/// reopens at "oz".
func hydrationEditHasUnsavedChanges(amountText: String, unit: String, storedAmountOz: Double) -> Bool {
    let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == trim2String(storedAmountOz) && unit == "oz" { return false }
    guard let amount = Double(trimmed), amount.isFinite, amount > 0 else { return !trimmed.isEmpty }
    return abs(hydrationAmountInOz(amount, unit: unit) - storedAmountOz) > 0.0005
}

/// Whether the goal editor holds unsaved changes (UM-18): the
/// typed goal differs from the stored goal beyond display
/// rounding, or the text is non-empty but unparseable.
func hydrationGoalHasUnsavedChanges(goalText: String, storedGoalOz: Double) -> Bool {
    let trimmed = goalText.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == storedGoalOz.cleanNumber { return false }
    guard let value = Double(trimmed), value.isFinite else { return !trimmed.isEmpty }
    return abs(value - storedGoalOz) > 0.0005
}

/// Whether the custom-drink form holds a draft Back would
/// discard (UM-18): any field typed, or a non-default unit
/// picked.
func newDrinkHasUnsavedChanges(name: String, amountText: String, unit: String) -> Bool {
    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || !amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || unit != "oz"
}

/// Whether `name` duplicates an existing custom-drink name,
/// comparing trimmed and case-insensitively. A blank name is never
/// a duplicate (it fails the non-empty check separately).
func isDuplicateCustomDrinkName(_ name: String, existingNames: [String]) -> Bool {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return false }
    // Patch 280: folded match (Café == cafe), like starring.
    return existingNames.contains { drinkNamesMatchFolded($0, name) }
}

/// Validation message for custom-drink creation, or nil when the
/// form is valid: trimmed non-empty name, no duplicate name (against
/// custom drinks and, when supplied, bundled drinks — a custom
/// "Water" would otherwise collide with the bundled row of the
/// same name), and a finite default amount greater than 0 in the
/// picked unit. `bundledNames` and `unit` default for existing
/// callers (including tests), which pass neither.
func customDrinkValidationError(name: String, amountText: String, existingNames: [String], bundledNames: [String] = [], unit: String = "oz") -> String? {
    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "Enter a drink name."
    }
    if isDuplicateCustomDrinkName(name, existingNames: existingNames) {
        return "A custom drink with that name already exists."
    }
    if isDuplicateCustomDrinkName(name, existingNames: bundledNames) {
        return "That name is already used by a bundled drink."
    }
    guard let amountOz = hydrationLogOunces(typedAmountText: amountText, defaultOz: 0, unit: unit) else {
        return "Enter a default amount greater than 0."
    }
    guard amountOz.isFinite, amountOz > 0, amountOz <= hydrationMaxAmountOz else {
        return "Enter a default amount greater than 0."
    }
    return nil
}
