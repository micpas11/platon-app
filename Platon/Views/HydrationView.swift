import SwiftUI
import SwiftData
import UIKit

/// One entry of `beverages.json`, the single source for the drink
/// catalogue. The JSON shape is an array of objects with `name`,
/// `defaultAmountOz`, `unit` (all "oz" in the bundled file), and
/// `category` (the subline shown under the name, e.g. "Water").
/// The bundled file holds a handful of basic generic drinks only
/// (Patch 46, user decision): anything beyond those, people
/// create themselves as custom drinks. No personal-plan drinks
/// are in the file: every name is a generic drink.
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
    /// hard-coded list (the same basic five) only when the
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

/// Fallback drink list (the same basic five as `beverages.json`),
/// used only when `beverages.json` cannot be loaded or decoded.
private let fallbackBundledDrinks: [(name: String, amountOz: Double, category: String?)] = [
    ("Water", 12, "Water"),
    ("Coffee", 8, "Coffee"),
    ("Tea", 8, "Tea"),
    ("Soda", 12, "Soda"),
    ("Milk", 8, "Milk"),
]

/// Millilitres-per-fluid-ounce lives in the single shared token
/// `PlatonConversion.mlPerFluidOunce` (Design.swift, UN-3) — no
/// local copy, so the ml factor cannot drift between files.

/// Bundled generic drinks (not the user's personal plan drinks),
/// loaded from `beverages.json` with the fallback above.
private let bundledDrinks: [(name: String, amountOz: Double, category: String?)] = BeverageCatalog.load()

// MARK: - Favorite drinks (Quick picks)
//
// ASSISTANT-CHOSEN persistence, flagged: starred drinks are kept
// as a JSON-encoded name list in AppStorage
// ("platonFavoriteDrinkNames"), because no FavoriteDrink SwiftData
// model exists (Models.swift is outside Patch 24 Worker C scope)
// and the catalogue has no favorite or category field. Names are
// unique across bundled + custom drinks (custom-drink creation
// rejects duplicates against both), so a name key identifies one
// drink. There is NO category data anywhere (beverages.json and
// CustomDrink carry name + default amount only), so picker rows
// show name + amount and no invented category subtitle. A future
// FavoriteDrink model should replace this AppStorage list.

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

/// Hydration-local colors (Patch 57): the exact `--text` / `--muted` /
/// `--faint` / `--surface-solid` / `--glass-line` values from the v.126
/// code, scoped to this tab. No shared token in Design.swift carries
/// these values (checked: no ink/muted/faint/surface-solid token
/// exists), so they live here and no other tab moves. Dark values are
/// the v.126 dark theme. `--link` is NOT duplicated: it matches the
/// existing `PlatonColor.accent` in both themes, so link-colored
/// elements keep using `accent`.
private enum HydrationColor {
    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Primary text: Light #0e2a47, Dark #eef6ff.
    static let ink = dynamic(
        light: UIColor(red: 0.055, green: 0.165, blue: 0.278, alpha: 1),
        dark: UIColor(red: 0.933, green: 0.965, blue: 1.0, alpha: 1)
    )
    /// Secondary text: Light #47617e, Dark #a9c2dc.
    static let muted = dynamic(
        light: UIColor(red: 0.278, green: 0.380, blue: 0.494, alpha: 1),
        dark: UIColor(red: 0.663, green: 0.761, blue: 0.863, alpha: 1)
    )
    /// Tertiary text: Light #6a87a5, Dark #7d97b5.
    static let faint = dynamic(
        light: UIColor(red: 0.416, green: 0.529, blue: 0.647, alpha: 1),
        dark: UIColor(red: 0.490, green: 0.592, blue: 0.710, alpha: 1)
    )
    /// Drink-row card fill (`--surface-solid`): Light #e8f2fc,
    /// Dark #26374d. Opaque in both themes — not white.
    static let surfaceSolid = dynamic(
        light: UIColor(red: 0.910, green: 0.949, blue: 0.988, alpha: 1),
        dark: UIColor(red: 0.149, green: 0.216, blue: 0.302, alpha: 1)
    )
    /// Hairline border (`--glass-line`): white 0.65 Light, 0.16 Dark.
    static let glassLine = dynamic(
        light: UIColor(white: 1.0, alpha: 0.65),
        dark: UIColor(white: 1.0, alpha: 0.16)
    )
    /// Day-pager circle fill (`--surface`, resolved from the v.126
    /// code in Patch 58): Light rgba(255,255,255,0.42), Dark
    /// rgba(140,180,235,0.08). Distinct from `--surface-2`
    /// (`PlatonColor.surfaceSecondary`), which the "+" button uses.
    static let surface = dynamic(
        light: UIColor(white: 1.0, alpha: 0.42),
        dark: UIColor(red: 0.549, green: 0.706, blue: 0.922, alpha: 0.08)
    )
    /// Goal-pill fill (`--link-soft`): Light rgba(15,111,214,0.12),
    /// Dark rgba(109,179,242,0.16).
    static let linkSoft = dynamic(
        light: UIColor(red: 0.059, green: 0.435, blue: 0.839, alpha: 0.12),
        dark: UIColor(red: 0.427, green: 0.702, blue: 0.949, alpha: 0.16)
    )
}

