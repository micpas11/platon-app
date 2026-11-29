import SwiftUI
import SwiftData

/// Bundled generic drinks (not the user's personal plan drinks).
private let bundledDrinks: [(name: String, amountOz: Double)] = [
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

struct HydrationView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \HydrationEntry.date) private var allEntries: [HydrationEntry]
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]

    @State private var selectedDate = Date()
    @State private var drinksExpanded = false
    @State private var showBeverageSearch = false
    @State private var editingEntry: HydrationEntry?
    @State private var showNewDrink = false

    private var profile: Profile? { profiles.first }
    private var goalOz: Double { profile?.hydrationGoalOz ?? 128 }

    private var dayEntries: [HydrationEntry] {
        allEntries.filter { $0.date.isSameDay(as: selectedDate) }
    }

    private var totalOz: Double { dayEntries.reduce(0) { $0 + $1.amountOz } }
    private var ozToGo: Double { max(0, goalOz - totalOz) }

    var body: some View {
        NavigationStack {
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
                            PlatonBar(value: totalOz, topOfRange: goalOz, fillColor: PlatonColor.accent, height: 12)
                            HStack {
                                Text("\(ozToGo.cleanNumber) oz to go")
                                    .font(.system(size: PlatonType.body, weight: .semibold))
                                    .foregroundStyle(PlatonColor.accent)
                                Spacer()
                                Text("Goal is editable in Settings")
                                    .font(.system(size: PlatonType.caption))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Button { showBeverageSearch = true } label: {
                        Label("Add a drink", systemImage: "plus.circle.fill")
                            .font(.system(size: PlatonType.body, weight: .semibold))
                    }
                    .platonPrimary()

                    // Today's Drinks, collapsed by default.
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                drinksExpanded.toggle()
                            } label: {
                                HStack {
                                    Text("Today's Drinks")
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
                                    PlatonEmptyState(message: "No drinks logged yet today.", systemImage: "drop")
                                } else {
                                    ForEach(dayEntries) { entry in
                                        HydrationRow(entry: entry) {
                                            editingEntry = entry
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Full log list: tap-to-edit, swipe delete.
                    PlatonSectionHeader(title: "Log")
                    if dayEntries.isEmpty {
                        PlatonEmptyState(message: "No drinks logged for this day.", systemImage: "drop")
                    } else {
                        PlatonCard {
                            VStack(spacing: 4) {
                                ForEach(dayEntries) { entry in
                                    HydrationRow(entry: entry) {
                                        editingEntry = entry
                                    }
                                }
                            }
                        }
                    }

                    // Custom drinks: create + two-tap delete, custom only.
                    PlatonSectionHeader(title: "My drinks")
                    if customDrinks.isEmpty {
                        Text("No custom drinks yet. Create one from the + button in beverage search.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(customDrinks) { drink in
                            HStack {
                                Text(drink.name).font(.system(size: PlatonType.body))
                                Spacer()
                                Text("\(drink.defaultAmountOz.cleanNumber) oz")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                                Button("Delete", role: .destructive) {
                                    modelContext.delete(drink)
                                    try? modelContext.save()
                                }
                                .font(.system(size: PlatonType.sub))
                            }
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .navigationTitle("Hydration")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showBeverageSearch) {
                BeverageSearchView(date: selectedDate)
            }
            .sheet(isPresented: Binding(
                get: { editingEntry != nil },
                set: { if !$0 { editingEntry = nil } }
            )) {
                if let entry = editingEntry {
                    HydrationEditSheet(entry: entry)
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
        Button(action: onTap) {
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
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button("Delete", role: .destructive) {
                modelContext.delete(entry)
                try? modelContext.save()
            }
        }
    }
}

private struct HydrationEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    var entry: HydrationEntry

    @State private var amountText = ""
    @State private var unit = "oz"

    private let units = ["oz", "ml", "cups"]

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: PlatonLayout.gap) {
                    Text(entry.drinkName)
                        .font(.system(size: PlatonType.title2, weight: .semibold))
                    HStack(spacing: PlatonLayout.gap) {
                        TextField("Amount", text: $amountText)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)
                        Picker("Unit", selection: $unit) {
                            ForEach(units, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    Button("Save") {
                        if let amount = Double(amountText) {
                            entry.amountOz = amountInOz(amount, unit: unit)
                            try? modelContext.save()
                        }
                        dismiss()
                    }
                    .platonPrimary()
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Edit drink")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .onAppear {
                    amountText = String(entry.amountOz)
                }
            }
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

/// Beverage search: bundled generic drinks + custom drinks.
/// Custom drink create + two-tap delete live here too.
private struct BeverageSearchView: View {
    var date: Date

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]

    @State private var query = ""
    @State private var amountText = ""
    @State private var unit = "oz"
    @State private var selectedDrink: String?
    @State private var selectedAmount: Double?
    @State private var showNewDrink = false
    @State private var newDrinkName = ""
    @State private var newDrinkAmount = ""
    @State private var drinkPendingDelete: CustomDrink?

    private let units = ["oz", "ml", "cups"]

    private var filteredBundled: [(name: String, amountOz: Double)] {
        if query.isEmpty { return bundledDrinks }
        return bundledDrinks.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var filteredCustom: [CustomDrink] {
        if query.isEmpty { return customDrinks }
        return customDrinks.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        TextField("Search drinks", text: $query)
                            .textFieldStyle(.roundedBorder)

                        Text("Drinks")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        ForEach(filteredBundled, id: \.name) { drink in
                            drinkRow(name: drink.name, defaultOz: drink.amountOz, isCustom: false, drink: nil)
                        }

                        Text("My drinks")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        if filteredCustom.isEmpty {
                            Text("No custom drinks yet.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(filteredCustom) { drink in
                            drinkRow(name: drink.name, defaultOz: drink.defaultAmountOz, isCustom: true, drink: drink)
                        }

                        Button("Create custom drink") { showNewDrink = true }
                            .platonSecondary()
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Beverages")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
                .sheet(isPresented: $showNewDrink) {
                    newDrinkSheet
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
    }

    private func drinkRow(name: String, defaultOz: Double, isCustom: Bool, drink: CustomDrink?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name).font(.system(size: PlatonType.body, weight: .medium))
                Spacer()
                Text("\(defaultOz.cleanNumber) oz")
                    .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                if isCustom, let drink {
                    Button("Delete") { drinkPendingDelete = drink }
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.red)
                }
            }
            HStack(spacing: PlatonLayout.gap) {
                TextField("Amount", text: Binding(
                    get: { selectedDrink == name ? amountText : String(defaultOz) },
                    set: { amountText = $0; selectedDrink = name; selectedAmount = defaultOz }
                ))
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .frame(width: 100)
                Picker("Unit", selection: $unit) {
                    ForEach(units, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                Button("Log") {
                    let raw = Double(amountText) ?? defaultOz
                    let oz: Double
                    switch unit {
                    case "ml": oz = raw / 29.5735
                    case "cups": oz = raw * 8
                    default: oz = raw
                    }
                    modelContext.insert(HydrationEntry(date: date, drinkName: name, amountOz: oz, isCustomDrink: isCustom))
                    try? modelContext.save()
                    dismiss()
                }
                .platonSecondary()
            }
        }
        .padding(.vertical, 4)
    }

    private var newDrinkSheet: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: PlatonLayout.gap) {
                    TextField("Drink name", text: $newDrinkName)
                        .textFieldStyle(.roundedBorder)
                    TextField("Default amount (oz)", text: $newDrinkAmount)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                    Button("Save drink") {
                        guard let amount = Double(newDrinkAmount), !newDrinkName.isEmpty else { return }
                        modelContext.insert(CustomDrink(name: newDrinkName, defaultAmountOz: amount))
                        try? modelContext.save()
                        newDrinkName = ""
                        newDrinkAmount = ""
                        showNewDrink = false
                    }
                    .platonPrimary()
                    .disabled(newDrinkName.isEmpty || Double(newDrinkAmount) == nil)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Custom drink")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showNewDrink = false }
                    }
                }
            }
        }
    }
}
