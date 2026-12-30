import SwiftUI
import SwiftData
import UIKit
import AVFoundation
@preconcurrency import Vision
import PhotosUI
import ImageIO
import os

// MARK: - Patch 225: omni-scanner
//
// One scanner surface (Barcode / Label) replacing the
// separate Barcode and AI Scan tiles, designed from the
// Dec 14, 2026 omni-scanner study (flow lessons only; this
// is Platón's own implementation). Patch 333: Describe
// lives on the Add Food main screen only, not in Scan.
//
// Crash fix class: an explicit phase machine
// (idle -> checking/capturing -> staging) with an idle guard
// dropping overlapping detection callbacks. Patch 244: a
// found barcode hands off immediately (cover dismiss -> Add
// Food, the Patch 243 mechanism); only failure states stage
// on this page for Retry / custom / Scan again. The old
// stage-then-confirm for found barcodes dated from when
// bundled hits auto-navigated via a deferred replace-top
// from the scan update and trapped with
// AnyNavigationPath comparisonTypeMismatch (Dec 13, 2026) —
// the cover handoff no longer shares a transaction with the
// follow-up push, so the confirm step is unnecessary.
// Patch 243: presented as a full-screen cover, not a
// NavigationStack push — the pushed destination was dropped
// on the idle -> checking phase change with no path write
// (Patch 242 logs), desyncing visual stack from path.
//
// On-device only: barcode decode and label OCR (Vision)
// run on the phone. No fake AI claims.

/// Nutrition values read from a label photo, as editable
/// text for the custom-food form. Every field is optional:
/// a value the OCR did not prove stays blank, never guessed.
struct LabelPrefill: Hashable {
    var name: String = ""
    /// Patch 295: brand for a found-but-no-nutrition product.
    var brand: String = ""
    var servingAmount: String = ""
    var servingUnit: String = ""
    var servingWeight: String = ""
    var calories: String = ""
    var protein: String = ""
    var carbs: String = ""
    var fat: String = ""
    var fiber: String = ""
    var sugar: String = ""
    var sodium: String = ""
    var barcode: String = ""
}

enum OmniScanMode: String, CaseIterable, Hashable {
    case barcode
    case label
    /// Patch 416: meal photo scan (BWS-style flow, Platón's
    /// own on-device implementation — see MealPhotoClassifier).
    case meal

    var label: String {
        switch self {
        case .barcode: return "Barcode"
        case .label: return "Label"
        case .meal: return "Meal"
        }
    }

    var statusIdle: String {
        switch self {
        case .barcode: return "Point the camera at the barcode."
        case .label: return "Frame the nutrition label, then tap the shutter."
        case .meal: return "Frame the meal, then tap the shutter."
        }
    }
}

/// Patch 416: one food the meal photo may contain, as named
/// by the on-device classifier. `query` is the plain food
/// words handed to the same database matcher Describe uses;
/// `confidence` is the classifier's own score, shown so a
/// weak guess reads as one. Nothing here is a portion or a
/// macro — those come from the database in the review.
struct MealPhotoSuggestion: Identifiable, Equatable {
    var query: String
    var confidence: Double
    var id: String { query }
}

/// The scanner's phase machine. Detection and capture
/// callbacks are honored only in `.idle`. A found barcode
/// hands off immediately (Patch 244); `.staging` is for
/// label results and barcode failure states. Nothing
/// auto-logs.
enum OmniScanPhase: Equatable {
    case idle
    case checking
    case capturing
    case staging
}

struct OmniScannerPage: View {
    var meal: Meal
    var date: Date
    /// Found barcode -> Add Food (parent pushes after cover dismisses).
    var onSelect: (FoodItem) -> Void
    /// Label result / not-found -> prefilled custom food.
    var onAddCustom: (LabelPrefill) -> Void
    /// Patch 416: meal-photo foods the user kept -> the
    /// parent prices them from the database into the Item
    /// Log review (the Describe estimate path). Defaulted so
    /// the one call site opts in explicitly.
    var onMealEstimate: ([String]) -> Void = { _ in }
    /// Patch 243: dismisses the cover.
    var onBack: (() -> Void)? = nil

    /// Patch 228: personal overrides of database foods — a
    /// barcode scan resolves to the user's edited copy first.
    @Query private var customFoods: [CustomFood]

    @State private var mode: OmniScanMode = .barcode
    @State private var phase: OmniScanPhase = .idle
    @State private var status: String = OmniScanMode.barcode.statusIdle
    @State private var message: String?
    @State private var cameraDenied = false
    @State private var torchOn = false
    @State private var captureRequest = 0
    @State private var galleryItem: PhotosPickerItem?

    // Barcode lookup state. A found food is not stored: it
    // hands off immediately (Patch 244).
    @State private var barcodeText = ""
    @State private var barcodeNotFound = false
    /// Patch 295: product found live but with no listed
    /// nutrition — prefill for custom entry, never logged
    /// as a 0-calorie food.
    @State private var noNutritionPrefill: LabelPrefill?
    /// Patch 295: the mode a shutter/gallery photo was taken
    /// FOR, captured at tap/pick time. Delivery after a mode
    /// switch must not route the photo into the new mode.
    @State private var pendingPhotoMode: OmniScanMode?
    /// Patch 240: live lookup timed out / unavailable — a
    /// distinct retry state, never a frozen checking phase.
    @State private var lookupFailed = false
    /// The code whose lookup just failed; camera re-detection
    /// of the same code is suppressed until Scan again /
    /// Retry / a different code, so resuming the camera does
    /// not instantly re-freeze on the same barcode.
    @State private var suppressedCode: String?
    @State private var lookupGeneration = 0

    // Label staging.
    @State private var stagedPhoto: UIImage?
    @State private var labelPrefill: LabelPrefill?

    // Patch 416: meal staging — classifier suggestions and
    // which of them the user kept (all kept by default; a
    // wrong guess is one tap to drop before review).
    @State private var mealSuggestions: [MealPhotoSuggestion] = []
    @State private var mealKept: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                PlatonSegmentControl(
                    options: OmniScanMode.allCases,
                    selection: $mode
                ) { $0.label }
                .onChange(of: mode) { _, newMode in
                    // Switching modes never tears down the
                    // camera; staged results from the old mode
                    // are dropped so nothing stale confirms.
                    // Patch 295: a photo still in flight keeps
                    // its captured mode (pendingPhotoMode) and
                    // is dropped on delivery, never misrouted.
                    resetStaging()
                    status = newMode.statusIdle
                }

                // Patch 281 (QA N17/N16): camera-denied keeps
                // the gallery and a real Settings link instead
                // of hiding every option.
                if cameraDenied {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text(message ?? "Camera access is off. Allow camera access in Settings to scan, or pick a photo below.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                        Button("Open settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .platonSecondary()
                        PhotosPicker(selection: $galleryItem, matching: .images) {
                            Text("Choose a photo instead")
                        }
                        .buttonStyle(PlatonButtonStyle(isPrimary: false))
                    }
                } else {
                    cameraSurface
                    cameraControls
                }

