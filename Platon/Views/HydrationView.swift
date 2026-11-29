import SwiftUI
import SwiftData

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

                    // Hero bar vs goal, single left "oz to go".
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("\(totalOz.cleanNumber) oz")
                                    .font(.system(size: PlatonType.hero, weight: .bold))
                                Spacer()
                                Text("of \(goalOz.cleanNumber) oz goal")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                            PlatonBar(value: totalOz, topOfRange: goalOz, fillColor: PlatonColor.aqua, height: 12)
                            HStack {
                                Text("\(ozToGo.cleanNumber) oz to go")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .foregroundStyle(PlatonColor.aqua)
                                Spacer()
                                Button("Edit goal") { path.append(.goal) }
                                    .font(.system(size: PlatonType.sub, weight: .semibold))
                                    .foregroundStyle(PlatonColor.accent)
                            }
                        }
                    }

                    Button { path.append(.beverages(date: selectedDate)) } label: {
                        Label("Add a drink", systemImage: "plus.circle.fill")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                    }
                    .platonPrimary()

                    // Drinks log, collapsed by default.
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                drinksExpanded.toggle()
                            } label: {
                                HStack {
                                    Text(isToday ? "Today's Drinks" : "Drinks")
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
            .navigationBarTitleDisplayMode(.inline)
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

    private var dayPager: some View {
        HStack {
            Button { moveDay(by: -1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
            }
            Spacer()
            Text(selectedDate, style: .date)
                .font(.system(size: PlatonType.title3, weight: .semibold))
            if !selectedDate.isSameDay(as: Date()) {
                Button("Today") { selectedDate = Date() }
                    .font(.system(size: PlatonType.sub))
            }
            Spacer()
            Button { moveDay(by: 1) } label: {
                Image(systemName: "chevron.right").font(.system(size: 18, weight: .semibold))
            }
        }
    }

    /// Day pager: chevron arrows + a "Today" button only. Swipe day
    /// navigation is optional in the standing design, not required,
    /// so none is added (a drag gesture here would fight the vertical
    /// scroll). Future days stay reachable: nothing is invented for
    /// them — past and future days are honestly empty when nothing
    /// was logged.
    private func moveDay(by offset: Int) {
        if let moved = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) {
            selectedDate = moved
        }
    }
}

private struct HydrationRow: View {
    @Environment(\.modelContext) private var modelContext
    var entry: HydrationEntry
    var onTap: () -> Void

    var body: some View {
        SwipeableRow(onTap: onTap, actionsWidth: 76) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.drinkName).font(.system(size: PlatonType.body))
                    Text(entry.date, style: .time)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(entry.amountOz.cleanNumber) oz")
                    .font(.system(size: PlatonType.body, weight: .semibold))
            }
            .padding(.vertical, 4)
        } actions: {
            Button("Delete") {
                modelContext.delete(entry)
                try? modelContext.save()
            }
            .frame(width: 76)
            .frame(maxHeight: .infinity)
            .background(PlatonColor.danger)
            .foregroundStyle(.white)
            .font(.system(size: PlatonType.body, weight: .semibold))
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

    private let units = ["oz", "ml", "cups"]

    /// The typed amount is a finite positive number, or the Save
    /// button stays disabled (pasted "inf" / overflow never saves).
    private var isEditAmountValid: Bool {
        guard let amount = Double(amountText), amount.isFinite, amount > 0 else { return false }
        let converted = amountInOz(amount, unit: unit)
        return converted.isFinite && converted > 0
    }

    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            HStack(spacing: PlatonLayout.gap) {
                TextField("Amount", text: $amountText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: PlatonType.body))
                // Visible "Unit" label beside the unit picker.
                Text("Unit")
                    .font(.system(size: PlatonType.body))
                Picker("Unit", selection: $unit) {
                    ForEach(units, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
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
                let converted = amountInOz(amount, unit: unit)
                guard converted.isFinite, converted > 0 else { return }
                entry.amountOz = converted
                try? modelContext.save()
                dismiss()
            }
            .platonPrimary()
            .disabled(!isEditAmountValid)
            Spacer()
        }
        .padding(PlatonLayout.margin)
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

    private func amountInOz(_ amount: Double, unit: String) -> Double {
        switch unit {
        case "ml": return amount / 29.5735
        case "cups": return amount * 8
        default: return amount
        }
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
    /// below it. Assistant-chosen; the web hint wording is
    /// likewise assistant-chosen — parity check needed.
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
                PlatonSearchField(placeholder: "Search drinks", text: $query)

                if query.isEmpty {
                    Text("Quick picks")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    Text("Tap the star on a drink to pin it here.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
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

                Button("+ Create custom drink") { onCreateCustomDrink() }
                    .platonSecondary()
            }
            .padding(PlatonLayout.margin)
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
/// `PlatonCardRow` — star, name, default amount — no amount
/// field, no Unit picker, no Log pill. Tapping the row logs the
/// drink at its default amount (the web tap-to-log pattern) and
/// returns to the Hydration tab via `onLogged`. A legacy custom
/// drink with a non-positive default cannot be logged by tapping:
/// the row says so instead of logging 0 oz (the old Log button
/// was disabled in exactly that state).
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
                Text("\(defaultOz.cleanNumber) oz")
                    .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                if isCustom, let drink {
                    Button("Delete") { onRequestDelete(drink) }
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.danger)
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

    /// Assistant-chosen bound: a daily goal above 256 oz is not
    /// a sane target and was previously saveable without comment.
    /// Fractional ounces stay allowed; cleanNumber displays them.
    private var goalValue: Double? {
        guard let value = Double(goalText.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite, value > 0, value <= 256 else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Daily goal")
                .font(.system(size: PlatonType.title3, weight: .semibold))
            Text("How much you aim to drink each day.")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
            HStack {
                TextField("Ounces", text: $goalText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: PlatonType.body))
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
                    dismiss()
                }
            }
            .platonPrimary()
            .disabled(goalValue == nil)
            Spacer()
        }
        .padding(PlatonLayout.margin)
        .onAppear { goalText = profile.hydrationGoalOz.cleanNumber }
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

    private let units = ["oz", "ml", "cups"]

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
        VStack(spacing: PlatonLayout.gap) {
            TextField("Drink name", text: $newDrinkName)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: PlatonType.body))
            HStack(spacing: PlatonLayout.gap) {
                TextField("Default amount", text: $newDrinkAmount)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: PlatonType.body))
                // Same unit picker as the edit editor (oz/ml/cups):
                // creation was oz-only, so a user had to convert
                // mentally. The stored default is always ounces.
                Text("Unit")
                    .font(.system(size: PlatonType.body))
                Picker("Unit", selection: $newDrinkUnit) {
                    ForEach(units, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if let message = newDrinkErrorMessage {
                Text(message)
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.danger)
            }
            Button("Save drink") {
                guard newDrinkErrorMessage == nil,
                      let amountOz = hydrationLogOunces(typedAmountText: newDrinkAmount, defaultOz: 0, unit: newDrinkUnit) else { return }
                let trimmedName = newDrinkName.trimmingCharacters(in: .whitespacesAndNewlines)
                modelContext.insert(CustomDrink(name: trimmedName, defaultAmountOz: amountOz))
                try? modelContext.save()
                dismiss()
            }
            .platonPrimary()
            .disabled(newDrinkErrorMessage != nil)
            Spacer()
        }
        .padding(PlatonLayout.margin)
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
        let converted: Double
        switch unit {
        case "ml": converted = amount / 29.5735
        case "cups": converted = amount * 8
        default: converted = amount
        }
        guard converted.isFinite, converted > 0 else { return nil }
        return converted
    }
    guard defaultOz.isFinite, defaultOz > 0 else { return nil }
    return defaultOz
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
