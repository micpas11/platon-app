import SwiftUI
import SwiftData

struct MainTabView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query private var profiles: [Profile]
    @State private var selection = 2 // Dashboard is the middle tab.

    var body: some View {
        TabView(selection: $selection) {
            HydrationView()
                .tabItem { Label("Hydration", systemImage: "drop").symbolVariant(.none) }
                .tag(0)

            NutritionView()
                .tabItem {
                    Label {
                        Text("Nutrition")
                    } icon: {
                        Image(uiImage: AppleOutlineShape.tabBarTemplateImage)
                    }
                }
                .tag(1)

            DashboardView(tabSelection: $selection)
                .tabItem { Label("Dashboard", systemImage: "square.grid.2x2").symbolVariant(.none) }
                .tag(2)

            WorkoutView()
                .tabItem { Label("Workout", systemImage: "dumbbell").symbolVariant(.none) }
                .tag(3)

            ProgressView()
                .tabItem { Label("Progress", systemImage: "chart.bar").symbolVariant(.none) }
                .tag(4)
        }
        // Patch 48: tab bar restyle to the web reference (v.126,
        // light theme) under the HARD stock-TabView constraint:
        // the screenshot walk switches tabs via
        // `app.tabBars.buttons[...]`, so the TabView + .tabItem
        // structure stays intact — no custom tab bar. The
        // symbols are the reference's outline set (Nutrition's
        // apple has no SF Symbol: it is the stroke-only
        // `AppleOutlineShape` in Design.swift, rendered to a
        // template image). `.symbolVariant(.none)` is the
        // attempt at outline rendering for the SF symbols: the
        // stock tab bar otherwise shows the filled variant for
        // the selected item. The white active pill is attempted
        // via `UITabBar` appearance (see
        // `configureTabBarAppearance`); whether either attempt
        // takes effect under the stock TabView is DEVICE-ONLY
        // to verify — CI screenshots crop off the tab bar. If
        // the pill / outline does not take effect, the closest
        // stock result stands: a custom tab bar would match
        // exactly but breaks the walk's tabBars queries, so it
        // needs the user's decision (see report).
        .tint(PlatonColor.volt)
        .onAppear {
            configureTabBarAppearance()
            _ = ensureProfile(in: modelContext, existing: profiles)
        }
        .onChange(of: colorScheme) { _, _ in
            // Re-render the (rasterised) selection pill for the
            // new scheme; the appearance colours are dynamic and
            // adapt on their own.
            configureTabBarAppearance()
        }
    }

    /// Applies the reference tab bar styling through the stock
    /// `UITabBar` appearance proxy, so the `TabView` / `.tabItem`
    /// structure — and the walk's `tabBars` queries — are
    /// untouched. The bar keeps the default blur with a
    /// translucent glass background, the hairline is removed
    /// (the reference bar is a floating capsule, which the
    /// stock bar cannot be), inactive items take the slate
    /// colour and the selected item the volt tint. The pill
    /// itself is set on the tab bar appearance proxy: the
    /// appearance object carries no selection-indicator image,
    /// so the proxy is the only stock path that can carry it.
    /// All of this is an ATTEMPT: whether SwiftUI's TabView
    /// honours the proxy (and the pill) on device, and whether
    /// the proxy change lands on the already-visible tab bar
    /// from `onAppear`, cannot be verified without running
    /// the app — device check required.
    private func configureTabBarAppearance() {
        let isDark = colorScheme == .dark
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundColor = PlatonTabBarStyle.barBackgroundColor(isDark: isDark)
        appearance.shadowColor = .clear
        let selectedColor = UIColor(PlatonColor.volt)
        let unselectedColor = PlatonTabBarStyle.unselectedItemColor(isDark: isDark)
        func applyColors(to itemAppearance: UITabBarItemAppearance) {
            itemAppearance.normal.iconColor = unselectedColor
            itemAppearance.normal.titleTextAttributes = [.foregroundColor: unselectedColor]
            itemAppearance.selected.iconColor = selectedColor
            itemAppearance.selected.titleTextAttributes = [.foregroundColor: selectedColor]
        }
        applyColors(to: appearance.stackedLayoutAppearance)
        applyColors(to: appearance.inlineLayoutAppearance)
        applyColors(to: appearance.compactInlineLayoutAppearance)
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBar.appearance().selectionIndicatorImage = PlatonTabBarStyle.selectionIndicatorImage(isDark: isDark)
    }
}
