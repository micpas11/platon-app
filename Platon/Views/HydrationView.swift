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

// MARK: - Favorite drinks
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
    /// Logged-entry delete confirmation (Patch 59, D-27): the
    /// centered `.pop` dialog must cover the whole tab, so the
    /// pending entry lives here at the root and the row only
    /// reports the request — the row itself hosts no dialog.
    @State private var entryPendingDelete: HydrationEntry?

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
                            Text("of \(goalOz.cleanNumber) oz goal · \(ozToGo.cleanNumber) oz to go")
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
                                            .foregroundStyle(PlatonColor.faint)
                                        Text("Tap + to add your first beverage.")
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .foregroundStyle(PlatonColor.faint)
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
                                            HydrationRow(
                                                entry: entry,
                                                onTap: {
                                                    path.append(.editEntry(entry.persistentModelID))
                                                },
                                                onRequestDelete: {
                                                    entryPendingDelete = entry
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
                            .platonPageTitle("Edit drink")
                    }
                case .newDrink:
                    NewDrinkPage()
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
            // Logged-entry delete confirmation (Patch 59, D-27):
            // same shared `.pop` chrome as every other
            // confirmation in this file; copy verbatim from the
            // former system alert. Cancel leaves the row's Delete
            // slot open, as before.
            if let pendingDelete = entryPendingDelete {
                HydrationConfirmDialog(
                    title: "Delete this drink entry?",
                    message: "“\(pendingDelete.drinkName)” (\(pendingDelete.amountOz.cleanNumber) oz) will be removed. This can't be undone.",
                    confirmTitle: "Delete",
                    cancelTitle: "Cancel",
                    onConfirm: {
                        modelContext.delete(pendingDelete)
                        try? modelContext.save()
                        entryPendingDelete = nil
                    },
                    onCancel: { entryPendingDelete = nil }
                )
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
                    .foregroundStyle(PlatonColor.text)
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surface)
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
                        .foregroundStyle(PlatonColor.text)
                    Text(shortDayDate)
                        .font(.system(size: PlatonType.footnote, weight: .semibold))
                        .foregroundStyle(PlatonColor.faint)
                }
            }
            .buttonStyle(.plain)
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
/// Delete is confirmed (UM-13, Patch 59 D-27): tapping Delete
/// reports the request to the tab root, which shows the shared
/// centered `.pop` confirmation over the whole tab; Cancel
/// leaves the row open. Tap-when-open closes: tapping the row
/// (or the reserved slot) while Delete is open closes Delete
/// instead of opening the editor — the only way to reach the
/// editor is tapping a closed row.
private struct HydrationRow: View {
    var entry: HydrationEntry
    var onTap: () -> Void
    /// Delete request (Patch 59): the row owns no dialog — the
    /// confirmation lives at the tab root (see `HydrationView`).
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

