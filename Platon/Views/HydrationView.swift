import SwiftUI
import SwiftData
import UIKit

/// One entry of `beverages.json`, the single source for the drink
/// catalogue. The JSON shape (verified read-only) is an array of
/// objects with `name`, `defaultAmountOz`, and `unit` (all "oz" in
/// the bundled file). No personal-plan drinks are in the file: every
/// name is a generic drink.
struct BeverageCatalogEntry: Decodable {
    var name: String
    var defaultAmountOz: Double
    var unit: String
}

/// Decodes the bundled `beverages.json` catalogue into
/// (name, amountOz) pairs, keeping only entries whose unit is ounces
/// with a non-empty name and a positive default amount. Returns []
/// when the data does not decode, so the caller can fall back.
func beverageCatalogEntries(from data: Data) -> [(name: String, amountOz: Double)] {
    guard let decoded = try? JSONDecoder().decode([BeverageCatalogEntry].self, from: data) else {
        return []
    }
    return decoded
        .filter { $0.unit.lowercased() == "oz" && !$0.name.isEmpty && $0.defaultAmountOz > 0 }
        .map { (name: $0.name, amountOz: $0.defaultAmountOz) }
}

private enum BeverageCatalog {
    /// Loads `beverages.json` from the bundle. Falls back to the
    /// hard-coded list verbatim (the pre-Patch-20 list) only when the
    /// resource is missing, undecodable, or yields no usable entries.
    /// The JSON values are truth when loadable: Water 16 oz (not 8),
    /// Cola/Diet Cola (not "Soda"), Whole Milk, Orange Juice, and the
    /// JSON-only drinks (Protein Shake, Almond Milk, Iced Tea, Energy
    /// Drink, Lemonade) are all taken from the file.
    static func load() -> [(name: String, amountOz: Double)] {
        if let url = Bundle.main.url(forResource: "beverages", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            let loaded = beverageCatalogEntries(from: data)
            if !loaded.isEmpty { return loaded }
        }
        return fallbackBundledDrinks
    }
}

/// Fallback drink list (the pre-Patch-20 hard-coded list, verbatim),
/// used only when `beverages.json` cannot be loaded or decoded.
private let fallbackBundledDrinks: [(name: String, amountOz: Double)] = [
    ("Water", 8),
    ("Water bottle", 16.9),
    ("Coffee", 8),
    ("Black tea", 8),
    ("Green tea", 8),
    ("Sparkling water", 12),
    ("Soda", 12),
    ("Sports drink", 20),
    ("Milk", 8),
    ("Juice", 8),
]

/// Millilitres-per-fluid-ounce lives in the single shared token
/// `PlatonConversion.mlPerFluidOunce` (Design.swift, UN-3) — no
/// local copy, so the ml factor cannot drift between files.

/// Bundled generic drinks (not the user's personal plan drinks),
/// loaded from `beverages.json` with the fallback above.
private let bundledDrinks: [(name: String, amountOz: Double)] = BeverageCatalog.load()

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
/// The beverage picker, goal editor, logged-entry editor, and
/// custom-drink form are all pushes — no stacked sheets.
private enum HydrationPage: Hashable {
    case beverages(date: Date)
    case goal
    case editEntry(PersistentIdentifier)
    case newDrink
}

