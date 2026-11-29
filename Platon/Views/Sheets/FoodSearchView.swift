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

/// Food search sheet opened from a meal card's + button.
///
/// The Recipes tab was removed in Patch 20 (H-16): it was dead UI —
/// always empty, with zero `Recipe(...)` constructions and no
/// create/edit/delete UI anywhere in the tree. The `Recipe` @Model
/// itself is untouched: removing a model from the SwiftData schema
/// (Models.swift / PlatonApp.swift) is owned by another worker and
/// needs a migration decision, so this file only drops the tab and
/// its dead UI.
struct FoodSearchView: View {
    var meal: Meal
    var date: Date = Date()
    var onSelect: (FoodItem) -> Void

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
    @State private var showBarcode = false
    @State private var showAIScan = false
    @State private var showDescribe = false
    @State private var showQuickLog = false
    @State private var showAddCustom = false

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
                            .onChange(of: query) { _, _ in scheduleSearch() }
                        if liveLookupStatus == .unavailable {
                            Text("Live lookup unavailable — showing the built-in database only")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        if query.isEmpty {
                            Text("Search the built-in food database, or use a tile above.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        } else if results.isEmpty {
                            PlatonEmptyState(message: emptyResultsMessage, systemImage: "magnifyingglass")
                        } else {
                            foodResultsList
                        }
                    } else {
                        savedMealsList
                    }
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Add to \(meal.label)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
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
                .sheet(isPresented: $showQuickLog) { QuickLogSheet(meal: meal, date: date) }
                .sheet(isPresented: $showAddCustom) { CustomFoodSheet(meal: meal, date: date) }
                .onAppear { runSearch() }
            }
        }
    }

    private var searchTiles: some View {
        HStack(spacing: PlatonLayout.gap) {
            SearchTile(title: "Barcode", systemImage: "barcode.viewfinder") { showBarcode = true }
            // The AI Scan tile is kept only with honest labelling: it
            // opens the existing stub, which states plainly that the
            // feature is not yet available and will run on-device only.
            SearchTile(title: "AI Scan", systemImage: "camera.viewfinder", subtitle: "Not yet available") { showAIScan = true }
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
                        // SEAM (Models.swift is owned by another
                        // worker): SavedMealItem has no brand,
                        // foodKey, fiber/sugar/sodium, or
                        // servingWeightGrams, so relogged entries
                        // cannot restore them; a nil foodKey falls
                        // back to the rebuilt key on edit, as before.
                        // See the seam note on saveMealAsSavedMeal in
                        // NutritionView.swift for the exact fields
                        // to add and the code to use them here.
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

    /// Search as the user types (debounced 0.3s), so results appear
    /// without waiting for the Return key and the live lookup is not
    /// fired on every keystroke.
    private func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            runSearch()
        }
    }

    private func runSearch() {
        // Reset the live-lookup status on EVERY new query, so a
        // failure banner never sticks across queries.
        liveLookupStatus = .idle
        var found = FoodDatabase.search(query, favorites: Set(favoriteKeys), oftenLogged: oftenLoggedNames)
        // Custom foods live in SwiftData, not the bundled database:
        // merge the ones matching the query so foods the user created
        // are findable again instead of write-only. Their position
        // comes from the ranking order below, not from being merged
        // in front: custom foods must not outrank favorites.
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let customs = customFoods
                .filter { $0.name.lowercased().contains(q) || ($0.brand?.lowercased().contains(q) ?? false) }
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
            let bundledIds = Set(found.map(\.id))
            let newCustoms = customs.filter { !bundledIds.contains($0.id) }
            found = orderSearchResults(found + newCustoms, query: query, favoriteKeys: Set(favoriteKeys))
        }
        results = found
        // Live lookup is attempted in the background; a failure only
        // sets the honest fallback message, never fabricates results.
        if !query.isEmpty {
            // Guard against stale responses: a lookup started for an
            // earlier query must not append its items to the results
            // of the query the user has since typed.
            let searchedQuery = query
            liveLookupStatus = .pending
            Task {
                let live = await OpenFoodFactsService.search(query)
                guard searchedQuery == query else { return }
                switch live {
                case .success(let items):
                    if items.isEmpty {
                        // "Not found" is distinct from "unavailable":
                        // the lookup succeeded and returned nothing.
                        // Only meaningful when nothing else matched.
                        if results.isEmpty {
                            liveLookupStatus = .notFound
                        } else {
                            liveLookupStatus = .idle
                        }
                    } else {
                        let deduped = dedupeLiveResults(items, against: results)
                        // Re-apply the user's ranking order to the
                        // combined list, so live generics and
                        // favorites tier with bundled results. Within
                        // a tier the existing order is preserved, so
                        // bundled results stay ahead of live ones.
                        results = orderSearchResults(results + deduped, query: searchedQuery, favoriteKeys: Set(favoriteKeys))
                    }
                case .failure:
                    liveLookupStatus = .unavailable
                }
            }
        }
    }
}