                Text(status)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    // Patch 295: reserve two lines so status
                    // changes do not shift the chrome below.
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)

                if phase == .checking || phase == .capturing {
                    HStack(spacing: PlatonLayout.gapRow) {
                        SwiftUI.ProgressView()
                        Text(phase == .checking ? "Looking up…" : "Reading photo…")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }

                if let message, !cameraDenied {
                    Text(message)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }

                modeBody
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .platonSheetTopChrome(title: "Scan", onBack: onBack, paintsField: false, exit: .close("Cancel")) { EmptyView() } // Patch 570 (#14): cover root
        .onChange(of: galleryItem) { _, item in
            guard let item else { return }
            galleryItem = nil
            // Patch 295: route by the mode at pick time, not
            // whatever mode is showing when the load lands.
            let pickedMode = mode
            pendingPhotoMode = pickedMode
            // Patch 572: loading the picked photo is busy
            // grammar (spinner + "Reading photo…"), not a
            // silent pause. processPhoto accepts .capturing.
            phase = .capturing
            status = "Loading photo…"
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self) {
                    processPhoto(data: data, photoMode: pickedMode)
                } else {
                    pendingPhotoMode = nil
                    phase = .idle
                    status = mode.statusIdle
                    message = "That photo could not be loaded. Try another, or use the camera."
                }
            }
        }
        // Patch 295: camera-denied must not go stale — if the
        // user allowed access in Settings and returns, the
        // camera comes back without reopening the scanner.
        .onChange(of: status) { _, newStatus in
            // Patch 572: scanner status is announced —
            // checking/found/not-found were visual only.
            PlatonFeedback.announce(newStatus)
        }
        .onChange(of: message) { _, newMessage in
            if let newMessage {
                PlatonFeedback.announce(newMessage)
            }
        }
        .onAppear { refreshCameraDenied() }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.willEnterForegroundNotification)) { _ in
            refreshCameraDenied()
        }
    }

    // MARK: Camera surface and controls

    private var cameraSurface: some View {
        OmniCameraView(
            isActive: phase == .idle || phase == .capturing,
            torchOn: torchOn,
            captureRequest: captureRequest,
            onCode: { code in
                // Idle guard: overlapping detections while a
                // lookup/staging is in flight are dropped.
                // Patch 399: acceptance is reported back, so
                // a code dropped here (Label mode, checking,
                // suppressed) is NOT consumed — it delivers
                // again once the page can take it, instead of
                // stalling until it leaves and re-enters frame.
                guard mode == .barcode, phase == .idle else {
                    return false
                }
                guard code != suppressedCode else {
                    return false
                }
                barcodeText = code
                // Patch 572: detection buzzes — eyes are on
                // the packet, not the screen.
                PlatonHaptics.success()
                lookUp(code: code)
                return true
            },
            onPhoto: { data in
                // Patch 295: route by the mode captured at
                // shutter time (see pendingPhotoMode).
                processPhoto(data: data, photoMode: pendingPhotoMode ?? mode)
            },
            onPhotoError: {
                // Patch 279 (QA N8): capture failure releases
                // the phase machine with a plain message.
                // Patch 295: an error for a capture from a
                // mode the user already left says nothing in
                // the new mode.
                let capturedMode = pendingPhotoMode
                pendingPhotoMode = nil
                guard capturedMode == nil || capturedMode == mode else { return }
                phase = .idle
                status = mode.statusIdle
                message = "That photo could not be captured. Try again."
            },
            onDenied: { denialMessage in
                cameraDenied = true
                message = denialMessage
                phase = .idle
            }
        )
        .frame(maxWidth: .infinity)
        .aspectRatio(4 / 3, contentMode: .fit)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        .overlay(OmniGuideOverlay(mode: mode))
        .overlay(alignment: .bottomTrailing) {
            if let stagedPhoto, phase == .staging {
                Image(uiImage: stagedPhoto)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                    .padding(PlatonLayout.space10)
            }
        }
    }

    private var cameraControls: some View {
        HStack {
            Button {
                torchOn.toggle()
            } label: {
                Image(systemName: torchOn ? "bolt.fill" : "bolt.slash")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surface)
                    .clipShape(Circle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel(torchOn ? "Turn torch off" : "Turn torch on")

            Spacer()

            if mode != .barcode {
                Button {
                    guard phase == .idle else { return }
                    // Patch 572: shutter haptic, like the
                    // progress camera's.
                    PlatonHaptics.medium()
                    pendingPhotoMode = mode
                    phase = .capturing
                    status = "Capturing…"
                    captureRequest += 1
                    let request = captureRequest
                    // Patch 279 (QA N8): watchdog — a capture
                    // that never delivers re-arms the shutter.
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(6))
                        if phase == .capturing, captureRequest == request {
                            phase = .idle
                            status = mode.statusIdle
                            message = "That photo could not be captured. Try again."
                        }
                    }
                } label: {
                    Circle()
                        .stroke(PlatonColor.text, lineWidth: 4)
                        .frame(width: 64, height: 64)
                        .overlay(Circle().fill(PlatonColor.surface).frame(width: 52, height: 52))
                }
                .buttonStyle(PlatonPressOpacityStyle())
                // Patch 572: disabled while capturing/checking
                // (it only guarded silently before).
                .disabled(phase != .idle)
                .accessibilityLabel("Take photo")
                Spacer()
            }

            PhotosPicker(selection: $galleryItem, matching: .images) {
                Image(systemName: "photo.on.rectangle")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surface)
                    .clipShape(Circle())
            }
            .accessibilityLabel("Choose a photo")
        }
        .foregroundStyle(PlatonColor.accent)
        // Patch 295: one controls height in every mode (the
        // 64pt shutter sets it), so switching modes does not
        // shift the status/body below.
        .frame(minHeight: 64)
    }

    // MARK: Per-mode staging / fallbacks

    @ViewBuilder
    private var modeBody: some View {
        switch mode {
        case .barcode:
            barcodeBody
        case .label:
            labelBody
        case .meal:
            mealBody
        }
    }

    private var barcodeBody: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Patch 244: no staged Add/Scan-again confirm for
            // a found barcode — it hands off immediately.
            // The buttons below are failure states only.
            if lookupFailed {
                Button("Retry lookup") {
                    suppressedCode = nil
                    lookUp(code: barcodeText)
                }
                .platonSecondary()
            }
            if let noNutritionPrefill {
                Button("Add as a custom food") {
                    onAddCustom(noNutritionPrefill)
                }
                .platonSecondary()
            }
            // Patch 683: one Add-as-custom button only.
            // When a found-but-untrusted prefill already
            // carries name/brand/barcode (above), this
            // blank-barcode twin must not stack under it.
            if (barcodeNotFound || lookupFailed),
               noNutritionPrefill == nil {
                Button("Add as a custom food") {
                    var prefill = LabelPrefill()
                    prefill.barcode = barcodeText.trimmingCharacters(in: .whitespacesAndNewlines)
                    onAddCustom(prefill)
                }
                .platonSecondary()
            }
            if phase == .staging {
                Button("Scan again") { resetStaging() }
                    .platonSecondary()
            }
            Text("Or type or paste the barcode digits:")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            HStack(spacing: PlatonLayout.gapRow) {
                PlatonTextInput(placeholder: "Barcode digits", text: $barcodeText, keyboardType: .numberPad, submitLabel: .go) // Patch 567 (#25): digits get the number pad
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { manualLookUp() }
                Button("Look up") { manualLookUp() }
                    .platonFont(PlatonType.body, weight: .bold)
                    .foregroundStyle(PlatonColor.accent)
                    .padding(.horizontal, PlatonLayout.pillPadH)
                    .padding(.vertical, PlatonLayout.space10)
                    .frame(minHeight: PlatonLayout.hitTarget)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                    .buttonStyle(PlatonPressOpacityStyle())
                    .disabled(barcodeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || phase == .checking)
                    .accessibilityHint(barcodeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Type a barcode to look it up." : "")
            }
        }
    }

    private var labelBody: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("The label is read on this device. Check every value before saving — anything the scan could not read stays blank.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            if let labelPrefill {
                Button("Review label values") {
                    onAddCustom(labelPrefill)
                }
                    .platonSecondary()
                Button("Scan again") { resetStaging() }
                    .platonSecondary()
            } else if phase == .staging {
                Button("Add as a custom food") {
                    onAddCustom(LabelPrefill())
                }
                    .platonSecondary()
                Button("Scan again") { resetStaging() }
                    .platonSecondary()
            }
        }
    }

    /// Patch 416: meal staging. The photo is classified on
    /// this device; the foods it may contain are listed with
    /// the classifier's confidence, kept ones go to the Item
    /// Log review priced from the food database. Portions
    /// start at one listed serving — the photo cannot weigh
    /// food, so the review is where portions get fixed, and
    /// nothing logs from this page.
    private var mealBody: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("The meal photo is read on this device — it never leaves the phone. Keep the foods that are really there; portions and macros are estimated from the food database in the review, where you fix them before anything logs.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            if !mealSuggestions.isEmpty {
                ForEach(mealSuggestions) { suggestion in
                    Button {
                        if mealKept.contains(suggestion.query) {
                            mealKept.remove(suggestion.query)
                        } else {
                            mealKept.insert(suggestion.query)
                        }
                    } label: {
                        HStack(spacing: PlatonLayout.gapRow) {
                            Image(systemName: mealKept.contains(suggestion.query)
                                  ? "checkmark.circle.fill" : "circle")
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                            Text(suggestion.query.capitalized)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                            Spacer()
                            Text("\(Int((suggestion.confidence * 100).rounded()))%")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .frame(minHeight: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("\(suggestion.query), \(mealKept.contains(suggestion.query) ? "kept" : "dropped")")
                    .accessibilityAddTraits(mealKept.contains(suggestion.query) ? .isSelected : [])
                }
                Button("Review meal") {
                    let kept = mealSuggestions
                        .filter { mealKept.contains($0.query) }
                        .map(\.query)
                    guard !kept.isEmpty else { return }
                    onMealEstimate(kept)
                }
                .platonPrimary()
                .disabled(mealKept.isEmpty)
                .accessibilityHint(mealKept.isEmpty ? "Keep at least one food to review the meal." : "")
                Button("Scan again") { resetStaging() }
                    .platonSecondary()
            } else if phase == .staging {
                Button("Scan again") { resetStaging() }
                    .platonSecondary()
            }
        }
    }

    // MARK: State transitions

    /// Patch 295: re-check camera permission; clear a stale
    /// denied state once access is granted.
    private func refreshCameraDenied() {
        guard cameraDenied,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        else { return }
        cameraDenied = false
        message = nil
        status = mode.statusIdle
    }

    private func resetStaging() {
        lookupGeneration += 1
        phase = .idle
        barcodeNotFound = false
        noNutritionPrefill = nil
        lookupFailed = false
        suppressedCode = nil
        labelPrefill = nil
        mealSuggestions = []
        mealKept = []
        stagedPhoto = nil
        message = nil
        status = mode.statusIdle
    }

    private func manualLookUp() {
        guard phase != .checking else { return }
        // Patch 683: Return on an empty field said
        // nothing at all — say it plainly instead of a
        // silent no-op (the Look up button is already
        // disabled while empty).
        guard !barcodeText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty else {
            status = "Type the barcode digits first."
            message = "Type or paste the barcode digits, then tap Look up — or point the camera at the barcode."
            return
        }
        lookUp(code: barcodeText)
    }

    /// Patch 244: a found barcode goes straight to Add Food
    /// — no staged confirm. The parent stashes the handoff,
    /// dismisses the cover, and pushes Add Food on dismiss
    /// (Patch 243), so this never navigates mid-transaction.
    /// Phase stays `.checking` (camera paused, no Scan-again
    /// flash) while the cover dismisses. The generation bump
    /// makes the handoff one-shot.
    private func selectFound(_ item: FoodItem, generation: Int) {
        guard generation == lookupGeneration, mode == .barcode else { return }
        lookupGeneration += 1
        status = "Found \(item.name)."
        onSelect(item)
    }

    /// Barcode fallback chain: edited copy, built-in
    /// database, then live Open Food Facts. Found hands off
    /// immediately; not-found / lookup-failed stage their
    /// Retry / custom / digits paths on this page.
    private func lookUp(code rawCode: String) {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        lookupGeneration += 1
        let generation = lookupGeneration
        phase = .checking
        status = "Checking barcode \(code)…"
        barcodeNotFound = false
        noNutritionPrefill = nil
        lookupFailed = false
        message = nil
        Task { @MainActor in
            guard generation == lookupGeneration else { return }
            // Patch 387.1 correction: Patch 387 inverted
            // Michael's evidence. The Snack Pack box reads
            // 5 Cal; scanning gave the catalogue's wrong 0,
            // and he edited his saved copy to 5. A saved copy
            // whose nutrition differs from the catalogue is
            // therefore treated as the user's correction and
            // wins — including corrections made before the
            // nutritionEdited flag existed. Identical saved
            // copies only contribute name/brand. Grossly
            // implausible saved values do not beat a plausible
            // catalogue row.
            // Patch 399: match on barcode VARIANTS (UPC-E
            // expansion included), like Add Food — a copy
            // saved under the UPC-A form must win when the
            // scan reads the compressed UPC-E, and the
            // reverse. Among duplicates, an explicitly
            // nutrition-edited copy wins over an unedited one.
            let wantedVariants = Set(
                FoodDatabase.barcodeLookupVariants(code)
                    .map { FoodDatabase.normalizedBarcode($0) })
            let overrideMatches = customFoods.filter { custom in
                guard let barcode = custom.barcode, !barcode.isEmpty else { return false }
                let variants = Set(
                    FoodDatabase.barcodeLookupVariants(barcode)
                        .map { FoodDatabase.normalizedBarcode($0) })
                return !variants.isDisjoint(with: wantedVariants)
            }
            // Patch 443: among duplicate barcode copies, a
            // plausible edited copy wins; an implausible edited
            // copy must not block a plausible one behind it.
            func overrideIsPlausible(_ custom: CustomFood) -> Bool {
                OpenFoodFactsService.barcodeNutritionIsPlausible(
                    calories: custom.calories, protein: custom.protein,
                    carbs: custom.carbs, fat: custom.fat)
            }
            let override = overrideMatches.first(where: { $0.nutritionEdited && overrideIsPlausible($0) })
                ?? overrideMatches.first(where: { overrideIsPlausible($0) })
                ?? overrideMatches.first(where: { $0.nutritionEdited })
                ?? overrideMatches.first
            func overrideItem(_ override: CustomFood) -> FoodItem {
                FoodItem(
                    name: override.name, brand: override.brand,
                    serving: override.servingAmount, servingUnit: override.servingUnit,
                    calories: override.calories, protein: override.protein,
                    carbs: override.carbs, fat: override.fat,
                    fiber: override.fiber, sugar: override.sugar, sodium: override.sodium,
                    barcode: override.barcode, source: "Custom food",
                    servingWeightGrams: override.servingWeightGrams,
                    cholesterol: override.cholesterol, vitaminC: override.vitaminC,
                    vitaminD: override.vitaminD, vitaminB12: override.vitaminB12,
                    calcium: override.calcium, iron: override.iron,
                    magnesium: override.magnesium, potassium: override.potassium,
                    zinc: override.zinc
                )
            }
            func identityOverlay(_ item: FoodItem) -> FoodItem {
                guard let override else { return item }
                var item = item
                item.name = override.name
                item.brand = override.brand
                return item
            }
            func differs(_ lhs: Double, _ rhs: Double) -> Bool {
                abs(lhs - rhs) > 0.001
            }
            func differs(_ lhs: Double?, _ rhs: Double?) -> Bool {
                switch (lhs, rhs) {
                case (nil, nil): return false
                case let (lhs?, rhs?): return differs(lhs, rhs)
                default: return true
                }
            }
            func savedNutritionDiffers(from bundled: FoodItem) -> Bool {
                guard let override else { return false }
                // Patch 425: an identity-only edit counts.
                // Adding the missing brand (Turtle Shells ->
                // ShopRite, Dec 21 video) changed no
                // nutrition, so the bundled brandless row
                // won the scan and the edit looked lost.
                // Name/brand differing from the catalogue
                // is a user correction and wins the same
                // way a nutrition correction does.
                return foldedSearchText(override.name) != foldedSearchText(bundled.name)
                    || foldedSearchText(override.brand ?? "") != foldedSearchText(bundled.brand ?? "")
                    || differs(override.servingAmount, bundled.serving)
                    || override.servingUnit.lowercased() != bundled.servingUnit.lowercased()
                    || differs(override.servingWeightGrams, bundled.servingWeightGrams)
                    || differs(override.calories, bundled.calories)
                    || differs(override.protein, bundled.protein)
                    || differs(override.carbs, bundled.carbs)
                    || differs(override.fat, bundled.fat)
                    || differs(override.fiber, bundled.fiber)
                    || differs(override.sugar, bundled.sugar)
                    || differs(override.sodium, bundled.sodium)
                    // Patch 443: micro-only corrections count too.
                    || differs(override.cholesterol, bundled.cholesterol)
                    || differs(override.vitaminC, bundled.vitaminC)
                    || differs(override.vitaminD, bundled.vitaminD)
                    || differs(override.vitaminB12, bundled.vitaminB12)
                    || differs(override.calcium, bundled.calcium)
                    || differs(override.iron, bundled.iron)
                    || differs(override.magnesium, bundled.magnesium)
                    || differs(override.potassium, bundled.potassium)
                    || differs(override.zinc, bundled.zinc)
            }
            // Patch 240: hard deadline race — checking ALWAYS
            // resolves within ~9s, even if the session wedges
            // past its own timeouts (device console Dec 14,
            // 2026: OFF lookup NSURLError -1001, app frozen in
            // checking). Losing the race cancels the request.
            func liveResult(deadlineSeconds: Double = 9) async -> Result<FoodItem, OpenFoodFactsService.LookupError> {
                await withTaskGroup(
                    of: Result<FoodItem, OpenFoodFactsService.LookupError>.self
                ) { group in
                    group.addTask { await OpenFoodFactsService.lookupBarcode(code) }
                    group.addTask {
                        try? await Task.sleep(for: .seconds(deadlineSeconds))
                        return .failure(.unavailable)
                    }
                    let first = await group.next() ?? .failure(.unavailable)
                    group.cancelAll()
                    return first
                }
            }
            // Patch 399: an explicitly nutrition-edited,
            // plausible saved copy wins outright — its win
            // never depended on the catalogue row, so don't
            // wait for it.
            if let override, override.nutritionEdited,
               OpenFoodFactsService.barcodeNutritionIsPlausible(
                   calories: override.calories, protein: override.protein,
                   carbs: override.carbs, fat: override.fat) {
                selectFound(overrideItem(override), generation: generation)
                return
            }
            // Patch 399: a live result already on device
            // (stored when this barcode was last resolved or
            // logged) answers where the live lookup would
            // run, instead of paying the network again on
            // every rescan. Patch 683: matched on barcode
            // variants (UPC-E scan, UPC-A cache entry), and
            // held to the same plausibility gate as every
            // other scanned source — an imported/restored
            // cache row with values that do not add up must
            // not win as if it were the box.
            let cachedLive = LiveFoodCache.item(
                forBarcode: code,
                in: LiveFoodCache.itemsByFoodKey()
            ).flatMap { item -> FoodItem? in
                guard OpenFoodFactsService.barcodeNutritionIsPlausible(
                    calories: item.calories, protein: item.protein,
                    carbs: item.carbs, fat: item.fat) else { return nil }
                return item
            }
            let bundled = await Task.detached(priority: .userInitiated) {
                FoodDatabase.lookupBarcode(code)
            }.value
            guard generation == lookupGeneration else {
                return
            }
            let bundledPlausible = bundled.map {
                OpenFoodFactsService.barcodeNutritionIsPlausible(
                    calories: $0.calories, protein: $0.protein,
                    carbs: $0.carbs, fat: $0.fat)
            } ?? false
            let overridePlausible = override.map {
                OpenFoodFactsService.barcodeNutritionIsPlausible(
                    calories: $0.calories, protein: $0.protein,
                    carbs: $0.carbs, fat: $0.fat)
            } ?? false
            if let override, overridePlausible,
               (!bundledPlausible || override.nutritionEdited
                || (bundled.map { savedNutritionDiffers(from: $0) } ?? true)) {
                selectFound(overrideItem(override), generation: generation)
                return
            }
            if let bundled, bundledPlausible {
                // Patch 387.1: plausible is not the same as
                // right. A row like 0 Cal / 1 g carbs earns a
                // live cross-check; the reconciled live parse
                // can recover the box value (5 Cal) from
                // per-100 g energy. Offline or failed live
                // lookup falls back to the bundled row.
                // Patch 417: reconciled rows (22,827) no longer
                // reach this gate; fiber-adjusted agreement and
                // overlay-trusted polyol/alcohol rows skip it
                // too. Only source-garbage rows still pay the
                // live cross-check.
                if !FoodDatabase.barcodeNutritionTrusted(bundled.barcode),
                   OpenFoodFactsService.barcodeNutritionNeedsCrossCheck(
                    calories: bundled.calories, protein: bundled.protein,
                    carbs: bundled.carbs, fat: bundled.fat,
                    fiber: bundled.fiber) {
                    // Only replace the bundled row when the
                    // live result is on the same serving basis;
                    // a per-100 g fallback must not silently
                    // change the portion.
                    func sameBasis(_ item: FoodItem) -> Bool {
                        if let liveWeight = item.servingWeightGrams,
                           let bundledWeight = bundled.servingWeightGrams {
                            return abs(liveWeight - bundledWeight) <= 1
                        }
                        return abs(item.serving - bundled.serving) <= 0.001
                            && item.servingUnit.lowercased() == bundled.servingUnit.lowercased()
                    }
                    // Patch 683: the cached row only answers
                    // the cross-check if it is not itself the
                    // suspicious shape — a cached 0 Cal / 1 g
                    // carbs twin proves nothing over the
                    // bundled row it mirrors.
                    if let cachedLive, sameBasis(cachedLive),
                       !OpenFoodFactsService.barcodeNutritionNeedsCrossCheck(
                           calories: cachedLive.calories,
                           protein: cachedLive.protein,
                           carbs: cachedLive.carbs,
                           fat: cachedLive.fat,
                           fiber: cachedLive.fiber) {
                        selectFound(identityOverlay(cachedLive), generation: generation)
                        return
                    }
                    let result = await liveResult(deadlineSeconds: 4)
                    guard generation == lookupGeneration else { return }
                    if case .success(let item) = result, sameBasis(item) {
                        LiveFoodCache.store(item)
                        selectFound(identityOverlay(item), generation: generation)
                    } else {
                        selectFound(identityOverlay(bundled), generation: generation)
                    }
                    return
                }
                selectFound(identityOverlay(bundled), generation: generation)
                return
            }
            if let cachedLive {
                selectFound(identityOverlay(cachedLive), generation: generation)
                return
            }
            let result = await liveResult()
            // A superseded lookup must still release the phase
            // machine — the old code returned here without
            // clearing its looking-up flag, wedging later
            // manual lookups (a candidate for the Dec 13
            // "no results" manual lookup).
            // Patch 279 (QA N19): a superseded lookup must
            // not touch phase — the newer lookup owns it.
            guard generation == lookupGeneration else { return }
            if case .failure = result, let override {
                // The user's saved copy remains better than a
                // dead end when catalogue/live values cannot
                // be trusted or reached.
                selectFound(overrideItem(override), generation: generation)
                return
            }
            switch result {
            case .success(let item):
                LiveFoodCache.store(item)
                // Patch 443: identity overlay here too — a saved
                // name/brand correction was dropped on this path.
                selectFound(identityOverlay(item), generation: generation)
                return
            case .failure(.noNutrition(let name, let brand, let foundCode)):
                // Patch 295: found, but nothing to log — say
                // so plainly and offer custom entry prefilled
                // with what the live record does know.
                var prefill = LabelPrefill()
                prefill.name = name
                prefill.brand = brand ?? ""
                prefill.barcode = foundCode
                noNutritionPrefill = prefill
                suppressedCode = code
                message = "Found \(name), but no nutrition values are listed for it, so it can't be logged as-is. Add it as a custom food with the values from its label."
                status = "Found, but no nutrition listed."
            case .failure(.badNutrition(let name, let brand, let foundCode)):
                var prefill = LabelPrefill()
                prefill.name = name
                prefill.brand = brand ?? ""
                prefill.barcode = foundCode
                noNutritionPrefill = prefill
                suppressedCode = code
                message = "Found \(name), but the nutrition values listed for it do not add up, so they can't be trusted. Add it as a custom food with the values from its label."
                status = "Found, but its listed values look wrong."
            case .failure(.notFound):
                // Patch 683: "no match" only when neither
                // database has the product. A built-in row
                // whose values do not add up IS a match —
                // found but untrusted, like badNutrition —
                // and its name/brand prefill the custom
                // form instead of a blank one.
                if let bundled {
                    var prefill = LabelPrefill()
                    prefill.name = bundled.name
                    prefill.brand = bundled.brand ?? ""
                    prefill.barcode = bundled.barcode ?? code
                    noNutritionPrefill = prefill
                    suppressedCode = code
                    message = "Found \(bundled.name) in the built-in database, but the nutrition values listed for it do not add up, and the live database has no match. Add it as a custom food with the values from its label."
                    status = "Found, but its listed values look wrong."
                } else {
                    barcodeNotFound = true
                    message = "No match for this barcode in the built-in or live database."
                    status = "No match found."
                }
            case .failure(.unavailable):
                // Patch 240: timeout/unavailable is its own
                // state — Retry, manual digits, and custom
                // food below; camera resumes (phase idle)
                // with this code suppressed so it does not
                // instantly re-trigger.
                lookupFailed = true
                suppressedCode = code
                // Patch 683: same honesty split as
                // not-found — a built-in row with values
                // that do not add up is not "no match",
                // and it prefills the custom form while
                // Retry stays available.
                if let bundled {
                    var prefill = LabelPrefill()
                    prefill.name = bundled.name
                    prefill.brand = bundled.brand ?? ""
                    prefill.barcode = bundled.barcode ?? code
                    noNutritionPrefill = prefill
                    message = "Found \(bundled.name) in the built-in database, but the nutrition values listed for it do not add up, and the live lookup didn't finish. Retry, or add it as a custom food with the values from its label."
                } else {
                    message = "Live lookup timed out or is unavailable, and there is no match in the built-in database. Retry, type the digits, or add it as a custom food."
                }
                status = "Lookup didn't finish."
                phase = .idle
                return
            }
            phase = .staging
        }
    }

    /// A captured or picked photo, routed by the current mode.
    /// Barcode mode decodes a code from the photo on-device;
    /// label mode OCRs it.
    private func processPhoto(data: Data, photoMode: OmniScanMode) {
        pendingPhotoMode = nil
        // Patch 295: a photo taken/picked for a mode the user
        // has since left is dropped plainly, never routed
        // into the new mode's flow.
        guard photoMode == mode else {
            phase = .idle
            status = mode.statusIdle
            message = "That photo was for \(photoMode.label.lowercased()) mode, so it wasn't used. Take or pick it again in this mode."
            return
        }
        guard phase == .idle || phase == .capturing else {
            // Patch 279 (QA N18): never silently drop a pick.
            message = "Wait for the current scan to finish, then pick that photo again."
            return
        }
        lookupGeneration += 1
        let generation = lookupGeneration
        guard let image = UIImage(data: data), let cgImage = image.cgImage else {
            phase = .idle
            message = "That photo could not be read. Try again."
            return
        }
        // Patch 295: gallery/camera photos carry EXIF
        // orientation; Vision must be told, or sideways
        // labels/barcodes read as nothing.
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        stagedPhoto = image
        switch photoMode {
        case .barcode:
            phase = .checking
            status = "Reading barcode from photo…"
            Task { @MainActor in
                let code = await OmniVision.decodeBarcode(in: cgImage, orientation: orientation)
                guard generation == lookupGeneration, mode == photoMode else { return }
                if let code {
                    barcodeText = code
                    phase = .idle
                    lookUp(code: code)
                } else {
                    phase = .staging
                    status = "No barcode found in that photo."
                    message = "Try a sharper photo, scan with the camera, or type the digits below."
                }
            }
        case .label:
            phase = .checking
            status = "Reading the label on this device…"
            Task { @MainActor in
                let lines = await OmniVision.recognizeText(in: cgImage, orientation: orientation)
                guard generation == lookupGeneration, mode == photoMode else { return }
                let prefill = LabelOCRParser.parse(lines: lines)
                if prefill == LabelPrefill() {
                    labelPrefill = nil
                    message = "No nutrition values could be read from that photo. Try closer, straight-on, with even light — or enter the food manually."
                    status = "Label not read."
                } else {
                    labelPrefill = prefill
                    message = nil
                    status = "Label read. Review the values before saving."
                }
                phase = .staging
            }
        case .meal:
            // Patch 416: classify on-device, stage the food
            // suggestions for keep/drop. No match is said
            // plainly — Describe/search remain the fallback,
            // never a guessed food.
            phase = .checking
            status = "Reading the meal on this device…"
            Task { @MainActor in
                let suggestions = await OmniVision.classifyMeal(
                    in: cgImage, orientation: orientation)
                guard generation == lookupGeneration, mode == photoMode else { return }
                mealSuggestions = suggestions
                mealKept = Set(suggestions.map(\.query))
                if suggestions.isEmpty {
                    message = "No foods could be recognized in that photo. Try closer, straight-on, with even light — or use Describe and name the meal instead."
                    status = "Meal not recognized."
                } else {
                    message = nil
                    status = "Meal read. Keep the foods that are really there."
                }
                phase = .staging
            }
        }
    }
}

