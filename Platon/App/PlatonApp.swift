import Combine
import CoreLocation
import os
import SwiftUI
import SwiftData
import UIKit
import TipKit

@main
struct PlatonApp: App {
    /// Patch 530: TipKit is configured once, at launch,
    /// before any tip can display. `.immediate` because
    /// Platón's tips are one-time teaching moments tied to
    /// first visiting a surface, not a drip campaign to
    /// throttle; `.applicationDefault` keeps tip state
    /// on-device in the app container (no App Group, no
    /// server), matching the on-device-only data rule.
    init() {
        try? Tips.configure([
            .displayFrequency(.immediate),
            .datastoreLocation(.applicationDefault),
        ])
    }

    // Patch 80: owns the notification-centre delegate so tapping the
    // weigh-in reminder can bring the user to the Dashboard tab.
    @UIApplicationDelegateAdaptor(PlatonAppDelegate.self) private var appDelegate

    @AppStorage("platonAppearance") private var appearanceRaw: String = PlatonAppearance.light.rawValue

    /// Patch 100 Delta 2: the stored sunrise/sunset coordinates
    /// (on device only, written by Settings when the user
    /// grants location once). `solarLocationStored` distinguishes
    /// "no location yet" from the (0, 0) coordinate pair, so a
    /// missing fix always falls back to the fixed window.
    @AppStorage("platonSolarLatitude") private var solarLatitude: Double = 0
    @AppStorage("platonSolarLongitude") private var solarLongitude: Double = 0
    @AppStorage("platonSolarLocationStored") private var solarLocationStored: Bool = false