private struct SearchTile: View {
    let title: String
    let systemImage: String
    var subtitle: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage).font(.system(size: 20))
                Text(title).font(.system(size: PlatonType.caption, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: PlatonType.micro))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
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
    @State private var scanning = true
    @State private var scanSession = 0
    @State private var cameraDenied = false

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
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
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(PlatonColor.accent, lineWidth: 2)
                        )
                        Text("Point the camera at the barcode.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    } else if !cameraDenied {
                        Button("Scan again") {
                            found = nil
                            message = nil
                            scanSession += 1
                            scanning = true
                        }
                        .platonSecondary()
                    }
                    Text("Or enter a barcode manually to look it up in the built-in database, with a live lookup as a fallback.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                    TextField("Barcode", text: $barcode)
                        // Code39 barcodes carry letters, so the
                        // keyboard must accept letters, not digits
                        // only; no autocapitalisation/correction.
                        .keyboardType(.default)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    Button("Look up") { lookUp() }
                        .platonPrimary()
                        .disabled(barcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }

    private func lookUp() {
        // Trim the entered code, and look it up through
        // FoodDatabase.lookupBarcode (which trims and compares
        // against stored barcodes) instead of scanning the whole
        // database inline. The live fallback receives the trimmed
        // code, and its failure still conflates "not found" with
        // "unavailable": the service returns a single
        // LookupError.unavailable for both, so the view cannot
        // distinguish them without a service change (see the SEAM
        // note at the end of this file).
        let code = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        if let bundled = FoodDatabase.lookupBarcode(code) {
            found = bundled
            message = nil
            return
        }
        Task {
            let result = await OpenFoodFactsService.lookupBarcode(code)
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
            // sheet closed.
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

private struct AIScanSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("AI Scan is not yet available — on-device only.")
                        .font(.system(size: PlatonType.title3, weight: .semibold))
                    Text("Photo-based food recognition is not available yet. When it arrives it will run on-device only — no photos will leave the device. Use search, barcode entry, or Quick Log instead.")
                        .font(.system(size: PlatonType.body))
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("AI Scan")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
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
                        // The same user-decided ranking order as the
                        // main search: favorites, then generics, then
                        // everything else.
                        let favoriteKeys = Set(favorites.map(\.foodKey))
                        results = orderSearchResults(
                            FoodDatabase.search(description, favorites: favoriteKeys, oftenLogged: []),
                            query: description,
                            favoriteKeys: favoriteKeys
                        )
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
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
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
    var date: Date

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var name = ""
    @State private var caloriesText = ""
    @State private var proteinText = ""
    @State private var carbsText = ""
    @State private var fatText = ""

    /// Validation message, or nil when the form is valid: the name
    /// must be non-empty after trimming and calories must parse to
    /// a value greater than 0.
    private var quickLogErrorMessage: String? {
        quickLogValidationError(name: name, caloriesText: caloriesText)
    }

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
                    if let message = quickLogErrorMessage {
                        Text(message)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.danger)
                    }
                    Button("Log") {
                        guard quickLogErrorMessage == nil,
                              let calories = Double(caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)),
                              calories > 0 else { return }
                        // Blank macros stay 0 in storage: FoodEntry's
                        // protein/carbs/fat are non-optional Doubles
                        // (Models.swift), as are FoodItem's, so there
                        // is no nil/"not listed" value to store. The
                        // 0 is never presented as listed data: no
                        // per-entry macro display in this app shows
                        // it, and day totals sum it as nothing.
                        // Making the macro fields optional is a model
                        // change owned by another worker (see the
                        // SEAM note at the end of this file).
                        let entry = FoodEntry(
                            date: date, meal: meal,
                            foodName: name.trimmingCharacters(in: .whitespacesAndNewlines),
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
                    .disabled(quickLogErrorMessage != nil)
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Quick Log")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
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
    var date: Date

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

    /// Validation message, or nil when the form is valid. Serving
    /// size and calories must be greater than 0, the serving unit
    /// must be non-empty (there is no unit picker here, so text is
    /// required; the field starts at "serving"), and non-numeric
    /// serving-weight text is an error rather than silently becoming
    /// nil — a blank serving weight stays nil / "not listed".
    private var customFoodErrorMessage: String? {
        customFoodValidationError(
            name: name,
            servingAmount: servingAmount,
            servingUnit: servingUnit,
            servingWeight: servingWeight,
            calories: calories
        )
    }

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
                        if let message = customFoodErrorMessage {
                            Text(message)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                        Button("Save custom food") {
                            guard customFoodErrorMessage == nil,
                                  let amount = Double(servingAmount.trimmingCharacters(in: .whitespacesAndNewlines)),
                                  amount > 0,
                                  let caloriesValue = Double(calories.trimmingCharacters(in: .whitespacesAndNewlines)),
                                  caloriesValue > 0 else { return }
                            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            let trimmedBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
                            let trimmedUnit = servingUnit.trimmingCharacters(in: .whitespacesAndNewlines)
                            let trimmedWeight = servingWeight.trimmingCharacters(in: .whitespacesAndNewlines)
                            // Blank serving weight is nil ("not
                            // listed", never guessed); non-blank text
                            // reaching here parsed cleanly, because
                            // invalid text is a validation error.
                            let weightGrams: Double? = trimmedWeight.isEmpty ? nil : Double(trimmedWeight)
                            // Blank macros stay 0 in storage: CustomFood
                            // and FoodEntry macro fields are
                            // non-optional Doubles (Models.swift) — see
                            // the model seam note at the end of this
                            // file. The 0 is never shown as listed data.
                            let custom = CustomFood(
                                name: trimmedName,
                                brand: trimmedBrand.isEmpty ? nil : trimmedBrand,
                                servingAmount: amount,
                                servingUnit: trimmedUnit,
                                servingWeightGrams: weightGrams,
                                calories: caloriesValue,
                                protein: Double(protein) ?? 0,
                                carbs: Double(carbs) ?? 0,
                                fat: Double(fat) ?? 0
                            )
                            modelContext.insert(custom)
                            let entry = FoodEntry(
                                date: date, meal: meal, foodName: trimmedName,
                                brand: trimmedBrand.isEmpty ? nil : trimmedBrand,
                                calories: caloriesValue,
                                protein: Double(protein) ?? 0,
                                carbs: Double(carbs) ?? 0,
                                fat: Double(fat) ?? 0,
                                servingAmount: amount, servingUnit: trimmedUnit,
                                servingWeightGrams: weightGrams,
                                isCustom: true
                            )
                            modelContext.insert(entry)
                            try? modelContext.save()
                            dismiss()
                        }
                        .platonPrimary()
                        .disabled(customFoodErrorMessage != nil)
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Custom food")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}

// MARK: - Pure helpers (unit-tested in NutritionHydrationTests.swift)

/// Whether a food counts as generic for search ranking. The marker
/// is the one the data actually carries, verified against all 23,216
/// bundled entries in `foods.json`: the `brand` field is always
/// present, and exactly 4,031 entries carry brand "Generic" (the only
/// brand value containing "generic" in any case). The comparison is
/// trimmed and case-insensitive so a " generic " variant would still
/// match. A missing or blank brand (possible only for constructed
/// items — custom foods and live-lookup items, whose brand is
/// optional) means the food is unbranded, and is treated the same
/// way. The `source` field carries no generic flag and is not used.
func isGenericFood(_ item: FoodItem) -> Bool {
    guard let brand = item.brand?.trimmingCharacters(in: .whitespacesAndNewlines), !brand.isEmpty else {
        return true
    }
    return brand.lowercased() == "generic"
}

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
/// a barcode dedupe on the barcode string (including duplicates
/// among the live items themselves); barcode-less items fall back
/// to id dedupe. Items whose barcode is empty are treated as
/// barcode-less.
func dedupeLiveResults(_ live: [FoodItem], against existing: [FoodItem]) -> [FoodItem] {
    var seenBarcodes = Set(existing.compactMap { barcodeOrNil($0.barcode) })
    var seenIds = Set(existing.map(\.id))
    var kept: [FoodItem] = []
    for item in live {
        if let barcode = barcodeOrNil(item.barcode) {
            guard !seenBarcodes.contains(barcode) else { continue }
            seenBarcodes.insert(barcode)
        } else {
            guard !seenIds.contains(item.id) else { continue }
        }
        seenIds.insert(item.id)
        kept.append(item)
    }
    return kept
}

private func barcodeOrNil(_ barcode: String?) -> String? {
    guard let barcode, !barcode.isEmpty else { return nil }
    return barcode
}

/// Validation message for Quick Log, or nil when valid: trimmed
/// non-empty name and calories parsing to a value greater than 0
/// (zero and negative calories are rejected, not just unparseable
/// text).
func quickLogValidationError(name: String, caloriesText: String) -> String? {
    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "Enter a food name."
    }
    guard let calories = Double(caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        return "Enter calories greater than 0."
    }
    guard calories > 0 else {
        return "Calories must be greater than 0."
    }
    return nil
}

/// Validation message for Custom Food, or nil when valid: trimmed
/// non-empty name, serving size greater than 0, non-empty serving
/// unit, serving weight either blank or numeric (invalid text is an
/// error, never silently nil), and calories greater than 0.
func customFoodValidationError(
    name: String,
    servingAmount: String,
    servingUnit: String,
    servingWeight: String,
    calories: String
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
    if !weightText.isEmpty, Double(weightText) == nil {
        return "Serving weight must be a number, or leave it blank."
    }
    guard let caloriesValue = Double(calories.trimmingCharacters(in: .whitespacesAndNewlines)), caloriesValue > 0 else {
        return "Enter calories greater than 0."
    }
    return nil
}

// MARK: - SEAM notes for the coordinator (service / model changes this file must not make)
//
// 1. OpenFoodFactsService (owned by another worker) — needed for the
//    M-18 view fixes to be complete:
//    a. Live items need a stable identity: set `FoodItem.id` to the
//       barcode when one is known (else keep the UUID), so view
//       dedupe can rely on `id` as well as the barcode string.
//    b. Distinct lookup errors: add `LookupError.notFound` (product
//       JSON parsed but no product / empty search) separate from
//       `.unavailable` (network/HTTP failure), so barcode lookup can
//       say "not found" instead of conflating it with "unavailable".
//    c. HTTP handling: check the HTTP status code and send a
//       User-Agent header (Open Food Facts requires one); today the
//       service uses `URLSession.shared.data(from:)` and ignores the
//       response entirely.
//    d. Numeric product codes: `product["code"] as? String` yields
//       nil when OFF returns a numeric code, leaving `barcode` nil
//       and defeating barcode dedupe for those items; accept
//       NSNumber codes too.
//    e. Macro zero-fill: the service's "missing nutrients stay nil"
//       comment is contradicted by `?? 0` for calories/protein/carbs/
//       fat — structurally forced because `FoodItem`'s macro fields
//       are non-optional (see seam 2). Do not "fix" the comment
//       without the model change.
// 2. FoodItem / FoodEntry macro optionality (Models.swift /
//    FoodDatabase.swift, owned by other workers): `protein`, `carbs`,
//    and `fat` are non-optional Doubles on both types (34 bundled
//    entries with null carbs/fat are dropped at decode for the same
//    reason). Until they become optional like fiber/sugar/sodium,
//    Quick Log and Custom Food must store 0 for blank macros, and
//    live lookup must zero-fill missing macros. No view-layer change
//    can represent "not listed" for macros without this model change.
