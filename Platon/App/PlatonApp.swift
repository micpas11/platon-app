import SwiftUI
import SwiftData
import UIKit

@main
struct PlatonApp: App {
    @AppStorage("platonAppearance") private var appearanceRaw: String = PlatonAppearance.light.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showingLaunch = true

    var sharedModelContainer: ModelContainer = {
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
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            // Never hard-crash on a store failure (e.g. a schema
            // mismatch after an update): fall back to an in-memory
            // store so the app still opens. The on-disk store is
            // left untouched for later recovery.
            let memoryConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            do {
                return try ModelContainer(for: schema, configurations: [memoryConfiguration])
            } catch {
                fatalError("Could not create ModelContainer: \(error)")
            }
        }
    }()

    var body: some Scene {
        WindowGroup {
            ZStack {
                MainTabView()
                    .preferredColorScheme(
                        PlatonAppearance(rawValue: appearanceRaw)?.colorScheme
                    )

                if showingLaunch {
                    LaunchScreenView()
                        .transition(.opacity)
                        .zIndex(1)
                        .onTapGesture {
                            // Tap to skip the launch screen.
                            withAnimation(.easeOut(duration: 0.2)) {
                                showingLaunch = false
                            }
                        }
                }
            }
            .modelContainer(sharedModelContainer)
            .onAppear {
                // Launch screen: ~1.2s, once per launch. Tap skips it.
                // Reduced motion: plain fade only (no scale / draw motion).
                let delay: TimeInterval = reduceMotion ? 0.6 : 1.2
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    withAnimation(.easeOut(duration: 0.3)) {
                        showingLaunch = false
                    }
                }
            }
        }
    }
}

/// Launch screen: the avatar image fades in, then "Platón" below it.
/// Shown once per launch. Tap anywhere to skip.
struct LaunchScreenView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opacity: Double = 0

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                if let uiImage = UIImage(named: "philosopher") ?? UIImage(named: "PlatonAvatar") {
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
                            .font(.system(size: 64, weight: .semibold))
                            .foregroundStyle(PlatonColor.accent)
                    }
                }
                Text("Platón")
                    .font(.system(size: PlatonType.hero, weight: .semibold))
            }
            .opacity(opacity)
        }
        .contentShape(Rectangle())
        .onAppear {
            withAnimation(.easeIn(duration: reduceMotion ? 0.3 : 0.7)) {
                opacity = 1
            }
        }
    }
}