            // Reserved Delete slot (UM-12): constant width, so
            // the content beside it never reflows.
            Color.clear
                .frame(width: deleteWidth)
                .overlay(alignment: .trailing) {
                    // Reference Delete (Patch 45): trash icon over
                    // the label, stacked in the reserved slot.
                    Button { onRequestDelete() } label: {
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
                    unitMenu
                }
            } else {
                HStack(spacing: PlatonLayout.gap) {
                    amountLabel
                    Spacer()
                    PlatonPInput(placeholder: amountPlaceholder, text: $amountText)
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
    /// `PlatonUnitPill`, composed inline because the pill also
    /// carries the `Menu` chevron. `PlatonUnitPill` itself is a
    /// bare text label and cannot host the chevron/Menu label.
    private var unitMenu: some View {
        Menu {
            ForEach(units, id: \.self) { unitOption in
                Button(unitOption) { unit = unitOption }
            }
        } label: {
            HStack(spacing: 4) {
                Text(unit)
                    .font(.system(size: PlatonType.body, weight: .bold))
                Image(systemName: "chevron.down")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
            }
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
/// their own back action, so discard guards are preserved.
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
/// D-11 — the reference shows it in both modes, duplicating the
/// edit-mode page title) above the subline, the `.d2-oz-big` total,
/// the `.prow` Amount row, the goal line, and Log Beverage / Save.
/// Amount editing lives HERE, not on the picker rows. Back asks
/// first when the draft differs (the UM-18 pattern, Patch 59 D-27
/// via the shared `.pop` dialog); edge swipe-back still bypasses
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

    /// Subtitle (Patch 67, V-96): JS `openDrinkDetail` (v.126
    /// L34430) sets the subtitle UNCONDITIONALLY to `kind +
    /// " · usually " + qty + " " + unit` in BOTH modes — edit mode
    /// used to show the category alone. The computation below is
    /// now mode-blind: "{category} · usually {default} oz" (the
    /// "usually" half alone when the drink has no category).
    /// Nothing when there is neither a category nor a usable
    /// default. Sizes stay: 16/medium, muted, 4pt gap (`.dbrand`).
    private var subtitleText: String? {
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
        // `.sheet-top` chrome (Patch 67, D-39) over the pushed-page
        // glass field background. The system navigation bar is
        // hidden (see `.toolbar(.hidden)` below); the title lives
        // in the top bar — "Add Beverage" in log mode, the drink
        // name in edit mode, matching the destination titles this
        // replaces. The back circle is also the V-97 fix:
        // surface-2 fill, no shadow. The discard guard runs on
        // the top-bar back action; edge swipe-back still
        // bypasses it.
        VStack(spacing: 0) {
            HydrationSheetTopBar(
                title: isEditMode ? drinkName : "Add Beverage",
                onBack: {
                    if hasUnsavedChanges {
                        showDiscardAlert = true
                    } else {
                        dismiss()
                    }
                }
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
                // Amount row (Patch 59, D-14): the reference `.prow`
                // — surface fill, radius 18, padding 14/16, 16/600
                // label — with an 84pt `.pinput` field
                // (`PlatonPInput`: surface-2, radius 10, link
                // 16/700 centered, padding 10/4) and a `.punit`
                // pill selector (surface-2, radius 10, link
                // 16/700, padding 10/12). The unconditional
                // `Color.white` capsule backgrounds are gone —
                // wrong in Dark. Binding and conversion are
                // unchanged — the Menu writes the same `unit`,
                // and `typedOz` still converts via
                // hydrationAmountInOz. The Log button stays in
                // flow below (§10 gap — pinning has no reference
                // value for a pushed page).
                HStack(spacing: 12) {
                    Text("Amount")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer()
                    PlatonPInput(placeholder: "Amount", text: $amountText)
                    Menu {
                        ForEach(units, id: \.self) { unitOption in
                            Button(unitOption) { unit = unitOption }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(unit)
                                .font(.system(size: PlatonType.body, weight: .bold))
                            Image(systemName: "chevron.down")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                        }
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
                if effectiveOz > 0 {
                    // Converted-amount note (Patch 59, D-15):
                    // `.sheet-note`, left-aligned variant — 14/500
                    // faint, 14pt top margin (12pt stack spacing
                    // + 2pt here). Wording unchanged.
                    Text("= \(effectiveOz.cleanNumber) oz toward your \(goalOz.cleanNumber) oz goal")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                        .padding(.top, 2)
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
        // Discard confirmation (Patch 59, D-27): the shared
        // centered `.pop` dialog over the page — no system alert
        // remains. Copy verbatim from the former alert.
        .overlay {
            if showDiscardAlert {
                HydrationConfirmDialog(
                    title: "Discard changes?",
                    message: isEditMode ? "Your amount change hasn't been saved." : "This drink hasn't been logged yet.",
                    confirmTitle: "Discard",
                    cancelTitle: "Keep editing",
                    onConfirm: { dismiss() },
                    onCancel: { showDiscardAlert = false }
                )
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
/// a pushed page with a pill search field, `.foodrow` drink rows,
/// section headers, and "+ Create custom drink". Tapping a row
/// (Patch 45) opens the drink detail page, where the amount and
/// unit are edited before anything is logged. There is NO
/// per-row amount field, Unit picker, or Log pill on the row
/// (removed in Patch 24). Custom-drink create + two-tap delete
/// live here too (create pushes NewDrinkPage in the same stack).
/// The starred shortcut section was removed (Patch 59, D-02,
/// decision 3): starring still exists on every row and on the
/// detail page; only the starred shortcut section is gone.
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
    /// (2 + 12 + 12 — the CSS margin-collapse value). The native
    /// per-list wordings are kept — only the note STYLE is aligned
    /// to the reference.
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

                sectionHeader("Drinks")
                if filteredBundled.isEmpty {
                    sheetNote(query.isEmpty ? "No drinks available." : "No drinks match “\(query)”.")
                } else {
                    // `.foodrow` rows stack at 10pt (D-04).
                    VStack(spacing: 10) {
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
                    }
                }

                sectionHeader("My drinks")
                if filteredCustom.isEmpty {
                    sheetNote(query.isEmpty ? "No custom drinks yet." : "No custom drinks match “\(query)”.")
                } else {
                    VStack(spacing: 10) {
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
                }

            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        }
        // Pushed-page chrome: the glass field background, matching
        // the Hydration root and the other pushed pages (previously
        // this page rendered on the plain system background).
        .background(PlatonField())
        .toolbar(.hidden, for: .navigationBar)
        // "+ Create custom drink" pinned at the bottom (Patch 59,
        // D-08; Patch 67, V-95): a full-width 52pt button in a
        // `.logwrap` footer — 18pt top padding, 2pt bottom
        // padding, sheet-bg background. The button uses the LOCAL
        // `HydrationCreateDrinkButtonStyle` (do NOT migrate it to
        // `.platonSecondary()` or back to the shared compact
        // style): surface-2 fill + `var(--text)` text is the
        // reference `.logbtn` override, and the shared compact
        // style forces `.primary` text. Full width comes from
        // the label's max-width frame (the style's capsule fills
        // the label); the pinned inset is kept (pinning in a
        // pushed page has no reference value).
        .safeAreaInset(edge: .bottom) {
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
        // Custom-drink delete confirmation (Patch 59, D-26/D-27):
        // the armed pill on the row asks first (two-tap); this
        // shared `.pop` dialog is the confirmation — no system
        // alert remains. Copy verbatim from the former alert.
        .overlay {
            if let drink = drinkPendingDelete {
                HydrationConfirmDialog(
                    title: "Delete this custom drink?",
                    message: "“\(drink.name)” will be removed from your drinks. Logged entries are kept.",
                    confirmTitle: "Delete",
                    cancelTitle: "Cancel",
                    onConfirm: {
                        modelContext.delete(drink)
                        try? modelContext.save()
                        drinkPendingDelete = nil
                    },
                    onCancel: { drinkPendingDelete = nil }
                )
            }
        }
    }
}

/// One drink row in the beverage picker (Patch 59, D-04–D-07,
/// D-26): the reference `.foodrow` — star, name, category
/// subline, trailing amounts — no amount field, no Unit picker,
/// no Log pill. The subline is the catalogue category for
/// bundled drinks; custom drinks carry no category and show
/// none. The trailing shows the existing amount twice, per the
/// reference: 14/600 tabular over 12/500 faint.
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
    /// Catalogue category subline (nil for custom drinks).
    var subtitle: String? = nil
    var onStar: () -> Void
    var onRequestDelete: (CustomDrink) -> Void
    var onOpenDetail: () -> Void

    /// Two-step delete arm (Patch 59, D-26): the first tap arms
    /// the pill (danger-solid fill, white text); the second tap
    /// requests the delete, which the picker confirms in the
    /// shared `.pop` dialog. Arming is per-row state.
    @State private var deleteArmed = false

    /// Whether the drink has a usable default amount: invalid
    /// defaults open the detail page with an empty amount.
    private var logOz: Double? {
        guard defaultOz.isFinite, defaultOz > 0 else { return nil }
        return defaultOz
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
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

/// Centered confirmation dialog on the shared `.pop` chrome
/// (Patch 59, D-27, user decision 4): every discard/delete
/// confirmation in this file routes through this one helper —
/// no system `.alert` confirmations remain in the audited areas.
/// Chrome comes from `PlatonPopDialog` (surface-solid card,
/// radius 22, padding 22, max-width 330, shared scrim, 32pt
/// close circle; the X runs the cancel action). The message
/// rides the `.pop-sub` subtitle slot; copy is passed verbatim
/// from each former alert. Buttons use the `.pop-clear` /
/// `.pop-stop` geometry (full width, 1pt line border, radius
/// 12, 14/600, padding 11, min-height 44, 14pt top margin):
/// the confirm action in danger ink, the cancel action in text
/// ink — the CSS colors both classes danger, but both are
/// Clear/Stop actions there; a danger-colored "Cancel" /
/// "Keep editing" would misread, so the safe action takes text
/// ink (flagged in the fix log). The 10pt gap between the two
/// buttons is the `.dangeractions` column gap — the nearest
/// quoted button-column rhythm; no pop-specific second-button
/// gap is quoted. Present as a full-screen overlay (or a layer
/// inside one); the component fills its container.
private struct HydrationConfirmDialog: View {
    var title: String
    var message: String
    var confirmTitle: String
    var cancelTitle: String
    var onConfirm: () -> Void
    var onCancel: () -> Void

    var body: some View {
        PlatonPopDialog(title: title, subtitle: message, onClose: onCancel) {
            VStack(spacing: 0) {
                Button(confirmTitle, action: onConfirm)
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.danger)
                    .padding(11)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(PlatonColor.line, lineWidth: 1)
                    )
                    .padding(.top, 14)
                Button(cancelTitle, action: onCancel)
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                    .padding(11)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(PlatonColor.line, lineWidth: 1)
                    )
                    .padding(.top, 10)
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
                subtitle: "How much you aim to drink each day.",
                onClose: attemptDismiss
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
                        Text("oz")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        Spacer()
                    }
                    .padding(16)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.top, 16)
                    if !goalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, goalValue == nil {
                        Text("Enter a goal between 1 and 256 oz.")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.danger)
                            .padding(.top, 12)
                    }
                    Button("Save goal") {
                        if let value = goalValue {
                            profile.hydrationGoalOz = value
                            try? modelContext.save()
                            onDismiss()
                        }
                    }
                    .platonPopStart()
                    .padding(.top, 14)
                    .disabled(goalValue == nil)
                    // Reference `:disabled` opacity 0.45 — the
                    // shared pop-start style carries no disabled
                    // handling, so it is applied here at the
                    // call site (D-25).
                    .opacity(goalValue == nil ? 0.45 : 1)
                }
            }
            // Discard confirmation (D-27): the shared `.pop`
            // dialog layered over the goal dialog — no system
            // alert remains. Copy verbatim from the former alert.
            if showDiscardAlert {
                HydrationConfirmDialog(
                    title: "Discard changes?",
                    message: "Your goal change hasn't been saved.",
                    confirmTitle: "Discard",
                    cancelTitle: "Keep editing",
                    onConfirm: { onDismiss() },
                    onCancel: { showDiscardAlert = false }
                )
            }
        }
        .onAppear { goalText = profile.hydrationGoalOz.cleanNumber }
    }
}

/// Custom-drink creation, pushed from the beverage picker in the
/// same stack (was a sheet stacked over the picker sheet). Back
/// discards the draft; Create Drink stores and pops.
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
        // `.sheet-top` chrome (Patch 67, D-39) over the pushed-page
        // glass field background. The system navigation bar is
        // hidden (see `.toolbar(.hidden)` below); the top-bar
        // title "Custom drink" matches the destination title this
        // replaces (v.126 L5345 `.sheet-title`), while the hero
        // below is "New drink" (V-98). The discard guard runs on
        // the top-bar back action; edge swipe-back still bypasses
        // it. Validation and save behaviour are untouched.
        VStack(spacing: 0) {
            HydrationSheetTopBar(title: "Custom drink", onBack: {
                if hasUnsavedChanges {
                    showDiscardAlert = true
                } else {
                    dismiss()
                }
            }) {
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
                            .onChange(of: newDrinkName) { _, _ in didAttemptSave = true }
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    // Amount row (Patch 67, V-99): the `.prow`
                    // container + "Amount" label live inside
                    // `HydrationAmountUnitRow`; placeholder "12"
                    // (HTML L5355).
                    HydrationAmountUnitRow(amountText: $newDrinkAmount, unit: $newDrinkUnit, amountPlaceholder: "12", units: units)
                        .onChange(of: newDrinkAmount) { _, _ in didAttemptSave = true }
                        .onChange(of: newDrinkUnit) { _, _ in didAttemptSave = true }
                // Gated on the first edit attempt (UM-14): the
                // empty form opens with no red error showing.
                // `.formerr`: 14/600 danger (Patch 59, D-20).
                if didAttemptSave, let message = newDrinkErrorMessage {
                    Text(message)
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Create Drink") {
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
        .scrollDismissesKeyboard(.interactively)
        }
        .background(PlatonField())
        // System navigation bar hidden (Patch 67, D-39): the
        // `.sheet-top` row above is the page chrome. The keyboard
        // Done toolbar is a separate placement and is kept. Edge
        // swipe-back still bypasses the discard guard; see
        // BeverageDetailPage.
        .toolbar(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        // Discard confirmation (Patch 59, D-27): the shared
        // centered `.pop` dialog over the page — no system alert
        // remains. Copy verbatim from the former alert.
        .overlay {
            if showDiscardAlert {
                HydrationConfirmDialog(
                    title: "Discard changes?",
                    message: "Your custom drink hasn't been saved.",
                    confirmTitle: "Discard",
                    cancelTitle: "Keep editing",
                    onConfirm: { dismiss() },
                    onCancel: { showDiscardAlert = false }
                )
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
