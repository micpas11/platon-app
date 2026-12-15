import SwiftUI
import SwiftData
import UIKit
import AVFoundation
@preconcurrency import Vision
import Speech
import PhotosUI

// MARK: - Patch 225: omni-scanner
//
// One scanner surface (Barcode / Label / Meal) replacing the
// separate Barcode and AI Scan tiles, designed from the
// Dec 14, 2026 omni-scanner study (flow lessons only; this
// is Platón's own implementation). Voice lives in Describe,
// not as a camera mode.
//
// Crash fix class: an explicit phase machine
// (idle -> checking/capturing -> staging) with an idle guard
// dropping overlapping detection callbacks, and
// stage-then-confirm for EVERY result — including bundled
// barcode hits, which used to auto-navigate via a deferred
// replace-top from the scan update and trapped with
// AnyNavigationPath comparisonTypeMismatch (Dec 13, 2026).
// Navigation now happens only from a user tap in a settled
// state. Back keeps Patch 224's explicit navPath pop.
//
// On-device only: barcode decode, label OCR (Vision), and
// speech recognition all run on the phone. Meal mode does
// NOT analyze the photo — it stages it beside a description
// field and hands the text to Describe. No fake AI claims.

/// Nutrition values read from a label photo, as editable
/// text for the custom-food form. Every field is optional:
/// a value the OCR did not prove stays blank, never guessed.
struct LabelPrefill: Hashable {
    var name: String = ""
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
        case .meal: return "Take a photo of the meal, then describe it."
        }
    }
}

/// The scanner's phase machine. Detection and capture
/// callbacks are honored only in `.idle`; every result lands
/// in `.staging` for confirmation. Nothing auto-logs and
/// nothing navigates from a callback.
enum OmniScanPhase: Equatable {
    case idle
    case checking
    case capturing
    case staging
}

struct OmniScannerPage: View {
    var meal: Meal
    var date: Date
    /// Confirmed barcode hit -> Add Food (parent replaces top).
    var onSelect: (FoodItem) -> Void
    /// Label result / not-found -> prefilled custom food.
    var onAddCustom: (LabelPrefill) -> Void
    /// Meal description -> parent pops to search, Describe open.
    var onDescribe: (String) -> Void
    /// Patch 224: explicit path pop for Back.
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

    // Barcode staging.
    @State private var barcodeText = ""
    @State private var found: FoodItem?
    @State private var barcodeNotFound = false
    /// Patch 240: live lookup timed out / unavailable — a
    /// distinct retry state, never a frozen checking phase.
    @State private var lookupFailed = false
    /// The code whose lookup just failed; camera re-detection
    /// of the same code is suppressed until Scan again /
    /// Retry / a different code, so resuming the camera does
    /// not instantly re-freeze on the same barcode.
    @State private var suppressedCode: String?
    @State private var lookupGeneration = 0

