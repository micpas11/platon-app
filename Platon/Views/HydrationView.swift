import SwiftUI
import SwiftData
import UIKit

/// One entry of `beverages.json`, the single source for the drink
/// catalogue. The JSON shape is an array of objects with `name`,
/// `defaultAmountOz`, `unit` (all "oz" in the bundled file), and
/// `category` (the subline shown under the name, e.g. "Water").
/// The bundled file holds the ten reference default drinks
/// (Patch 76 restores the five removed by Patch 46): anything
/// beyond those, people create themselves as custom drinks. No
/// personal-plan drinks are in the file: every name is a
/// generic drink.
struct BeverageCatalogEntry: Decodable {
    var name: String
    var defaultAmountOz: Double
    var unit: String
    var category: String?
}

/// Decodes the bundled `beverages.json` catalogue into
/// (name, amountOz, category) triples, keeping only entries whose
/// unit is ounces with a non-empty name and a positive default
/// amount. Returns [] when the data does not decode, so the
/// caller can fall back.
func beverageCatalogEntries(from data: Data) -> [(name: String, amountOz: Double, category: String?)] {
    guard let decoded = try? JSONDecoder().decode([BeverageCatalogEntry].self, from: data) else {
        return []
    }
    return decoded
        .filter { $0.unit.lowercased() == "oz" && !$0.name.isEmpty && $0.defaultAmountOz > 0 }
        .map { (name: $0.name, amountOz: $0.defaultAmountOz, category: $0.category) }
}

private enum BeverageCatalog {
    /// Loads `beverages.json` from the bundle. Falls back to the
    /// hard-coded list (the same ten reference defaults) only when the
    /// resource is missing, undecodable, or yields no usable entries.
    /// The JSON values are truth when loadable.
    static func load() -> [(name: String, amountOz: Double, category: String?)] {
        if let url = Bundle.main.url(forResource: "beverages", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            let loaded = beverageCatalogEntries(from: data)
            if !loaded.isEmpty { return loaded }
        }
        return fallbackBundledDrinks
    }
}

/// Fallback drink list (the same ten reference defaults as
/// `beverages.json`), used only when `beverages.json` cannot be
/// loaded or decoded.
private let fallbackBundledDrinks: [(name: String, amountOz: Double, category: String?)] = [
    ("Water bottle", 10, "Water"),
    ("Water", 12, "Water"),
    ("Sparkling water", 12, "Water"),
    ("Coffee", 8, "Coffee"),
    ("Tea", 8, "Tea"),
    ("Soda", 12, "Soda"),
    ("Juice", 8, "Juice"),
    ("Milk", 8, "Milk"),
    ("Sports drink", 20, "Sports drink"),
    ("Protein shake", 12, "Shake"),
]

/// Millilitres-per-fluid-ounce lives in the single shared token
/// `PlatonConversion.mlPerFluidOunce` (Design.swift, UN-3) — no
/// local copy, so the ml factor cannot drift between files.

/// Bundled generic drinks (not the user's personal plan drinks),
/// loaded from `beverages.json` with the fallback above.
private let bundledDrinks: [(name: String, amountOz: Double, category: String?)] = BeverageCatalog.load()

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

/// Toggles one drink name in the favorite list: starring adds it
/// (once), unstarring removes every occurrence.
func toggleFavoriteDrinkName(_ names: [String], name: String) -> [String] {
    if names.contains(name) {
        return names.filter { $0 != name }
    }
    return names + [name]
}

/// Destinations inside the Hydration tab's single NavigationStack.
/// The beverage picker, drink detail page, and custom-drink form
/// are all pushes — no stacked sheets. The goal editor is NOT a
/// destination: it is a centered dialog over the tab (Patch 45,
/// matching the reference), presented from the goal pill.
private enum HydrationPage: Hashable {
    case beverages(date: Date)
    case logDrink(name: String, defaultOz: Double, isCustom: Bool, date: Date, category: String?)
    case editEntry(PersistentIdentifier)
    case newDrink
}

/// Patch 59: the Hydration-local color/type enums (`HydrationColor` /
/// `HydrationType`, Patch 57/58) are deleted — every value now comes
/// from the shared `PlatonColor` / `PlatonType` tokens, which carry
/// the identical v.126 values (verified literal-for-literal at
/// migration). The goal pill uses `PlatonType.caption` (11) + bold;
/// 12pt elements use `PlatonType.footnote`. `--link` was never
/// duplicated: link-colored elements keep using `PlatonColor.accent`.

/// Large-title appearance (Patch 57): the reference title is 26pt
/// bold slate-ink (`h1.greeting`: 26px, weight 700, `--text`), but
/// the system large title renders 34pt black. There is no
/// per-view SwiftUI API for the large-title font, so the size and
/// color go through the appearance proxy, applied on appear and
/// restored verbatim on disappear. Only `largeTitleTextAttributes`
/// are touched, and Hydration is the app's only `.large` title
/// (every other title in the app is `.inline`), so no other view
/// can observe the change. Previous attributes are saved once and
/// restored exactly.
private enum HydrationLargeTitleAppearance {
    private static var savedAttributes: [NSAttributedString.Key: Any]?
    private static var didSave = false

    static func apply() {
        let appearance = UINavigationBar.appearance()
        if !didSave {
            savedAttributes = appearance.largeTitleTextAttributes
            didSave = true
        }
        appearance.largeTitleTextAttributes = [
            .font: UIFont.systemFont(ofSize: 26, weight: .bold),
            .foregroundColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.933, green: 0.965, blue: 1.0, alpha: 1)
                    : UIColor(red: 0.055, green: 0.165, blue: 0.278, alpha: 1)
            },
            // h1.greeting letter-spacing -0.022em at 26px.
            .kern: -0.57,
        ]
    }

    static func restore() {
        UINavigationBar.appearance().largeTitleTextAttributes = savedAttributes ?? [:]
        savedAttributes = nil
        didSave = false
    }
}