/// Corner-bracket guide with dimmed surround. Decorative:
/// barcode detection is full-frame.
private struct OmniGuideOverlay: View {
    var mode: OmniScanMode

    var body: some View {
        GeometryReader { geo in
            let guide = CGRect(
                x: geo.size.width * 0.11,
                y: geo.size.height * (mode == .barcode ? 0.24 : 0.12),
                width: geo.size.width * 0.78,
                height: geo.size.height * (mode == .barcode ? 0.52 : 0.76)
            )
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    path.addRoundedRect(in: guide, cornerSize: CGSize(width: 14, height: 14))
                }
                .fill(Color.black.opacity(0.30), style: FillStyle(eoFill: true))
                RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                    .stroke(Color.white.opacity(0.92), lineWidth: 2.5)
                    .frame(width: guide.width, height: guide.height)
                    .position(x: guide.midX, y: guide.midY)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Camera (metadata + photo, one session)

/// Live camera for both modes. Frames never leave the
/// device: barcode mode reports the decoded number, label
/// mode hands the captured photo to on-device Vision. The
/// session survives mode switches; `isActive`
/// pauses it while a result is staged.
private struct OmniCameraView: UIViewRepresentable {
    var isActive: Bool
    var torchOn: Bool
    var captureRequest: Int
    var onCode: (String) -> Bool
    var onPhoto: (Data) -> Void
    var onPhotoError: () -> Void
    var onDenied: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode, onPhoto: onPhoto, onPhotoError: onPhotoError, onDenied: onDenied)
    }