/// Web token `fs-footnote` (12px). No 12pt size exists in
/// `PlatonType` (hero 34 / title 26 / title2 20 / title3 18 /
/// body 16 / sub 14 / caption 11 / micro 10), so the 12px
/// elements (pager date, row sublines) use this Hydration-local
/// value instead of changing a shared token.
private enum HydrationType {
    static let footnote: CGFloat = 12
    /// Goal-pill text (`--badge-fs` → `--fs-caption` → 0.6875rem
    /// = 11px at the 16px root, weight 700; resolved from the
    /// v.126 code in Patch 58 — Patch 57 built 12/semibold
    /// from a screenshot estimate).
    static let badge: CGFloat = 11
}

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

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    dayPager

                    // Hero bar vs goal (reference layout): header row
                    // with the day label + goal pill, huge total,
                    // "of goal · to go" line, bar, axis labels.
                    // Values and math are unchanged: ozToGo is the
                    // existing max(0, goal - total), so over goal
                    // still reads "0 oz to go". Gaps are the code's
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
                                    .foregroundStyle(HydrationColor.ink)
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
                                        .font(.system(size: HydrationType.badge, weight: .bold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .frame(minHeight: 32)
                                        .background(HydrationColor.linkSoft)
                                        .foregroundStyle(PlatonColor.accent)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            HStack(alignment: .lastTextBaseline, spacing: 4) {
                                Text("\(totalOz.cleanNumber)")
                                    .font(.system(size: PlatonType.hero, weight: .bold).monospacedDigit())
                                    .tracking(-0.68)
                                    .foregroundStyle(HydrationColor.ink)
                                Text("oz")
                                    .font(.system(size: PlatonType.sub, weight: .semibold))
                                    .tracking(-0.28)
                                    .foregroundStyle(HydrationColor.muted)
                            }
                            .padding(.top, 12)
                            Text("of \(goalOz.cleanNumber) oz goal · \(ozToGo.cleanNumber) oz to go")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(HydrationColor.muted)
                                .padding(.top, 6)
                            // Fill rule (v.126 code): aqua, volt once
                            // the goal is reached (`.bar i.hyd.goal`).
                            PlatonBar(value: totalOz, topOfRange: goalOz, fillColor: totalOz >= goalOz ? PlatonColor.volt : PlatonColor.aqua, height: 10)
                                .padding(.top, 16)
                            HStack {
                                Text("0 oz")
                                    .font(.system(size: PlatonType.caption, weight: .semibold))
                                    .foregroundStyle(HydrationColor.faint)
                                Spacer()
                                Text("\(goalOz.cleanNumber) oz goal")
                                    .font(.system(size: PlatonType.caption, weight: .semibold))
                                    .foregroundStyle(HydrationColor.faint)
                            }
                            .padding(.top, 8)
                        }
                        // Card-padding override (Patch 58, local
                        // only): `PlatonCard` pads 16 on all sides,
                        // but the code's card padding is 14px
                        // vertical / 16px horizontal. The shared
                        // component is NOT changed (every tab uses
                        // it); -2pt vertical here makes Hydration's
                        // own cards read 14pt top/bottom.
                        .padding(.vertical, -2)
                    }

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
                                            .foregroundStyle(HydrationColor.ink)
                                        Image(systemName: drinksExpanded ? "chevron.up" : "chevron.down")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(HydrationColor.faint)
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
                                            .overlay(Circle().stroke(HydrationColor.glassLine, lineWidth: 1))
                                        Image(systemName: "plus")
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                            .foregroundStyle(PlatonColor.accent)
                                    }
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Add a drink")
                            }

                            if drinksExpanded {
                                if dayEntries.isEmpty {
                                    // Reference empty state (Patch 45):
                                    // two centered lines, no icon. The
                                    // reference shot is Today; past-day
                                    // wording is assumed the same.
                                    VStack(spacing: 2) {
                                        Text("No drinks logged yet.")
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .foregroundStyle(HydrationColor.faint)
                                        Text("Tap + to add your first beverage.")
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .foregroundStyle(HydrationColor.faint)
                                    }
                                    .frame(maxWidth: .infinity)
                                    // `.drink-empty-note` padding:
                                    // 20px top, 8px sides, 10px bottom.
                                    .padding(.top, 20)
                                    .padding(.horizontal, 8)
                                    .padding(.bottom, 10)
                                } else {
                                    VStack(spacing: 9) {
                                        ForEach(dayEntries) { entry in
                                            HydrationRow(entry: entry) {
                                                path.append(.editEntry(entry.persistentModelID))
                                            }
                                        }
                                    }
                                }
                                // Reference count line (Patch 45): at
                                // the BOTTOM of the expanded card, not
                                // in the header.
                                Text(dayEntries.count == 1 ? "1 drink logged" : "\(dayEntries.count) drinks logged")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(HydrationColor.faint)
                                    .padding(.top, 14)
                            }
                        }
                        // Same 14pt-vertical card-padding override as
                        // the hero card above; `PlatonCard` itself is
                        // untouched (shared by every tab).
                        .padding(.vertical, -2)
                    }

                    // The Drinks log is the single log for the day:
                    // tap-to-edit, swipe delete. (A second "Log"
                    // section listing the same entries was removed:
                    // the prototype has one log, collapsible here.)
                    // Custom drinks are managed inside beverage search
                    // (create + two-tap delete under "My drinks" there),
                    // not as a section on this tab.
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
                    BeverageSearchView(
                        date: date,
                        onCreateCustomDrink: { path.append(.newDrink) },
                        onOpenDrink: { name, oz, isCustom, category in
                            path.append(.logDrink(name: name, defaultOz: oz, isCustom: isCustom, date: date, category: category))
                        }
                    )
                    .platonPageTitle("Add Beverage")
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
                    .platonPageTitle("Add Beverage")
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
                        .platonPageTitle(entry.drinkName)
                    } else {
                        // The entry was deleted while this page was
                        // in the stack: say so instead of showing a
                        // stale editor for a missing entry.
                        PlatonEmptyState(message: "This drink entry no longer exists.", systemImage: "drop")
                            .platonPageTitle("Edit drink")
                    }
                case .newDrink:
                    NewDrinkPage()
                        .platonPageTitle("Custom drink")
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
    /// header: "Today" / "Yesterday" / "Tomorrow" for the days
    /// around today, otherwise the weekday name. Pure formatting
    /// of the existing selected date; no state change.
    private var relativeDayLabel: String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: selectedDate)).day ?? 0
        switch days {
        case 0: return "Today"
        case -1: return "Yesterday"
        case 1: return "Tomorrow"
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
                    .foregroundStyle(HydrationColor.ink)
                    .frame(width: 44, height: 44)
                    .background(HydrationColor.surface)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            Spacer()
            // Centre tap returns to today (the old standalone
            // "Today" button's action, relocated onto the label
            // so the reference two-line centre keeps it). Never
            // disabled (Patch 57): `.disabled` dimmed the label
            // grey on today, but the reference "Today" renders
            // full-strength ink; the tap is a harmless no-op
            // while already on today.
            Button { selectedDate = Date() } label: {
                VStack(spacing: 1) {
                    Text(relativeDayLabel)
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(-0.16)
                        .foregroundStyle(HydrationColor.ink)
                    Text(shortDayDate)
                        .font(.system(size: HydrationType.footnote, weight: .semibold))
                        .foregroundStyle(HydrationColor.faint)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Button { moveDay(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isToday ? HydrationColor.faint : HydrationColor.ink)
                    .frame(width: 44, height: 44)
                    .background(HydrationColor.surface)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            // Reference (Patch 45): the forward chevron reads faded
            // while viewing today. Dimmed only, NOT disabled —
            // future days stay reachable, per the standing design.
            .opacity(isToday ? 0.4 : 1)
        }
    }

    /// Day pager: circular chevron arrows + centre-tap "Today".
    /// Swipe day navigation is optional in the standing design,
    /// not required, so none is added (a drag gesture here would
    /// fight the vertical scroll). Future days stay reachable:
    /// nothing is invented for them — past and future days are
    /// honestly empty when nothing was logged.
    private func moveDay(by offset: Int) {
        if let moved = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) {
            selectedDate = moved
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
/// Geometry (UM-12): the Delete slot is RESERVED — a constant
/// 76pt at the trailing edge whether Delete is open or closed —
/// so the content width is always the row width minus 76pt and
/// the name, time, and amount never reflow, wrap, or shift as
/// Delete reveals; the amount sits at the content edge, 76pt
/// from the row edge, open or closed. The Delete button fills
/// the slot from the trailing edge, clipped to it. The name is
/// single-line (truncating tail) so a long custom name can never
/// wrap and jump the row height mid-gesture. The row sits on the
/// reference's opaque `--surface-solid` card (Patch 57), spanning
/// the content plus the reserved Delete slot, so the card reads
/// full-width whether Delete is open or closed.
///
/// Delete is confirmed (UM-13): tapping Delete asks first,
/// consistent with the custom-drink two-tap pattern; Cancel
/// leaves the row open. Tap-when-open closes: tapping the row
/// (or the reserved slot) while Delete is open closes Delete
/// instead of opening the editor — the only way to reach the
/// editor is tapping a closed row.
private struct HydrationRow: View {
    @Environment(\.modelContext) private var modelContext
    var entry: HydrationEntry
    var onTap: () -> Void

    @State private var isDeleteOpen = false
    @State private var showDeleteConfirmation = false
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
        HStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.drinkName)
                        .font(.system(size: PlatonType.body, weight: .medium))
                        .foregroundStyle(HydrationColor.ink)
                        .lineLimit(1)
                    // Log time (user preference, Nov 30, 2026 — keep):
                    // the reference shows the drink kind here, but
                    // the user wants the time. Content unchanged;
                    // only size/color change in this patch.
                    Text(entry.date, style: .time)
                        .font(.system(size: HydrationType.footnote, weight: .medium))
                        .foregroundStyle(HydrationColor.faint)
                }
                Spacer()
                // Reference form (Patch 45): the amount twice —
                // bold over grey — matching the picker rows.
                // Entries store ounces only, so both lines read
                // the same value, as on the picker rows.
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(entry.amountOz.cleanNumber) oz")
                        .font(.system(size: PlatonType.sub, weight: .semibold).monospacedDigit())
                        .foregroundStyle(HydrationColor.ink)
                    Text("\(entry.amountOz.cleanNumber) oz")
                        .font(.system(size: HydrationType.footnote, weight: .medium))
                        .foregroundStyle(HydrationColor.faint)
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

            // Reserved Delete slot (UM-12): constant width, so
            // the content beside it never reflows.
            Color.clear
                .frame(width: deleteWidth)
                .overlay(alignment: .trailing) {
                    // Reference Delete (Patch 45): trash icon over
                    // the label, stacked in the reserved slot.
                    Button { showDeleteConfirmation = true } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "trash")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Text("Delete")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                        }
                    }
                        .frame(width: revealedDeleteWidth)
                        .frame(maxHeight: .infinity)
                        .background(PlatonColor.danger)
                        // Theme-aware danger ink (UN-3): white
                        // text on the Dark danger salmon would
                        // be low-contrast; `buttonInk` reads
                        // white on the Light danger red and dark
                        // navy on the Dark danger salmon.
                        .foregroundStyle(PlatonColor.buttonInk)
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
        .background(HydrationColor.surfaceSolid, in: RoundedRectangle(cornerRadius: 14))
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
        .alert(
            "Delete this drink entry?",
            isPresented: $showDeleteConfirmation
        ) {
            Button("Delete", role: .destructive) {
                modelContext.delete(entry)
                try? modelContext.save()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("“\(entry.drinkName)” (\(entry.amountOz.cleanNumber) oz) will be removed. This can't be undone.")
        }
    }
}