struct HydrationView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \HydrationEntry.date) private var allEntries: [HydrationEntry]

    @State private var selectedDate = Date()
    @State private var drinksExpanded = false
    @State private var path: [HydrationPage] = []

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
                    // still reads "0 oz to go".
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(relativeDayLabel)
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                Spacer()
                                Button { path.append(.goal) } label: {
                                    Text("Goal \(goalOz.cleanNumber) oz/day · Edit")
                                        .font(.system(size: PlatonType.sub, weight: .semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(PlatonColor.accent)
                                        .foregroundStyle(PlatonColor.buttonInk)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            HStack(alignment: .lastTextBaseline, spacing: 4) {
                                Text("\(totalOz.cleanNumber)")
                                    .font(.system(size: PlatonType.hero, weight: .bold))
                                Text("oz")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Text("of \(goalOz.cleanNumber) oz goal · \(ozToGo.cleanNumber) oz to go")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                            PlatonBar(value: totalOz, topOfRange: goalOz, fillColor: PlatonColor.aqua, height: 12)
                            HStack {
                                Text("0 oz")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(goalOz.cleanNumber) oz goal")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    // Drinks log, collapsed by default. Header row
                    // (reference form): "Drinks" + count + chevron
                    // toggles the list; the white circle "+" beside
                    // it is a SIBLING button (not nested in the
                    // toggle label) opening the same Add Beverage
                    // page the old full-width button opened.
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Button {
                                    drinksExpanded.toggle()
                                } label: {
                                    HStack {
                                        Text("Drinks")
                                            .font(.system(size: PlatonType.title3, weight: .semibold))
                                        Spacer()
                                        Text("\(dayEntries.count) logged")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(.secondary)
                                        Image(systemName: drinksExpanded ? "chevron.up" : "chevron.down")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Button { path.append(.beverages(date: selectedDate)) } label: {
                                    ZStack {
                                        Circle()
                                            .fill(Color.white)
                                            .frame(width: 36, height: 36)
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
                                    PlatonEmptyState(message: isToday ? "No drinks logged yet today." : "No drinks logged on this day.", systemImage: "drop")
                                } else {
                                    ForEach(dayEntries) { entry in
                                        HydrationRow(entry: entry) {
                                            path.append(.editEntry(entry.persistentModelID))
                                        }
                                    }
                                }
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
                    BeverageSearchView(
                        date: date,
                        onCreateCustomDrink: { path.append(.newDrink) },
                        onLogged: { path.removeAll() }
                    )
                    .platonPageTitle("Add Beverage")
                case .goal:
                    if let profile {
                        HydrationGoalPage(profile: profile)
                            .platonPageTitle("Daily goal")
                    }
                case .editEntry(let id):
                    if let entry = allEntries.first(where: { $0.persistentModelID == id }) {
                        HydrationEditPage(entry: entry)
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
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            Spacer()
            // Centre tap returns to today (the old standalone
            // "Today" button's action, relocated onto the label
            // so the reference two-line centre keeps it); inert
            // while already on today.
            Button { selectedDate = Date() } label: {
                VStack(spacing: 2) {
                    Text(relativeDayLabel)
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    Text(shortDayDate)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(isToday)
            Spacer()
            Button { moveDay(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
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
/// card glass with no field-gradient background of its own.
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
                    Text(entry.drinkName).font(.system(size: PlatonType.body)).lineLimit(1)
                    Text(entry.date, style: .time)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(entry.amountOz.cleanNumber) oz")
                    .font(.system(size: PlatonType.body, weight: .semibold))
            }
            .padding(.vertical, 4)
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
                    Button("Delete") { showDeleteConfirmation = true }
                        .frame(width: revealedDeleteWidth)
                        .frame(maxHeight: .infinity)
                        .background(PlatonColor.danger)
                        // Theme-aware danger ink (UN-3): white
                        // text on the Dark danger salmon would
                        // be low-contrast; `buttonInk` reads
                        // white on the Light danger red and dark
                        // navy on the Dark danger salmon.
                        .foregroundStyle(PlatonColor.buttonInk)
                        .font(.system(size: PlatonType.body, weight: .semibold))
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
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .animation(.easeOut(duration: 0.2), value: isDeleteOpen)
        .gesture(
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

/// Logged-entry editor, pushed from the Drinks log. The amount
/// + unit picker stays HERE (the amount-edit path for a logged
/// entry), not on the picker rows. Back discards the draft;
/// Save converts and stores, then pops. PARITY CHECK (flagged):
/// whether the web build offers amount editing on its picker
/// rows is unknown from the screenshots — the native amount-edit
/// path is this editor, reached by tapping a logged entry.
private struct HydrationEditPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    var entry: HydrationEntry

    @State private var amountText = ""
    @State private var unit = "oz"
    /// Discard confirmation (UM-18): set when Back is tapped
    /// with unsaved changes.
    @State private var showDiscardAlert = false

    private let units = ["oz", "ml", "cups"]

    /// Whether the editor holds changes Back would discard
    /// (UM-18): the typed amount, converted from its unit,
    /// differs from the stored ounces (see
    /// `hydrationEditHasUnsavedChanges`).
    private var hasUnsavedChanges: Bool {
        hydrationEditHasUnsavedChanges(amountText: amountText, unit: unit, storedAmountOz: entry.amountOz)
    }

    /// The typed amount is a finite positive number, or the Save
    /// button stays disabled (pasted "inf" / overflow never saves).
    private var isEditAmountValid: Bool {
        guard let amount = Double(amountText), amount.isFinite, amount > 0 else { return false }
        let converted = hydrationAmountInOz(amount, unit: unit)
        return converted.isFinite && converted > 0
    }

    var body: some View {
        // Pushed-page chrome, identical to the other pushed detail
        // pages: glass field background, card-wrapped controls, page
        // title from `.platonPageTitle` at the destination, bottom
        // clearance. Only the container changed: the amount field,
        // Unit picker, and Save behaviour below are untouched.
        ScrollView {
            VStack(spacing: PlatonLayout.gap) {
                PlatonCard {
                    HydrationAmountUnitRow(amountText: $amountText, unit: $unit, amountPlaceholder: "Amount", units: units)
                }
                Button("Save") {
                    // Save must not dismiss when invalid: the
                    // button is disabled at <= 0 or non-finite,
                    // and this guard is the second line of
                    // defence.
                    guard let amount = Double(amountText), amount.isFinite, amount > 0 else { return }
                    // The entry stores amountOz only: the unit
                    // picked here is a conversion aid and is NOT
                    // preserved — reopening this editor always
                    // shows ounces (see onAppear).
                    let converted = hydrationAmountInOz(amount, unit: unit)
                    guard converted.isFinite, converted > 0 else { return }
                    entry.amountOz = converted
                    try? modelContext.save()
                    dismiss()
                }
                .platonPrimary()
                .disabled(!isEditAmountValid)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
        .scrollDismissesKeyboard(.interactively)
        // Custom back chevron (UM-18): the system chevron cannot
        // ask first, so Back with unsaved changes shows the
        // discard confirmation instead of popping silently.
        // Edge swipe-back still bypasses this guard — SwiftUI
        // offers no interception for it; that limit is flagged
        // in the report, not hidden.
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
            Text("Your amount change hasn't been saved.")
        }
        .onAppear {
            // cleanNumber, not full-Double precision: a stored
            // 16.899999… oz must not reopen as a long decimal.
            // The original unit is not preserved (amountOz
            // only), so the unit picker restarts at ounces —
            // assigned explicitly here, not left to fresh
            // @State, so the comment and the code agree.
            amountText = entry.amountOz.cleanNumber
            unit = "oz"
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// Beverage picker (web "Add Beverage" page pattern): a pushed
/// page with a pill search field, a Quick picks section of
/// starred drinks, white-glass card rows, and "+ Create custom
/// drink". Tapping a row logs that drink at its default amount
/// and returns to the Hydration tab. There is NO per-row amount
/// field, Unit picker, or Log pill on the row (removed in Patch
/// 24); amount editing for a logged entry lives in
/// HydrationEditPage. Custom-drink create + two-tap delete live
/// here too (create pushes NewDrinkPage in the same stack).
private struct BeverageSearchView: View {
    var date: Date
    var onCreateCustomDrink: () -> Void
    var onLogged: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]

    @AppStorage("platonFavoriteDrinkNames") private var favoriteNamesJSON = "[]"
    @State private var query = ""
    @State private var drinkPendingDelete: CustomDrink?

    private var favoriteNames: [String] { decodeFavoriteDrinkNames(favoriteNamesJSON) }

    private var filteredBundled: [(name: String, amountOz: Double)] {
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
    private var quickPicks: [(name: String, amountOz: Double, isCustom: Bool, drink: CustomDrink?)] {
        let favorites = Set(favoriteNames)
        let bundled = bundledDrinks
            .filter { favorites.contains($0.name) }
            .map { (name: $0.name, amountOz: $0.amountOz, isCustom: false, drink: nil as CustomDrink?) }
        let custom = customDrinks
            .filter { favorites.contains($0.name) }
            .map { (name: $0.name, amountOz: $0.defaultAmountOz, isCustom: true, drink: $0 as CustomDrink?) }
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
                // beverages"). The magnifier stays the shared
                // `PlatonSearchField` grey: a blue magnifier needs
                // a Design.swift change, outside this file's scope.
                PlatonSearchField(placeholder: "Search beverages", text: $query)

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
                            date: date,
                            isStarred: true,
                            onStar: { toggleStar(drink.name) },
                            onRequestDelete: { drinkPendingDelete = $0 },
                            onLogged: onLogged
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
                        date: date,
                        isStarred: isStarred(drink.name),
                        onStar: { toggleStar(drink.name) },
                        onRequestDelete: { drinkPendingDelete = $0 },
                        onLogged: onLogged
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
                        date: date,
                        isStarred: isStarred(drink.name),
                        onStar: { toggleStar(drink.name) },
                        onRequestDelete: { drinkPendingDelete = $0 },
                        onLogged: onLogged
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
/// `PlatonCardRow` — star, name, trailing amounts — no amount
/// field, no Unit picker, no Log pill. There is NO category
/// subline: no category data exists anywhere (beverages.json
/// and CustomDrink carry name + default amount only), so none
/// is invented. The trailing shows the existing amount twice,
/// per the reference: bold amount over the same amount grey.
/// Tapping the row logs the drink at its default amount (the
/// web tap-to-log pattern) and returns to the Hydration tab
/// via `onLogged`. A legacy custom drink with a non-positive
/// default cannot be logged by tapping: the row says so
/// instead of logging 0 oz (the old Log button was disabled
/// in exactly that state).
private struct DrinkRowView: View {
    var name: String
    var defaultOz: Double
    var isCustom: Bool
    var drink: CustomDrink?
    var date: Date
    var isStarred: Bool
    var onStar: () -> Void
    var onRequestDelete: (CustomDrink) -> Void
    var onLogged: () -> Void

    @Environment(\.modelContext) private var modelContext

    /// The amount a tap would log, or nil when the default is not
    /// a finite positive amount: invalid defaults never log.
    private var logOz: Double? {
        guard defaultOz.isFinite, defaultOz > 0 else { return nil }
        return defaultOz
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PlatonCardRow(
                title: name,
                isStarred: isStarred,
                onStar: onStar,
                onTap: {
                    guard let oz = logOz else { return }
                    modelContext.insert(HydrationEntry(date: logDate, drinkName: name, amountOz: oz, isCustomDrink: isCustom))
                    try? modelContext.save()
                    onLogged()
                }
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

    /// The selected day, at the time the drink is actually logged.
    /// HydrationEntry carries a single date field (no separate
    /// logged-at timestamp), so the entry date is the selected day
    /// combined with the current time of day.
    private var logDate: Date {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let now = Date()
        let time = calendar.dateComponents([.hour, .minute, .second], from: now)
        return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day) ?? now
    }
}

/// Daily-goal editor: the ONLY place the hydration goal changes.
/// (Settings carries no hydration field.) Pushed; back discards
/// the draft, Save stores and pops.
private struct HydrationGoalPage: View {
    var profile: Profile

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var goalText: String = ""
    /// Discard confirmation (UM-18): set when Back is tapped
    /// with an unsaved goal edit.
    @State private var showDiscardAlert = false

    /// Whether the editor holds changes Back would discard:
    /// the typed goal differs from the stored goal (see
    /// `hydrationGoalHasUnsavedChanges`).
    private var hasUnsavedChanges: Bool {
        hydrationGoalHasUnsavedChanges(goalText: goalText, storedGoalOz: profile.hydrationGoalOz)
    }

    /// Assistant-chosen bound: a daily goal above 256 oz is not
    /// a sane target and was previously saveable without comment.
    /// Fractional ounces stay allowed; cleanNumber displays them.
    private var goalValue: Double? {
        guard let value = Double(goalText.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite, value > 0, value <= 256 else { return nil }
        return value
    }

    var body: some View {
        // Pushed-page chrome, identical to the other pushed detail
        // pages: glass field background, card-wrapped field, bottom
        // clearance. The page title comes from `.platonPageTitle`
        // at the destination ("Daily goal"), so no in-body title
        // repeats it. Save behaviour is untouched.
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("How much you aim to drink each day.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
                PlatonCard {
                    HStack {
                        TextField("Ounces", text: $goalText)
                            .keyboardType(.decimalPad)
                            .platonField()
                        Text("oz")
                            .foregroundStyle(.secondary)
                    }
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
                        dismiss()
                    }
                }
                .platonPrimary()
                .disabled(goalValue == nil)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
        .scrollDismissesKeyboard(.interactively)
        // Custom back chevron (UM-18) + keyboard Done toolbar
        // (UM-15, ProfileSetup pattern). Edge swipe-back still
        // bypasses the discard guard; see HydrationEditPage.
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
            Text("Your goal change hasn't been saved.")
        }
        .onAppear { goalText = profile.hydrationGoalOz.cleanNumber }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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
        // bypasses the discard guard; see HydrationEditPage.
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