    func makeUIView(context: Context) -> OmniPreviewView {
        let view = OmniPreviewView()
        context.coordinator.start(in: view)
        return view
    }

    func updateUIView(_ uiView: OmniPreviewView, context: Context) {
        // Patch 241: refresh the callbacks every update. They
        // were captured once in `makeCoordinator`, so detection
        // ran through the first render's closure — stale phase /
        // mode / suppressedCode reads and state writes through a
        // stale view copy.
        context.coordinator.onCode = onCode
        context.coordinator.onPhoto = onPhoto
        context.coordinator.onPhotoError = onPhotoError
        context.coordinator.onDenied = onDenied
        context.coordinator.apply(isActive: isActive, torchOn: torchOn, captureRequest: captureRequest)
    }

    static func dismantleUIView(_ uiView: OmniPreviewView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate, AVCapturePhotoCaptureDelegate {
        /// Patch 419 (speed list #9): scanner signposts —
        /// configure, startRunning, and first-code delivery,
        /// so preset/focus changes are measured before/after.
        /// Code values are never logged, only the type.
        private static let signposter = OSSignposter(
            subsystem: "com.platon.app", category: "Scanner")
        private var firstCodeState: OSSignpostIntervalState?
        private var firstCodeDelivered = false
        private static let cameraOffMessage = "Camera access is off. Allow camera access in Settings to scan, or use the options below."
        private static let cameraUnavailableMessage = "The camera couldn't start on this device. You can still use the options below."

        // Patch 241: mutable so `updateUIView` can refresh them
        // (see there).
        var onCode: (String) -> Bool
        var onPhoto: (Data) -> Void
        var onPhotoError: () -> Void
        var onDenied: (String) -> Void
        /// Patch 241: last code delivered this activation —
        /// metadata output fires per frame; the same barcode
        /// is delivered once until the camera pauses (staging /
        /// checking) or a different code appears.
        private var lastDeliveredCode: String?
        private var session: AVCaptureSession?
        private var photoOutput: AVCapturePhotoOutput?
        private var device: AVCaptureDevice?
        private var cancelled = false
        private var lastCaptureRequest = 0
        private var wantsActive = true
        private var wantsTorch = false
        /// Patch 399: one serial queue owns session
        /// start/stop/teardown. The old concurrent global
        /// queue let a queued stop land after a later start
        /// and leave a dead preview.
        private let sessionQueue = DispatchQueue(
            label: "platon.scanner.session", qos: .userInitiated)

        init(onCode: @escaping (String) -> Bool,
             onPhoto: @escaping (Data) -> Void,
             onPhotoError: @escaping () -> Void,
             onDenied: @escaping (String) -> Void) {
            self.onCode = onCode
            self.onPhoto = onPhoto
            self.onPhotoError = onPhotoError
            self.onDenied = onDenied
        }

        func start(in view: OmniPreviewView) {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                configure(in: view)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    guard let self, !cancelled else { return }
                    if granted {
                        DispatchQueue.main.async { [weak self] in
                            guard let self, !cancelled else { return }
                            self.configure(in: view)
                        }
                    } else {
                        reportDenied(Self.cameraOffMessage)
                    }
                }
            default:
                // Never synchronous from makeUIView (mid-update
                // state writes are the Dec 2 trap family).
                reportDenied(Self.cameraOffMessage)
            }
        }