    /// The stored location for the System appearance, or `nil`
    /// when nothing valid is stored. The body re-evaluates when
    /// any of the `@AppStorage` values above changes, so a
    /// newly granted location takes effect without relaunch.
    private var solarLocation: PlatonSolarLocation? {
        guard solarLocationStored else { return nil }
        // Patch 206 (F209): revoked location must not keep
        // driving the System theme from stale coordinates —
        // denied/restricted falls back to the fixed
        // 7:00 AM / 7:00 PM window (Settings also clears the
        // stored values when Appearance is opened).
        let status = CLLocationManager().authorizationStatus
        guard status != .denied, status != .restricted else { return nil }
        let location = PlatonSolarLocation(latitude: solarLatitude, longitude: solarLongitude)
        return location.isValid ? location : nil
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showingLaunch = true

    /// Patch 100: the clock `PlatonAppearance.colorScheme(for:location:)`
    /// reads while the System appearance is selected. Updated by
    /// the 60s tick below (and on appear / foreground return),
    /// so the app switches light/dark live at sunrise/sunset
    /// (or at the 7:00 AM / 7:00 PM fallback boundary) without
    /// relaunch.
    @State private var now = Date()

    /// The 60s tick that drives the time-of-day scheme. It fires
    /// always, but `onReceive` below only stores the new time
    /// while System is selected — explicit Light/Dark never
    /// re-evaluate.
    private let minuteTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    /// The store, plus whether it fell back to memory and —
    /// on fallback — the error that caused it (Patch 206,
    /// F214: diagnostics instead of a discarded error).
    /// `@State` so the banner's Try Again can re-attempt
    /// opening the on-disk store without relaunching; the
    /// flag and error are produced by the same construction
    /// that creates the container, so the banner can never
    /// disagree with the store in use.
    @State private var modelStore: ModelStore = PlatonApp.makeModelStore()

    struct ModelStore {
        var container: ModelContainer
        var isInMemoryOnly: Bool
        /// The on-disk open failure, for the banner and the
        /// log. Nil on a healthy open.
        var storeError: String? = nil
    }

    private static let storeLogger = Logger(
        subsystem: "com.platon.app", category: "ModelStore")

    /// Patch 419 (speed list #9): launch signposts, so the
    /// next speed decision is measured, not guessed. Visible
    /// in Instruments (os_signpost / Points of Interest);
    /// no user data in any message.
    static let launchSignposter = OSSignposter(
        subsystem: "com.platon.app", category: "Launch")

    /// Opens the on-disk store, retrying once (a transient
    /// failure — e.g. a locked file during an update — must
    /// not strand the whole launch in memory), and only then
    /// falling back to memory. The on-disk store is never
    /// deleted, reset, or migrated destructively here: a
    /// failed open leaves it untouched for recovery, and no
    /// destructive option is offered in the UI. The failure
    /// is logged with its detail and carried to the banner.
    private static func makeModelStore() -> ModelStore {
        let signpostState = launchSignposter.beginInterval("ModelStoreOpen")
        defer { launchSignposter.endInterval("ModelStoreOpen", signpostState) }
        let schema = Schema([
            Profile.self,
            WeighIn.self,
            FoodEntry.self,
            FavoriteFood.self,
            CustomFood.self,
            SavedMeal.self,
            Recipe.self,
            WorkoutSession.self,
            ActivityLog.self,
            HydrationEntry.self,
            CustomDrink.self,
            CycleState.self,
            ProgressPhotoSet.self,
            CheckInRecord.self,
            TrainingProgram.self,
            DayPlanAddition.self,
            DayPlanName.self,
            DEXAResult.self,
            StepEntry.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        var lastError: Error?
        for attempt in 1...2 {
            do {
                let container = try ModelContainer(for: schema, configurations: [modelConfiguration])
                if attempt > 1 {
                    storeLogger.notice("On-disk store opened on retry.")
                }
                return ModelStore(container: container, isInMemoryOnly: false)
            } catch {
                lastError = error
                storeLogger.error(
                    "On-disk store open failed (attempt \(attempt)): \(String(describing: error), privacy: .public)")
            }
        }
        // Never hard-crash on a store failure (e.g. a schema
        // mismatch after an update): fall back to an in-memory
        // store so the app still opens. The on-disk store is
        // left untouched for later recovery. The fallback is
        // kept, but it is no longer silent: `isInMemoryOnly`
        // drives the persistent warning banner below, which
        // shows the error and offers Try Again.
        let memoryConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        do {
            return ModelStore(
                container: try ModelContainer(for: schema, configurations: [memoryConfiguration]),
                isInMemoryOnly: true,
                storeError: lastError.map { String(describing: $0) })
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }

    var sharedModelContainer: ModelContainer { modelStore.container }

    /// True only when the on-disk store failed and the app is
    /// running on the in-memory fallback for this launch.
    private var isInMemoryOnly: Bool { modelStore.isInMemoryOnly }

    /// Patch 206 (F214): re-attempts the on-disk open from
    /// the banner. On success the real store replaces the
    /// in-memory one (anything entered against the fallback
    /// is discarded, as the banner warns) and the favorites
    /// migration that was skipped on fallback runs. On
    /// failure the banner stays, with the fresh error.
    private func retryOpeningStore() {
        let store = Self.makeModelStore()
        modelStore = store
        if !store.isInMemoryOnly {
            Task { @MainActor in
                BundledDatabaseMigration.runIfNeeded(container: store.container)
            }
        }
    }

    /// Test-only: the `-platon-force-appearance-dark` launch argument
    /// forces dark appearance for the CI screenshot job. Inert for
    /// real users — with no such argument this is identical to the
    /// stored appearance mapping. Used only by the CI screenshot job.
    private var effectiveColorScheme: ColorScheme? {
        if CommandLine.arguments.contains("-platon-force-appearance-dark") {
            return .dark
        }
        guard let appearance = PlatonAppearance(rawValue: appearanceRaw) else { return nil }
        switch appearance {
        case .light: return .light
        case .dark: return .dark
        // Patch 100 Delta 2: System follows sunrise/sunset
        // for the stored on-device location, falling back to
        // light 7:00 AM–7:00 PM only when no location is stored
        // (`PlatonAppearance.colorScheme(for:location:)`). The
        // system colorScheme environment is deliberately never
        // read here.
        case .system: return PlatonAppearance.colorScheme(for: now, location: solarLocation)
        }
    }

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                if isInMemoryOnly {
                    HStack(alignment: .top, spacing: PlatonLayout.gap) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.amber)
                        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                            Text("Storage warning: Platón could not open its saved data, so anything you enter now is kept in memory only and will be lost when the app closes or when opening succeeds. Your previously saved data was left untouched — nothing was deleted or reset. Please do not rely on Export in this state: it would export only this empty session. If you see this message, please report it with the detail below.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .multilineTextAlignment(.leading)
                            if let storeError = modelStore.storeError {
                                Text(storeError)
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                                    .multilineTextAlignment(.leading)
                                    .textSelection(.enabled)
                            }
                            Button("Try opening saved data again") {
                                retryOpeningStore()
                            }
                            .platonFont(PlatonType.sub, weight: .semibold)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PlatonLayout.gap)
                    .background(PlatonColor.amber.opacity(0.18))
                    // Patch 206 (W7-37): token ink, not system
                    // .primary (navy/ice, matching every card).
                    .foregroundStyle(PlatonColor.text)
                }

                ZStack {
                    MainTabView()
                        .preferredColorScheme(effectiveColorScheme)

                    if showingLaunch {
                        LaunchScreenView()
                            // Patch 332: no opacity transition — the
                            // launch screen cuts away, never cross-
                            // fades over the Dashboard (ghost).
                            .zIndex(1)
                            .onTapGesture {
                                // Tap to skip the launch screen.
                                showingLaunch = false
                            }
                            // Patch 31 (UN-1d): tap-to-skip carries
                            // an accessibility label and button role
                            // (the 64pt "P" literal is left as-is).
                            .accessibilityLabel("Skip launch screen")
                            .accessibilityAddTraits(.isButton)
                    }
                }
            }
            // Patch 352 (ghost scroll, app-wide): no iOS 26
            // scroll-edge fade under chrome, any tab/sheet.
            .platonNoScrollEdgeGhost()
            // Patch 557 (Apple-feel #2): dragging any scroll
            // view dismisses the keyboard interactively, the
            // system way (Messages/Mail), environment-inherited
            // by every contained scroll view. Patch 602
            // (user, Dec 28, 2026): no keyboard Done pill
            // anywhere — Apple removed it; swipe the
            // keyboard down, tap another control, Return,
            // or the floating action pill. No keyboard
            // toolbar either (Patch 91.7 ban stands).
            .scrollDismissesKeyboard(.interactively)
            // Patch 556: keep navigation-controller views
            // opaque from the app root (the ghost guard);
            // transitions themselves are native again.
            .background(PlatonOpaqueNavigationConfigurator())
            .modelContainer(sharedModelContainer)
            // Patch 195: tap-back from the rest Live Activity.
            // The widget URL is `platon://rest` (the `platon`
            // scheme is declared in Info.plist). Only that
            // scheme + host is answered, and only by posting
            // `.platonOpenRestWorkout`, which `WorkoutView`
            // observes: the resume decision (cover already
            // showing = no-op, else resume the saved workout)
            // stays in WorkoutView, which owns the snapshot
            // and the cover state. This scene-level handler is
            // the one extra app file Patch 195 touches beyond
            // WorkoutView: an `onOpenURL` on WorkoutView alone
            // could miss the tap when that tab is not mounted,
            // and no navigation state is added here.
            .onOpenURL { url in
                guard url.scheme == "platon", url.host == "rest" else { return }
                NotificationCenter.default.post(name: .platonOpenRestWorkout, object: nil)
            }
            .onReceive(minuteTimer) { date in
                // Patch 100: only the System appearance follows
                // the clock; explicit Light/Dark ignore the tick.
                // Patch 399: store the tick only when the
                // scheme actually flips (at most twice a day)
                // — assigning `now` every minute re-evaluated
                // the whole scene for nothing.
                guard PlatonAppearance(rawValue: appearanceRaw) == .system else { return }
                let location = solarLocation
                if PlatonAppearance.colorScheme(for: date, location: location)
                    != PlatonAppearance.colorScheme(for: now, location: location) {
                    now = date
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                // Patch 100 Delta 2: recompute sunrise/sunset on
                // foreground return, so a boundary crossed while
                // backgrounded is picked up without waiting for
                // the next tick. System only, as above.
                if PlatonAppearance(rawValue: appearanceRaw) == .system {
                    now = Date()
                }
            }
            .onAppear {
                // Patch 419: first-frame event (the 1.2s launch
                // screen after this is artificial, not measured).
                PlatonApp.launchSignposter.emitEvent("FirstFrame")
                // Patch 100: refresh the clock on appear so a
                // boundary crossed while backgrounded is picked
                // up without waiting for the next tick.
                now = Date()
                // Patch 115: one-time favorites migration for the
                // SQLite catalogues (runs once; no-ops when
                // already migrated or when the database is
                // unavailable). Skipped on the in-memory store
                // fallback so the on-disk favorites migrate on
                // a later healthy launch instead of against a
                // throwaway store. See BundledDatabaseMigration
                // (FoodDatabase.swift) for the rules.
                if !isInMemoryOnly {
                    Task { @MainActor in
                        BundledDatabaseMigration.runIfNeeded(container: sharedModelContainer)
                    }
                }
                // Launch screen: ~1.2s, once per launch. Tap skips it.
                // Reduced motion: plain fade only (no scale / draw motion).
                let delay: TimeInterval = reduceMotion ? 0.6 : 1.2
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    // Patch 332: cut, no cross-fade (ghost).
                    showingLaunch = false
                }
            }
        }
    }
}