struct HydrationView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \HydrationEntry.date) private var allEntries: [HydrationEntry]

    @State private var selectedDate = Date()
    @State private var drinksExpanded = false
    @State private var path: [HydrationPage] = []
    /// Goal-editor dialog (Patch 45): a centered dialog over the
    /// tab, matching the reference — not a pushed page.
    @State private var showingGoalDialog = false

    private var profile: Profile? { profiles.first }
    private var goalOz: Double { profile?.hydrationGoalOz ?? 128 }

    private var dayEntries: [HydrationEntry] {
        allEntries.filter { $0.date.isSameDay(as: selectedDate) }
    }

    private var totalOz: Double { dayEntries.reduce(0) { $0 + $1.amountOz } }
    private var ozToGo: Double { max(0, goalOz - totalOz) }

    /// "Today" wording is used only when the displayed day is today.
    private var isToday: Bool { selectedDate.isSameDay(as: Date()) }

    /// Whether the displayed day is yesterday: the first (and
    /// only) past day the pager can reach (Patch 76, H-08).
    private var isYesterday: Bool {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return false }
        return selectedDate.isSameDay(as: yesterday)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Day-swipe region (Patch 76, H-09): the swipe
                    // gesture lives on this wrapper — pager + hero
                    // only — so a swipe starting on a logged-drink
                    // row belongs to the row, as in the reference
                    // (touch handlers exempt `.food` rows).
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        dayPager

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
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack {
                                Text(relativeDayLabel)
                                    .font(.system(size: PlatonType.body, weight: .bold))
                                    .tracking(-0.24)
                                    .foregroundStyle(PlatonColor.text)
                                Spacer()
                                // Reference form (Patch 45): a LIGHT
                                // pill with blue text — not the solid
                                // blue pill this was. Opens the goal
                                // dialog (an overlay, not a push).
                                // Exact `.hyd-goal-btn` values (Patch
                                // 58, from the v.126 code): 11px/700,
                                // padding 4px 9px, radius 99px,
                                // min-height 32px, `--link-soft`
                                // fill, `--link` text, no
                                // letter-spacing.
                                Button { showingGoalDialog = true } label: {
                                    Text("Goal \(goalOz.cleanNumber) oz/day · Edit")
                                        .font(.system(size: PlatonType.caption, weight: .bold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .frame(minHeight: 32)
                                        .background(PlatonColor.linkSoft)
                                        .foregroundStyle(PlatonColor.accent)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            HStack(alignment: .lastTextBaseline, spacing: 4) {
                                Text("\(totalOz.cleanNumber)")
                                    .font(.system(size: PlatonType.hero, weight: .bold).monospacedDigit())
                                    .tracking(-0.68)
                                    .foregroundStyle(PlatonColor.text)
                                Text("oz")
                                    .font(.system(size: PlatonType.sub, weight: .semibold))
                                    .tracking(-0.28)
                                    .foregroundStyle(PlatonColor.muted)
                            }
                            .padding(.top, 12)
                            // Goal subline (Patch 76, H-07):
                            // `refreshHydration` (v.126 L34283+):
                            // at/over goal "Goal reached · …",
                            // under goal "of … oz goal · … oz to go".
                            Group {
                                if totalOz >= goalOz, totalOz - goalOz > 0 {
                                    Text("Goal reached · \((totalOz - goalOz).cleanNumber) oz over \(goalOz.cleanNumber) oz goal")
                                } else if totalOz >= goalOz {
                                    Text("Goal reached · \(goalOz.cleanNumber) oz goal")
                                } else {
                                    Text("of \(goalOz.cleanNumber) oz goal · \(ozToGo.cleanNumber) oz to go")
                                }
                            }
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.top, 6)
                            // Fill rule (v.126 code): aqua, volt once
                            // the goal is reached (`.bar i.hyd.goal`).
                            PlatonBar(value: totalOz, topOfRange: goalOz, fillColor: totalOz >= goalOz ? PlatonColor.volt : PlatonColor.aqua, height: 10)
                                .padding(.top, 16)
                            HStack {
                                Text("0 oz")
                                    .font(.system(size: PlatonType.caption, weight: .semibold))
                                    .foregroundStyle(PlatonColor.faint)
                                Spacer()
                                Text("\(goalOz.cleanNumber) oz goal")
                                    .font(.system(size: PlatonType.caption, weight: .semibold))
                                    .foregroundStyle(PlatonColor.faint)
                            }
                            .padding(.top, 8)
                        }
                    }
                    }
                    .frame(maxWidth: .infinity)
                    .simultaneousGesture(daySwipeGesture)

                    // Drinks log, collapsed by default. Header row
                    // (reference form): "Drinks" + count + chevron
                    // toggles the list; the white circle "+" beside
                    // it is a SIBLING button (not nested in the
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
                            HStack(spacing: 8) {
                                Button {
                                    drinksExpanded.toggle()
                                } label: {
                                    HStack(spacing: 8) {
                                        Text("Drinks")
                                            .font(.system(size: PlatonType.body, weight: .bold))
                                            .tracking(-0.24)
                                            .foregroundStyle(PlatonColor.text)
                                        Image(systemName: drinksExpanded ? "chevron.up" : "chevron.down")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(PlatonColor.faint)
                                        Spacer()
                                    }
                                }
                                .buttonStyle(.plain)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Button { path.append(.beverages(date: selectedDate)) } label: {
                                    ZStack {
                                        Circle()
                                            .fill(PlatonColor.surfaceSecondary)
                                            .frame(width: 36, height: 36)
                                            .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                                        Image(systemName: "plus")
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                            .foregroundStyle(PlatonColor.accent)
                                    }
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Add a drink")
                            }

                            if drinksExpanded {
                                if dayEntries.isEmpty {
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
                                    Text("No drinks logged yet.\nTap + to add your first beverage.")
                                        .font(.system(size: PlatonType.sub, weight: .medium))
                                        .foregroundStyle(PlatonColor.faint)
                                        .multilineTextAlignment(.center)
                                        .lineSpacing(4)
                                        .frame(maxWidth: .infinity)
                                    // `.drink-empty-note` padding:
                                    // 20px top, 8px sides, 10px bottom.
                                    .padding(.top, 20)
                                    .padding(.horizontal, 8)
                                    .padding(.bottom, 10)
                                } else {
                                    VStack(spacing: 9) {
                                        ForEach(dayEntries) { entry in
                                            HydrationRow(
                                                entry: entry,
                                                onTap: {
                                                    path.append(.editEntry(entry.persistentModelID))
                                                },
                                                onRequestDelete: {
                                                    // Delete is
                                                    // immediate (Patch
                                                    // 76, H-24): the
                                                    // reference
                                                    // deletes with no
                                                    // confirmation.
                                                    modelContext.delete(entry)
                                                    try? modelContext.save()
                                                }
                                            )
                                        }
                                    }
                                }
                                // Reference count line (Patch 45): at
                                // the BOTTOM of the expanded card, not
                                // in the header.
                                Text(dayEntries.count == 1 ? "1 drink logged" : "\(dayEntries.count) drinks logged")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.faint)
                                    .padding(.top, 14)
                            }
                        }
                    }

                    // The Drinks log is the single log for the day:
                    // tap-to-edit, swipe delete. (A second "Log"
                    // section listing the same entries was removed:
                    // the prototype has one log, collapsible here.)
                    // Custom drinks are managed inside beverage search
                    // (create + two-tap delete in the single list
                    // there), not as a section on this tab.
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            .navigationTitle("Hydration")
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                // Collapsed by default whenever the tab is opened
                // (same reset the Workout and Nutrition roots use):
                // returning from a pushed page re-collapses the
                // Drinks log instead of leaving it expanded.
                drinksExpanded = false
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
                        onCreateCustomDrink: { path.append(.newDrink) },
                        onOpenDrink: { name, oz, isCustom, category in
                            path.append(.logDrink(name: name, defaultOz: oz, isCustom: isCustom, date: date, category: category))
                        }
                    )
                case .logDrink(let name, let oz, let isCustom, let date, let category):
                    BeverageDetailPage(
                        drinkName: name,
                        defaultOz: oz,
                        isCustom: isCustom,
                        date: date,
                        goalOz: goalOz,
                        category: category,
                        onLogged: { path.removeAll() }
                    )
                case .editEntry(let id):
                    if let entry = allEntries.first(where: { $0.persistentModelID == id }) {
                        BeverageDetailPage(
                            drinkName: entry.drinkName,
                            defaultOz: entry.amountOz,
                            isCustom: entry.isCustomDrink,
                            date: entry.date,
                            goalOz: goalOz,
                            category: bundledDrinks.first(where: { $0.name == entry.drinkName })?.category,
                            entry: entry
                        )
                    } else {
                        // The entry was deleted while this page was
                        // in the stack: say so instead of showing a
                        // stale editor for a missing entry.
                        PlatonEmptyState(message: "This drink entry no longer exists.", systemImage: "drop")
                            .platonSheetTopChrome(title: "Edit drink")
                    }
                case .newDrink:
                    // Post-create navigation (Patch 76, H-32):
                    // creating a drink opens its detail page —
                    // the reference `createDrink` closes create
                    // and calls `openDrinkDetail(bev)`. The top
                    // of the path is replaced (the create page
                    // itself), so Back returns to the picker.
                    NewDrinkPage(onCreated: { name, amountOz in
                        guard !path.isEmpty else { return }
                        path[path.count - 1] = .logDrink(name: name, defaultOz: amountOz, isCustom: true, date: selectedDate, category: nil)
                    })
                }
            }
        }
        // Large-title size/color (Patch 57): see
        // HydrationLargeTitleAppearance. Applied while this tab is
        // visible, restored on leaving it.
        .onAppear { HydrationLargeTitleAppearance.apply() }
        // Goal dialog (Patch 45): an overlay over the tab, not a
        // pushed destination — the reference shows it as a
        // centered dialog. Leaving the tab dismisses it.
        .overlay {
            if showingGoalDialog, let profile {
                HydrationGoalDialog(profile: profile) { showingGoalDialog = false }
            }
        }
        .onDisappear {
            showingGoalDialog = false
            HydrationLargeTitleAppearance.restore()
        }
    }

    /// Relative day label for the pager centre and the hero
    /// header: "Today" / "Yesterday" for the two pager days,
    /// otherwise the weekday name. Pure formatting of the
    /// existing selected date; no state change. (Patch 76, H-08:
    /// the pager holds exactly yesterday + today, so no
    /// "Tomorrow" state exists; the reference `relLabel` keeps
    /// "2 days ago"/weekday fallbacks for other surfaces.)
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

    private var dayPager: some View {
        HStack {
            Button { moveDay(by: -1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surface)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            // Reference (v.126 L6727–6728): prev is disabled at
            // the first panel (yesterday). Dimmed to match the
            // next chevron's today treatment.
            .disabled(isYesterday)
            .opacity(isYesterday ? 0.4 : 1)
            Spacer()
            // Centre label (Patch 76, H-08): the reference
            // `.dlabel` is not tappable — plain text, no jump
            // to today.
            VStack(spacing: 1) {
                Text(relativeDayLabel)
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .tracking(-0.16)
                    .foregroundStyle(PlatonColor.text)
                Text(shortDayDate)
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .foregroundStyle(PlatonColor.faint)
            }
            Spacer()
            Button { moveDay(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isToday ? PlatonColor.faint : PlatonColor.text)
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surface)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            // Reference (v.126 L6727–6728): next is disabled at
            // the last panel (today). Dimmed only in appearance
            // before; now disabled as well.
            .disabled(isToday)
            .opacity(isToday ? 0.4 : 1)
        }
    }

    /// Day pager (Patch 76, H-08): exactly two days — yesterday
    /// and today (v.126 L6691: `hydDates = [yesterday, today]`,
    /// opening on today). `moveDay` clamps to that range; there
    /// is no "Tomorrow" state.
    private func moveDay(by offset: Int) {
        guard let moved = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) else { return }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: moved)).day ?? 0
        guard (-1...0).contains(days) else { return }
        selectedDate = moved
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
/// `revealedDeleteWidth` (the reference `.swipe .food` covers
/// the full width at rest and translates by `DRINK_SWIPE_W = 76`
/// only while swiping). The old UM-12 reserved-slot design kept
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
/// closed row.
private struct HydrationRow: View {
    var entry: HydrationEntry
    var onTap: () -> Void
    /// Delete action (Patch 76, H-24): the row owns no dialog —
    /// tapping Delete deletes immediately (see the call site).
    var onRequestDelete: () -> Void