        func apply(isActive: Bool, torchOn: Bool, captureRequest: Int) {
            wantsActive = isActive
            wantsTorch = torchOn
            // Patch 241: pausing re-arms detection, so Scan
            // again / Retry can re-read the same barcode.
            if !isActive { lastDeliveredCode = nil }
            guard let session else { return }
            if isActive, !session.isRunning {
                sessionQueue.async { [weak self] in
                    guard let self, session === self.session, wantsActive else { return }
                    let startState = Self.signposter.beginInterval("ScannerStartRunning")
                    session.startRunning()
                    Self.signposter.endInterval("ScannerStartRunning", startState)
                }
            } else if !isActive, session.isRunning {
                sessionQueue.async { [weak self] in
                    guard let self, session === self.session, !wantsActive else { return }
                    session.stopRunning()
                }
            }
            applyTorch()
            if captureRequest != lastCaptureRequest {
                lastCaptureRequest = captureRequest
                capturePhoto()
            }
        }

        private func applyTorch() {
            // Patch 236: no lock/configure when already in the
            // wanted state (apply runs per keystroke).
            guard let device, device.hasTorch,
                  device.torchMode != (wantsTorch ? .on : .off) else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = wantsTorch ? .on : .off
                device.unlockForConfiguration()
            } catch {
                // Torch is best-effort; a lock failure must
                // never take the scanner down.
            }
        }

        private func capturePhoto() {
            guard let photoOutput, session?.isRunning == true else {
                reportPhotoError()
                return
            }
            let settings = AVCapturePhotoSettings()
            settings.flashMode = (wantsTorch && photoOutput.supportedFlashModes.contains(.on)) ? .on : .off
            photoOutput.capturePhoto(with: settings, delegate: self)
        }

        func teardown() {
            cancelled = true
            if wantsTorch {
                wantsTorch = false
                applyTorch()
            }
            guard let running = session else { return }
            session = nil
            photoOutput = nil
            device = nil
            sessionQueue.async {
                running.stopRunning()
            }
        }

        private func reportPhotoError() {
            DispatchQueue.main.async { [weak self] in
                guard let self, !cancelled else { return }
                onPhotoError()
            }
        }

        private func reportDenied(_ message: String) {
            DispatchQueue.main.async { [weak self] in
                guard let self, !cancelled else { return }
                onDenied(message)
            }
        }

        private func configure(in view: OmniPreviewView) {
            let configureState = Self.signposter.beginInterval("ScannerConfigure")
            defer { Self.signposter.endInterval("ScannerConfigure", configureState) }
            guard !cancelled,
                  let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                reportDenied(Self.cameraUnavailableMessage)
                return
            }
            let session = AVCaptureSession()
            session.sessionPreset = .photo
            let metadataOutput = AVCaptureMetadataOutput()
            let photoOutput = AVCapturePhotoOutput()
            guard session.canAddInput(input),
                  session.canAddOutput(metadataOutput),
                  session.canAddOutput(photoOutput) else {
                reportDenied(Self.cameraUnavailableMessage)
                return
            }
            session.addInput(input)
            session.addOutput(metadataOutput)
            session.addOutput(photoOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
            metadataOutput.metadataObjectTypes = [.ean8, .ean13, .upce, .code39, .code128]
                .filter { metadataOutput.availableMetadataObjectTypes.contains($0) }
            guard let previewLayer = view.previewLayer else {
                reportDenied(Self.cameraUnavailableMessage)
                return
            }
            previewLayer.session = session
            previewLayer.videoGravity = .resizeAspectFill
            self.session = session
            self.photoOutput = photoOutput
            self.device = device
            firstCodeDelivered = false
            firstCodeState = Self.signposter.beginInterval("ScannerFirstCode")
            sessionQueue.async { [weak self] in
                guard let self, session === self.session, wantsActive else { return }
                let startState = Self.signposter.beginInterval("ScannerStartRunning")
                session.startRunning()
                Self.signposter.endInterval("ScannerStartRunning", startState)
                DispatchQueue.main.async { [weak self] in
                    guard let self, session === self.session, !cancelled else { return }
                    let types: [AVMetadataObject.ObjectType] = [.ean8, .ean13, .upce, .code39, .code128]
                        .filter { metadataOutput.availableMetadataObjectTypes.contains($0) }
                    if !types.isEmpty { metadataOutput.metadataObjectTypes = types }
                    applyTorch()
                }
            }
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard !cancelled else { return }
            // Patch 399: prefer the retail barcode when the
            // package also carries a Code 39/128 — arbitrary
            // first-object order could send a warehouse code
            // to the live lookup instead.
            let readable = metadataObjects.compactMap {
                $0 as? AVMetadataMachineReadableCodeObject
            }
            let preferred = readable.first {
                $0.type == .ean13 || $0.type == .upce || $0.type == .ean8
            } ?? readable.first
            guard let value = preferred?.stringValue, !value.isEmpty else { return }
            // Patch 241: one delivery per code per activation.
            // Patch 399: only an ACCEPTED delivery counts —
            // the delegate queue is main, so acceptance is
            // known synchronously.
            guard value != lastDeliveredCode else { return }
            if !firstCodeDelivered, let firstCodeState {
                firstCodeDelivered = true
                Self.signposter.endInterval(
                    "ScannerFirstCode", firstCodeState,
                    "type: \(preferred?.type.rawValue ?? "unknown", privacy: .public)")
                self.firstCodeState = nil
            }
            if onCode(value) {
                lastDeliveredCode = value
            }
        }

        func photoOutput(
            _ output: AVCapturePhotoOutput,
            didFinishProcessingPhoto photo: AVCapturePhoto,
            error: Error?
        ) {
            guard !cancelled else { return }
            guard error == nil,
                  let data = photo.fileDataRepresentation() else {
                reportPhotoError()
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !cancelled else { return }
                onPhoto(data)
            }
        }
    }
}

