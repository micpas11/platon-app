import SwiftUI
import SwiftData
import UIKit

struct MainTabView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @State private var selection = 2 // Dashboard is the middle tab.
    /// Whether the floating tab bar is hidden because the
    /// selected tab has a pushed page (Patch 93.3). Each tab
    /// reports its own pushed-ness into this shared flag via
    /// its `tabBarHidden` binding; the flag is shared, not
    /// per-tab, because only the selected tab is visible and
    /// each tab re-reports on appear.
    @State private var tabBarHidden = false
    /// Patch 265: plain alerts for checked-save failures and
    /// quarantined unreadable data (see platonSaveChecked /
    /// BlobQuarantine). One message at a time, user-dismissed.
    @State private var saveFailedShown = false
    @State private var quarantineMessage: String?

    var body: some View {
        // Patch 49: the TabView carries CONTENT only. The system
        // tab bar is hidden and the custom floating tab bar
        // below owns the reference look (white active pill,
        // outline icons, muted inactive items). The stock iOS 26
        // tab bar filled the glyphs black and owned the pill, so
        // no appearance-proxy attempt could guarantee the
        // reference crop; the screenshot walk now switches tabs
        // via `app.buttons[...]` on the custom buttons.
        TabView(selection: $selection) {
            HydrationView(tabBarHidden: $tabBarHidden)
                .toolbar(.hidden, for: .tabBar)
                .tag(0)

            NutritionView(tabBarHidden: $tabBarHidden)
                .toolbar(.hidden, for: .tabBar)
                .tag(1)

            DashboardView(tabSelection: $selection, tabBarHidden: $tabBarHidden)
                .toolbar(.hidden, for: .tabBar)
                .tag(2)

            WorkoutView(tabBarHidden: $tabBarHidden)
                .toolbar(.hidden, for: .tabBar)
                .tag(3)

            ProgressView(tabBarHidden: $tabBarHidden)
                .toolbar(.hidden, for: .tabBar)
                .tag(4)
        }
        .tint(PlatonColor.volt)
        // Patch 206 (F164): the ONE global text ink — every
        // Text without an explicit color renders in the navy
        // `text` token instead of system black/white, so tabs
        // cannot mix two inks inside one card. Explicit
        // muted/faint/accent inks still win locally.
        .foregroundStyle(PlatonColor.text)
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
            // Patch 80: re-assert the weigh-in reminder from the
            // stored values, so the pending request survives
            // restarts. Never prompts from here.
            Task { await WeighInReminderService.reassertFromStoredValues() }
            // Patch 239: prefetch the drink catalogue off-main
            // at launch so the first Add Beverage open skips
            // the 1–2s spinner. Idempotent.
            DrinkCatalogueCache.warmUp()
        }
        // Patch 80: tapping the weigh-in reminder notification
        // selects the Dashboard tab (tag 2). A cold launch already
        // lands there by default; this covers foregrounding from
        // the background, where the last tab would otherwise stay.
        .onReceive(NotificationCenter.default.publisher(for: .platonWeighInReminderOpened)) { _ in
            selection = 2
        }
        // Patch 119 (P1): the check-in flow's "Review Food Logs"
        // posts this after dismissing itself; select the
        // Nutrition tab (tag 1) on receipt.
        .onReceive(NotificationCenter.default.publisher(for: .platonOpenNutritionTab)) { _ in
            selection = 1
        }
        // Patch 80: re-assert on every foreground return, matching
        // the Dashboard's greeting re-check. Never prompts.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await WeighInReminderService.reassertFromStoredValues() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .platonSaveFailed)) { _ in
            saveFailedShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .platonBlobQuarantined)) { _ in
            quarantineMessage = BlobQuarantine.userMessage
        }
        .alert("Couldn't save", isPresented: $saveFailedShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your last change could not be saved and was undone. Please try again.")
        }
        .alert("Saved data protected", isPresented: Binding(
            get: { quarantineMessage != nil },
            set: { if !$0 { quarantineMessage = nil } }
        )) {
            Button("OK", role: .cancel) { quarantineMessage = nil }
        } message: {
            Text(quarantineMessage ?? "")
        }
        .safeAreaInset(edge: .bottom) {
            // Patch 93.3: the floating bar shows only at a tab
            // root. On any pushed page the selected tab reports
            // `tabBarHidden`, the bar is removed, and the inset
            // collapses — so the pushed page's bottom content
            // (e.g. a Save button) is never covered by the bar.
            // At the root the bar returns with its inset, as
            // before. No animation is added: the bar appears /
            // disappears with the push / pop. Sheets and
            // full-screen covers present above this inset, so
            // they are unaffected.
            if !tabBarHidden {
                PlatonFloatingTabBar(selection: $selection)
            }
        }
        // Patch 91.6: the floating bar stays at the screen bottom
        // UNDER the keyboard while it is open, instead of rising
        // with it. The rise covered the create-drink button: the
        // keyboard adds to the safe area the inset is placed in.
        // `.ignoresSafeArea(.keyboard)` must wrap the inset (this
        // outermost position) — the inset reads its placement safe
        // area from its parent in the chain, so stripping the
        // keyboard region here is what pins it. On the bar content
        // alone it would change nothing: the rect would still be
        // placed in the keyboard-inclusive safe area. With no
        // keyboard open the modifier is a no-op; no state, no
        // notifications, no animation. SCOPE: the whole MainTabView
        // subtree now sees a keyboard-less safe area, so ScrollViews
        // no longer auto-inset for the keyboard — a low field is
        // reached by manual scroll. The keyboard Done toolbar
        // (input-accessory placement) is unaffected.
        .ignoresSafeArea(.keyboard)
    }
}