/// Launch screen: the avatar fades in, the laurel wreath draws on
/// leaf by leaf around it (volt green, like the test build), then
/// "Platón" below it. Shown once per launch. Tap anywhere to skip.
/// Reduced motion: plain fade only.
struct LaunchScreenView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opacity: Double = 0
    @State private var wreathProgress: Double = 0

    var body: some View {
        ZStack {
            PlatonField()
            VStack(spacing: PlatonLayout.space11) {
                ZStack {
                    if let uiImage = UIImage(named: "philosopher") {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 140, height: 140)
                            .clipShape(Circle())
                    } else {
                        // Fallback mark when the avatar asset is not bundled yet.
                        ZStack {
                            Circle()
                                .fill(PlatonColor.accent.opacity(0.18))
                                .frame(width: 140, height: 140)
                            Text("P")
                                .platonFont(PlatonType.launchMark, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                        }
                    }
                    LaurelWreathView(progress: wreathProgress, reduceMotion: reduceMotion)
                        .frame(width: 204, height: 204)
                }
                Text("Platón")
                    .platonFont(PlatonType.hero, weight: .semibold)
            }
            .opacity(opacity)
        }
        .contentShape(Rectangle())
        .onAppear {
            withAnimation(.easeIn(duration: reduceMotion ? 0.3 : 0.7)) {
                opacity = 1
            }
            if reduceMotion {
                wreathProgress = 1
            } else {
                withAnimation(.easeInOut(duration: 1.0).delay(0.15)) {
                    wreathProgress = 1
                }
            }
        }
    }
}