private final class OmniPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
}

/// Patch 295: UIImage orientation -> the EXIF orientation
/// Vision expects (the raw values differ between the two).
private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - On-device Vision (barcode decode + label OCR)

enum OmniVision {
    /// Patch 279 (QA N8): resume exactly once — completion,
    /// throw, or both can never hang or double-resume.
    private final class ResumeOnce<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Never>?
        init(_ continuation: CheckedContinuation<T, Never>) {
            self.continuation = continuation
        }
        func resume(returning value: T) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }
    }

    static func decodeBarcode(in cgImage: CGImage, orientation: CGImagePropertyOrientation = .up) async -> String? {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let request = VNDetectBarcodesRequest { request, _ in
                let code = (request.results as? [VNBarcodeObservation])?
                    .compactMap(\.payloadStringValue)
                    .first { !$0.isEmpty }
                once.resume(returning: code)
            }
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do { try handler.perform([request]) }
                catch { once.resume(returning: nil) }
            }
        }
    }

    static func recognizeText(in cgImage: CGImage, orientation: CGImagePropertyOrientation = .up) async -> [String] {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let request = VNRecognizeTextRequest { request, _ in
                let lines = (request.results as? [VNRecognizedTextObservation])?
                    .compactMap { $0.topCandidates(1).first?.string } ?? []
                once.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do { try handler.perform([request]) }
                catch { once.resume(returning: []) }
            }
        }
    }

    /// Patch 416: meal-photo food suggestions from Apple's
    /// built-in image classifier (VNClassifyImageRequest) —
    /// on-device, no model download, no network, the photo
    /// never leaves the phone. Only labels that name a
    /// specific food survive (MealPhotoClassifier); generic
    /// labels ("food", "dessert", "fruit") name nothing the
    /// database could price, so they are dropped, never
    /// turned into a guessed item.
    static func classifyMeal(
        in cgImage: CGImage,
        orientation: CGImagePropertyOrientation = .up
    ) async -> [MealPhotoSuggestion] {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let request = VNClassifyImageRequest { request, _ in
                let observations = (request.results as? [VNClassificationObservation]) ?? []
                once.resume(returning: MealPhotoClassifier.suggestions(
                    from: observations.map { ($0.identifier, Double($0.confidence)) }))
            }
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do { try handler.perform([request]) }
                catch { once.resume(returning: []) }
            }
        }
    }
}

