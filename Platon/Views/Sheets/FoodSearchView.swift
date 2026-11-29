import SwiftUI
import SwiftData

enum FoodSearchTab: String, CaseIterable {
    case food
    case meals
    case recipes

    var label: String {
        switch self {
        case .food: return "Food"
        case .meals: return "Meals"
        case .recipes: return "Recipes"
        }
    }
}

/// Food search sheet opened from a meal card's + button.
struct FoodSearchView: View {
    var meal: Meal
    var date: Date = Date()
    var onSelect: (FoodItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var favorites: [FavoriteFood]
    @Query private var savedMeals: [SavedMeal]
    @Query private var recipes: [Recipe]
    @Query(sort: \FoodEntry.date, order: .reverse) private var recentEntries: [FoodEntry]

    @State private var tab: FoodSearchTab = .food
    @State private var query = ""
    @State private var results: [FoodItem] = []
    @State private var liveLookupUnavailable = false
    @State private var showBarcode = false
    @State private var showAIScan = false
    @State private var showDescribe = false
    @State private var showQuickLog = false
    @State private var showAddCustom = false

    private var favoriteKeys: [String] {
        favorites.map(\.foodKey)
    }

    private var oftenLoggedNames: [String] {
        // Most recent distinct food names, for ordering only.
        var seen: [String] = []
        for entry in recentEntries where !seen.contains(entry.foodName) {
            seen.append(entry.foodName)
        }
        return Array(seen.prefix(20))
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: PlatonLayout.gap) {
                    Picker("Search", selection: $tab) {
                        ForEach(FoodSearchTab.allCases, id: \.self) { tab in
                            Text(tab.label).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)

                    if tab == .food {
                        searchTiles
                        SearchBar(query: $query, onSearch: runSearch)
                        if liveLookupUnavailable {
                            Text("Live lookup unavailable — showing the built-in database only")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        if query.isEmpty {
                            Text("Search the built-in food database, or use a tile above.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        } else if results.isEmpty {
                            PlatonEmptyState(message: "No foods found for \"\(query)\".", systemImage: "magnifyingglass")
                        } else {
                            foodResultsList
                        }
                    } else if tab == .meals {
                        savedMealsList
                    } else {
                        recipesList
                    }
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Add to \(meal.label)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Custom food") { showAddCustom = true }
                    }
                }
                .sheet(isPresented: $showBarcode) { BarcodeSheet(meal: meal, onSelect: onSelect) }
                .sheet(isPresented: $showAIScan) { AIScanSheet() }
                .sheet(isPresented: $showDescribe) { DescribeSheet(onSelect: onSelect) }
                .sheet(isPresented: $showQuickLog) { QuickLogSheet(meal: meal) }
                .sheet(isPresented: $showAddCustom) { CustomFoodSheet(meal: meal) }
                .onAppear { runSearch() }
            }
        }
    }

    private var searchTiles: some View {
        HStack(spacing: PlatonLayout.gap) {
            SearchTile(title: "Barcode", systemImage: "barcode.viewfinder") { showBarcode = true }
            SearchTile(title: "AI Scan", systemImage: "camera.viewfinder") { showAIScan = true }
            SearchTile(title: "Describe", systemImage: "text.bubble") { showDescribe = true }
            SearchTile(title: "Quick Log", systemImage: "bolt.fill") { showQuickLog = true }
        }
    }

    private var foodResultsList: some View {
        List(results, id: \.id) { item in
            Button {
                onSelect(item)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.system(size: PlatonType.body, weight: .medium))
                    Text("\(item.brand ?? item.source) · \(item.serving.cleanNumber) \(item.servingUnit) · \(item.calories.cleanNumber) cal")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.plain)
    }