/// Laurel wreath: two stems arcing up from the bottom around the
/// avatar, with seven leaves per side. The stems draw on with
/// `trim`; each leaf fades/scales in staggered along the stem, so
/// the wreath appears to grow leaf by leaf. Volt green, per the
/// test build's launch screen.
private struct LaurelWreathView: View {
    var progress: Double
    var reduceMotion: Bool

    private let leavesPerSide = 7
    private let radius: CGFloat = 96

    var body: some View {
        ZStack {
            // Stems: one curve per side, drawn together with `trim`.
            LaurelStemShape(radius: radius, side: -1)
                .trim(from: 0, to: progress)
                .stroke(PlatonColor.volt, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            LaurelStemShape(radius: radius, side: 1)
                .trim(from: 0, to: progress)
                .stroke(PlatonColor.volt, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            // Leaves, staggered along each stem.
            ForEach(0..<(leavesPerSide * 2), id: \.self) { index in
                let side = index < leavesPerSide ? -1.0 : 1.0
                let position = Double(index % leavesPerSide) / Double(max(1, leavesPerSide - 1))
                let angle = angleDegrees(side: side, fraction: 0.12 + 0.76 * position)
                let leafDelay = 0.15 + 0.85 * position
                LeafShape()
                    .fill(PlatonColor.volt)
                    .frame(width: 22, height: 10)
                    .rotationEffect(.degrees(angle + 90 + side * 28))
                    .position(leafPoint(angleDegrees: angle))
                    .opacity(leafOpacity(position: position))
                    .scaleEffect(leafOpacity(position: position))
                    .animation(
                        reduceMotion ? nil : .easeOut(duration: 0.25).delay(leafDelay),
                        value: progress
                    )
            }
        }
    }

    /// Arc angle for a leaf: left branch sweeps 90° (bottom) through
    /// 180° (west) to ~260°; right branch mirrors through east.
    private func angleDegrees(side: Double, fraction: Double) -> Double {
        90 + (side < 0 ? 170 * fraction : -170 * fraction)
    }

    private func leafPoint(angleDegrees: Double) -> CGPoint {
        let radians = angleDegrees * .pi / 180
        let center: CGFloat = 102
        return CGPoint(
            x: center + radius * CGFloat(cos(radians)),
            y: center + radius * CGFloat(sin(radians))
        )
    }

    private func leafOpacity(position: Double) -> Double {
        guard !reduceMotion else { return 1 }
        // Leaf appears once the stem's draw progress passes it.
        return progress >= 0.12 + 0.76 * position ? 1 : 0
    }
}

/// One wreath stem: a curve from the bottom center up one side.
/// Quad curves (not arcs) so the side is unambiguous in SwiftUI's
/// flipped coordinate system. The leaf positions use the same
/// angles, so leaves sit on the stem.
private struct LaurelStemShape: Shape {
    var radius: CGFloat
    /// -1 = left branch, 1 = right branch.
    var side: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let start = CGPoint(x: center.x, y: center.y + radius)
        let endAngle = side < 0 ? 260.0 : -80.0
        let radians = endAngle * .pi / 180
        let end = CGPoint(
            x: center.x + radius * CGFloat(cos(radians)),
            y: center.y + radius * CGFloat(sin(radians))
        )
        let control = CGPoint(x: center.x + side * radius * 1.15, y: center.y + radius * 0.1)
        var path = Path()
        path.move(to: start)
        path.addQuadCurve(to: end, control: control)
        return path
    }
}

/// A single pointed-oval leaf, drawn pointing right; rotated by the
/// caller to lie along the stem.
private struct LeafShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.midY),
            control: CGPoint(x: rect.midX, y: rect.minY)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.midY),
            control: CGPoint(x: rect.midX, y: rect.maxY)
        )
        return path
    }
}