/// Patch 416: which classifier labels name a food the
/// database can price, and the plain food words each one
/// searches as. Identifiers are Apple's built-in taxonomy
/// (VNClassifyImageRequest supportedIdentifiers). Deliberately
/// excluded: generic buckets (food, dessert, fruit,
/// vegetable, meat, seafood, drink), tableware/kitchen
/// labels, and live-animal labels that do not name the food
/// as eaten. A label not in this table is ignored — the
/// scanner would rather say "not recognized" than guess.
enum MealPhotoClassifier {
    static let foodQueries: [String: String] = [
        "almond": "almonds", "anchovy": "anchovies",
        "antipasti": "antipasto", "apple": "apple",
        "apricot": "apricot", "artichoke": "artichoke",
        "arugula": "arugula", "asparagus": "asparagus",
        "avocado": "avocado", "bacon": "bacon",
        "bagel": "bagel", "baklava": "baklava",
        "banana": "banana", "bean": "beans",
        "beef": "beef", "beer": "beer", "beet": "beets",
        "bell_pepper": "bell pepper", "berry": "berries",
        "biryani": "biryani", "biscotti": "biscotti",
        "biscuit": "biscuit", "blackberry": "blackberries",
        "blueberry": "blueberries", "bread": "bread",
        "broccoli": "broccoli", "brownie": "brownie",
        "bruschetta": "bruschetta", "bubble_tea": "bubble tea",
        "burrito": "burrito", "butter": "butter",
        "cake": "cake", "candy": "candy",
        "cantaloupe": "cantaloupe", "caprese": "caprese salad",
        "caramel": "caramel", "carrot": "carrots",
        "cashew": "cashews", "casserole": "casserole",
        "cauliflower": "cauliflower", "celery": "celery",
        "cereal": "cereal", "cheese": "cheese",
        "cheesecake": "cheesecake", "cherry": "cherries",
        "chestnut": "chestnuts", "chocolate": "chocolate",
        "chocolate_chip": "chocolate chip cookie",
        "cilantro": "cilantro", "clam": "clams",
        "coconut": "coconut", "coffee": "coffee",
        "coleslaw": "coleslaw", "cookie": "cookie",
        "corn": "corn", "crab": "crab", "cranberry": "cranberries",
        "crepe": "crepe", "croissant": "croissant",
        "cucumber": "cucumber", "cupcake": "cupcake",
        "curry": "curry", "daikon": "daikon",
        "donut": "donut", "dumpling": "dumplings",
        "edamame": "edamame", "egg": "egg",
        "eggplant": "eggplant", "falafel": "falafel",
        "fig": "figs", "flan": "flan", "fondue": "fondue",
        "fried_chicken": "fried chicken", "fried_egg": "fried egg",
        "fries": "french fries", "garlic": "garlic",
        "gingerbread": "gingerbread", "grape": "grapes",
        "grapefruit": "grapefruit", "green_beans": "green beans",
        "grilled_chicken": "grilled chicken",
        "guacamole": "guacamole", "guava": "guava",
        "gyoza": "gyoza", "ham": "ham",
        "hamburger": "hamburger", "honey": "honey",
        "honeydew": "honeydew melon", "hotdog": "hot dog",
        "hummus": "hummus", "ice_cream": "ice cream",
        "jalapeno": "jalapeno pepper", "jello": "gelatin dessert",
        "juice": "juice", "kebab": "kebab", "kiwi": "kiwi",
        "kohlrabi": "kohlrabi", "leek": "leek",
        "lemon": "lemon", "lettuce": "lettuce",
        "lime": "lime", "lobster": "lobster",
        "lychee": "lychee", "macadamia": "macadamia nuts",
        "mackerel": "mackerel", "mandarine": "mandarin orange",
        "mango": "mango", "mangosteen": "mangosteen",
        "marshmallow": "marshmallow", "matzo": "matzo",
        "meatball": "meatballs", "melon": "melon",
        "milkshake": "milkshake", "muffin": "muffin",
        "mushroom": "mushrooms", "mussel": "mussels",
        "mustard": "mustard", "naan": "naan",
        "nachos": "nachos", "nectarine": "nectarine",
        "nut": "mixed nuts", "oatmeal": "oatmeal",
        "omelet": "omelet", "onion": "onion",
        "oranges": "orange", "oyster": "oysters",
        "paella": "paella", "pancake": "pancakes",
        "papaya": "papaya", "passionfruit": "passion fruit",
        "pasta": "pasta", "pastry": "pastry",
        "pea": "peas", "peach": "peach", "peanut": "peanuts",
        "pear": "pear", "pecan": "pecans",
        "pepper_veggie": "pepper", "pepperoni": "pepperoni",
        "persimmon": "persimmon", "pickle": "pickles",
        "pie": "pie", "pierogi": "pierogi",
        "pineapple": "pineapple", "pistachio": "pistachios",
        "pita": "pita bread", "pizza": "pizza",
        "plum": "plum", "pomegranate": "pomegranate",
        "popcorn": "popcorn", "popsicle": "popsicle",
        "potato": "potato", "pretzel": "pretzel",
        "pudding": "pudding", "pumpkin": "pumpkin",
        "quesadilla": "quesadilla", "quinoa": "quinoa",
        "radish": "radish", "rambutan": "rambutan",
        "ramen": "ramen", "raspberry": "raspberries",
        "rhubarb": "rhubarb", "rice": "rice",
        "risotto": "risotto", "salad": "salad",
        "salami": "salami", "salmon": "salmon",
        "samosa": "samosa", "sandwich": "sandwich",
        "sardine": "sardines", "satay": "satay",
        "sauerkraut": "sauerkraut", "sausage": "sausage",
        "scallop": "scallops", "scrambled_eggs": "scrambled eggs",
        "seaweed": "seaweed", "sesame": "sesame seeds",
        "shawarma": "shawarma", "shellfish_prepared": "shellfish",
        "smoothie": "smoothie", "soda": "soda",
        "souffle": "souffle", "soup": "soup",
        "souvlaki": "souvlaki", "spaghetti": "spaghetti",
        "spareribs": "spare ribs", "spinach": "spinach",
        "springroll": "spring rolls", "steak": "steak",
        "stir_fry": "stir fry", "strawberry": "strawberries",
        "strudel": "strudel", "sunflower_seeds": "sunflower seeds",
        "sushi": "sushi", "tabbouleh": "tabbouleh",
        "taco": "taco", "tapas": "tapas",
        "tea_drink": "tea", "tempura": "tempura",
        "teriyaki": "teriyaki", "tiramisu": "tiramisu",
        "tomato": "tomato", "tortilla": "tortilla",
        "trout": "trout", "tuna": "tuna",
        "turmeric": "turmeric", "waffle": "waffle",
        "wasabi": "wasabi", "watermelon": "watermelon",
        "white_bread": "white bread", "wine": "wine",
        "wonton": "wontons", "yogurt": "yogurt",
        "yolk": "egg yolk", "zucchini": "zucchini",
    ]

