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
                .toolbar(.hidden, for: .tabBar)
                .tag(0)

            NutritionView()
                .toolbar(.hidden, for: .tabBar)
                .tag(1)

            DashboardView(tabSelection: $selection)
                .toolbar(.hidden, for: .tabBar)
                .tag(2)

            WorkoutView()
                .toolbar(.hidden, for: .tabBar)
                .tag(3)

            ProgressView()
                .toolbar(.hidden, for: .tabBar)
                .tag(4)
        }
        .tint(PlatonColor.volt)
        // Patch 52: the system tab bar rendered as an empty ghost
        // capsule under the custom bar despite `.toolbar(.hidden,
        // for: .tabBar)` alone, so it is hidden through every
        // SwiftUI API that governs it — here, and again on each
        // tab's own root view above (toolbar visibility resolves
        // per navigation context, and DashboardView owns a
        // NavigationStack, so the TabView-level modifier alone
        // did not suppress it). `toolbarVisibility` needs iOS 18
        // and the project targets iOS 17, so it goes through the
        // availability-gated helper below (Patch 53).
        .toolbar(.hidden, for: .tabBar)
        .hideTabBarVisibilityIfAvailable()
        .toolbarBackground(.hidden, for: .tabBar)
        .onAppear {
            _ = ensureProfile(in: modelContext, existing: profiles)
        }
        .safeAreaInset(edge: .bottom) {
            PlatonFloatingTabBar(selection: $selection)
        }
    }
}

/// Custom floating tab bar matching the reference crop: a pale
/// near-opaque capsule with side margins, a near-white pill
/// behind the selected item, volt-green icon + label when
/// selected, slate icon + label otherwise. Icons are all
/// hand-drawn in one shared 22x16pt box
/// (`DropletOutlineShape`, `ForkKnifeOutlineShape`,
/// `GridOutlineShape`, `LineChartOutlineShape` stroked at
/// 1.3pt; `DumbbellShape` filled — the reference renders it
/// solid), each at its measured size and vertically centred:
/// droplet 11.3x12.3 (plus inner highlight), fork-and-knife
/// 10.6x14.2, grid 15.3x15.3, dumbbell 16.3x10.0, line chart
/// 16.0x14.0. Geometry follows the
/// reference crop, measured in Patch 55: 16pt icon frame + 3pt
/// gap + 11pt label (~13pt line) + 11pt pill padding x 2 =
/// 54pt pill, + 4pt bar padding = 62pt bar; the 11pt label
/// leaves "Dashboard" (53.7pt in the reference crop) fitting
/// its 61.6pt budget with ~8pt slack. Dark mode has NO
/// reference: the glass, border, shadow, and pill values come
/// from `PlatonFloatingTabBarStyle` and are flagged for a
/// device check. Tapping a button only sets the selection — no
/// other behaviour.
private struct PlatonFloatingTabBar: View {
    @Binding var selection: Int
    @Environment(\.colorScheme) private var colorScheme

    private enum TabIcon {
        case droplet
        case forkKnife
        case grid
        case dumbbell
        case lineChart
    }

    private struct TabItem {
        let tag: Int
        let label: String
        let icon: TabIcon
    }

    private let items: [TabItem] = [
        TabItem(tag: 0, label: "Hydration", icon: .droplet),
        TabItem(tag: 1, label: "Nutrition", icon: .forkKnife),
        TabItem(tag: 2, label: "Dashboard", icon: .grid),
        TabItem(tag: 3, label: "Workout", icon: .dumbbell),
        TabItem(tag: 4, label: "Progress", icon: .lineChart),
    ]

    var body: some View {
        let isDark = colorScheme == .dark
        HStack(spacing: 0) {
            ForEach(items, id: \.tag) { item in
                tabButton(item, isDark: isDark)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        // Exactly ONE capsule background + ONE border + ONE
        // shadow: the Patch 49 container already had this
        // shape, and no second background/border layer exists
        // anywhere in the bar (verified by grep in Patch 52) —
        // the doubled capsule in the device crop was the
        // unhidden system tab bar, not this container.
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
            VStack(spacing: 3) {
                tabIcon(item.icon, color: color)
                Text(item.label)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    // Large-text safety net only: at the default
                    // size the 11pt label already fits (see the
                    // struct comment), so shrinking must never
                    // be the default-size fit mechanism.
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            // Patch 55 padding equation: (54pt pill - 16pt icon
            // frame - 3pt VStack spacing - ~13pt label line) / 2
            // = 11pt. The reference pill carries large padding
            // around small icons; Patch 52's 6pt padding belonged
            // to the oversized 26pt icons.
            .padding(.vertical, 11)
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
        case .droplet:
            DropletOutlineShape()
                .stroke(color, lineWidth: 1.3)
                .frame(width: 22, height: 16)
        case .forkKnife:
            ForkKnifeOutlineShape()
                .stroke(color, lineWidth: 1.3)
                .frame(width: 22, height: 16)
        case .grid:
            GridOutlineShape()
                .stroke(color, lineWidth: 1.3)
                .frame(width: 22, height: 16)
        case .dumbbell:
            DumbbellShape()
                .fill(color)
                .frame(width: 22, height: 16)
        case .lineChart:
            LineChartOutlineShape()
                .stroke(color, lineWidth: 1.3)
                .frame(width: 22, height: 16)
        }
    }
}

private extension View {
    /// Applies `.toolbarVisibility(.hidden, for: .tabBar)` only where it
    /// exists (iOS 18+). The project targets iOS 17, where the bare
    /// modifier is a compile error; below iOS 18 the `.toolbar(.hidden)`
    /// modifiers on the TabView and each tab root are the fallback.
    /// On the user's iOS 27 device the iOS 18 branch always runs.
    @ViewBuilder
    func hideTabBarVisibilityIfAvailable() -> some View {
        if #available(iOS 18.0, *) {
            toolbarVisibility(.hidden, for: .tabBar)
        } else {
            self
        }
    }
}