    private var savedMealsList: some View {
        Group {
            if savedMeals.isEmpty {
                PlatonEmptyState(message: "No saved meals yet.", systemImage: "tray")
            } else {
                List(savedMeals) { meal in
                    Button {
                        // Insert every snapshot item as its own entry.
                        for item in meal.snapshotEntries {
                            modelContext.insert(FoodEntry(
                                date: date, meal: self.meal, foodName: item.name,
                                calories: item.calories, protein: item.protein,
                                carbs: item.carbs, fat: item.fat,
                                servingAmount: item.servingAmount, servingUnit: item.servingUnit
                            ))
                        }
                        try? modelContext.save()
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(meal.name).font(.system(size: PlatonType.body, weight: .medium))
                            Text("\(meal.snapshotEntries.count) items")
                                .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private var recipesList: some View {
        Group {
            if recipes.isEmpty {
                PlatonEmptyState(message: "No recipes yet.", systemImage: "book")
            } else {
                List(recipes) { recipe in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recipe.name).font(.system(size: PlatonType.body, weight: .medium))
                        Text("\(recipe.servings) servings · \(recipe.ingredientItems.count) ingredients")
                            .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func runSearch() {
        results = FoodDatabase.search(query, favorites: Set(favoriteKeys), oftenLogged: oftenLoggedNames)
        // Live lookup is attempted in the background; a failure only
        // sets the honest fallback message, never fabricates results.
        if !query.isEmpty {
            Task {
                let live = await OpenFoodFactsService.search(query)
                if case .success(let items) = live, !items.isEmpty {
                    let bundledIds = Set(results.map(\.id))
                    results.append(contentsOf: items.filter { !bundledIds.contains($0.id) })
                } else if case .failure = live {
                    liveLookupUnavailable = true
                }
            }
        }
    }
}

private struct SearchTile: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage).font(.system(size: 20))
                Text(title).font(.system(size: PlatonType.caption, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

private struct SearchBar: View {
    @Binding var query: String
    var onSearch: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search foods", text: $query)
                .font(.system(size: PlatonType.body))
                .onSubmit(onSearch)
            if !query.isEmpty {
                Button("Clear") { query = ""; onSearch() }
                    .font(.system(size: PlatonType.sub))
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Barcode

private struct BarcodeSheet: View {
    var meal: Meal
    var onSelect: (FoodItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var barcode = ""
    @State private var message: String?
    @State private var found: FoodItem?

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Camera scanning is not yet implemented in this build.")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Text("Enter a barcode manually to look it up in the built-in database, with a live lookup as a fallback.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    TextField("Barcode", text: $barcode)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                    Button("Look up") { lookUp() }
                        .platonPrimary()
                    if let message {
                        Text(message)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    if let found {
                        Button("Add \(found.name)") {
                            onSelect(found)
                            dismiss()
                        }
                        .platonSecondary()
                    }
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Barcode")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }

    private func lookUp() {
        let bundled = FoodDatabase.loadAll().first { $0.barcode == barcode }
        if let bundled {
            found = bundled
            message = nil
            return
        }
        Task {
            let result = await OpenFoodFactsService.lookupBarcode(barcode)
            switch result {
            case .success(let item):
                found = item
                message = nil
            case .failure:
                found = nil
                message = "Live lookup unavailable — showing the built-in database only. No match in the built-in database for this barcode."
            }
        }
    }
}

// MARK: - AI Scan (honest stub) and Describe

private struct AIScanSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("AI Scan is not yet implemented in this build.")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    Text("Photo-based food recognition is not available yet. Use search, barcode entry, or Quick Log instead.")
                        .font(.system(size: PlatonType.body))
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("AI Scan")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
            }
        }
    }
}

private struct DescribeSheet: View {
    var onSelect: (FoodItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query private var favorites: [FavoriteFood]
    @State private var description = ""
    @State private var results: [FoodItem] = []

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: PlatonLayout.gap) {
                    Text("Describe the food in words. Results are keyword matches from the built-in database.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    TextField("For example: grilled chicken sandwich", text: $description, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    Button("Search") {
                        results = FoodDatabase.search(description, favorites: Set(favorites.map(\.foodKey)), oftenLogged: [])
                    }
                    .platonPrimary()
                    List(results, id: \.id) { item in
                        Button(item.name) {
                            onSelect(item)
                            dismiss()
                        }
                    }
                    .listStyle(.plain)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Describe")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}

// MARK: - Quick Log and Custom Food

private struct QuickLogSheet: View {
    var meal: Meal

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var name = ""
    @State private var caloriesText = ""
    @State private var proteinText = ""
    @State private var carbsText = ""
    @State private var fatText = ""

    var body: some View {
        PlatonSheet {
            NavigationStack {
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
                    Button("Log") {
                        guard let calories = Double(caloriesText), !name.isEmpty else { return }
                        let entry = FoodEntry(
                            date: Date(), meal: meal, foodName: name,
                            calories: calories,
                            protein: Double(proteinText) ?? 0,
                            carbs: Double(carbsText) ?? 0,
                            fat: Double(fatText) ?? 0,
                            servingAmount: 1, servingUnit: "serving",
                            isCustom: true
                        )
                        modelContext.insert(entry)
                        try? modelContext.save()
                        dismiss()
                    }
                    .platonPrimary()
                    .disabled(Double(caloriesText) == nil || name.isEmpty)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Quick Log")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}

private struct CustomFoodSheet: View {
    var meal: Meal

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var name = ""
    @State private var brand = ""
    @State private var servingAmount = ""
    @State private var servingUnit = "serving"
    @State private var servingWeight = ""
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(spacing: PlatonLayout.gap) {
                        TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                        TextField("Brand", text: $brand).textFieldStyle(.roundedBorder)
                        TextField("Serving size", text: $servingAmount)
                            .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        TextField("Serving unit", text: $servingUnit).textFieldStyle(.roundedBorder)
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
                        Button("Save custom food") {
                            guard let amount = Double(servingAmount),
                                  let caloriesValue = Double(calories) else { return }
                            let custom = CustomFood(
                                name: name,
                                brand: brand.isEmpty ? nil : brand,
                                servingAmount: amount,
                                servingUnit: servingUnit,
                                servingWeightGrams: Double(servingWeight),
                                calories: caloriesValue,
                                protein: Double(protein) ?? 0,
                                carbs: Double(carbs) ?? 0,
                                fat: Double(fat) ?? 0
                            )
                            modelContext.insert(custom)
                            let entry = FoodEntry(
                                date: Date(), meal: meal, foodName: name,
                                brand: brand.isEmpty ? nil : brand,
                                calories: caloriesValue,
                                protein: Double(protein) ?? 0,
                                carbs: Double(carbs) ?? 0,
                                fat: Double(fat) ?? 0,
                                servingAmount: amount, servingUnit: servingUnit,
                                servingWeightGrams: Double(servingWeight),
                                isCustom: true
                            )
                            modelContext.insert(entry)
                            try? modelContext.save()
                            dismiss()
                        }
                        .platonPrimary()
                        .disabled(name.isEmpty || Double(servingAmount) == nil || Double(calories) == nil)
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Custom food")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}