    /// Classifier output -> staged suggestions: specific
    /// foods only, at or above a low confidence floor (the
    /// taxonomy is hierarchical, so a specific label's score
    /// sits under its parents'), strongest first, one row
    /// per food, capped so the keep/drop list stays a glance.
    /// Pure, so the filtering is unit-testable without Vision.
    static func suggestions(
        from labels: [(identifier: String, confidence: Double)]
    ) -> [MealPhotoSuggestion] {
        var seen = Set<String>()
        var result: [MealPhotoSuggestion] = []
        for label in labels.sorted(by: { $0.confidence > $1.confidence }) {
            guard label.confidence >= 0.03,
                  let query = foodQueries[label.identifier],
                  seen.insert(query).inserted
            else { continue }
            result.append(MealPhotoSuggestion(
                query: query, confidence: label.confidence))
            if result.count == 8 { break }
        }
        return result
    }
}

/// Parses OCR lines from a nutrition label into editable
/// prefill text. Conservative: a value is taken only when a
/// known label keyword and a number share a line (or the
/// number is the next line, the two-column label layout).
/// Unproven fields stay blank.
enum LabelOCRParser {
    static func parse(lines: [String]) -> LabelPrefill {
        var prefill = LabelPrefill()
        let lowered = lines.map { $0.lowercased() }

        // Patch 295: one number token, read the way labels
        // print it — thousands commas ("1,200mg" is 1200, not
        // 1.2), decimal commas ("1,5"), fractions ("2/3 cup"
        // is 0.67, not 2) and mixed numbers ("1 1/2").
        func number(in text: String) -> String? {
            let chars = Array(text)
            var i = 0
            while i < chars.count, !chars[i].isNumber { i += 1 }
            guard i < chars.count else { return nil }
            var token = ""
            while i < chars.count,
                  chars[i].isNumber || chars[i] == "." || chars[i] == "," || chars[i] == "/" {
                token.append(chars[i])
                i += 1
            }
            // Trim trailing separators the scan ran into.
            while let last = token.last, last == "." || last == "," || last == "/" {
                token.removeLast()
            }
            guard !token.isEmpty else { return nil }
            var value: Double?
            if token.contains("/") {
                let parts = token.split(separator: "/")
                if parts.count == 2,
                   let numerator = Double(parts[0]),
                   let denominator = Double(parts[1]), denominator != 0 {
                    value = numerator / denominator
                }
            } else if let whole = Double(token), whole == whole.rounded(),
                      i + 2 < chars.count, chars[i] == " ", chars[i + 1].isNumber {
                // Mixed number "1 1/2": the scan stopped at
                // the whole part; a fraction directly after
                // the space completes it. Anything else after
                // the space leaves the whole number alone.
                var j = i + 1
                var fraction = ""
                while j < chars.count,
                      chars[j].isNumber || chars[j] == "/" {
                    fraction.append(chars[j])
                    j += 1
                }
                let parts = fraction.split(separator: "/")
                if parts.count == 2,
                   let numerator = Double(parts[0]),
                   let denominator = Double(parts[1]), denominator != 0 {
                    value = whole + numerator / denominator
                } else {
                    value = whole
                }
            } else if token.range(of: #"^\d{1,3}(,\d{3})+(\.\d+)?$"#,
                                   options: .regularExpression) != nil {
                value = Double(token.replacingOccurrences(of: ",", with: ""))
            } else {
                value = Double(token.replacingOccurrences(of: ",", with: "."))
            }
            guard let value, value.isFinite, value >= 0 else { return nil }
            return trim2String(value)
        }

        // Patch 295: keyword priority across ALL lines first
        // ("total fat" anywhere beats an earlier "saturated
        // fat"; "total sugars" beats "added sugars"), then
        // line order. `excluding` drops lines that name a
        // different quantity ("calories from fat").
        func value(for keywords: [String], excluding: [String] = []) -> String {
            for keyword in keywords {
                for (index, line) in lowered.enumerated() {
                    guard line.contains(keyword),
                          !excluding.contains(where: { line.contains($0) }),
                          let range = line.range(of: keyword) else { continue }
                    let tail = String(line[range.upperBound...])
                    if let found = number(in: tail) { return found }
                    // Two-column layout: value on the next line.
                    if index + 1 < lines.count,
                       let found = number(in: lines[index + 1]) {
                        return found
                    }
                }
            }
            return ""
        }

        // Patch 295: "Calories from Fat 90" is not calories;
        // an energy line in kJ converts to kcal instead of
        // being taken at face value.
        prefill.calories = value(for: ["calories"], excluding: ["from fat"])
        if prefill.calories.isEmpty {
            for (index, line) in lowered.enumerated() where line.contains("energy") {
                let tail = line.range(of: "energy").map { String(line[$0.upperBound...]) } ?? line
                let source = number(in: tail)
                    ?? (index + 1 < lines.count ? number(in: lines[index + 1]) : nil)
                // Patch 331: "Energy 840 kJ / 200 kcal" — the
                // kcal figure is the one before "kcal", not
                // the first number on the line.
                if let kcalRange = line.range(of: "kcal"),
                   let kcalText = number(in: String(line[..<kcalRange.lowerBound].split(separator: "/").last ?? "")),
                   let kcal = Double(kcalText) {
                    prefill.calories = trim2String(kcal)
                    break
                }
                guard let source, let parsed = Double(source) else { continue }
                let isKJ = line.contains("kj") && !line.contains("kcal")
                prefill.calories = trim2String(isKJ ? parsed / 4.184 : parsed)
                break
            }
        }
        prefill.protein = value(for: ["protein"])
        prefill.carbs = value(for: ["total carbohydrate", "carbohydrate", "carbs"])
        prefill.fat = value(for: ["total fat", "fat"],
                                excluding: ["saturated", "trans", "from fat"])
        prefill.fiber = value(for: ["dietary fiber", "dietary fibre", "fiber", "fibre"])
        prefill.sugar = value(for: ["total sugars", "sugars", "sugar"],
                              excluding: ["added"])
        prefill.sodium = value(for: ["sodium"])
        // Patch 331: "Sodium 0.5g" is 500 mg — the field is mg.
        if let sodiumValue = Double(prefill.sodium),
           let sodiumLine = lowered.first(where: { $0.contains("sodium") }),
           sodiumLine.contains("g"), !sodiumLine.contains("mg") {
            prefill.sodium = trim2String(sodiumValue * 1000)
        }

        // Serving size: "Serving size 2 tbsp (32g)" /
        // "Serving size: 30 g" / "Serving size 2/3 cup (55g)".
        // Amount+unit when they parse, gram weight only from
        // an explicit gram amount.
        for (index, line) in lowered.enumerated() where line.contains("serving size") {
            var text = lines[index]
            if number(in: text) == nil, index + 1 < lines.count {
                text = lines[index + 1]
            }
            if let open = text.firstIndex(of: "("),
               let close = text[open...].firstIndex(of: ")") {
                let inside = String(text[text.index(after: open)..<close]).lowercased()
                if inside.contains("g"), let grams = number(in: inside) {
                    prefill.servingWeight = grams
                }
            }
            let beforeParen = text.split(separator: "(").first.map(String.init) ?? text
            if let amount = number(in: beforeParen) {
                prefill.servingAmount = amount
                let words = beforeParen.lowercased()
                    .split(whereSeparator: { !$0.isLetter })
                    .map(String.init)
                    .filter { !["serving", "size", "per"].contains($0) }
                if let unit = words.last {
                    prefill.servingUnit = unit
                }
            }
            break
        }
        return prefill
    }
}