/// Amount + unit picker row shared by the logged-entry editor
/// and the custom-drink form (UM-16): at accessibility text
/// sizes the picker drops to its own row instead of squeezing
/// the amount field (assistant-chosen threshold:
/// `isAccessibilitySize`); at default sizes the field and
/// picker share one row, with the field flexible at a minimum
/// width so the picker never crushes it.
private struct HydrationAmountUnitRow: View {
    @Binding var amountText: String
    @Binding var unit: String
    var amountPlaceholder: String
    var units: [String]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                TextField(amountPlaceholder, text: $amountText)
                    .keyboardType(.decimalPad)
                    .platonField()
                HStack {
                    Text("Unit")
                        .font(.system(size: PlatonType.body))
                    Spacer()
                    Picker("Unit", selection: $unit) {
                        ForEach(units, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
        } else {
            HStack(spacing: PlatonLayout.gap) {
                TextField(amountPlaceholder, text: $amountText)
                    .keyboardType(.decimalPad)
                    .platonField()
                    .frame(minWidth: 80)
                    .layoutPriority(1)
                // Visible "Unit" label beside the unit picker.
                Text("Unit")
                    .font(.system(size: PlatonType.body))
                Picker("Unit", selection: $unit) {
                    ForEach(units, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
    }
}

/// Drink detail page (Patch 45, Patch 48): the reference drink detail
/// page. Reached two ways — tapping a drink in the picker (log
/// mode) and tapping a logged entry (edit mode). Log mode carries
/// the "Add Beverage" page title with the big bold drink-name title
/// in the body above the subline; edit mode keeps the drink-name
/// page title with no hero name in the body (no duplicated name).
/// Both modes share the big total, the single-row Amount card, the
/// goal line, and Log Beverage / Save. Amount editing lives
/// HERE, not on the picker rows. Back asks first when the draft
/// differs (the UM-18 pattern); edge swipe-back still bypasses
/// the guard, as on the other pushed editors.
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
    @State private var showDiscardAlert = false

    private let units = ["oz", "ml", "cups"]
    private var isEditMode: Bool { entry != nil }
    private var favoriteNames: [String] { decodeFavoriteDrinkNames(favoriteNamesJSON) }
    private var isStarred: Bool { favoriteNames.contains(drinkName) }

    /// Subtitle, reference form: log mode shows
    /// "{category} · usually {default} oz" (the "usually" half
    /// alone when the drink has no category); edit mode shows
    /// the category alone. Nothing when there is neither.
    private var subtitleText: String? {
        if isEditMode { return category }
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
    /// Ounces the button would store: the typed amount when
    /// valid, else the default (logging untouched logs the
    /// default, as the old tap-to-log did).
    private var effectiveOz: Double { typedOz ?? (defaultOz.isFinite && defaultOz > 0 ? defaultOz : 0) }
    /// Total-line echo, split for the Patch 48 restyle (huge number
    /// + smaller grey "{unit} total", baseline-aligned): the typed
    /// amount in its unit when valid, else the default in ounces;
    /// nil when neither exists (a legacy custom drink with no
    /// usable default), when the body shows the prompt instead.
    /// The number text is the raw trimmed typed text when typed
    /// (as the old single-string total was), else the default's
    /// cleanNumber; the suffix unit is the picked unit when typed,
    /// else ounces. Values and conversion are unchanged — only
    /// the presentation splits the string.
    private var totalNumberText: String? {
        if typedOz != nil {
            return amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if defaultOz.isFinite, defaultOz > 0 {
            return defaultOz.cleanNumber
        }
        return nil
    }
    private var totalUnitText: String { typedOz != nil ? unit : "oz" }

    private var hasUnsavedChanges: Bool {
        if let entry {
            return hydrationEditHasUnsavedChanges(amountText: amountText, unit: unit, storedAmountOz: entry.amountOz)
        }
        // Log mode: any typed amount differing from the default
        // (or an invalid non-empty draft) is worth guarding.
        let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        if let typed = typedOz {
            return abs(typed - defaultOz) > 0.0005
        }
        return true
    }

    var body: some View {
        // Pushed-page chrome, identical to the other pushed detail
        // pages: glass field background, card-wrapped controls,
        // page title from `.platonPageTitle` at the destination.
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Log mode only (Patch 48): the big bold drink-name
                // title in the body, above the subline. Edit mode
                // shows no hero name — the page title already
                // carries the drink name.
                if !isEditMode {
                    Text(drinkName)
                        .font(.system(size: PlatonType.title, weight: .bold))
                }
                if let subtitleText {
                    Text(subtitleText)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                // Total restyle (Patch 48, both modes): huge number
                // + smaller grey "{unit} total", baseline-aligned.
                // The 56pt number size is a judgment call (no token
                // exists for it); the suffix uses the 14pt sub token.
                if let totalNumberText {
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text(totalNumberText)
                            .font(.system(size: 56, weight: .bold))
                        Text("\(totalUnitText) total")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Enter an amount")
                        .font(.system(size: PlatonType.title, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                PlatonCard {
                    // Single-row Amount card (Patch 48): "Amount"
                    // label left, white pill field (blue text) +
                    // white pill unit Menu (blue text, oz/ml/cups).
                    // Detail-page-only presentation: the shared
                    // HydrationAmountUnitRow (segmented picker) is
                    // left untouched for the custom-drink form.
                    // Binding and conversion are unchanged — the
                    // Menu writes the same `unit`, and `typedOz`
                    // still converts via hydrationAmountInOz.
                    HStack(spacing: 12) {
                        Text("Amount")
                            .font(.system(size: PlatonType.body))
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        TextField("Amount", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.accent)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Color.white)
                            .clipShape(Capsule())
                            .frame(minWidth: 76, maxWidth: 110)
                            .layoutPriority(1)
                        Menu {
                            ForEach(units, id: \.self) { unitOption in
                                Button(unitOption) { unit = unitOption }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(unit)
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: PlatonType.sub, weight: .semibold))
                            }
                            .foregroundStyle(PlatonColor.accent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Color.white)
                            .clipShape(Capsule())
                        }
                        .accessibilityLabel("Unit, \(unit)")
                    }
                }
                if effectiveOz > 0 {
                    Text("= \(effectiveOz.cleanNumber) oz toward your \(goalOz.cleanNumber) oz goal")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                Button(isEditMode ? "Save" : "Log Beverage") {
                    saveOrLog()
                }
                .platonPrimary()
                .disabled(!isAmountValid)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
        .scrollDismissesKeyboard(.interactively)
        // Reference back control (Patch 45): a white-circle arrow,
        // not the "Back" text button the old editor used — the
        // explicit colors keep the volt tab tint from greening it.
        // The guard runs here because the system chevron cannot
        // ask first. Edge swipe-back still bypasses this guard.
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    if hasUnsavedChanges {
                        showDiscardAlert = true
                    } else {
                        dismiss()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.surfaceSecondary)
                            .frame(width: 36, height: 36)
                        Image(systemName: "arrow.left")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }
            // Reference star (Patch 48): white circle, filled
            // dark/ink when this drink is a favorite — the
            // reference shows a dark filled star, NOT amber.
            // Detail page ONLY: the picker rows keep their amber
            // stars (PlatonCardRow in Design.swift, untouched).
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { toggleStar() } label: {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.surfaceSecondary)
                            .frame(width: 36, height: 36)
                        Image(systemName: isStarred ? "star.fill" : "star")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(isStarred ? .primary : .secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isStarred ? "Unstar \(drinkName)" : "Star \(drinkName)")
            }
            // Keyboard Done toolbar (UM-15, ProfileSetup pattern):
            // the decimal pad has no return key.
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .alert("Discard changes?", isPresented: $showDiscardAlert) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) { }
        } message: {
            Text(isEditMode ? "Your amount change hasn't been saved." : "This drink hasn't been logged yet.")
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

/// Beverage picker (web "Add Beverage" page pattern): a pushed
/// page with a pill search field, a Quick picks section of
/// starred drinks, white-glass card rows, and "+ Create custom
/// drink". Tapping a row (Patch 45) opens the drink detail page,
/// where the amount and unit are edited before anything is
/// logged. There is NO per-row amount field, Unit picker, or Log
/// pill on the row (removed in Patch 24). Custom-drink create +
/// two-tap delete live here too (create pushes NewDrinkPage in
/// the same stack).
private struct BeverageSearchView: View {
    var date: Date
    var onCreateCustomDrink: () -> Void
    /// Row tap (Patch 45): opens the drink detail page instead of
    /// logging immediately — name, default ounces, custom flag,
    /// catalogue category (nil for custom drinks).
    var onOpenDrink: (String, Double, Bool, String?) -> Void

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]

    @AppStorage("platonFavoriteDrinkNames") private var favoriteNamesJSON = "[]"
    @State private var query = ""
    @State private var drinkPendingDelete: CustomDrink?

    private var favoriteNames: [String] { decodeFavoriteDrinkNames(favoriteNamesJSON) }

    private var filteredBundled: [(name: String, amountOz: Double, category: String?)] {
        if query.isEmpty { return bundledDrinks }
        return bundledDrinks.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var filteredCustom: [CustomDrink] {
        if query.isEmpty { return customDrinks }
        return customDrinks.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// Starred drinks, in catalogue order (bundled first, then
    /// custom). Shown only when not searching: Quick picks is a
    /// shortcut section, and a search already narrows the lists
    /// below it.
    private var quickPicks: [(name: String, amountOz: Double, category: String?, isCustom: Bool, drink: CustomDrink?)] {
        let favorites = Set(favoriteNames)
        let bundled = bundledDrinks
            .filter { favorites.contains($0.name) }
            .map { (name: $0.name, amountOz: $0.amountOz, category: $0.category, isCustom: false, drink: nil as CustomDrink?) }
        let custom = customDrinks
            .filter { favorites.contains($0.name) }
            .map { (name: $0.name, amountOz: $0.defaultAmountOz, category: nil as String?, isCustom: true, drink: $0 as CustomDrink?) }
        return bundled + custom
    }

    private func isStarred(_ name: String) -> Bool { favoriteNames.contains(name) }

    private func toggleStar(_ name: String) {
        favoriteNamesJSON = encodeFavoriteDrinkNames(toggleFavoriteDrinkName(favoriteNames, name: name))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Placeholder per the reference ("Search
                // beverages"). The magnifier is the accent blue
                // here (Patch 45, reference form); the shared
                // field stays grey everywhere else.
                PlatonSearchField(placeholder: "Search beverages", text: $query, iconColor: PlatonColor.accent)

                if query.isEmpty {
                    HStack(alignment: .top) {
                        Text("Quick picks")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        Text("Tap a drink to log it — star your favorites")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    // The empty-state line stays as a subline under
                    // the header: it does not fit the header row.
                    if quickPicks.isEmpty {
                        Text("No quick picks yet — star a drink below to pin it here.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(quickPicks, id: \.name) { drink in
                        DrinkRowView(
                            name: drink.name,
                            defaultOz: drink.amountOz,
                            isCustom: drink.isCustom,
                            drink: drink.drink,
                            isStarred: true,
                            subtitle: drink.category,
                            onStar: { toggleStar(drink.name) },
                            onRequestDelete: { drinkPendingDelete = $0 },
                            onOpenDetail: { onOpenDrink(drink.name, drink.amountOz, drink.isCustom, drink.category) }
                        )
                    }
                }

                Text("Drinks")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                if filteredBundled.isEmpty {
                    Text(query.isEmpty ? "No drinks available." : "No drinks match “\(query)”.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                ForEach(filteredBundled, id: \.name) { drink in
                    DrinkRowView(
                        name: drink.name,
                        defaultOz: drink.amountOz,
                        isCustom: false,
                        drink: nil,
                        isStarred: isStarred(drink.name),
                        subtitle: drink.category,
                        onStar: { toggleStar(drink.name) },
                        onRequestDelete: { drinkPendingDelete = $0 },
                        onOpenDetail: { onOpenDrink(drink.name, drink.amountOz, false, drink.category) }
                    )
                }

                Text("My drinks")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                if filteredCustom.isEmpty {
                    Text(query.isEmpty ? "No custom drinks yet." : "No custom drinks match “\(query)”.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                ForEach(filteredCustom) { drink in
                    DrinkRowView(
                        name: drink.name,
                        defaultOz: drink.defaultAmountOz,
                        isCustom: true,
                        drink: drink,
                        isStarred: isStarred(drink.name),
                        subtitle: nil,
                        onStar: { toggleStar(drink.name) },
                        onRequestDelete: { drinkPendingDelete = $0 },
                        onOpenDetail: { onOpenDrink(drink.name, drink.defaultAmountOz, true, nil) }
                    )
                }

            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Pushed-page chrome: the glass field background, matching
        // the Hydration root and the other pushed pages (previously
        // this page rendered on the plain system background).
        .background(PlatonField())
        // "+ Create custom drink" floats pinned at the bottom
        // (reference position), same creation flow as before:
        // the safe-area inset keeps it above the tab bar and out
        // of the scrolling list.
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("+ Create custom drink") { onCreateCustomDrink() }
                    .platonCompactSecondary()
                Spacer()
            }
            .padding(.vertical, 8)
        }
        .alert(
            "Delete this custom drink?",
            isPresented: Binding(
                get: { drinkPendingDelete != nil },
                set: { if !$0 { drinkPendingDelete = nil } }
            ),
            presenting: drinkPendingDelete
        ) { drink in
            // Second tap confirms the delete.
            Button("Delete", role: .destructive) {
                modelContext.delete(drink)
                try? modelContext.save()
                drinkPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { drinkPendingDelete = nil }
        } message: { drink in
            Text("“\(drink.name)” will be removed from your drinks. Logged entries are kept.")
        }
    }
}

/// One drink row in the beverage picker: the shared
/// `PlatonCardRow` — star, name, category subline, trailing
/// amounts — no amount field, no Unit picker, no Log pill. The
/// subline is the catalogue category for bundled drinks; custom
/// drinks carry no category and show none. The trailing shows
/// the existing amount twice, per the reference: bold amount
/// over the same amount grey.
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
    /// Catalogue category subline (nil for custom drinks).
    var subtitle: String? = nil
    var onStar: () -> Void
    var onRequestDelete: (CustomDrink) -> Void
    var onOpenDetail: () -> Void

    /// Whether the drink has a usable default amount: invalid
    /// defaults open the detail page with an empty amount.
    private var logOz: Double? {
        guard defaultOz.isFinite, defaultOz > 0 else { return nil }
        return defaultOz
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PlatonCardRow(
                title: name,
                subtitle: subtitle,
                isStarred: isStarred,
                onStar: onStar,
                onTap: onOpenDetail
            ) {
                HStack(spacing: 12) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(defaultOz.cleanNumber) oz")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("\(defaultOz.cleanNumber) oz")
                            .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                    }
                    if isCustom, let drink {
                        Button("Delete") { onRequestDelete(drink) }
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.danger)
                    }
                }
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
/// close — not a pushed page. Save behaviour and validation are
/// the old pushed page's, unchanged (1–256 oz, decimal pad).
private struct HydrationGoalDialog: View {
    var profile: Profile
    var onDismiss: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var goalText: String = ""
    @State private var showDiscardAlert = false

    /// Whether the dialog holds changes closing would discard:
    /// the typed goal differs from the stored goal (see
    /// `hydrationGoalHasUnsavedChanges`).
    private var hasUnsavedChanges: Bool {
        hydrationGoalHasUnsavedChanges(goalText: goalText, storedGoalOz: profile.hydrationGoalOz)
    }

    /// Assistant-chosen bound, carried over from the pushed
    /// page: a daily goal above 256 oz is not a sane target.
    /// Fractional ounces stay allowed; cleanNumber displays them.
    private var goalValue: Double? {
        guard let value = Double(goalText.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite, value > 0, value <= 256 else { return nil }
        return value
    }

    private func attemptDismiss() {
        if hasUnsavedChanges {
            showDiscardAlert = true
        } else {
            onDismiss()
        }
    }

    var body: some View {
        ZStack {
            // Dimmed backdrop. The X in the card is the close
            // control (as in the reference): a backdrop tap
            // cannot reach this layer past the ScrollView, so
            // none is promised.
            Color.black.opacity(0.35)
                .ignoresSafeArea()
            // Centered card in a ScrollView so the keyboard
            // lifts it instead of covering the Save button.
            GeometryReader { geometry in
                ScrollView {
                    VStack {
                        Spacer(minLength: 0)
                        dialogCard
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: geometry.size.height)
                    .padding(PlatonLayout.margin)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .alert("Discard changes?", isPresented: $showDiscardAlert) {
            Button("Discard", role: .destructive) { onDismiss() }
            Button("Keep editing", role: .cancel) { }
        } message: {
            Text("Your goal change hasn't been saved.")
        }
        .onAppear { goalText = profile.hydrationGoalOz.cleanNumber }
    }

    private var dialogCard: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Daily goal")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("How much you aim to drink each day.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { attemptDismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                HStack {
                    TextField("Ounces", text: $goalText)
                        .keyboardType(.decimalPad)
                        .platonField()
                    Text("oz")
                        .foregroundStyle(.secondary)
                }
                if !goalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, goalValue == nil {
                    Text("Enter a goal between 1 and 256 oz.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.danger)
                }
                Button("Save goal") {
                    if let value = goalValue {
                        profile.hydrationGoalOz = value
                        try? modelContext.save()
                        onDismiss()
                    }
                }
                .platonPrimary()
                .disabled(goalValue == nil)
            }
        }
    }
}

/// Custom-drink creation, pushed from the beverage picker in the
/// same stack (was a sheet stacked over the picker sheet). Back
/// discards the draft; Save stores and pops.
private struct NewDrinkPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]

    @State private var newDrinkName = ""
    @State private var newDrinkAmount = ""
    @State private var newDrinkUnit = "oz"
    /// Validation errors show only after the first edit
    /// attempt (UM-14): never on first render, when every
    /// field is still empty. Set by any field change and by
    /// a Save tap.
    @State private var didAttemptSave = false
    /// Discard confirmation (UM-18): set when Back is tapped
    /// with a draft typed.
    @State private var showDiscardAlert = false

    private let units = ["oz", "ml", "cups"]

    /// Whether the form holds a draft Back would discard: any
    /// field typed, or a non-default unit picked.
    private var hasUnsavedChanges: Bool {
        newDrinkHasUnsavedChanges(name: newDrinkName, amountText: newDrinkAmount, unit: newDrinkUnit)
    }

    /// Validation message for the custom-drink form, or nil when
    /// the form is valid. Name is trimmed, the default amount must be
    /// greater than 0 (in the picked unit), and duplicate names —
    /// against other custom drinks AND bundled drinks —
    /// (case-insensitive, trimmed) are rejected.
    private var newDrinkErrorMessage: String? {
        customDrinkValidationError(
            name: newDrinkName,
            amountText: newDrinkAmount,
            existingNames: customDrinks.map(\.name),
            bundledNames: bundledDrinks.map(\.name),
            unit: newDrinkUnit
        )
    }

    var body: some View {
        // Pushed-page chrome, identical to the other pushed detail
        // pages: glass field background, card-wrapped fields, bottom
        // clearance. Validation and save behaviour are untouched.
        ScrollView {
            VStack(spacing: PlatonLayout.gap) {
                PlatonCard {
                    VStack(spacing: PlatonLayout.gap) {
                        TextField("Drink name", text: $newDrinkName)
                            .platonField()
                            .onChange(of: newDrinkName) { _, _ in didAttemptSave = true }
                        HydrationAmountUnitRow(amountText: $newDrinkAmount, unit: $newDrinkUnit, amountPlaceholder: "Default amount", units: units)
                            .onChange(of: newDrinkAmount) { _, _ in didAttemptSave = true }
                            .onChange(of: newDrinkUnit) { _, _ in didAttemptSave = true }
                    }
                }
                // Gated on the first edit attempt (UM-14): the
                // empty form opens with no red error showing.
                if didAttemptSave, let message = newDrinkErrorMessage {
                    Text(message)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.danger)
                }
                Button("Save drink") {
                    didAttemptSave = true
                    guard newDrinkErrorMessage == nil,
                          let amountOz = hydrationLogOunces(typedAmountText: newDrinkAmount, defaultOz: 0, unit: newDrinkUnit) else { return }
                    let trimmedName = newDrinkName.trimmingCharacters(in: .whitespacesAndNewlines)
                    modelContext.insert(CustomDrink(name: trimmedName, defaultAmountOz: amountOz))
                    try? modelContext.save()
                    dismiss()
                }
                .platonPrimary()
                .disabled(newDrinkErrorMessage != nil)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
        .scrollDismissesKeyboard(.interactively)
        // Custom back chevron (UM-18) + keyboard Done toolbar
        // (UM-15, ProfileSetup pattern). Edge swipe-back still
        // bypasses the discard guard; see BeverageDetailPage.
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    if hasUnsavedChanges {
                        showDiscardAlert = true
                    } else {
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                        Text("Back")
                    }
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .alert("Discard changes?", isPresented: $showDiscardAlert) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) { }
        } message: {
            Text("Your custom drink hasn't been saved.")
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

/// Converts one amount in `unit` (oz/ml/cups) to ounces, using
/// the shared `PlatonConversion.mlPerFluidOunce` token (UN-3). The
/// logged-entry editor and `hydrationLogOunces` both route
/// through this helper, so the ml factor cannot drift between
/// them.
func hydrationAmountInOz(_ amount: Double, unit: String) -> Double {
    switch unit {
    case "ml": return amount / PlatonConversion.mlPerFluidOunce
    case "cups": return amount * 8
    default: return amount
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
