import SwiftUI
import SwiftData

struct MainTabView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @State private var selection = 2 // Dashboard is the middle tab.

    var body: some View {
        // Patch 49: the TabView carries CONTENT only. The system
        // tab bar is hidden and the custom floating tab bar
        // below owns the reference look (white active pill,
        // outline icons, slate inactive items). The stock iOS 26
        // tab bar filled the glyphs black and owned the pill, so
        // no appearance-proxy attempt could guarantee the
        // reference crop; the screenshot walk now switches tabs
        // via `app.buttons[...]` on the custom buttons.
        TabView(selection: $selection) {
            HydrationView()
                .tag(0)

            NutritionView()
                .tag(1)

            DashboardView(tabSelection: $selection)
                .tag(2)

            WorkoutView()
                .tag(3)

            ProgressView()
                .tag(4)
        }
        .tint(PlatonColor.volt)
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            _ = ensureProfile(in: modelContext, existing: profiles)
        }
        .safeAreaInset(edge: .bottom) {
            PlatonFloatingTabBar(selection: $selection)
        }
    }
}

/// Custom floating tab bar matching the reference crop: a pale
/// glass capsule with side margins, an opaque white pill behind
/// the selected item, volt-green outline icon + label when
/// selected, slate outline icon + label otherwise. Icons are
/// the outline set — `drop`, the stroke-only
/// `AppleOutlineShape` (there is no SF Symbol apple),
/// `square.grid.2x2`, `dumbbell`, `chart.bar` — all at 26pt
/// with a 1.8pt stroke weight so the apple reads the same as
/// the SF glyphs. Proportions follow the reference crop: the
/// icon is ~27% of the bar height, the label is semibold, the
/// pill hugs the button content. Dark mode has NO reference:
/// the glass, border, shadow, and pill values come from
/// `PlatonFloatingTabBarStyle` and are flagged for a device
/// check. Tapping a button only sets the selection — no other
/// behaviour.
private struct PlatonFloatingTabBar: View {
    @Binding var selection: Int
    @Environment(\.colorScheme) private var colorScheme

    private enum TabIcon {
        case system(String)
        case apple
    }

    private struct TabItem {
        let tag: Int
        let label: String
        let icon: TabIcon
    }

    private let items: [TabItem] = [
        TabItem(tag: 0, label: "Hydration", icon: .system("drop")),
        TabItem(tag: 1, label: "Nutrition", icon: .apple),
        TabItem(tag: 2, label: "Dashboard", icon: .system("square.grid.2x2")),
        TabItem(tag: 3, label: "Workout", icon: .system("dumbbell")),
        TabItem(tag: 4, label: "Progress", icon: .system("chart.bar")),
    ]

    var body: some View {
        let isDark = colorScheme == .dark
        HStack(spacing: 0) {
            ForEach(items, id: \.tag) { item in
                tabButton(item, isDark: isDark)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(PlatonFloatingTabBarStyle.barBackground(isDark: isDark), in: Capsule())
        .overlay(
            Capsule()
                .stroke(PlatonFloatingTabBarStyle.borderColor(isDark: isDark), lineWidth: 1)
        )
        .shadow(color: PlatonFloatingTabBarStyle.shadowColor(isDark: isDark), radius: 17, x: 0, y: 7)
        .padding(.horizontal, PlatonLayout.margin)
        .padding(.bottom, 8)
        .animation(.easeInOut(duration: 0.2), value: selection)
    }

    private func tabButton(_ item: TabItem, isDark: Bool) -> some View {
        let isSelected = selection == item.tag
        let color = isSelected
            ? PlatonColor.volt
            : PlatonFloatingTabBarStyle.inactiveColor(isDark: isDark)
        return Button {
            selection = item.tag
        } label: {
            VStack(spacing: 4) {
                tabIcon(item.icon, color: color)
                Text(item.label)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                isSelected ? PlatonFloatingTabBarStyle.activePillColor(isDark: isDark) : .clear,
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
    }

    @ViewBuilder
    private func tabIcon(_ icon: TabIcon, color: Color) -> some View {
        switch icon {
        case .system(let name):
            Image(systemName: name)
                .symbolVariant(.none)
                .font(.system(size: 26, weight: .regular))
        case .apple:
            AppleOutlineShape()
                .stroke(color, lineWidth: 1.8)
                .frame(width: 26, height: 26)
        }
    }
}