    // Label / meal staging.
    @State private var stagedPhoto: UIImage?
    @State private var labelPrefill: LabelPrefill?
    @State private var mealDescription = ""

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
                    resetStaging()
                    status = newMode.statusIdle
                }

                if cameraDenied {
                    Text(message ?? "Camera access is off. Allow camera access in Settings to scan, or use the options below.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                } else {
                    cameraSurface
                    cameraControls
                }

                Text(status)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)

                if phase == .checking || phase == .capturing {
                    HStack(spacing: PlatonLayout.gapRow) {
                        ProgressView()
                        Text(phase == .checking ? "Looking up…" : "Reading photo…")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }

                if let message, !cameraDenied {
                    Text(message)
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(PlatonColor.muted)
                }

                modeBody
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .platonSheetTopChrome(title: "Scan", onBack: onBack, paintsField: false) { EmptyView() }
        .onAppear { ScannerNavLog.log("scanner-onAppear phase=\(phase) mode=\(mode.rawValue)") }
        .onDisappear { ScannerNavLog.log("scanner-onDisappear phase=\(phase) mode=\(mode.rawValue)") }
        .onChange(of: galleryItem) { _, item in
            guard let item else { return }
            galleryItem = nil
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self) {
                    processPhoto(data: data)
                } else {
                    message = "That photo could not be loaded. Try another, or use the camera."
                }
            }
        }
    }

    // MARK: Camera surface and controls

    private var cameraSurface: some View {
        OmniCameraView(
            isActive: phase == .idle || phase == .capturing,
            torchOn: torchOn,
            captureRequest: captureRequest,
            onCode: { code in
                ScannerNavLog.log("detection code=\(code) phase=\(phase) mode=\(mode.rawValue) suppressed=\(suppressedCode ?? "none")")
                // Idle guard: overlapping detections while a
                // lookup/staging is in flight are dropped.
                guard mode == .barcode, phase == .idle else {
                    ScannerNavLog.log("detection-dropped code=\(code) phase=\(phase) mode=\(mode.rawValue)")
                    return
                }
                guard code != suppressedCode else {
                    ScannerNavLog.log("detection-suppressed code=\(code)")
                    return
                }
                barcodeText = code
                lookUp(code: code)
            },
            onPhoto: { data in
                processPhoto(data: data)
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
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
        .overlay(OmniGuideOverlay(mode: mode))
        .overlay(alignment: .bottomTrailing) {
            if let stagedPhoto, phase == .staging {
                Image(uiImage: stagedPhoto)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS))
                    .padding(10)
            }
        }
    }

    private var cameraControls: some View {
        HStack {
            Button {
                torchOn.toggle()
            } label: {
                Image(systemName: torchOn ? "bolt.fill" : "bolt.slash")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surface)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(torchOn ? "Turn torch off" : "Turn torch on")

            Spacer()

            if mode != .barcode {
                Button {
                    guard phase == .idle else { return }
                    phase = .capturing
                    status = "Capturing…"
                    captureRequest += 1
                } label: {
                    Circle()
                        .stroke(PlatonColor.text, lineWidth: 4)
                        .frame(width: 64, height: 64)
                        .overlay(Circle().fill(PlatonColor.surface).frame(width: 52, height: 52))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Take photo")
                Spacer()
            }

            PhotosPicker(selection: $galleryItem, matching: .images) {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(PlatonColor.surface)
                    .clipShape(Circle())
            }
            .accessibilityLabel("Choose a photo")
        }
        .foregroundStyle(PlatonColor.accent)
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
            if let found {
                // Stage-then-confirm, bundled hits included:
                // navigation only from this tap, settled state.
                Button("Add \(found.name)") {
                    ScannerNavLog.log("onSelect name=\(found.name) phase=\(phase)")
                    onSelect(found)
                }
                    .platonSecondary()
            }
            if lookupFailed {
                Button("Retry lookup") {
                    ScannerNavLog.log("retry-tap code=\(barcodeText) phase=\(phase)")
                    suppressedCode = nil
                    lookUp(code: barcodeText)
                }
                .platonSecondary()
            }
            if barcodeNotFound || lookupFailed {
                Button("Add as a custom food") {
                    ScannerNavLog.log("onAddCustom barcode=\(barcodeText) phase=\(phase)")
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
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, 4)
            HStack(spacing: PlatonLayout.gapRow) {
                PlatonTextInput(placeholder: "Barcode digits", text: $barcodeText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { manualLookUp() }
                Button("Look up") { manualLookUp() }
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .foregroundStyle(PlatonColor.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS))
                    .opacity(barcodeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || phase == .checking ? PlatonOpacity.disabled : 1)
                    .disabled(barcodeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || phase == .checking)
            }
        }
    }

    private var labelBody: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("The label is read on this device. Check every value before saving — anything the scan could not prove stays blank.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            if let labelPrefill {
                Button("Review label values") {
                    ScannerNavLog.log("onAddCustom label phase=\(phase)")
                    onAddCustom(labelPrefill)
                }
                    .platonSecondary()
                Button("Scan again") { resetStaging() }
                    .platonSecondary()
            } else if phase == .staging {
                Button("Add as a custom food") {
                    ScannerNavLog.log("onAddCustom label-empty phase=\(phase)")
                    onAddCustom(LabelPrefill())
                }
                    .platonSecondary()
                Button("Scan again") { resetStaging() }
                    .platonSecondary()
            }
        }
    }

    private var mealBody: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            Text("Platón does not analyze meal photos yet, and the photo never leaves this device. Describe the meal and matches come from the food database.")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
            HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
                PlatonTextInput(placeholder: "e.g. grilled chicken breast", text: $mealDescription)
                DescribeVoiceButton(text: $mealDescription)
            }
            Button("Find matches") {
                ScannerNavLog.log("onDescribe phase=\(phase) mode=\(mode.rawValue)")
                onDescribe(mealDescription.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            .platonSecondary()
            .disabled(mealDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(mealDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? PlatonOpacity.disabled : 1)
        }
    }

    // MARK: State transitions

    private func resetStaging() {
        ScannerNavLog.log("resetStaging phase=\(phase) mode=\(mode.rawValue)")
        lookupGeneration += 1
        phase = .idle
        found = nil
        barcodeNotFound = false
        lookupFailed = false
        suppressedCode = nil
        labelPrefill = nil
        stagedPhoto = nil
        message = nil
        status = mode.statusIdle
    }

    private func manualLookUp() {
        guard phase != .checking else { return }
        lookUp(code: barcodeText)
    }

    /// Barcode fallback chain: built-in database, then live
    /// Open Food Facts, then manual/custom paths already on
    /// screen. Every outcome stages; none navigates.
    private func lookUp(code rawCode: String) {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        lookupGeneration += 1
        let generation = lookupGeneration
        ScannerNavLog.log("lookup-start code=\(code) generation=\(generation) phase=\(phase)")
        phase = .checking
        status = "Checking barcode \(code)…"
        found = nil
        barcodeNotFound = false
        lookupFailed = false
        message = nil
        Task { @MainActor in
            // Patch 228: the user's edited copy of a database
            // food wins over the bundled row for its barcode.
            let wanted = FoodDatabase.normalizedBarcode(code)
            if let override = customFoods.first(where: {
                guard let barcode = $0.barcode, !barcode.isEmpty else { return false }
                return FoodDatabase.normalizedBarcode(barcode) == wanted
            }) {
                found = FoodItem(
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
                phase = .staging
                ScannerNavLog.log("lookup-result override-hit code=\(code) staging")
                status = "Found your edited version. Confirm to add it."
                return
            }
            let bundled = await Task.detached(priority: .userInitiated) {
                FoodDatabase.lookupBarcode(code)
            }.value
            guard generation == lookupGeneration else {
                ScannerNavLog.log("lookup-superseded code=\(code) generation=\(generation) current=\(lookupGeneration) stage=bundled")
                return
            }
            if let bundled {
                found = bundled
                phase = .staging
                ScannerNavLog.log("lookup-result bundled-hit code=\(code) name=\(bundled.name) staging")
                status = "Found in the built-in database. Confirm to add it."
                return
            }
            // Patch 240: hard deadline race — checking ALWAYS
            // resolves within ~9s, even if the session wedges
            // past its own timeouts (device console Dec 14,
            // 2026: OFF lookup NSURLError -1001, app frozen in
            // checking). Losing the race cancels the request.
            let result = await withTaskGroup(
                of: Result<FoodItem, OpenFoodFactsService.LookupError>.self
            ) { group in
                group.addTask { await OpenFoodFactsService.lookupBarcode(code) }
                group.addTask {
                    try? await Task.sleep(for: .seconds(9))
                    return .failure(.unavailable)
                }
                let first = await group.next() ?? .failure(.unavailable)
                group.cancelAll()
                return first
            }
            // A superseded lookup must still release the phase
            // machine — the old code returned here without
            // clearing its looking-up flag, wedging later
            // manual lookups (a candidate for the Dec 13
            // "no results" manual lookup).
            guard generation == lookupGeneration else {
                ScannerNavLog.log("lookup-superseded code=\(code) generation=\(generation) current=\(lookupGeneration) stage=live phase=\(phase)")
                if phase == .checking { phase = .idle }
                return
            }
            switch result {
            case .success(let item):
                found = item
                ScannerNavLog.log("lookup-result live-hit code=\(code) name=\(item.name) staging")
                status = "Found live. Confirm to add it."
            case .failure(.notFound):
                ScannerNavLog.log("lookup-result not-found code=\(code) staging")
                barcodeNotFound = true
                message = "No match for this barcode in the built-in or live database."
                status = "No match found."
            case .failure(.unavailable):
                // Patch 240: timeout/unavailable is its own
                // state — Retry, manual digits, and custom
                // food below; camera resumes (phase idle)
                // with this code suppressed so it does not
                // instantly re-trigger.
                ScannerNavLog.log("lookup-failure unavailable code=\(code) phase=idle suppressed")
                lookupFailed = true
                suppressedCode = code
                message = "Live lookup timed out or is unavailable, and there is no match in the built-in database. Retry, type the digits, or add it as a custom food."
                status = "Lookup didn't finish."
                phase = .idle
                return
            }
            phase = .staging
        }
    }

    /// A captured or picked photo, routed by the current mode.
    /// Barcode mode decodes a code from the photo on-device;
    /// label mode OCRs it; meal mode only stages it.
    private func processPhoto(data: Data) {
        guard phase == .idle || phase == .capturing else { return }
        guard let image = UIImage(data: data), let cgImage = image.cgImage else {
            phase = .idle
            message = "That photo could not be read. Try again."
            return
        }
        stagedPhoto = image
        switch mode {
        case .meal:
            phase = .staging
            status = "Photo staged. Describe the meal below."
            message = nil
        case .barcode:
            phase = .checking
            status = "Reading barcode from photo…"
            Task { @MainActor in
                let code = await OmniVision.decodeBarcode(in: cgImage)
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
                let lines = await OmniVision.recognizeText(in: cgImage)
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
                RoundedRectangle(cornerRadius: PlatonLayout.radiusMD)
                    .stroke(Color.white.opacity(0.92), lineWidth: 2.5)
                    .frame(width: guide.width, height: guide.height)
                    .position(x: guide.midX, y: guide.midY)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Camera (metadata + photo, one session)

/// Live camera for all three modes. Frames never leave the
/// device: barcode mode reports the decoded number, label /
/// meal modes hand the captured photo to on-device Vision /
/// staging. The session survives mode switches; `isActive`
/// pauses it while a result is staged.
private struct OmniCameraView: UIViewRepresentable {
    var isActive: Bool
    var torchOn: Bool
    var captureRequest: Int
    var onCode: (String) -> Void
    var onPhoto: (Data) -> Void
    var onDenied: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode, onPhoto: onPhoto, onDenied: onDenied)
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
        context.coordinator.onDenied = onDenied
        context.coordinator.apply(isActive: isActive, torchOn: torchOn, captureRequest: captureRequest)
    }

    static func dismantleUIView(_ uiView: OmniPreviewView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate, AVCapturePhotoCaptureDelegate {
        private static let cameraOffMessage = "Camera access is off. Allow camera access in Settings to scan, or use the options below."
        private static let cameraUnavailableMessage = "The camera couldn't start on this device. You can still use the options below."

        // Patch 241: mutable so `updateUIView` can refresh them
        // (see there).
        var onCode: (String) -> Void
        var onPhoto: (Data) -> Void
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

        init(onCode: @escaping (String) -> Void,
             onPhoto: @escaping (Data) -> Void,
             onDenied: @escaping (String) -> Void) {
            self.onCode = onCode
            self.onPhoto = onPhoto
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
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    guard let self, session === self.session, wantsActive else { return }
                    session.startRunning()
                }
            } else if !isActive, session.isRunning {
                DispatchQueue.global(qos: .userInitiated).async {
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
            guard let photoOutput, session?.isRunning == true else { return }
            let settings = AVCapturePhotoSettings()
            settings.flashMode = wantsTorch ? .on : .off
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
            DispatchQueue.global(qos: .userInitiated).async {
                running.stopRunning()
            }
        }

        private func reportDenied(_ message: String) {
            DispatchQueue.main.async { [weak self] in
                guard let self, !cancelled else { return }
                onDenied(message)
            }
        }

        private func configure(in view: OmniPreviewView) {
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
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self, session === self.session, wantsActive else { return }
                session.startRunning()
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
            guard !cancelled,
                  let code = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = code.stringValue, !value.isEmpty else { return }
            // Patch 241: one delivery per code per activation.
            guard value != lastDeliveredCode else { return }
            lastDeliveredCode = value
            // The page's phase guard drops overlaps; deliver
            // on the next runloop turn, never synchronously
            // from the capture callback.
            DispatchQueue.main.async { [weak self] in
                guard let self, !cancelled else { return }
                onCode(value)
            }
        }

        func photoOutput(
            _ output: AVCapturePhotoOutput,
            didFinishProcessingPhoto photo: AVCapturePhoto,
            error: Error?
        ) {
            guard !cancelled, error == nil,
                  let data = photo.fileDataRepresentation() else { return }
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

// MARK: - On-device Vision (barcode decode + label OCR)

enum OmniVision {
    static func decodeBarcode(in cgImage: CGImage) async -> String? {
        await withCheckedContinuation { continuation in
            let request = VNDetectBarcodesRequest { request, _ in
                let code = (request.results as? [VNBarcodeObservation])?
                    .compactMap(\.payloadStringValue)
                    .first { !$0.isEmpty }
                continuation.resume(returning: code)
            }
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                try? handler.perform([request])
            }
        }
    }

    static func recognizeText(in cgImage: CGImage) async -> [String] {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let lines = (request.results as? [VNRecognizedTextObservation])?
                    .compactMap { $0.topCandidates(1).first?.string } ?? []
                continuation.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(returning: [])
                }
            }
        }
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

        func number(in text: String) -> String? {
            // First number token, comma decimals normalized.
            var token = ""
            var started = false
            for character in text {
                if character.isNumber || (started && (character == "." || character == ",")) {
                    token.append(character)
                    started = true
                } else if started {
                    break
                }
            }
            guard started, Double(token.replacingOccurrences(of: ",", with: ".")) != nil else { return nil }
            return token.replacingOccurrences(of: ",", with: ".")
        }

        func value(for keywords: [String]) -> String {
            for (index, line) in lowered.enumerated() {
                guard keywords.contains(where: { line.contains($0) }) else { continue }
                // Number after the keyword on the same line.
                if let keyword = keywords.first(where: { line.contains($0) }),
                   let range = line.range(of: keyword) {
                    let tail = String(line[range.upperBound...])
                    if let found = number(in: tail) { return found }
                }
                // Two-column layout: value on the next line.
                if index + 1 < lines.count, let found = number(in: lines[index + 1]) {
                    return found
                }
            }
            return ""
        }

        prefill.calories = value(for: ["calories", "energy"])
        prefill.protein = value(for: ["protein"])
        prefill.carbs = value(for: ["total carbohydrate", "carbohydrate", "carbs"])
        prefill.fat = value(for: ["total fat", "fat"])
        prefill.fiber = value(for: ["dietary fiber", "fiber", "fibre"])
        prefill.sugar = value(for: ["total sugars", "sugars", "sugar"])
        prefill.sodium = value(for: ["sodium"])

        // Serving size: "Serving size 2 tbsp (32g)" /
        // "Serving size: 30 g". Amount+unit when they parse,
        // gram weight only from an explicit gram amount.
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

// MARK: - Voice input for Describe

/// Microphone button for Describe / meal description.
/// On-device recognition only: if the device cannot
/// recognize on-device, the button reports that honestly
/// instead of sending audio anywhere.
struct DescribeVoiceButton: View {
    @Binding var text: String
    @StateObject private var recorder = VoiceRecorder()

    var body: some View {
        Button {
            recorder.toggle(currentText: text) { transcript in
                text = transcript
            }
        } label: {
            Image(systemName: recorder.isRecording ? "mic.fill" : "mic")
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(recorder.isRecording ? PlatonColor.danger : PlatonColor.accent)
                .frame(width: 44, height: 44)
                .background(PlatonColor.surface)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recorder.isRecording ? "Stop voice input" : "Describe by voice")
        .alert("Voice input", isPresented: $recorder.showsError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(recorder.errorMessage)
        }
        .onDisappear { recorder.stop() }
    }
}

@MainActor
private final class VoiceRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var showsError = false
    var errorMessage = ""

    private let audioEngine = AVAudioEngine()
    private var recognitionTask: SFSpeechRecognitionTask?
    private var baseText = ""

    func toggle(currentText: String, onTranscript: @escaping (String) -> Void) {
        if isRecording {
            stop()
            return
        }
        baseText = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                guard status == .authorized else {
                    self.fail("Speech recognition is off. Allow it in Settings to describe by voice.")
                    return
                }
                AVAudioApplication.requestRecordPermission { granted in
                    Task { @MainActor in
                        guard granted else {
                            self.fail("Microphone access is off. Allow it in Settings to describe by voice.")
                            return
                        }
                        self.start(onTranscript: onTranscript)
                    }
                }
            }
        }
    }

    private func start(onTranscript: @escaping (String) -> Void) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else {
            fail("Voice recognition is not available right now.")
            return
        }
        guard recognizer.supportsOnDeviceRecognition else {
            fail("On-device voice recognition is not available on this device, and Platón does not send audio to a server.")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            fail("The microphone could not start.")
            return
        }
        isRecording = true
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    let spoken = result.bestTranscription.formattedString
                    onTranscript(self.baseText.isEmpty ? spoken : self.baseText + " " + spoken)
                    if result.isFinal { self.stop() }
                }
                if error != nil { self.stop() }
            }
        }
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionTask?.cancel()
        recognitionTask = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func fail(_ message: String) {
        errorMessage = message
        showsError = true
    }
}