/// Custom floating tab bar matching the reference `.tabbar`
/// CSS (L510–533, Patch 73, SH-01), tokenized Patch 206
/// (W7-31): width `min(398px, 100% − 40px)` (container
/// padding `margin`, so the bar edge aligns with the card
/// edge), bottom `gap` + safe area, `radiusL`, padding 6,
/// translucent `--tabbar-bg` fill over a backdrop blur, 1px
/// glass-line border, shadow `inset 0 1px 0 white 0.18,
/// 0 16px 40px black 0.5` (the bar's own documented recipe —
/// chrome, not card/menu/pop). Buttons are 46pt with
/// caption/semibold labels (`trackingCaption`) and 20×20
/// stroked outline glyphs (stroke 1.9; the 20pt box is the
/// reference glyph box, deliberately not `glyphIconButton`)
/// — the
/// grid and dumbbell use the reference's own SVG path data; the
/// fork-and-knife (user-preferred, Patch 56), line chart
/// (Patch 56), and droplet + inner highlight (Patch 56) keep
/// their established shapes at the reference size and stroke.
/// Inactive items use `muted` (Patch 206: comment corrected
/// to match the code); the active pill is a Capsule keeping
/// its sampled fill. Selection animates on
/// `PlatonMotion.spring`. Tapping a button only sets the
/// selection — no other behaviour.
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
        .padding(6)
        // One rounded-rect background + one border + one shadow:
        // the translucent tabbar-bg tint over a backdrop-blur
        // material (SwiftUI has no blur(28px) saturate(1.8)
        // equivalent — the material's own blur/saturation
        // applies; rendered glass read is device-only). The
        // tint sits directly behind the content with the
        // material behind it, so the field blurs through the
        // 0.55 tint as in the reference.
        .background(PlatonColor.tabbarBg, in: RoundedRectangle(cornerRadius: PlatonLayout.radiusL))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: PlatonLayout.radiusL))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusL)
                .stroke(PlatonFloatingTabBarStyle.borderColor(isDark: isDark), lineWidth: 1)
        )
        .shadow(color: PlatonFloatingTabBarStyle.shadowColor(isDark: isDark), radius: 40, x: 0, y: 16)
        // The `.tabbar` inset highlight, as on `PlatonCard`: a
        // 1pt top-edge line in white 0.18, inset by the
        // `radiusL` corner radius so it spans the straight top
        // edge.
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.white.opacity(0.18))
                .frame(height: 1)
                .padding(.horizontal, PlatonLayout.radiusL)
        }
        .frame(maxWidth: 398)
        .frame(maxWidth: .infinity)
        // Patch 206 (W7-31): `margin` container padding so the
        // bar edge aligns with the card edge (was 16, sitting
        // 4pt outside it); selection rides the shared spring.
        .padding(.horizontal, PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.gap)
        .animation(PlatonMotion.spring, value: selection)
    }

    private func tabButton(_ item: TabItem, isDark: Bool) -> some View {
        let isSelected = selection == item.tag
        let color = isSelected
            ? PlatonColor.volt
            : PlatonColor.muted
        return Button {
            selection = item.tag
        } label: {
            VStack(spacing: 2) {
                tabIcon(item.icon, color: color)
                Text(item.label)
                    // Patch 206 (W7-31): caption (11) with
                    // `trackingCaption` — was micro (10), the
                    // smallest text in the app, below the chip
                    // size.
                    .font(.system(size: PlatonType.caption, weight: .semibold))
                    .tracking(PlatonType.trackingCaption)
                    .lineLimit(1)
                    // Large-text safety net only: at the default
                    // size the label already fits, so shrinking
                    // must never be the default-size fit
                    // mechanism.
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.top, 5)
            .padding(.horizontal, 2)
            .padding(.bottom, 4)
            // Patch 206 (F219): the active pill is pill-shaped,
            // so it is a Capsule — the old radius-20 literal
            // had no token and squared the pill's ends.
            .background(
                isSelected ? PlatonFloatingTabBarStyle.activePillColor(isDark: isDark) : .clear,
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
        // Patch 206 (W4-25): announce the selected tab.
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func tabIcon(_ icon: TabIcon, color: Color) -> some View {
        // All five glyphs are stroked outlines at the reference
        // 1.9pt, round caps/joins, in a 20×20 box (CSS governs
        // over the 21px SVG attributes).
        let style = StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round)
        switch icon {
        case .droplet:
            DropletOutlineShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
        case .forkKnife:
            ForkKnifeOutlineShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
        case .grid:
            GridOutlineShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
        case .dumbbell:
            DumbbellShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
        case .lineChart:
            LineChartOutlineShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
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