    @State private var isDeleteOpen = false
    @GestureState private var dragTranslation: CGFloat = 0

    private let deleteWidth: CGFloat = 76

    /// Width of the revealed Delete button: the open/closed state,
    /// blended with the live drag so the button tracks the finger.
    /// Never negative, never wider than the button itself.
    private var revealedDeleteWidth: CGFloat {
        let base = isDeleteOpen ? deleteWidth : 0
        return min(deleteWidth, max(0, base - dragTranslation))
    }

    var body: some View {
        // `.fs` / `.fp` margin-top 1px (v.126 L946/L949 — Patch
        // 67, V-92): both stacks below space their two lines by
        // 1pt, not 2pt. Nothing else on this row changes.
        HStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.drinkName)
                        .font(.system(size: PlatonType.body, weight: .medium))
                        .foregroundStyle(PlatonColor.text)
                        .lineLimit(1)
                    // Log time (user preference, Nov 30, 2026 — keep):
                    // the reference shows the drink kind here, but
                    // the user wants the time. Kept everywhere,
                    // including pushed pages.
                    Text(entry.date, style: .time)
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                }
                Spacer()
                // Reference form (Patch 45): the amount twice —
                // bold over grey — matching the picker rows.
                // Entries store ounces only, so both lines read
                // the same value, as on the picker rows.
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(entry.amountOz.cleanNumber) oz")
                        .font(.system(size: PlatonType.sub, weight: .semibold).monospacedDigit())
                        .foregroundStyle(PlatonColor.text)
                    Text("\(entry.amountOz.cleanNumber) oz")
                        .font(.system(size: PlatonType.footnote, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                }
            }
            .padding(.vertical, 13)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .onTapGesture {
                if isDeleteOpen {
                    withAnimation(.easeOut(duration: 0.2)) { isDeleteOpen = false }
                } else {
                    onTap()
                }
            }

            // Delete slot (Patch 76, H-06): zero width at rest,
            // so the content beside it is full-width; it grows to
            // the 76pt slot only while dragging or open, tracking
            // `revealedDeleteWidth`.
            Color.clear
                .frame(width: revealedDeleteWidth)
                .overlay(alignment: .trailing) {
                    // Reference Delete (Patch 45; Patch 76, H-12):
                    // trash icon over the label, stacked in the
                    // slot: 12pt/600 text, 3pt gap, white ink in
                    // both themes (`.swipe-act`, v.126 L983–989).
                    Button { onRequestDelete() } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "trash")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Text("Delete")
                                .font(.system(size: PlatonType.footnote, weight: .semibold))
                        }
                    }
                        .frame(width: revealedDeleteWidth)
                        .frame(maxHeight: .infinity)
                        .background(PlatonColor.danger)
                        .foregroundStyle(Color.white)
                        .clipped()
                        .disabled(!isDeleteOpen)
                }
                .onTapGesture {
                    // Tap-when-open closes (see header comment).
                    if isDeleteOpen {
                        withAnimation(.easeOut(duration: 0.2)) { isDeleteOpen = false }
                    }
                }
        }
        .background(PlatonColor.surfaceSolid, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .animation(.easeOut(duration: 0.2), value: isDeleteOpen)
        // Simultaneous (Patch 45): a plain `.gesture` lost to the
        // parent ScrollView's drag, so swiping a row scrolled the
        // tab and Delete never appeared — the reported "delete
        // doesn't exist". Recognizing alongside the scroll lets
        // the row's drag track horizontal swipes while vertical
        // scrolls still scroll (the width-only `onEnded` test
        // ignores vertical drags, so a scroll never opens Delete).
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation.width
                }
                .onEnded { value in
                    let drag = value.translation.width
                    withAnimation(.easeOut(duration: 0.2)) {
                        if isDeleteOpen {
                            // Dragged right past halfway: close.
                            if drag > deleteWidth / 2 { isDeleteOpen = false }
                        } else {
                            // Dragged left past halfway: stay open.
                            if drag < -deleteWidth / 2 { isDeleteOpen = true }
                        }
                    }
                }
        )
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
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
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
                Button(unitOption) { unit = unitOption }
            }
        } label: {
            Text(unit)
                .font(.system(size: PlatonType.body, weight: .bold))
                .foregroundStyle(PlatonColor.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(PlatonColor.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityLabel("Unit, \(unit)")
    }
}

/// `.sheet-top` chrome for the Hydration PUSHED pages (Patch 67,
/// D-39 — user-decided Nov 30, 2026: "Match the reference's top
/// bar"). The pages STAY PUSHED: the navigation model is
/// unchanged — only the top-bar chrome changes, from the system
/// navigation bar / toolbar buttons to the reference row.
///
/// WHY LOCAL (FLAG): the shared `PlatonSheetScaffold` (Design.swift)
/// cannot be consumed here without editing Design.swift, which
/// this patch must not touch. The scaffold owns its own
/// `NavigationStack` + opaque sheet background — wrapping a
/// pushed destination in it would nest a second stack inside
/// the tab's stack — and it renders a 36pt clear spacer, not
/// the reference 40px spacer, with its back circle on
/// `PlatonCardBackground()` (V-04, the Design worker's scope).
/// This row reproduces v.126 L738–750 exactly: 36pt back circle
/// (surface-2 per the governing LATER rule L2619, glass-line
/// border, muted 19pt arrow, NO shadow — neither `.sheet-back`
/// rule declares one, V-97) + centred 16/700/−0.01em
/// `.sheet-title` + trailing element. The trailing element is a
/// 40px spacer on the search and create pages (v.126 L4590–4596,
/// L5340–5346) and the `.favtoggle` star on the detail page
/// (v.126 L4611–4618 — back 36 + star 36 keeps the title
/// centred). Callers hide the system navigation bar and pass
/// their own back action.
/// If the scaffold later gains a pushed mode, this row should
/// be deleted in favour of it.
private struct HydrationSheetTopBar<Trailing: View>: View {
    var title: String
    var onBack: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    init(title: String, onBack: @escaping () -> Void, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.onBack = onBack
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onBack) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 36, height: 36)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            Text(title)
                .font(.system(size: PlatonType.body, weight: .bold))
                .tracking(-0.16)
                .foregroundStyle(PlatonColor.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            trailing()
        }
        .padding(.horizontal, PlatonLayout.margin)
        .padding(.top, PlatonLayout.margin)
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
    /// Nil in log mode; the entry being edited in edit mode.
    var entry: HydrationEntry? = nil
    /// Log mode only: pops the whole stack back to the tab.
    var onLogged: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @AppStorage("platonFavoriteDrinkNames") private var favoriteNamesJSON = "[]"

    @State private var amountText = ""
    @State private var unit = "oz"

    /// Reference unit order (Patch 76, H-16): `DRINK_UNIT_ORDER`
    /// (v.126 L34211) is oz / fl oz / ml / cup / L. The native
    /// value string stays "cups" (label "cups", H-16: not itself
    /// a finding); "fl oz" converts at 1×, "L" at 33.8140227×.
    private let units = ["oz", "fl oz", "ml", "cups", "L"]
    private var isEditMode: Bool { entry != nil }
    private var favoriteNames: [String] { decodeFavoriteDrinkNames(favoriteNamesJSON) }
    private var isStarred: Bool { favoriteNames.contains(drinkName) }

    /// Subtitle (Patch 67, V-96; Patch 76, H-22): JS `openDrinkDetail`
    /// (v.126 L34430) sets the subtitle UNCONDITIONALLY to `kind +
    /// " · usually " + qty + " " + unit` in BOTH modes. Custom drinks
    /// carry kind "Custom" (v.126 L34593), so theirs reads
    /// "Custom · usually {default} oz". Nothing when there is
    /// neither a category nor a usable default. Sizes stay: 16/medium,
    /// muted, 4pt gap (`.dbrand`).
    private var subtitleText: String? {
        if isCustom, defaultOz.isFinite, defaultOz > 0 {
            return "Custom · usually \(defaultOz.cleanNumber) oz"
        }
        if let category, defaultOz.isFinite, defaultOz > 0 {
            return "\(category) · usually \(defaultOz.cleanNumber) oz"
        }
        if defaultOz.isFinite, defaultOz > 0 {
            return "Usually \(defaultOz.cleanNumber) oz"
        }
        return nil
    }

    /// The typed amount converted to ounces, or nil when the
    /// text is not a finite positive number.
    private var typedOz: Double? {
        guard let amount = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)), amount.isFinite, amount > 0 else { return nil }
        let converted = hydrationAmountInOz(amount, unit: unit)
        guard converted.isFinite, converted > 0 else { return nil }
        return converted
    }
    private var isAmountValid: Bool { typedOz != nil }
    /// Total-line echo (Patch 76, H-13): the reference
    /// `updateDrinkDetail` (v.126 L34409+) shows the
    /// ounce-converted value with the fixed "oz total" suffix —
    /// `fmtOz(drinkDetailOz())`, which is `cleanNumber` here —
    /// never the raw typed amount in its unit. A typed-but-invalid
    /// draft shows "0" (the reference `d2-oz` when `oz === null`);
    /// an untouched field shows the default in ounces, as before.
    /// Nil only when neither exists (a legacy custom drink with
    /// no usable default), when the body shows the prompt instead.
    private var totalNumberText: String? {
        if let oz = typedOz {
            return oz.cleanNumber
        }
        if !amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "0"
        }
        if defaultOz.isFinite, defaultOz > 0 {
            return defaultOz.cleanNumber
        }
        return nil
    }
    /// Fixed suffix (Patch 76, H-13): the reference suffix is the
    /// static `<small>oz total</small>` (v.126 L4624) — never the
    /// picked unit.
    private var totalUnitText: String { "oz" }

    /// Converted-amount note (Patch 76, H-14): the reference
    /// `updateDrinkDetail` conv branch (v.126 L34409+) — oz/fl oz
    /// get the "toward your goal" sentence, other units get
    /// `qty unit = X oz`, and an invalid amount empties the note.
    /// Shown only for a valid typed amount; the note is empty
    /// (absent) otherwise, including an untouched field.
    private func convertedNoteText(oz: Double) -> String {
        if unit == "oz" || unit == "fl oz" {
            return "= \(oz.cleanNumber) oz toward your \(goalOz.cleanNumber) oz goal"
        }
        let qty = trim2String(Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)
        return "\(qty) \(unit) = \(oz.cleanNumber) oz"
    }

    /// Reference `trim2` (v.126 L31780): round to 2 decimals,
    /// plain string ("354.88", "12").
    private func trim2String(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded.truncatingRemainder(dividingBy: 1) == 0 { return String(Int(rounded)) }
        return String(rounded)
    }

    var body: some View {
        // `.sheet-top` chrome (Patch 67, D-39) over the pushed-page
        // glass field background. The system navigation bar is
        // hidden (see `.toolbar(.hidden)` below); the title lives
        // in the top bar — "Add Beverage" in log mode, "Edit
        // Beverage" in edit mode (v.126 L34422–34431). The back
        // circle is also the V-97 fix: surface-2 fill, no shadow.
        // Back closes unconditionally (Patch 76, H-24).
        VStack(spacing: 0) {
            HydrationSheetTopBar(
                title: isEditMode ? "Edit Beverage" : "Add Beverage",
                onBack: { dismiss() }
            ) {
                // `.favtoggle` star (Patch 59, D-16), now the top
                // bar's trailing element (v.126 L4611–4618): 36pt
                // circle, 1pt glass-line border, surface-2 fill,
                // 21pt star, on-state link color, off-state muted.
                // Link-colored in both states of starring, like
                // the picker rows — never amber.
                Button { toggleStar() } label: {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.surfaceSecondary)
                            .frame(width: 36, height: 36)
                            .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                        Image(systemName: isStarred ? "star.fill" : "star")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(isStarred ? PlatonColor.accent : PlatonColor.muted)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isStarred ? "Unstar \(drinkName)" : "Star \(drinkName)")
            }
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
                    Text(drinkName)
                        .font(.system(size: PlatonType.title2, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(PlatonColor.text)
                        .padding(.top, 22)
                    if let subtitleText {
                        Text(subtitleText)
                            .font(.system(size: PlatonType.body, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                // `.d2-oz-big` total (Patch 59, D-13): 34/700,
                // −0.02em tracking, line-height 1, 18pt top margin
                // (12pt stack spacing + 6pt here); suffix 16/600
                // muted. The "Enter an amount" fallback below is
                // untouched (§10 gap — no reference prompt state).
                if let totalNumberText {
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text(totalNumberText)
                            .font(.system(size: PlatonType.hero, weight: .bold))
                            .tracking(-0.68)
                            .foregroundStyle(PlatonColor.text)
                        Text("\(totalUnitText) total")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .padding(.top, 6)
                } else {
                    Text("Enter an amount")
                        .font(.system(size: PlatonType.title, weight: .bold))
                        .foregroundStyle(.secondary)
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
                HStack(spacing: 12) {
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
                                if let current = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)), current.isFinite, current > 0 {
                                    let oz = hydrationAmountInOz(current, unit: unit)
                                    amountText = trim2String(hydrationAmountFromOz(oz, unit: unitOption))
                                }
                                unit = unitOption
                            }
                        }
                    } label: {
                        // No chevron (Patch 76, H-20): the
                        // reference `.punit` select renders none.
                        Text(unit)
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .foregroundStyle(PlatonColor.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(PlatonColor.surfaceSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityLabel("Unit, \(unit)")
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                if let oz = typedOz {
                    // Converted-amount note (Patch 76, H-14):
                    // `.sheet-note`, left-aligned variant — 14/500
                    // faint, 14pt top margin (12pt stack spacing
                    // + 2pt here). Empty when the typed amount is
                    // invalid (no note renders at all).
                    Text(convertedNoteText(oz: oz))
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                        .padding(.top, 2)
                }
                Button(isEditMode ? "Save Changes" : "Log Beverage") {
                    saveOrLog()
                }
                .platonPrimary()
                .disabled(!isAmountValid)
                // `.logwrap` top gap (Patch 76, H-21): 12pt stack
                // spacing + 6pt here = the reference 18pt top
                // padding. Sticky pinning has no reference value
                // for a pushed page (U-H2) and is not added.
                .padding(.top, 6)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        }
        .background(PlatonField())
        // System navigation bar hidden (Patch 67, D-39): the
        // `.sheet-top` row above is the page chrome. The keyboard
        // Done toolbar is a separate placement and is kept.
        .toolbar(.hidden, for: .navigationBar)
        .toolbar {
            // Keyboard Done toolbar (UM-15, ProfileSetup pattern):
            // the decimal pad has no return key.
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .onAppear {
            // cleanNumber, not full-Double precision: a stored
            // 16.899999… oz must not reopen as a long decimal.
            // A drink with no usable default opens empty, so the
            // user must type an amount. The original unit is not
            // preserved (entries store ounces only), so the unit
            // picker restarts at ounces — assigned explicitly
            // here, not left to fresh @State.
            amountText = (defaultOz.isFinite && defaultOz > 0) ? defaultOz.cleanNumber : ""
            unit = "oz"
        }
    }

    private func toggleStar() {
        favoriteNamesJSON = encodeFavoriteDrinkNames(toggleFavoriteDrinkName(favoriteNames, name: drinkName))
    }

    private func saveOrLog() {
        guard let oz = typedOz else { return }
        if let entry {
            entry.amountOz = oz
            try? modelContext.save()
            dismiss()
        } else {
            modelContext.insert(HydrationEntry(date: hydrationLogDate(for: date), drinkName: drinkName, amountOz: oz, isCustomDrink: isCustom))
            try? modelContext.save()
            if let onLogged {
                onLogged()
            } else {
                dismiss()
            }
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// Local compact-secondary style for the "+ Create custom drink"
/// footer button (Patch 67, V-95): the shared
/// `PlatonCompactButtonStyle` forces `.primary` text, but the
/// reference create button renders `var(--text)` (#0e2a47 /
/// #eef6ff) on surface-2 (v.126 L4608 inline style). Geometry is
/// the shared compact geometry verbatim (36pt frame + 8/20
/// padding, capsule, surface-2 fill, 16/700); ONLY the text
/// color differs, so the style is reproduced locally rather
/// than editing Design.swift. FLAG: if the shared style gains a
/// text-color parameter, delete this copy and use it.
private struct HydrationCreateDrinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .font(.system(size: PlatonType.body, weight: .bold))
            .frame(minHeight: 36)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(PlatonColor.surfaceSecondary)
            .foregroundStyle(PlatonColor.text)
            .clipShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Beverage picker (web "Add Beverage" page pattern, Patch 59):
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
    /// Stable row identity: bundled rows by name (unique in the
    /// catalogue), custom rows by object identity.
    var id: String
    var name: String
    var defaultOz: Double
    /// Kind subline + search text: the catalogue category for
    /// bundled drinks, "Custom" for custom drinks.
    var kind: String
    var isCustom: Bool
    var drink: CustomDrink?
    /// Category passed to the detail page (nil for customs).
    var category: String?
}
private struct BeverageSearchView: View {
    var date: Date
    var onCreateCustomDrink: () -> Void
    /// Row tap (Patch 45): opens the drink detail page instead of
    /// logging immediately — name, default ounces, custom flag,
    /// catalogue category (nil for custom drinks).
    var onOpenDrink: (String, Double, Bool, String?) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]

    @AppStorage("platonFavoriteDrinkNames") private var favoriteNamesJSON = "[]"
    @State private var query = ""

    private var favoriteNames: [String] { decodeFavoriteDrinkNames(favoriteNamesJSON) }

    /// Search text trimmed, as the reference trims before
    /// filtering (`renderDrinkList`, v.126 L34436).
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The single merged drink list (Patch 76, H-25/H-26/H-27):
    /// bundled catalogue rows + custom drinks in one list,
    /// filtered on name + kind, favorites first with otherwise
    /// stable order (the reference `renderDrinkList` sort, v.126
    /// L34435–34437 — re-sorted on every render, including after
    /// a star toggle). Custom drinks carry kind "Custom".
    private var visibleDrinks: [PickerDrink] {
        let q = trimmedQuery.lowercased()
        var rows: [PickerDrink] = bundledDrinks.map {
            PickerDrink(id: "bundled-\($0.name)", name: $0.name, defaultOz: $0.amountOz, kind: $0.category ?? "", isCustom: false, drink: nil, category: $0.category)
        }
        rows += customDrinks.map {
            PickerDrink(id: "custom-\(ObjectIdentifier($0))", name: $0.name, defaultOz: $0.defaultAmountOz, kind: "Custom", isCustom: true, drink: $0, category: nil)
        }
        let filtered: [PickerDrink]
        if q.isEmpty {
            filtered = rows
        } else {
            filtered = rows.filter { ($0.name + " " + $0.kind).lowercased().contains(q) }
        }
        // Stable favorites-first sort: `sorted(by:)` is not
        // documented stable, so stability is explicit via the
        // pre-sort offsets.
        return filtered.enumerated().sorted { lhs, rhs in
            let lFav = isStarred(lhs.element.name)
            let rFav = isStarred(rhs.element.name)
            if lFav != rFav { return lFav }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func isStarred(_ name: String) -> Bool { favoriteNames.contains(name) }

    private func toggleStar(_ name: String) {
        favoriteNamesJSON = encodeFavoriteDrinkNames(toggleFavoriteDrinkName(favoriteNames, name: name))
    }

    /// `.list-head h3` / `.foodsec` section header (Patch 59,
    /// D-01; Patch 67, V-93): 16/700, −0.015em tracking, 24pt top
    /// / 14pt bottom spacing. Applied locally, not via
    /// `PlatonSectionHeader`: that component carries only a 12pt
    /// bottom margin and no top margin, so it cannot express the
    /// 24/14 pair without stacked padding; the title values here
    /// equal its values (16/700, −0.24pt tracking). STACKING
    /// COMPENSATION (V-93): this header sits in the page
    /// `VStack(spacing: 12)`, so the rendered gaps are the stack
    /// gap PLUS these paddings — 12pt top / 2pt bottom here
    /// renders exactly 24pt above / 14pt below. Do not "fix"
    /// these paddings back to 24/14 without also changing the
    /// stack spacing.
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: PlatonType.body, weight: .bold))
            .tracking(-0.24)
            .foregroundStyle(PlatonColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
            .padding(.bottom, 2)
    }

    /// `.sheet-note` empty note (Patch 59, D-03; Patch 67, V-94):
    /// centered, faint, 14/500, 26pt top margin. STACKING
    /// COMPENSATION (V-94): the note sits in the same 12pt stack
    /// directly below a section header (2pt bottom padding), so
    /// 12pt top padding here renders exactly 26pt on top
    /// (2 + 12 + 12 — the CSS margin-collapse value). One note
    /// for the whole list (Patch 76, H-26): the reference wording
    /// "No beverages match that search."
    private func sheetNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.faint)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
    }

    var body: some View {
        // `.sheet-top` chrome (Patch 67, D-39) over the pushed-page
        // glass field background. The system navigation bar is
        // hidden (see `.toolbar(.hidden)` below); the back circle
        // here is the fix for the page's missing back control —
        // the page previously showed only the system chevron.
        // Title "Add Beverage" matches the destination title this
        // replaces (v.126 L4596).
        VStack(spacing: 0) {
            HydrationSheetTopBar(title: "Add Beverage", onBack: { dismiss() }) {
                Color.clear.frame(width: 40, height: 36)
            }
            ScrollView {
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
                // decided removal); "Results" while searching.
                if !trimmedQuery.isEmpty {
                    sectionHeader("Results")
                }
                if visibleDrinks.isEmpty {
                    sheetNote("No beverages match that search.")
                } else {
                    // `.foodrow` rows stack at 10pt (D-04).
                    VStack(spacing: 10) {
                        ForEach(visibleDrinks) { row in
                            DrinkRowView(
                                name: row.name,
                                defaultOz: row.defaultOz,
                                isCustom: row.isCustom,
                                drink: row.drink,
                                isStarred: isStarred(row.name),
                                subtitle: row.kind.isEmpty ? nil : row.kind,
                                onStar: { toggleStar(row.name) },
                                onRequestDelete: { drink in
                                    // Immediate delete (Patch 76,
                                    // H-24): the armed pill is the
                                    // only confirmation; the
                                    // reference has no dialog.
                                    modelContext.delete(drink)
                                    try? modelContext.save()
                                },
                                onOpenDetail: { onOpenDrink(row.name, row.defaultOz, row.isCustom, row.category) }
                            )
                        }
                    }
                }

            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
            // "+ Create custom drink" explicit footer (Patch 71):
            // last child of the root VStack, NOT a bottom
            // safe-area inset — the nested inset never rendered on a
            // real iPhone (the tab bar already reserves the bottom
            // safe area). Full-width 52pt button in a `.logwrap`
            // footer: 18pt top padding, 2pt bottom padding,
            // sheet-bg background; LOCAL style, do NOT migrate to
            // `.platonSecondary()` (the shared compact style
            // forces `.primary` text; the reference override needs
            // surface-2 fill + `var(--text)` text).
            Button { onCreateCustomDrink() } label: {
                Text("+ Create custom drink")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(HydrationCreateDrinkButtonStyle())
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, 18)
            .padding(.bottom, 2)
            .background(PlatonColor.sheetBg)
        }
        // Pushed-page chrome: the glass field background, matching
        // the Hydration root and the other pushed pages (previously
        // this page rendered on the plain system background).
        .background(PlatonField())
        .toolbar(.hidden, for: .navigationBar)
        // "+ Create custom drink" lives as the explicit footer at
        // the bottom of the root VStack above (Patch 71).
    }
}

/// One drink row in the beverage picker (Patch 59, D-04–D-07,
/// D-26): the reference `.foodrow` — star, name, kind subline,
/// trailing amounts — no amount field, no Unit picker, no Log
/// pill. The subline is the catalogue category for bundled
/// drinks and "Custom" for custom drinks (Patch 76, H-22: the
/// reference shows `bev.kind` on every row). The trailing shows
/// the existing amount twice, per the reference: 14/600 tabular
/// over 12/500 faint.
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
    /// "Custom" for custom drinks.
    var subtitle: String? = nil
    var onStar: () -> Void
    var onRequestDelete: (CustomDrink) -> Void
    var onOpenDetail: () -> Void

    /// Two-step delete arm (Patch 59, D-26; Patch 76, H-24): the
    /// first tap arms the pill (danger-solid fill, white text);
    /// the second tap deletes immediately — the reference has no
    /// confirmation dialog. Arming is per-row state.
    @State private var deleteArmed = false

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
            HStack(spacing: 10) {
                // `.favbtn`: 36×44 hit area; starred = link color,
                // unstarred = surface-3. Glyph size unchanged
                // (20pt — the `.foodrow` favbtn glyph size has no
                // reference value; §10 gap, not changed).
                Button(action: onStar) {
                    Image(systemName: isStarred ? "star.fill" : "star")
                        .font(.system(size: PlatonType.title2))
                        .foregroundStyle(isStarred ? PlatonColor.accent : PlatonColor.surface3)
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isStarred ? "Unstar \(name)" : "Star \(name)")
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: PlatonType.footnote, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 7)
                // `.bev-del` margin-left 8px (Patch 67, V-100):
                // the gap between the amount stack and the delete
                // pill is 8pt, not 12pt.
                HStack(spacing: 8) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(defaultOz.cleanNumber) oz")
                            .font(.system(size: PlatonType.sub, weight: .semibold).monospacedDigit())
                            .foregroundStyle(PlatonColor.text)
                        Text("\(defaultOz.cleanNumber) oz")
                            .font(.system(size: PlatonType.footnote, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                    }
                    .padding(.vertical, 7)
                    if isCustom, let drink {
                        // `.bev-del` bordered pill (Patch 59,
                        // D-26; Patch 67, V-100): 8/10 padding,
                        // radius 10, 1pt line border, surface-2
                        // fill, danger 14/700; armed: danger-solid
                        // fill/border, white text, label "Tap again
                        // to delete", auto-clearing after 3000ms.
                        // The pill precedes the shared `.pop`
                        // confirmation in the picker.
                        Button {
                            if deleteArmed {
                                deleteArmed = false
                                onRequestDelete(drink)
                            } else {
                                deleteArmed = true
                            }
                        } label: {
                            Text(deleteArmed ? "Tap again to delete" : "Delete")
                                .font(.system(size: PlatonType.sub, weight: .bold))
                                .foregroundStyle(deleteArmed ? Color.white : PlatonColor.danger)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(deleteArmed ? PlatonColor.dangerSolid : PlatonColor.surfaceSecondary)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(deleteArmed ? PlatonColor.dangerSolid : PlatonColor.line, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .task(id: deleteArmed) {
                            // Armed state auto-clears after 3000ms
                            // (JS `renderDrinkList`, v.126 L34462+:
                            // `setTimeout(..., 3000)`). The task
                            // restarts/cancels with `deleteArmed`,
                            // so a second tap or navigation away
                            // never leaves a stale armed pill.
                            guard deleteArmed else { return }
                            try? await Task.sleep(nanoseconds: 3_000_000_000)
                            guard !Task.isCancelled else { return }
                            deleteArmed = false
                        }
                        .accessibilityLabel(deleteArmed ? "Confirm delete \(name)" : "Delete \(name)")
                    }
                }
            }
            .padding(.top, 11)
            .padding(.trailing, 12)
            .padding(.bottom, 11)
            .padding(.leading, 8)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
            .onTapGesture {
                // Opening the detail page disarms the pill: an
                // armed state must not survive navigation away
                // and back.
                deleteArmed = false
                onOpenDetail()
            }
            if logOz == nil {
                Text("This drink has no usable default amount, so it cannot be logged. Delete it and create it again with an amount greater than 0.")
                    .font(.system(size: PlatonType.sub))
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
private struct HydrationGoalDialog: View {
    var profile: Profile
    var onDismiss: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var goalText: String = ""
    @FocusState private var goalFieldFocused: Bool

    /// Reference bound (Patch 76, H-29): 1–1000 oz
    /// (`saveHydGoal`, v.126 L34546–34551). Fractional ounces
    /// stay allowed; cleanNumber displays them.
    private var goalValue: Double? {
        guard let value = Double(goalText.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite, value > 0, value <= 1000 else { return nil }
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
                    // `.wt-field` (D-22): surface-2 container,
                    // radius 16, padding 16, 16pt top margin;
                    // input 140pt, 34/700 centered tabular, faint
                    // placeholder "128"; unit muted 16/600. Built
                    // locally: the shared `PlatonPInput` is the
                    // 16pt `.pinput` field and cannot express
                    // the 34pt wt-field input.
                    HStack(spacing: 8) {
                        Spacer()
                        TextField("", text: $goalText, prompt: Text("128").foregroundStyle(PlatonColor.faint))
                            .keyboardType(.decimalPad)
                            .font(.system(size: PlatonType.hero, weight: .bold).monospacedDigit())
                            .foregroundStyle(PlatonColor.text)
                            .multilineTextAlignment(.center)
                            .frame(width: 140)
                            .focused($goalFieldFocused)
                        Text("oz")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        Spacer()
                    }
                    .padding(16)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.top, 16)
                    Button("Save goal") {
                        if let value = goalValue {
                            // Reference rounds to 1 decimal
                            // (`saveHydGoal`: Math.round(v*10)/10).
                            profile.hydrationGoalOz = (value * 10).rounded() / 10
                            try? modelContext.save()
                            onDismiss()
                        } else {
                            // Invalid input: refocus the field
                            // (Patch 76, H-29/H-31). Select-all
                            // has no SwiftUI API and is not
                            // replicated — flagged in the fix log.
                            goalFieldFocused = true
                        }
                    }
                    .platonPopStart()
                    .padding(.top, 14)
                }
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
private struct NewDrinkPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var newDrinkName = ""
    @State private var newDrinkAmount = ""
    @State private var newDrinkUnit = "oz"
    /// Focus-first validation (Patch 76, H-34): the reference
    /// focuses the offending field instead of showing an error
    /// element. No error text, no disabled state.
    @FocusState private var nameFocused: Bool
    @FocusState private var amountFocused: Bool

    /// Post-create navigation (Patch 76, H-32): the parent
    /// replaces this page in the path with the new drink's
    /// detail page. Nil only if a future caller presents this
    /// page without a path (then Create dismisses).
    var onCreated: ((String, Double) -> Void)? = nil

    /// Reference unit order (Patch 76, H-16): `DRINK_UNIT_ORDER`
    /// (v.126 L34211). The value string stays "cups".
    private let units = ["oz", "fl oz", "ml", "cups", "L"]

    var body: some View {
        // `.sheet-top` chrome (Patch 67, D-39) over the pushed-page
        // glass field background. The system navigation bar is
        // hidden (see `.toolbar(.hidden)` below); the top-bar
        // title is "Custom Drink" (v.126 L5345 `.sheet-title`,
        // Patch 76, H-33), while the hero below is "New drink"
        // (V-98). Back closes unconditionally (H-24).
        VStack(spacing: 0) {
            HydrationSheetTopBar(title: "Custom Drink", onBack: { dismiss() }) {
                Color.clear.frame(width: 40, height: 36)
            }
            ScrollView {
                VStack(spacing: PlatonLayout.gap) {
                    // `.dname` hero + `.dbrand` subline (Patch 67,
                    // V-98): hero "New drink" (static HTML L5347),
                    // 20/700, −0.02em tracking, 22pt top margin;
                    // subline "It joins your beverage list for
                    // quick logging." (HTML L5348), 16/500 muted,
                    // 4pt below the hero.
                    VStack(alignment: .leading, spacing: 4) {
                        Text("New drink")
                            .font(.system(size: PlatonType.title2, weight: .bold))
                            .tracking(-0.4)
                            .foregroundStyle(PlatonColor.text)
                        Text("It joins your beverage list for quick logging.")
                            .font(.system(size: PlatonType.body, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 22)
                    // `.prow` "Name" label row (Patch 67, V-98):
                    // label "Name" + `.pinput` field (HTML
                    // L5349–5352), matching the detail page's
                    // D-14 row construction. The field values stay:
                    // 180pt, left-aligned, padding 10/12,
                    // surface-2, radius 10, link 16/700. The
                    // glass `PlatonCard` wrapper is gone: the
                    // reference rows are standalone `.prow`
                    // surface rows, not children of a glass card.
                    HStack(spacing: 12) {
                        Text("Name")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        // `#dc-name` (Patch 59, D-18): 180pt,
                        // left-aligned, padding 10/12, surface-2,
                        // radius 10, link 16/700. Built locally:
                        // `PlatonPInput` is centered with 10/4
                        // padding and cannot express the
                        // left-aligned 10/12 field; `PlatonTextInput`
                        // is the 13/14 `.textin` variant, also the
                        // wrong values. Placeholder faint, per the
                        // field pattern; placeholder text is the
                        // reference's "e.g. Lemon water" (V-98).
                        TextField("", text: $newDrinkName, prompt: Text("e.g. Lemon water").foregroundStyle(PlatonColor.faint))
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .foregroundStyle(PlatonColor.accent)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 12)
                            .frame(width: 180, alignment: .leading)
                            .background(PlatonColor.surfaceSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .focused($nameFocused)
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    // Amount row (Patch 67, V-99): the `.prow`
                    // container + "Amount" label live inside
                    // `HydrationAmountUnitRow`; placeholder "12"
                    // (HTML L5355). The row reconverts on unit
                    // change (Patch 76, H-15) and carries no
                    // chevron (H-20); its unit set is the
                    // reference order (H-16).
                    HydrationAmountUnitRow(amountText: $newDrinkAmount, unit: $newDrinkUnit, amountPlaceholder: "12", units: units, amountFocused: $amountFocused)
                Button("Create Drink") {
                    // Focus-first validation (Patch 76, H-34):
                    // the reference create handler focuses the
                    // name field when empty and the portion field
                    // for a bad quantity — no error element, no
                    // disabled state, no duplicate rejection.
                    let trimmedName = newDrinkName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedName.isEmpty else {
                        nameFocused = true
                        return
                    }
                    guard let amountOz = hydrationLogOunces(typedAmountText: newDrinkAmount, defaultOz: 0, unit: newDrinkUnit) else {
                        amountFocused = true
                        return
                    }
                    modelContext.insert(CustomDrink(name: trimmedName, defaultAmountOz: amountOz))
                    try? modelContext.save()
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
                .platonPrimary()
                // `.logwrap` top gap (Patch 76, H-21): 12pt stack
                // spacing + 6pt here = the reference 18pt top
                // padding, as on the detail page.
                .padding(.top, 6)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
        }
        .background(PlatonField())
        // System navigation bar hidden (Patch 67, D-39): the
        // `.sheet-top` row above is the page chrome. The keyboard
        // Done toolbar is a separate placement and is kept.
        .toolbar(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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
func hydrationLogOunces(typedAmountText: String?, defaultOz: Double, unit: String) -> Double? {
    if let typedAmountText {
        let text = typedAmountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Double(text), amount.isFinite, amount > 0 else { return nil }
        let converted = hydrationAmountInOz(amount, unit: unit)
        guard converted.isFinite, converted > 0 else { return nil }
        return converted
    }
    guard defaultOz.isFinite, defaultOz > 0 else { return nil }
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

/// Whether the logged-entry editor holds unsaved changes
/// (UM-18): the typed amount, converted from its unit,
/// differs from the stored ounces by more than the display
/// rounding (cleanNumber shows one decimal, so a stored
/// 16.8999… oz reopens as "16.9" and must not count as
/// changed), or the text is non-empty but unparseable (a
/// typed-but-invalid draft is still worth guarding). A unit
/// change alone counts when it changes the converted value.
/// `unit` is the picker's current value; the editor always
/// reopens at "oz".
func hydrationEditHasUnsavedChanges(amountText: String, unit: String, storedAmountOz: Double) -> Bool {
    let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == storedAmountOz.cleanNumber && unit == "oz" { return false }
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
    return existingNames.contains {
        $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmed
    }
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
    guard amountOz.isFinite, amountOz > 0 else {
        return "Enter a default amount greater than 0."
    }
    return nil
}
