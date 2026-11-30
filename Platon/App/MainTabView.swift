import SwiftUI
import SwiftData

struct MainTabView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @State private var selection = 2 // Dashboard is the middle tab.

    var body: some View {
        TabView(selection: $selection) {
            HydrationView()
                .tabItem { Label("Hydration", systemImage: "drop") }
                .tag(0)

            NutritionView()
                .tabItem { Label("Nutrition", systemImage: "fork.knife") }
                .tag(1)

            DashboardView(tabSelection: $selection)
                .tabItem { Label("Dashboard", systemImage: "house") }
                .tag(2)

            WorkoutView()
                .tabItem { Label("Workout", systemImage: "dumbbell") }
                .tag(3)

            ProgressView()
                .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(4)
        }
        // Patch 41: outline icons + green (volt) active state, per
        // the reference tab bar. Nutrition and Progress keep
        // their current icons: neither has a fill/non-fill pair
        // of the symbol in use (see report).
        .tint(PlatonColor.volt)
        .onAppear {
            _ = ensureProfile(in: modelContext, existing: profiles)
        }
    }
}
