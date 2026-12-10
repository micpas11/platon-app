import SwiftUI
import SwiftData
import UIKit
import CoreLocation

// MARK: - Type scale (body 16pt base)

enum PlatonType {
    static let timer: CGFloat = 38
    static let hero: CGFloat = 34
    static let title: CGFloat = 26
    static let display: CGFloat = 24
    static let value: CGFloat = 22
    static let title2: CGFloat = 20
    static let title3: CGFloat = 18
    static let body: CGFloat = 16
    static let sub: CGFloat = 14
    static let footnote: CGFloat = 12
    static let caption: CGFloat = 11
    static let micro: CGFloat = 10
}

// MARK: - Layout

enum PlatonLayout {
    static let margin: CGFloat = 20
    static let gap: CGFloat = 12
    static let bottomClearance: CGFloat = 96
    /// `--row-pad-v: 9px` (row-card vertical padding).
    static let rowPadV: CGFloat = 9
    /// `--gap-row: 8px` (row-card stack gap).
    static let gapRow: CGFloat = 8
    /// `--radius-row: 24px` (row-card radius).
    static let radiusRow: CGFloat = 24
    /// `--radius-s: 18px` (inner-tile / row radius).
    static let radiusS: CGFloat = 18
    /// Patch 100 Delta 3 (beauty #5): the SMALL radius — the
    /// 10pt radius already used by small fields, chips, and
    /// tiles (unit pickers, calendar day cells, badges, the
    /// 34pt icon tile). Geometry-preserving: the nearest
    /// three-radii token (18) would turn these ~36pt-tall
    /// controls into near-capsules, so 10 stays a named
    /// token rather than a literal. Do not use it for
    /// cards — cards take `radiusL` / `radiusRow` /
    /// `radiusS`.
    static let radiusXS: CGFloat = 10
    /// Patch 100 (beauty #5, "three radii, no more"): the LARGE
    /// radius — the 28pt card radius already used by
    /// `PlatonCard` (and the floating tab bar). This names the
    /// existing value; it changes no geometry. `radiusRow`
    /// (24) and `radiusS` (18) are untouched — other files use
    /// them. The beauty file gives no numeric values, so no
    /// other literal was migrated: the 14/10/22 literals
    /// elsewhere in this file keep their values (see report).
    static let radiusL: CGFloat = 28
    /// Swipe-action button width (Patch 91.4): ONE width for every
    /// swipe-revealed action button in the app — the Hydration
    /// log-row Delete, the Hydration picker-row Delete, and the
    /// Nutrition Copy/Delete pair (whose `actionsWidth` is 2×
    /// this). Single source of truth; the live rows alias it
    /// locally. The unused shared `SwipeableRow` keeps its
    /// caller-supplied width parameter unchanged.
    static let swipeActionWidth: CGFloat = 76
    /// Icon-button circle diameter (Patch 91.9): `--icon-btn:
    /// 36px` (v.126 L2580), the one 36px circle per context pair
    /// — `.meal-add`, `.hyd-add-btn`, `.nut-head-btn`,
    /// `.sheet-back`, `.favtoggle`, `.live-iconbtn` (group C,
    /// L2619–2628; `.nut-head-btn` L2691–2697; `.hyd-add-btn`
    /// L1154). Single source of truth for every circular
    /// icon/+ button; the reference glyph inside is 19px
    /// (plus/gear/copy SVGs, L3230/L3233/L3246/L3433).
    static let iconButtonSize: CGFloat = 36
}

/// Patch 100 (beauty #1, "one spring, everywhere"): the ONE
/// shared motion token. Every micro-interaction animation in
/// the app — sheet presentations, expanding days/meals,
/// toggles, the week strip, swipe settles — uses
/// `PlatonMotion.spring`. Do NOT invent a new curve or
/// duration for a single surface: if a motion genuinely needs
/// a different feel, that is a product decision for the whole
/// app, not a local literal. The launch-screen animation in
/// `PlatonApp.swift` is deliberately NOT migrated (it is a
/// one-shot intro, not a micro-interaction).
enum PlatonMotion {
    static let spring: Animation = .spring(response: 0.35, dampingFraction: 0.8, blendDuration: 0)
}

/// ONE tab header (Patch 91.12): every tab root renders its page
/// title through this component, so position, font, and size are
/// identical by construction. The values start from the
/// reference's single `h1.greeting` rule (v.126 L383–389: 26/700,
/// tracking −0.022em, line-height 1.12, margin-top 5px) — the
/// reference uses that ONE rule for all five tab titles
/// (Dashboard L3077, Nutrition L3167, Hydration L3403, Workout
/// L3477, Progress L3497) — and the `.date-line` eyebrow rule
/// (L376–382: 12/600, tracking 0.06em, uppercase).
///
/// Per the Dec 2, 2026 redirect, cross-tab consistency is the
/// requirement and the reference is the starting point, not
/// gospel: where the reference's own per-tab treatments
/// disagreed, ONE treatment was picked here and unified (see the
/// Patch 91.12 fix log for the choices). The lineSpacing −2 is
/// the Dashboard derivation (26 × 1.12 = 29.1pt target line box
/// vs ~31.2pt natural leading); the Workout title's +3.12
/// derivation was removed. The eyebrow is rendered verbatim —
/// callers own the casing (Dashboard's date string is already
/// uppercased). The trailing slot carries each tab's header
/// controls (Dashboard buttons, Workout kebab); tabs without
/// controls use the no-trailing init.
struct PlatonTabHeader<Trailing: View>: View {
    let title: String
    let eyebrow: String?
    private let trailing: () -> Trailing

    init(title: String, eyebrow: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.eyebrow = eyebrow
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                if let eyebrow = eyebrow {
                    Text(eyebrow)
                        .font(.system(size: PlatonType.footnote, weight: .semibold))
                        .tracking(0.72)
                        .foregroundStyle(PlatonColor.muted)
                }
                Text(title)
                    .font(.system(size: PlatonType.title, weight: .bold))
                    .tracking(-0.57)
                    .lineSpacing(-2)
            }
            Spacer()
            trailing()
        }
    }
}

extension PlatonTabHeader where Trailing == EmptyView {
    init(title: String, eyebrow: String? = nil) {
        self.init(title: title, eyebrow: eyebrow) { EmptyView() }
    }
}

// MARK: - Colors
//
// Liquid Glass tokens copied from the test build's own specification
// (Light `liquid` + Dark `liquid-dark` blocks). There is NO gold
// token: the only warm accent is amber, for warnings / over-range /
// PR emphasis only. Colors resolve per color scheme through dynamic
// UIColors so every existing call site adapts automatically.

enum PlatonColor {
    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Main interactive accent / link blue.
    static let accent = dynamic(
        light: UIColor(red: 0.059, green: 0.435, blue: 0.839, alpha: 1),
        dark: UIColor(red: 0.427, green: 0.702, blue: 0.949, alpha: 1)
    )
    /// Amber: warnings, over-range, PR emphasis ONLY. Never a field
    /// or card fill.
    static let amber = dynamic(
        light: UIColor(red: 0.851, green: 0.486, blue: 0.024, alpha: 1),
        dark: UIColor(red: 1.0, green: 0.702, blue: 0.251, alpha: 1)
    )
    /// Success / done / active green.
    static let volt = dynamic(
        light: UIColor(red: 0.122, green: 0.616, blue: 0.333, alpha: 1),
        dark: UIColor(red: 0.204, green: 0.780, blue: 0.349, alpha: 1)
    )
    /// Hydration blue.
    static let aqua = dynamic(
        light: UIColor(red: 0.055, green: 0.624, blue: 0.847, alpha: 1),
        dark: UIColor(red: 0.310, green: 0.765, blue: 0.969, alpha: 1)
    )
    /// Danger red.
    static let danger = dynamic(
        light: UIColor(red: 0.776, green: 0.184, blue: 0.208, alpha: 1),
        dark: UIColor(red: 1.0, green: 0.541, blue: 0.451, alpha: 1)
    )
    /// Macro colors: distinct in both light and dark schemes
    /// (saturated in Light, pastel in Dark, per the spec).
    static let protein = dynamic(
        light: UIColor(red: 0.486, green: 0.361, blue: 0.839, alpha: 1),
        dark: UIColor(red: 0.741, green: 0.659, blue: 0.910, alpha: 1)
    )
    static let carbs = dynamic(
        light: UIColor(red: 0.078, green: 0.490, blue: 0.455, alpha: 1),
        dark: UIColor(red: 0.498, green: 0.788, blue: 0.733, alpha: 1)
    )
    static let fat = dynamic(
        light: UIColor(red: 0.737, green: 0.278, blue: 0.388, alpha: 1),
        dark: UIColor(red: 0.929, green: 0.627, blue: 0.659, alpha: 1)
    )
    /// Calorie bar blue (only the calorie bar turns amber out of range).
    static let calories = dynamic(
        light: UIColor(red: 0.290, green: 0.490, blue: 0.710, alpha: 1),
        dark: UIColor(red: 0.576, green: 0.706, blue: 0.871, alpha: 1)
    )
    /// Bar track / remainder segment.
    static let remainder = dynamic(
        light: UIColor(red: 0.122, green: 0.306, blue: 0.549, alpha: 0.16),
        dark: UIColor(white: 1.0, alpha: 0.18)
    )
    /// Effort colors (live workout).
    static let effortEasy = dynamic(
        light: UIColor(red: 0.059, green: 0.478, blue: 0.427, alpha: 1),
        dark: UIColor(red: 0.169, green: 0.702, blue: 0.639, alpha: 1)
    )
    static let effortIdeal = dynamic(
        light: UIColor(red: 0.659, green: 0.455, blue: 0.031, alpha: 1),
        dark: UIColor(red: 0.914, green: 0.725, blue: 0.286, alpha: 1)
    )
    static let effortMax = dynamic(
        light: UIColor(red: 0.812, green: 0.271, blue: 0.149, alpha: 1),
        dark: UIColor(red: 0.941, green: 0.463, blue: 0.361, alpha: 1)
    )
    /// Cycle pink: period markers and cycle UI. Light is `--cycle`
    /// `#c2435f` (RGB 0.761, 0.263, 0.373); Dark `#ef8296`.
    static let cycle = dynamic(
        light: UIColor(red: 0.761, green: 0.263, blue: 0.373, alpha: 1),
        dark: UIColor(red: 0.937, green: 0.510, blue: 0.588, alpha: 1)
    )
    /// Opaque sheet background (full-screen sheets are solid, never
    /// translucent).
    static let sheetBg = dynamic(
        light: UIColor(red: 0.843, green: 0.914, blue: 0.980, alpha: 1),
        dark: UIColor(red: 0.051, green: 0.122, blue: 0.212, alpha: 1)
    )
    /// Secondary button fill.
    static let surfaceSecondary = dynamic(
        light: UIColor(white: 1.0, alpha: 0.58),
        dark: UIColor(red: 0.549, green: 0.706, blue: 0.922, alpha: 0.13)
    )
    /// Primary-button ink on the blue gradient (white in Light,
    /// dark ink in Dark, per the spec). Also `--link-ink`.
    static let buttonInk = dynamic(
        light: UIColor(white: 1.0, alpha: 1),
        dark: UIColor(red: 0.031, green: 0.102, blue: 0.180, alpha: 1)
    )
    /// Primary-button gradient stops (Patch 93.1, G4). Light
    /// stops are the long-standing gradient values, unchanged.
    /// Dark stops are the token blue itself: the old gradient
    /// was FIXED `Color(red:)` literals, so in Dark Mode it
    /// stayed dark blue while the ink flipped to dark ink —
    /// dark text on a dark fill, which read "too dark". These
    /// stops are dynamic, so the gradient brightens in Dark
    /// exactly as `accent` does. Dark bottom reuses the old
    /// light top: the same blue family, one step deeper
    /// (flagged judgment call — no darker token exists).
    static let primaryButtonTop = dynamic(
        light: UIColor(red: 0.290, green: 0.639, blue: 0.910, alpha: 1),
        dark: UIColor(red: 0.427, green: 0.702, blue: 0.949, alpha: 1)
    )
    static let primaryButtonBottom = dynamic(
        light: UIColor(red: 0.169, green: 0.486, blue: 0.827, alpha: 1),
        dark: UIColor(red: 0.290, green: 0.639, blue: 0.910, alpha: 1)
    )

    // MARK: Patch 59 — missing `--*` tokens (D-46), exact §1.3
    // Light/Dark values, converted from the v.126 hex/rgba values
    // and double-checked (3-decimal rounding, matching the
    // Hydration-local precedent). `--surface-2` already exists as
    // `surfaceSecondary` above; `--link-bg` is
    // `PlatonGradient.primaryButton`; `--bar-cal` is `calories`;
    // `--bar-track` is `remainder`; `--link` is `accent`.
    // Do NOT migrate `HydrationColor` locals here — Phase 2 owns
    // HydrationView.swift.

    /// Primary text (`--text`): Light #0e2a47, Dark #eef6ff.
    static let text = dynamic(
        light: UIColor(red: 0.055, green: 0.165, blue: 0.278, alpha: 1),
        dark: UIColor(red: 0.933, green: 0.965, blue: 1.0, alpha: 1)
    )
    /// Secondary text (`--muted`): Light #47617e, Dark #a9c2dc.
    static let muted = dynamic(
        light: UIColor(red: 0.278, green: 0.380, blue: 0.494, alpha: 1),
        dark: UIColor(red: 0.663, green: 0.761, blue: 0.863, alpha: 1)
    )
    /// Tertiary text (`--faint`): Light #6a87a5, Dark #7d97b5.
    static let faint = dynamic(
        light: UIColor(red: 0.416, green: 0.529, blue: 0.647, alpha: 1),
        dark: UIColor(red: 0.490, green: 0.592, blue: 0.710, alpha: 1)
    )
    /// Base background (`--bg`): Light #c3def7, Dark #0a1a2f.
    static let bg = dynamic(
        light: UIColor(red: 0.765, green: 0.871, blue: 0.969, alpha: 1),
        dark: UIColor(red: 0.039, green: 0.102, blue: 0.184, alpha: 1)
    )
    /// Translucent surface (`--surface`): Light white 0.42,
    /// Dark rgba(140,180,235,0.08).
    static let surface = dynamic(
        light: UIColor(white: 1.0, alpha: 0.42),
        dark: UIColor(red: 0.549, green: 0.706, blue: 0.922, alpha: 0.08)
    )
    /// Alias of `surfaceSecondary` (`--surface-2`), so the
    /// surface / surface-2 / surface-3 set reads uniformly.
    static let surface2 = dynamic(
        light: UIColor(white: 1.0, alpha: 0.58),
        dark: UIColor(red: 0.549, green: 0.706, blue: 0.922, alpha: 0.13)
    )
    /// Stronger translucent surface (`--surface-3`): Light white
    /// 0.78, Dark rgba(140,180,235,0.22).
    static let surface3 = dynamic(
        light: UIColor(white: 1.0, alpha: 0.78),
        dark: UIColor(red: 0.549, green: 0.706, blue: 0.922, alpha: 0.22)
    )
    /// Hairline divider (`--line`): Light rgba(31,78,140,0.14),
    /// Dark rgba(147,197,253,0.16).
    static let line = dynamic(
        light: UIColor(red: 0.122, green: 0.306, blue: 0.549, alpha: 0.14),
        dark: UIColor(red: 0.576, green: 0.773, blue: 0.992, alpha: 0.16)
    )
    /// Reusable glass hairline (`--glass-line`): white 0.65 Light,
    /// 0.16 Dark. Previously only a `PlatonCard` border literal.
    static let glassLine = dynamic(
        light: UIColor(white: 1.0, alpha: 0.65),
        dark: UIColor(white: 1.0, alpha: 0.16)
    )
    /// Floating tab bar fill (`--tabbar-bg`, Patch 73, SH-01):
    /// white 0.55 Light, `rgba(13,30,52,0.55)` Dark (L196/L267).
    /// Translucent: the bar blurs the field behind it through a
    /// material, then tints with this color.
    static let tabbarBg = dynamic(
        light: UIColor(white: 1.0, alpha: 0.55),
        dark: UIColor(red: 0.051, green: 0.118, blue: 0.204, alpha: 0.55)
    )
    /// Volt ink (`--volt-ink`): white Light, #06230f Dark.
    static let voltInk = dynamic(
        light: UIColor(white: 1.0, alpha: 1),
        dark: UIColor(red: 0.024, green: 0.137, blue: 0.059, alpha: 1)
    )
    /// Soft link tint (`--link-soft`): Light rgba(15,111,214,0.12),
    /// Dark rgba(109,179,242,0.16).
    static let linkSoft = dynamic(
        light: UIColor(red: 0.059, green: 0.435, blue: 0.839, alpha: 0.12),
        dark: UIColor(red: 0.427, green: 0.702, blue: 0.949, alpha: 0.16)
    )
    /// Stronger soft link tint (`--link-soft-2`): Light
    /// rgba(15,111,214,0.20), Dark rgba(109,179,242,0.26).
    static let linkSoft2 = dynamic(
        light: UIColor(red: 0.059, green: 0.435, blue: 0.839, alpha: 0.20),
        dark: UIColor(red: 0.427, green: 0.702, blue: 0.949, alpha: 0.26)
    )
    /// Light link text (`--link-light`): Light #3b8fe0, Dark #9cccf7.
    static let linkLight = dynamic(
        light: UIColor(red: 0.231, green: 0.561, blue: 0.878, alpha: 1),
        dark: UIColor(red: 0.612, green: 0.800, blue: 0.969, alpha: 1)
    )
    /// Solid danger (`--danger-solid`): #e5484d in both themes,
    /// white text on it.
    static let dangerSolid = dynamic(
        light: UIColor(red: 0.898, green: 0.282, blue: 0.302, alpha: 1),
        dark: UIColor(red: 0.898, green: 0.282, blue: 0.302, alpha: 1)
    )
    /// Delete-action fill (Patch 91, user-directed softening):
    /// the reference Dark `--danger` salmon #ff8a73 in BOTH
    /// themes, used ONLY for the swipe-delete fills (Hydration
    /// log rows, Nutrition swipe Delete). The reference Light
    /// `--danger` is #c62f35 (index.html L221) and Dark is
    /// #ff8a73 (L288) — `danger` already matches both, so the
    /// softening is a deliberate deviation from the reference,
    /// not a parity fix: the user asked for the redness brought
    /// down. The shared `danger` token itself is untouched
    /// (text/errors app-wide keep #c62f35 / #ff8a73).
    static let deleteFill = dynamic(
        light: UIColor(red: 1.0, green: 0.541, blue: 0.451, alpha: 1),
        dark: UIColor(red: 1.0, green: 0.541, blue: 0.451, alpha: 1)
    )
    /// Opaque surface (`--surface-solid`): Light #e8f2fc,
    /// Dark #26374d.
    static let surfaceSolid = dynamic(
        light: UIColor(red: 0.910, green: 0.949, blue: 0.988, alpha: 1),
        dark: UIColor(red: 0.149, green: 0.216, blue: 0.302, alpha: 1)
    )
    /// Dialog scrim (`--scrim`): Light rgba(23,54,93,0.36),
    /// Dark rgba(3,9,18,0.55).
    static let scrim = dynamic(
        light: UIColor(red: 0.090, green: 0.212, blue: 0.365, alpha: 0.36),
        dark: UIColor(red: 0.012, green: 0.035, blue: 0.071, alpha: 0.55)
    )
    /// Menu backdrop (`--backdrop`): Light rgba(23,54,93,0.26),
    /// Dark rgba(3,9,18,0.40).
    static let backdrop = dynamic(
        light: UIColor(red: 0.090, green: 0.212, blue: 0.365, alpha: 0.26),
        dark: UIColor(red: 0.012, green: 0.035, blue: 0.071, alpha: 0.40)
    )
    /// Well / inset fill (`--well`): Light rgba(31,78,140,0.10),
    /// Dark black 0.30.
    static let well = dynamic(
        light: UIColor(red: 0.122, green: 0.306, blue: 0.549, alpha: 0.10),
        dark: UIColor(white: 0.0, alpha: 0.30)
    )
    /// Soft cycle tint (`--cycle-soft`): Light rgba(194,67,95,0.13),
    /// Dark rgba(239,130,150,0.16).
    static let cycleSoft = dynamic(
        light: UIColor(red: 0.761, green: 0.263, blue: 0.373, alpha: 0.13),
        dark: UIColor(red: 0.937, green: 0.510, blue: 0.588, alpha: 0.16)
    )
    /// Anatomy-figure fill (`--fig-fill`): Light #7d93ad,
    /// Dark #8d99a6.
    static let figFill = dynamic(
        light: UIColor(red: 0.490, green: 0.576, blue: 0.678, alpha: 1),
        dark: UIColor(red: 0.553, green: 0.600, blue: 0.651, alpha: 1)
    )
    /// Anatomy-figure line (`--fig-line`): Light #47617e,
    /// Dark #5d6874.
    static let figLine = dynamic(
        light: UIColor(red: 0.278, green: 0.380, blue: 0.494, alpha: 1),
        dark: UIColor(red: 0.365, green: 0.408, blue: 0.455, alpha: 1)
    )
    /// Anatomy-figure highlight (`--fig-hi`): Light #cf4526,
    /// Dark #f4533f.
    static let figHi = dynamic(
        light: UIColor(red: 0.812, green: 0.271, blue: 0.149, alpha: 1),
        dark: UIColor(red: 0.957, green: 0.325, blue: 0.247, alpha: 1)
    )
    /// Work set-type color (`--st-work`): Light #0f6fd6 (= `accent`),
    /// Dark #6db3f2.
    static let stWork = dynamic(
        light: UIColor(red: 0.059, green: 0.435, blue: 0.839, alpha: 1),
        dark: UIColor(red: 0.427, green: 0.702, blue: 0.949, alpha: 1)
    )
    /// Solid work set-type color (`--st-work-solid`): #2f7df6
    /// in both themes.
    static let stWorkSolid = dynamic(
        light: UIColor(red: 0.184, green: 0.490, blue: 0.965, alpha: 1),
        dark: UIColor(red: 0.184, green: 0.490, blue: 0.965, alpha: 1)
    )
    /// Warm-up set-type color (`--st-warm`): Light #c2620d,
    /// Dark #ffa94d.
    static let stWarm = dynamic(
        light: UIColor(red: 0.761, green: 0.384, blue: 0.051, alpha: 1),
        dark: UIColor(red: 1.0, green: 0.663, blue: 0.302, alpha: 1)
    )
    /// Drop set-type color (`--st-drop`): Light #c2255c,
    /// Dark #f783ac.
    static let stDrop = dynamic(
        light: UIColor(red: 0.761, green: 0.145, blue: 0.361, alpha: 1),
        dark: UIColor(red: 0.969, green: 0.514, blue: 0.675, alpha: 1)
    )
    /// Light set-type color (`--st-light`): Light #6d4fc2,
    /// Dark #b197fc.
    static let stLight = dynamic(
        light: UIColor(red: 0.427, green: 0.310, blue: 0.761, alpha: 1),
        dark: UIColor(red: 0.694, green: 0.592, blue: 0.988, alpha: 1)
    )
    /// Ink on max-effort fills (`--on-max`): white Light,
    /// #2a0f08 Dark (the `:root` value; Dark does not override it).
    static let onMax = dynamic(
        light: UIColor(white: 1.0, alpha: 1),
        dark: UIColor(red: 0.165, green: 0.059, blue: 0.031, alpha: 1)
    )
    /// Soft protein tint (`--macro-p-soft`): Light
    /// rgba(124,92,214,0.15), Dark rgba(189,168,232,0.15).
    static let macroProteinSoft = dynamic(
        light: UIColor(red: 0.486, green: 0.361, blue: 0.839, alpha: 0.15),
        dark: UIColor(red: 0.741, green: 0.659, blue: 0.910, alpha: 0.15)
    )
    /// Soft carbs tint (`--macro-c-soft`): Light
    /// rgba(20,125,116,0.14), Dark rgba(127,201,187,0.14).
    static let macroCarbsSoft = dynamic(
        light: UIColor(red: 0.078, green: 0.490, blue: 0.455, alpha: 0.14),
        dark: UIColor(red: 0.498, green: 0.788, blue: 0.733, alpha: 0.14)
    )
    /// Soft fat tint (`--macro-f-soft`): Light
    /// rgba(188,71,99,0.14), Dark rgba(237,160,168,0.15).
    static let macroFatSoft = dynamic(
        light: UIColor(red: 0.737, green: 0.278, blue: 0.388, alpha: 0.14),
        dark: UIColor(red: 0.929, green: 0.627, blue: 0.659, alpha: 0.15)
    )
    /// Field glow A (`--glow-a`): Light white 0.50,
    /// Dark rgba(96,165,250,0.22).
    static let glowA = dynamic(
        light: UIColor(white: 1.0, alpha: 0.50),
        dark: UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 0.22)
    )
    /// Field glow B (`--glow-b`): Light rgba(96,165,250,0.28),
    /// Dark rgba(74,163,232,0.16).
    static let glowB = dynamic(
        light: UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 0.28),
        dark: UIColor(red: 0.290, green: 0.639, blue: 0.910, alpha: 0.16)
    )
    /// Field glow C (`--glow-c`): Light rgba(147,197,253,0.30),
    /// Dark rgba(147,197,253,0.12).
    static let glowC = dynamic(
        light: UIColor(red: 0.576, green: 0.773, blue: 0.992, alpha: 0.30),
        dark: UIColor(red: 0.576, green: 0.773, blue: 0.992, alpha: 0.12)
    )
}

/// The ONE primary-button gradient (Patch 31, UM-32): previously
/// the same raw `Color(red:)` literal was duplicated in
/// `PlatonButtonStyle` and `PlatonCompactButtonStyle`. Both styles
/// now use this token, so a gradient change lands in both.
/// Patch 93.1 (G4): the stops are the dynamic
/// `PlatonColor.primaryButtonTop/Bottom` tokens — the old fixed
/// literals never adapted, so Dark Mode showed dark ink on a
/// dark fill. Light rendering is unchanged.
enum PlatonGradient {
    static let primaryButton = LinearGradient(
        colors: [PlatonColor.primaryButtonTop,
                 PlatonColor.primaryButtonBottom],
        startPoint: UnitPoint(x: 0, y: 0.2),
        endPoint: UnitPoint(x: 1, y: 0.8)
    )
}

/// Shared unit-conversion constants (Patch 31, UN-3): the single
/// source for constants other files previously re-implemented as
/// literals. HydrationView uses this token too (coordinator
/// reconciliation); new code uses this token.
enum PlatonConversion {
    /// Millilitres in one US fluid ounce (1 fl oz = 29.5735 ml).
    static let mlPerFluidOunce: Double = 29.5735
}

// MARK: - Tab bar (Patch 48)

/// Tab-bar icon language (Patch 55, measured from the reference
/// crop): all five glyphs are hand-drawn in one shared 22x16pt
/// box and rendered at one 22x16 frame. The three outline glyphs
/// (droplet, apple, grid) are stroked at 1.3pt — the reference's
/// measured stroke (Patch 52's 1.8pt read visibly heavy). The
/// dumbbell and chart are FILLED — the reference renders their
/// plates/bars solid, not as outlines. Each glyph is drawn at
/// its measured size, vertically centred in the box: droplet
/// 11.3x12.3, apple 14.0x11.0, grid 15.3x15.3, dumbbell
/// 16.3x10.0, chart 13.7x10.3 (all pt, from 3x pixel
/// measurements; the grid is the tallest glyph and the
/// dumbbell the shortest — the reference does NOT give all five
/// one visible height, so the shared frame + centred glyphs +
/// one stroke weight carry the rhythm instead).

/// Droplet outline for the Hydration tab button. The SF `drop`
/// symbol at 26pt rendered a 17.3pt glyph — far above the
/// reference's 11.3x12.3pt droplet — so the glyph is drawn by
/// hand: a teardrop with a pointed apex, widest just below
/// mid-height, round base. Stroke-only, never filled.
struct DropletOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Patch 73 (SH-01): authored in the 22×16 box; rendered
        // in the square 20×20 glyph box with one uniform scale,
        // centred, so the authored proportions survive (no axis
        // stretch). The caller strokes at the 1.9pt bar language.
        let s = min(rect.width / 22, rect.height / 16)
        let ox = rect.minX + (rect.width - 22 * s) / 2
        let oy = rect.minY + (rect.height - 16 * s) / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        var path = Path()
        // Apex, left side out to the widest point, round base,
        // mirrored right side back to the apex.
        path.move(to: pt(11, 1.85))
        path.addCurve(to: pt(5.35, 9.8), control1: pt(9.0, 4.5), control2: pt(5.35, 7.0))
        path.addCurve(to: pt(11, 14.15), control1: pt(5.35, 12.2), control2: pt(7.6, 14.15))
        path.addCurve(to: pt(16.65, 9.8), control1: pt(14.4, 14.15), control2: pt(16.65, 12.2))
        path.addCurve(to: pt(11, 1.85), control1: pt(16.65, 7.0), control2: pt(13.0, 4.5))
        path.closeSubpath()
        // Inner highlight: the small reflection curve inside the
        // lower-left wall (Patch 56, from the user's crop of the
        // saving-build bar, where the droplet carries this
        // detail). Measured as fractions of that droplet's own
        // box — left 32%, top 55% to right 44%, bottom 77% —
        // and placed by the same fractions of this droplet's
        // box, bowing left of its chord. Stroked at the same
        // 1.9pt as the outline, as a separate subpath.
        path.move(to: pt(9.0, 8.6))
        path.addQuadCurve(to: pt(10.3, 11.3), control: pt(8.9, 10.0))
        return path
    }
}

/// Grid outline for the Dashboard tab button. The reference's
/// own SVG path data (tabbar HTML, 24×24 viewBox, stroke 1.9):
/// four 7.5×7.5 rounded squares (rx 2) at 3.5/13. Stroke-only,
/// never filled. (Patch 73, SH-01: the hand-measured Patch 55
/// grid is superseded by the reference path data.)
struct GridOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2
        let oy = rect.minY + (rect.height - 24 * s) / 2
        func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s)
        }
        var path = Path()
        path.addRoundedRect(in: rrect(3.5, 3.5, 7.5, 7.5), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        path.addRoundedRect(in: rrect(13, 3.5, 7.5, 7.5), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        path.addRoundedRect(in: rrect(3.5, 13, 7.5, 7.5), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        path.addRoundedRect(in: rrect(13, 13, 7.5, 7.5), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        return path
    }
}

/// Fork-and-knife pair for the Nutrition tab button, drawn as
/// a stroke-only shape in the shared 22x16pt box. The user
/// prefers the saving build's fork-and-knife over the apple.
/// Measured from the user's crop of that bar (3x pixels / 3):
/// pair span 12.3x17.3pt — two 4.0pt-wide utensils with a
/// 4.3pt gap; the fork has two 1.7pt tines joined by a U-bend
/// into a 1.7pt handle stem, and the knife has a 1.7pt handle
/// stem with a curved blade edge sweeping out to 4.0pt wide
/// and back to the handle. Authored 14.2pt tall, centred in
/// the frame (the crop pair is 17.3pt tall against its own
/// 18.7pt droplet; scaled to this bar's 12.3pt droplet rhythm
/// while preserving the measured 12.3:17.3 width:height
/// ratio). Stroke-only at the 1.9pt bar language — never
/// filled. Replaces `AppleOutlineShape` (Patch 56); the apple
/// had no other use in the tree.
struct ForkKnifeOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Patch 73 (SH-01): authored in the 22×16 box; rendered
        // in the square 20×20 glyph box with one uniform scale,
        // centred, so the authored proportions survive.
        let s = min(rect.width / 22, rect.height / 16)
        let ox = rect.minX + (rect.width - 22 * s) / 2
        let oy = rect.minY + (rect.height - 16 * s) / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        var path = Path()
        // Fork: left tine down, U-bend into the handle stem,
        // handle down; right tine down into the bend.
        path.move(to: pt(6.2, 0.5))
        path.addLine(to: pt(6.2, 5.2))
        path.addQuadCurve(to: pt(8.0, 5.7), control: pt(6.2, 5.7))
        path.addLine(to: pt(8.0, 14.7))
        path.move(to: pt(8.0, 0.5))
        path.addLine(to: pt(8.0, 5.4))
        // Knife: handle stem, then the blade edge — tip at the
        // top of the handle, sweeping out left and back to the
        // handle below mid-height.
        path.move(to: pt(15.5, 0.5))
        path.addLine(to: pt(15.5, 14.7))
        path.move(to: pt(15.2, 0.5))
        path.addCurve(to: pt(12.9, 5.4), control1: pt(14.3, 1.8), control2: pt(13.2, 3.6))
        path.addCurve(to: pt(15.5, 8.9), control1: pt(12.9, 7.0), control2: pt(14.0, 8.4))
        return path
    }
}

/// Dumbbell glyph for the Workout tab button: the reference's
/// own SVG path data (tabbar HTML, 24×24 viewBox, `fill="none"`,
/// stroke 1.9) — two vertical inner plates, two shorter outer
/// plates, and the bar between them — drawn as a STROKED
/// outline, never filled. (Patch 73, SH-01: the filled Patch 55
/// reading — "the reference renders it solid" — was wrong; the
/// reference dumbbell is a stroked outline like the other four
/// glyphs. The caller strokes this shape; it must never be
/// filled.)
struct DumbbellShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2
        let oy = rect.minY + (rect.height - 24 * s) / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        var path = Path()
        // Inner plates.
        path.move(to: pt(6.5, 6.5))
        path.addLine(to: pt(6.5, 17.5))
        path.move(to: pt(17.5, 6.5))
        path.addLine(to: pt(17.5, 17.5))
        // Outer plates.
        path.move(to: pt(3.5, 9))
        path.addLine(to: pt(3.5, 15))
        path.move(to: pt(20.5, 9))
        path.addLine(to: pt(20.5, 15))
        // Bar.
        path.move(to: pt(6.5, 12))
        path.addLine(to: pt(17.5, 12))
        return path
    }
}

/// Line-chart glyph for the Progress tab button, drawn as a
/// stroke-only shape in the shared 22x16pt box. The user
/// prefers the saving build's line chart over the filled bars.
/// Measured from the user's crop of that bar (3x pixels / 3):
/// span 16.0x14.0pt — an L-shaped axis (stem at the left,
/// foot along the bottom) with a separate rising zigzag
/// polyline: low-left start, peak, shallow valley, high-right
/// end, the polyline never touching the axis. Stroke-only at
/// the 1.9pt bar language — never filled. Replaces
/// `ChartShape` (Patch 56); the filled bars had no other use
/// in the tree.
struct LineChartOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Patch 73 (SH-01): authored in the 22×16 box; rendered
        // in the square 20×20 glyph box with one uniform scale,
        // centred, so the authored proportions survive.
        let s = min(rect.width / 22, rect.height / 16)
        let ox = rect.minX + (rect.width - 22 * s) / 2
        let oy = rect.minY + (rect.height - 16 * s) / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        var path = Path()
        // Axis: stem down, foot right along the bottom.
        path.move(to: pt(3.8, 1.0))
        path.addLine(to: pt(3.8, 14.0))
        path.addLine(to: pt(18.7, 14.0))
        // Polyline: start low-left, peak, valley, end high-right.
        path.move(to: pt(7.3, 11.0))
        path.addLine(to: pt(11.0, 6.7))
        path.addLine(to: pt(13.7, 8.7))
        path.addLine(to: pt(18.0, 4.3))
        return path
    }
}

/// Styling values for the custom floating tab bar
/// (`PlatonFloatingTabBar` in MainTabView.swift), from the
/// reference `.tabbar` CSS (L510–533, Patch 73, SH-01): radius
/// 28, padding 6, translucent `--tabbar-bg` fill over a backdrop
/// blur, 1px glass-line border, shadow `inset 0 1px 0 white
/// 0.18, 0 16px 40px black 0.5`. Buttons are 46pt with 10/600
/// labels; inactive items use `--faint`; the active pill keeps
/// its sampled fill (close enough in Light that SH-01 does not
/// flag it). The Patch 55 crop-measured basis is superseded:
/// the reference CSS existed all along.
enum PlatonFloatingTabBarStyle {
    /// Active pill fill: the reference pill's sampled colour
    /// (247, 252, 255) in Light — near-white with a faint blue
    /// tint, NOT pure white (the current pure-white pill read
    /// stark against the bar); white at 0.16 alpha in Dark, the
    /// `PlatonCard` border token's dark value, so the pill reads
    /// as glass rather than a white block.
    static func activePillColor(isDark: Bool) -> Color {
        isDark ? Color(white: 1.0, opacity: 0.16) : Color(red: 247 / 255, green: 252 / 255, blue: 1.0)
    }

    /// Bar border: the glass-line token in both themes (the one
    /// `.tabbar` value the old bar already matched).
    static func borderColor(isDark: Bool) -> Color {
        PlatonColor.glassLine
    }

    /// Bar drop shadow: black at 0.5 in both themes (the `.tabbar`
    /// `0 16px 40px rgba(0,0,0,0.5)`; the 1px inset highlight is
    /// a separate overlay in the bar, as on `PlatonCard`).
    static func shadowColor(isDark: Bool) -> Color {
        Color.black.opacity(0.5)
    }
}

// MARK: - Appearance

enum PlatonAppearance: String, CaseIterable {
    case light
    case dark
    case system

    var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "System"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    /// Patch 100 Delta 2 (user decision, Dec 6, 2026): the
    /// time-of-day scheme for the System appearance follows the
    /// REAL sunrise/sunset for the stored on-device location
    /// (`PlatonSolarCalculation`, NOAA approximation) — LIGHT
    /// from sunrise to sunset, DARK otherwise. The fixed 7:00
    /// AM–7:00 PM window survives ONLY as the fallback
    /// (`fixedWindowColorScheme(for:)`): no stored coordinates,
    /// denied/not-yet-granted permission, polar day/night, or
    /// any calculation failure. `PlatonApp` re-reads this on a
    /// 60s tick while System is selected and on foreground
    /// return, so the app switches live at sunrise/sunset
    /// without relaunch. Explicit Light/Dark never consult
    /// this mapping, and the `-platon-force-appearance-dark`
    /// launch argument still takes precedence in `PlatonApp`.
    static func colorScheme(for date: Date, location: PlatonSolarLocation?) -> ColorScheme {
        if let location = location, location.isValid,
           let times = PlatonSolarCalculation.sunriseSunset(for: date, location: location) {
            return date >= times.sunrise && date < times.sunset ? .light : .dark
        }
        return fixedWindowColorScheme(for: date)
    }

    /// Fallback ONLY for the System appearance (see
    /// `colorScheme(for:location:)`): LIGHT from 7:00 AM to
    /// 7:00 PM, DARK otherwise, by the clock. Never the
    /// primary rule while stored coordinates exist.
    private static func fixedWindowColorScheme(for date: Date) -> ColorScheme {
        let hour = Calendar.current.component(.hour, from: date)
        return (7 <= hour && hour < 19) ? .light : .dark
    }
}

/// Coordinates stored ON DEVICE ONLY for the System
/// appearance's sunrise/sunset (Patch 100 Delta 2). Written by
/// Settings via `UserDefaults` (keys `platonSolarLatitude`,
/// `platonSolarLongitude`, `platonSolarLocationStored`); read by
/// `PlatonApp` through `@AppStorage` on the same keys. Never
/// transmitted, never logged, no history kept — a new fix
/// overwrites the one stored pair.
struct PlatonSolarLocation: Equatable {
    let latitude: Double
    let longitude: Double

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

/// Sunrise/sunset from the standard NOAA solar-position
/// approximation (the low-precision algorithm published by
/// NOAA's Solar Calculator / Meeus): geometric mean longitude,
/// equation of center, apparent longitude, declination, and
/// equation of time, with the standard 90.833° zenith (solar
/// radius + atmospheric refraction). Pure arithmetic on the
/// stored coordinates, the device-local calendar day, and the
/// device timezone — no network, no new dependencies. Times
/// are absolute `Date`s, so no explicit UTC-offset handling is
/// needed beyond deriving the day from the device calendar.
/// Returns `nil` (caller falls back to the fixed window) when
/// the sun never rises or never sets that day (polar
/// day/night), the coordinates are invalid, or any intermediate
/// value is non-finite — never crashes, never leaves the theme
/// undefined. Accuracy is within a few minutes, which is all a
/// light/dark switch needs.
enum PlatonSolarCalculation {
    static func sunriseSunset(for date: Date, location: PlatonSolarLocation) -> (sunrise: Date, sunset: Date)? {
        guard location.isValid else { return nil }
        // The UTC midnight starting the device-local calendar
        // day: the NOAA formulas are defined from 0h UT.
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone.gmt
        let utcMidnight = utcCalendar.startOfDay(for: Calendar.current.startOfDay(for: date))
        let julianDay = utcMidnight.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let centuries = (julianDay - 2_451_545) / 36_525
        let meanLongitude = positiveRemainder(280.46646 + centuries * (36_000.76983 + centuries * 0.0003032), 360)
        let meanAnomaly = 357.52911 + centuries * (35_999.05029 - 0.0001537 * centuries)
        let eccentricity = 0.016708634 - centuries * (0.000042037 + 0.0000001267 * centuries)
        let center = sinDegrees(meanAnomaly) * (1.914602 - centuries * (0.004817 + 0.000014 * centuries))
            + sinDegrees(2 * meanAnomaly) * (0.019993 - 0.000101 * centuries)
            + sinDegrees(3 * meanAnomaly) * 0.000289
        let trueLongitude = meanLongitude + center
        let omega = 125.04 - 1934.136 * centuries
        let apparentLongitude = trueLongitude - 0.00569 - 0.00478 * sinDegrees(omega)
        let meanObliquity = 23 + (26 + (21.448 - centuries * (46.815 + centuries * (0.00059 - centuries * 0.001813))) / 60) / 60
        let obliquity = meanObliquity + 0.00256 * cosDegrees(omega)
        let declination = asin(sinDegrees(obliquity) * sinDegrees(apparentLongitude)) * 180 / .pi
        let y = pow(tanDegrees(obliquity / 2), 2)
        let equationOfTime = 4 * (180 / .pi) * (
            y * sinDegrees(2 * meanLongitude)
            - 2 * eccentricity * sinDegrees(meanAnomaly)
            + 4 * eccentricity * y * sinDegrees(meanAnomaly) * cosDegrees(2 * meanLongitude)
            - 0.5 * y * y * sinDegrees(4 * meanLongitude)
            - 1.25 * eccentricity * eccentricity * sinDegrees(2 * meanAnomaly)
        )
        let zenith = 90.833
        let denominator = cosDegrees(location.latitude) * cosDegrees(declination)
        guard denominator != 0 else { return nil }
        let cosHourAngle = (cosDegrees(zenith) - sinDegrees(location.latitude) * sinDegrees(declination)) / denominator
        guard cosHourAngle.isFinite, (-1...1).contains(cosHourAngle) else { return nil }
        let hourAngle = acos(cosHourAngle) * 180 / .pi
        // Longitude is east-positive: Ridgefield Park is about
        // -74, which the signs below handle (verified by hand
        // against known December sunrise/sunset — see report).
        let sunriseMinutes = 720 - 4 * (location.longitude + hourAngle) - equationOfTime
        let sunsetMinutes = 720 - 4 * (location.longitude - hourAngle) - equationOfTime
        guard sunriseMinutes.isFinite, sunsetMinutes.isFinite, sunriseMinutes < sunsetMinutes else { return nil }
        return (
            sunrise: utcMidnight.addingTimeInterval(sunriseMinutes * 60),
            sunset: utcMidnight.addingTimeInterval(sunsetMinutes * 60)
        )
    }

    private static func positiveRemainder(_ value: Double, _ divisor: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: divisor)
        return remainder < 0 ? remainder + divisor : remainder
    }

    private static func sinDegrees(_ degrees: Double) -> Double { sin(degrees * .pi / 180) }
    private static func cosDegrees(_ degrees: Double) -> Double { cos(degrees * .pi / 180) }
    private static func tanDegrees(_ degrees: Double) -> Double { tan(degrees * .pi / 180) }
}

/// One-shot location access for sunrise/sunset (Patch 100
/// Delta 2). Asks for When-In-Use authorization only, fetches a
/// single fix, and never stores, logs, or transmits anything
/// itself — the caller saves the coordinates on device. No
/// background location, no location history, no Always
/// authorization. Coarse (3 km) accuracy is deliberate: it
/// shifts sunrise/sunset by seconds, and keeps the stored
/// coordinates vague.
final class PlatonSolarLocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    // Patch 108: default overwritten in init, before any
    // observer can attach (the static `authorizationStatus()`
    // is deprecated since iOS 14; the instance property
    // cannot be read before super.init).
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined

    /// Called once per granted location fix. The caller saves
    /// the coordinates on device; this provider never stores,
    /// logs, or transmits them.
    var onLocation: ((CLLocationCoordinate2D) -> Void)?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        // Patch 108: instance property (see above).
        authorizationStatus = manager.authorizationStatus
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    }

    /// Re-reads the current authorization state (e.g. after the
    /// user returns from iPhone Settings). Read-only: never
    /// prompts.
    func refreshAuthorizationStatus() {
        authorizationStatus = manager.authorizationStatus
    }

    /// The single entry point for asking. Prompts only while the
    /// status is `.notDetermined`; a denied/restricted status is
    /// never re-prompted, and an already-authorized status just
    /// fetches one fresh fix. Never requests Always
    /// authorization.
    func requestLocationOnce() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        // A fresh grant fetches one fix immediately, so tapping
        // System once is enough: grant -> fix -> saved
        // coordinates, with no second tap.
        if manager.authorizationStatus == .authorizedWhenInUse
            || manager.authorizationStatus == .authorizedAlways {
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate,
              coordinate.latitude.isFinite, coordinate.longitude.isFinite else { return }
        onLocation?(coordinate)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // No fix (e.g. no signal): stay on the fixed-window
        // fallback. Nothing is stored and nothing is retried
        // automatically — the Update row re-runs the request.
    }
}

// MARK: - Shared field background

/// The Liquid Glass field every tab sits on: a 170deg gradient with
/// two radial glows, painted once over the whole window. Light: pale
/// blue (#a9cdf3 -> #c3def7 -> #d8ebfc). Dark: deep blue (#123058 ->
/// #0a1a2f -> #071426). Sheets keep their own opaque background and
/// do not use it.
struct PlatonField: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(
                stops: fieldStops,
                startPoint: UnitPoint(x: 0.5, y: 0),
                endPoint: UnitPoint(x: 0.65, y: 1)
            )
            RadialGradient(
                colors: [glowTop, .clear],
                // Patch 73 (SH-15): governing `--field-bg` glow
                // centre (L197/L268): 88% across, −8% up. The
                // 320pt end radius stays a fixed approximation of
                // the reference's relative 115%×55% / 60% fade.
                center: UnitPoint(x: 0.88, y: -0.08),
                startRadius: 0,
                endRadius: 320
            )
            RadialGradient(
                colors: [glowLeft, .clear],
                // Patch 73 (SH-15): governing `--field-bg` glow
                // centre (L197/L268): −12% across, 4% down.
                center: UnitPoint(x: -0.12, y: 0.04),
                startRadius: 0,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
    }

    private var fieldStops: [Gradient.Stop] {
        if colorScheme == .dark {
            return [
                .init(color: Color(red: 0.071, green: 0.188, blue: 0.345), location: 0),
                .init(color: Color(red: 0.039, green: 0.102, blue: 0.184), location: 0.45),
                .init(color: Color(red: 0.027, green: 0.078, blue: 0.149), location: 1),
            ]
        }
        return [
            .init(color: Color(red: 0.663, green: 0.804, blue: 0.953), location: 0),
            .init(color: Color(red: 0.765, green: 0.871, blue: 0.969), location: 0.45),
            .init(color: Color(red: 0.847, green: 0.922, blue: 0.988), location: 1),
        ]
    }

    private var glowTop: Color {
        colorScheme == .dark
            ? Color(red: 0.376, green: 0.647, blue: 0.980).opacity(0.22)
            : Color.white.opacity(0.5)
    }

    private var glowLeft: Color {
        colorScheme == .dark
            ? Color(red: 0.290, green: 0.639, blue: 0.910).opacity(0.16)
            : Color(red: 0.376, green: 0.647, blue: 0.980).opacity(0.28)
    }
}

// MARK: - Shared components (one primary + one secondary button hierarchy everywhere; the compact row size below shares the same fills)

/// The shared card gradient (`--card-bg`, §1.4) on its own, for
/// `PlatonCard`. The sheet-back circle does NOT use it: the
/// governing later unified rule L2619 gives `.sheet-back` a
/// surface-2 fill (Patch 67, V-04). Shadow, border, blur, and
/// padding live on `PlatonCard`, not here.
struct PlatonCardBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: Color.white.opacity(colorScheme == .dark ? 0.10 : 0.52), location: 0),
                .init(color: Color.white.opacity(colorScheme == .dark ? 0.05 : 0.40), location: 0.55),
                .init(color: Color.white.opacity(colorScheme == .dark ? 0.035 : 0.34), location: 1),
            ],
            startPoint: UnitPoint(x: 0.35, y: 0),
            endPoint: UnitPoint(x: 0.65, y: 1)
        )
    }
}

struct PlatonCard<Content: View>: View {
    let content: Content

    @Environment(\.colorScheme) private var colorScheme

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Patch 59 (D-30): backdrop-blur/material equivalent of
            // `--card-blur: blur(22px) saturate(1.5)`. The material
            // sits BEHIND the gradient (later backgrounds stack
            // behind earlier ones), so the verified-clean gradient
            // stops are unchanged and the field behind the card is
            // blurred through them. SwiftUI has no saturate(1.5)
            // equivalent — the material's own saturation applies.
            // Rendered glass read is device-only to confirm; if it
            // reads wrong, delete this one line — nothing else in
            // the card depends on it.
            .background(.ultraThinMaterial)
            .background(PlatonCardBackground())
            // Patch 100 (beauty #5): the card radius is the
            // shared large radius token — same 28pt value, now
            // named, so cards cannot drift from it.
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusL))
            // Patch 120 (N-38, SH-14): the reference card shadow
            // is `0 14px 34px` in Light and `0 18px 40px` in
            // Dark; the shared card previously used the Light
            // geometry in both themes.
            .shadow(color: shadowColor, radius: colorScheme == .dark ? 40 : 34, x: 0, y: colorScheme == .dark ? 18 : 14)
            // Patch 59 (D-30): SwiftUI has no inset shadow, so the
            // `--card-shadow` inset `0 1px 0` highlight is a 1pt
            // top-edge line in the inset color (white 0.75 Light /
            // 0.14 Dark), inset horizontally by the 28pt corner
            // radius so it spans exactly the straight top edge.
            // It is an approximation of the target value, not a
            // true inset shadow — device check pending.
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(insetHighlightColor)
                    .frame(height: 1)
                    .padding(.horizontal, PlatonLayout.radiusL)
            }
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusL)
                    .stroke(borderColor, lineWidth: 1)
            )
    }

    private var borderColor: Color {
        PlatonColor.glassLine
    }

    private var insetHighlightColor: Color {
        Color.white.opacity(colorScheme == .dark ? 0.14 : 0.75)
    }

    private var shadowColor: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.35)
            : Color(red: 0.122, green: 0.306, blue: 0.549).opacity(0.13)
    }
}

struct PlatonButtonStyle: ButtonStyle {
    var isPrimary: Bool
    /// Patch 67 (V-01): the secondary split. `false` (default) is
    /// `.plainbtn` (surface + link text); `true` is
    /// `.logbtn.ghost` (surface + text). The background is surface
    /// in both variants — only the text color differs. Existing
    /// call sites pass no value and keep plain behavior.
    var isGhost: Bool = false

    // Patch 59 (D-31): the disabled state reads through the
    // environment — `ButtonStyleConfiguration` carries no enabled
    // flag. Disabled renders at 0.45 opacity (reference
    // `:disabled`); pressed stays 0.8. CI/device must confirm the
    // environment value reaches the style; there is no local
    // compile check for it here.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .bold))
            // Patch 93.1 (G4): total height is 44pt — the user
            // asked for the pill smaller ("a bit too big"), and
            // the change lands here, at the shared source, so
            // every full-width primary/secondary pill in the
            // app shrinks together. 10pt vertical / 20pt
            // horizontal padding inside the frame, then
            // `minHeight: 44` (the 44pt floor governs: label
            // ~21pt + 20pt padding = ~41pt). The pre-Patch-59
            // construction put 12pt vertical padding AFTER a
            // 52pt frame, rendering 76pt tall. This
            // horizontal padding MUST stay before `.frame` /
            // `.background` / `.clipShape`: it insets the label
            // within the full-width capsule (20pt each side, the
            // page-margin token). Padding added AFTER
            // `.frame(maxWidth: .infinity)` would instead widen the
            // button past the margins. Callers must not add a
            // second horizontal inset on top of this style.
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                Group {
                    if isPrimary {
                        PlatonGradient.primaryButton
                    } else {
                        // Patch 59 (D-31) as split by Patch 67
                        // (V-01): secondary is the `.plainbtn` /
                        // `.logbtn.ghost` pair — surface fill in
                        // both; link text for `.plainbtn`
                        // (`isGhost: false`, the default) and
                        // text for `.logbtn.ghost` (`isGhost:
                        // true`, L814) — NOT surface-2 +
                        // `.primary` text. The ONE exception,
                        // Hydration's "+ Create custom drink"
                        // button, does NOT use this style: it
                        // uses `.platonCompactSecondary()`
                        // (`PlatonCompactButtonStyle`, whose
                        // surface-2 fill is unchanged), so its
                        // surface-2/text colors are preserved
                        // without a call-site change. Do NOT
                        // migrate that button to
                        // `.platonSecondary()` — it would change
                        // its colors. Phase 2 owns the call site.
                        PlatonColor.surface
                    }
                }
            )
            .foregroundStyle(isPrimary ? PlatonColor.buttonInk : (isGhost ? PlatonColor.text : PlatonColor.accent))
            .clipShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

extension Button {
    func platonPrimary() -> some View { buttonStyle(PlatonButtonStyle(isPrimary: true)) }
    func platonSecondary() -> some View { buttonStyle(PlatonButtonStyle(isPrimary: false)) }
    func platonCompactPrimary() -> some View { buttonStyle(PlatonCompactButtonStyle(isPrimary: true)) }
    func platonCompactSecondary() -> some View { buttonStyle(PlatonCompactButtonStyle(isPrimary: false)) }
}

/// Compact row-action size of `PlatonButtonStyle`: the same
/// gradient/fill, font, capsule shape, and pressed opacity, but
/// sized for in-row buttons (e.g. a beverage row's Log button)
/// instead of full-width standalone actions. Unlike
/// `PlatonButtonStyle` it does NOT force `maxWidth: .infinity`:
/// the button sizes to its label plus padding. Added in Patch 22
/// as an additive helper; no existing call site was migrated, and
/// no other worker should depend on these names.
struct PlatonCompactButtonStyle: ButtonStyle {
    var isPrimary: Bool

    func makeBody(configuration: Configuration) -> some View {
        // Patch 40: a compact button's label never wraps. The
        // adaptive grids that used this style gave long labels
        // ("Hypertrophy") a narrow cell and the word broke
        // mid-word on device. One line + shrink-to-fit is the
        // app-wide safety net; call sites own the widths.
        // Patch 59 (D-32): label weight 700 and horizontal padding
        // 20, matching the unified button. Total-height arithmetic
        // re-checked after D-31 and again in Patch 93.1 (G4):
        // minHeight 36 + 4pt vertical padding on each side =
        // 44pt total, the same total as `PlatonButtonStyle` by
        // a different route (36pt frame + outside padding here,
        // padding inside the 44pt frame there). Fills are DELIBERATELY unchanged: the secondary
        // fill stays surface-2 (`surfaceSecondary`) with `.primary`
        // text — that is the preserved Hydration "+ Create custom
        // drink" override (see `PlatonButtonStyle`); do not
        // "align" it to the new secondary pair.
        configuration.label
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .font(.system(size: PlatonType.body, weight: .bold))
            .frame(minHeight: 36)
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
            .background(
                Group {
                    if isPrimary {
                        PlatonGradient.primaryButton
                    } else {
                        PlatonColor.surfaceSecondary
                    }
                }
            )
            .foregroundStyle(isPrimary ? PlatonColor.buttonInk : .primary)
            .clipShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

extension View {
    /// Shared text-field styling: 16pt body type (the `PlatonType`
    /// body token) with the rounded-border field style used
    /// everywhere in the app. Apply it to a `TextField` (or a
    /// container whose descendant fields should inherit it).
    /// Added in Patch 22 as an additive helper; no existing call
    /// site was migrated.
    ///
    /// Patch 59 (D-38): this style is DELIBERATELY NOT restyled —
    /// no reference field uses `.roundedBorder`. New reference
    /// field variants are the separate `PlatonTextInput`
    /// (`.textin`-style) and `PlatonPInput` (`.pinput`-style)
    /// components below; Phase 2 migrates call sites per variant.
    /// The 72 existing `platonField()` sites are unchanged by
    /// this patch.
    func platonField() -> some View {
        font(.system(size: PlatonType.body))
            .textFieldStyle(.roundedBorder)
    }
}

struct PlatonChip: View {
    let text: String
    var color: Color = PlatonColor.accent
    /// Patch 67 (V-18): the shared chip now follows `.mchip`
    /// (L710) — NO letter-spacing, NO uppercase, tabular
    /// numerals. `uppercase` is kept (default `false`) only so
    /// the existing `uppercase: false` call sites keep compiling
    /// and a `.pill`-style (L618: uppercase + 0.04em tracking)
    /// consumer can opt back in explicitly; no call site in the
    /// tree passes `true` today. The single `color` is the text
    /// ink; the fill defaults to that color at 0.15 opacity.
    /// For the `.mchip.cal` pairing (L711: link-soft fill +
    /// link-light text), pass `background: PlatonColor.linkSoft`
    /// with `color: PlatonColor.linkLight` — the component
    /// cannot infer the Cal variant from the ink alone.
    var uppercase: Bool = false
    var background: Color? = nil

    var body: some View {
        // Patch 67 (V-18): `.mchip` geometry — 11pt/700, 9pt
        // horizontal padding, 4pt vertical padding, radius 99,
        // tabular numerals, no letter-spacing, no uppercase.
        // (Patch 59's `.pill` reading — uppercase + 0.44pt
        // tracking — is superseded here for every consumer; see
        // the Patch 67 report flag on the `.pill` consumers.)
        Text(uppercase ? text.uppercased() : text)
            .lineLimit(1) // Patch 40: a chip's label never wraps.
            .font(.system(size: PlatonType.caption, weight: .bold))
            .monospacedDigit()
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(background ?? color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

struct PlatonSectionHeader: View {
    let title: String
    var trailing: String?
    /// Custom trailing view (Patch 107.2, F47): AnyView-erased so
    /// the String-trailing call sites are untouched.
    var trailingView: AnyView?

    init(title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
        self.trailingView = nil
    }

    /// Trailing-view initializer (Patch 107.2, F47): same
    /// `.card-head` spec; the view replaces the faint label.
    init<Content: View>(title: String, @ViewBuilder trailing: () -> Content) {
        self.title = title
        self.trailing = nil
        self.trailingView = AnyView(trailing())
    }

    var body: some View {
        // Patch 59 (D-34): `.card-head` — title 16pt/700 with
        // −0.015em tracking (−0.24pt at 16pt), trailing faint
        // 14pt/500, 12pt bottom margin. (Hydration's section
        // headers do not use this component; they are a separate
        // Phase 2 site.)
        HStack {
            Text(title)
                .font(.system(size: PlatonType.body, weight: .bold))
                .tracking(-0.24)
            Spacer()
            if let trailingView {
                trailingView
            } else if let trailing {
                Text(trailing)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
            }
        }
        .padding(.bottom, 12)
    }
}

/// "Back to today" pill button (Patch 93.3): the Dashboard
/// checklist day bar's button, extracted verbatim as the one
/// shared component. The Nutrition and Hydration day pagers
/// use this same button when the viewed day is not today —
/// never a restyled lookalike (gold rule: one component per
/// hierarchy). Label, type, padding, gradient fill, ink, and
/// capsule shape are the Dashboard button's exactly; the
/// action (return the pager to today) is supplied by the
/// caller.
struct PlatonBackToTodayButton: View {
    let action: () -> Void

    var body: some View {
        Button("Back to today", action: action)
            .font(.system(size: PlatonType.sub, weight: .bold))
            .padding(.vertical, 8)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(PlatonGradient.primaryButton)
            .foregroundStyle(PlatonColor.buttonInk)
            .clipShape(Capsule())
    }
}

/// Opaque sheet background: full-screen sheets are a solid pale
/// blue (Light) / deep blue (Dark), never translucent.
struct PlatonSheet<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .background(PlatonColor.sheetBg)
    }
}

/// Shared sheet chrome (Patch 59, D-39 — custom chrome, DECIDED):
/// the reference `.sheet-top` row — a 36pt back circle
/// (surface-2 fill per the governing unified rule L2619,
/// glass-line border) + a centered 16pt/700 title
/// (−0.01em tracking) — INSTEAD of the system navigation bar.
/// The `NavigationStack` is kept (pushed content inside a sheet
/// still needs it) but its bar is hidden (`.toolbar(.hidden)`),
/// so no system inline title or text Cancel/Done buttons render.
///
/// Behavior preserved from the system-bar version: the back circle
/// runs `onCancel` when one is given, otherwise `onDismiss` (the
/// same action the old Cancel button ran). The Done/Save button
/// appears only when BOTH `doneLabel` and `onDone` are given, as
/// a trailing text button balancing the 36pt back circle so the
/// title stays centered; when no Done is given, a clear 36pt
/// spacer balances the row. The Done placement is scaffold-API
/// preservation, not a reference value — the reference puts
/// sheet actions in content footers. The ONLY consumer is
/// `CycleViews.swift:256` (`CycleLogSheet`), which passes no
/// Done label and puts its Save button in content, so it renders
/// back circle + centered title + spacer; its Save behavior and
/// `@Environment(\.dismiss)` handling are untouched. Content
/// must carry its own side padding (CycleViews pads 20pt); the
/// top row pads 20pt horizontally and 20pt on top, matching
/// `.sheet-in` (20px + safe-area top; the system supplies the
/// safe-area part).
///
/// - `onDismiss` is the dismiss action. Cancel runs `onCancel`
///   when one is given and otherwise falls back to `onDismiss`.
///   Cancel defaults to the "Cancel" label: pass
///   `cancelLabel: nil` for sheets with no Cancel button. The
///   label is used only as the back circle's accessibility
///   label now ("Back" when nil) — no Cancel text renders.
/// - The Done/Save button appears only when BOTH `doneLabel` and
///   `onDone` are given, so read-only sheets get no trailing
///   button by default. Pass e.g. `doneLabel: "Save"` for a
///   save-on-Done sheet.
/// - No dismiss policy is enforced here (no
///   `interactiveDismissDisabled`, no discard guard): callers
///   that save on Done must add their own guard, as today.
/// - Added in Patch 22 as an additive helper; no existing call
///   site was migrated, and no other worker should depend on
///   this name.
struct PlatonSheetScaffold<Content: View>: View {
    let title: String
    let onDismiss: () -> Void
    let cancelLabel: String?
    let onCancel: (() -> Void)?
    let doneLabel: String?
    let onDone: (() -> Void)?
    let content: Content

    init(
        title: String,
        onDismiss: @escaping () -> Void,
        cancelLabel: String? = "Cancel",
        onCancel: (() -> Void)? = nil,
        doneLabel: String? = nil,
        onDone: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.onDismiss = onDismiss
        self.cancelLabel = cancelLabel
        self.onCancel = onCancel
        self.doneLabel = doneLabel
        self.onDone = onDone
        self.content = content()
    }

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: 0) {
                    sheetTopRow
                    content
                }
                .toolbar(.hidden, for: .navigationBar)
            }
        }
    }

    /// `.sheet-top`: 36pt back circle + centered 16/700 title,
    /// shared with pushed pages through `PlatonSheetTopBar`
    /// (Patch 73, SH-02) — one bar, one set of values.
    private var sheetTopRow: some View {
        PlatonSheetTopBar(
            title: title,
            onBack: { (onCancel ?? onDismiss)() },
            backLabel: cancelLabel ?? "Back"
        ) {
            if let doneLabel, let onDone {
                Button(doneLabel, action: onDone)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(minHeight: 36)
            } else {
                EmptyView()
            }
        }
    }
}

/// The shared `.sheet-top` bar (Patch 73, SH-02): 36pt back
/// circle + centered 16/700 title, used by `PlatonSheetScaffold`
/// (sheets) and by `platonSheetTopChrome` (pushed pages) — one
/// bar, one set of values, no per-page copies. Values from the
/// reference `.sheet-top` (L738–745) + governing unified rules
/// (L2619 surface-2 fill, L2625 muted glyph): 36pt circle,
/// surface-2 fill, 1px glass-line border, muted 19pt semibold
/// arrow glyph, title 16/700, −0.16pt tracking, 6pt vertical
/// title padding, 12pt gap, page-margin horizontal + top
/// padding. The trailing slot keeps the title centred: it is
/// at least 36pt wide (the Done button, or an empty 36×36
/// spacer when there is no trailing action).
struct PlatonSheetTopBar<Trailing: View>: View {
    let title: String
    let onBack: () -> Void
    let backLabel: String
    let trailing: Trailing

    init(
        title: String,
        onBack: @escaping () -> Void,
        backLabel: String = "Back",
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.onBack = onBack
        self.backLabel = backLabel
        self.trailing = trailing()
    }

    var body: some View {
        // Patch 99.11: the title is TRULY centered — a ZStack
        // with the title centered in the full row width and the
        // back circle + trailing slot overlaid at the edges.
        // The old HStack gave the title the space between the
        // back button and the trailing slot, so its center sat
        // right of true center. The title carries 48pt side
        // insets (button + spacing) so long titles never run
        // under the side slots.
        ZStack {
            Text(title)
                .font(.system(size: PlatonType.body, weight: .bold))
                .tracking(-0.16)
                .foregroundStyle(PlatonColor.text)
                .padding(.vertical, 6)
                .padding(.horizontal, 48)
                .frame(maxWidth: .infinity)
            HStack(spacing: 12) {
                Button(action: onBack) {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: 36, height: 36)
                        .background(PlatonColor.surfaceSecondary)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(backLabel)
                Spacer()
                trailing
                    .frame(minWidth: 36, minHeight: 36, alignment: .trailing)
            }
        }
        // Patch 100.6: NO frosted background — the Patch 100
        // beauty #4 `.ultraThinMaterial` fill + hairline read as
        // a grey box at the top of Settings and every other
        // pushed page, and the user hates it. The bar is
        // transparent again: the field gradient shows through,
        // as before Patch 100.
        .padding(.horizontal, PlatonLayout.margin)
        .padding(.top, PlatonLayout.margin)
    }
}

/// The `.sheet-top` chrome as a view modifier, for pushed pages
/// (Patch 73, SH-02). The page's own content sits below the bar.
/// `paintsField` (default true) paints the field background once,
/// behind bar + content — every main-stack pushed page. Pass
/// `false` for pages pushed INSIDE a sheet (the FoodSearchView
/// destinations + AddFoodView): the sheet's opaque `sheetBg`
/// (`PlatonSheet`) already governs there, and repainting the
/// field would cover it. With `false` the wrapper stays
/// transparent, so each context's own background shows through
/// exactly as before the migration — AddFoodView is pushed from
/// both the Nutrition stack (window field) and the search sheet
/// (sheetBg), and `false` preserves both. The system navigation
/// bar is hidden and the bar's back circle is the exit (default:
/// `dismiss()`).
private struct PlatonSheetTopChromeModifier<Trailing: View>: ViewModifier {
    let title: String
    let onBack: (() -> Void)?
    let paintsField: Bool
    let trailing: Trailing

    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            PlatonSheetTopBar(title: title, onBack: onBack ?? { dismiss() }) { trailing }
            content
        }
        .background {
            if paintsField {
                PlatonField()
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Pushed-page chrome (Patch 24, the one pattern — SUPERSEDED
/// for pushed pages by `platonSheetTopChrome`, Patch 73, SH-02):
/// the inline title + opaque toolbar every pushed page used to
/// carry. Kept ONLY for the setup wizard (`ProfileSetupView`,
/// sheet/pushed hybrid with its own step-dependent back/discard
/// semantics — see its `isPushed` flag). Do NOT apply to pushed
/// pages: they use `platonSheetTopChrome` (36pt back circle +
/// centered title, pages stay pushed).
extension View {
    func platonPageTitle(_ title: String) -> some View {
        self
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    /// Pushed-page `.sheet-top` chrome (Patch 73, SH-02): the
    /// shared `PlatonSheetTopBar` above the page's content, with
    /// the field background painted once behind both (unless
    /// `paintsField` is false — sheet-stack pages, see the
    /// modifier). Back pops via `dismiss()`; pass `onBack` only
    /// when back needs a guard (Mesocycle/Nutrition-targets
    /// discard warnings). Trailing actions (Done) use the
    /// scaffold's Done styling: 16/semibold, link accent, 36pt
    /// min-height.
    func platonSheetTopChrome(title: String, paintsField: Bool = true) -> some View {
        modifier(PlatonSheetTopChromeModifier(title: title, onBack: nil, paintsField: paintsField, trailing: EmptyView()))
    }

    /// Pushed-page `.sheet-top` chrome with a trailing action
    /// and/or a guarded back action (Patch 73, SH-02).
    func platonSheetTopChrome<Trailing: View>(
        title: String,
        onBack: (() -> Void)? = nil,
        paintsField: Bool = true,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        modifier(PlatonSheetTopChromeModifier(title: title, onBack: onBack, paintsField: paintsField, trailing: trailing()))
    }

    /// The ONE shared pushed-page chrome (Patch 31, UH-1/UH-9):
    /// the Patch 28 Hydration pattern — a `ScrollView` whose content
    /// carries the page margin + 96pt bottom clearance. The glass
    /// field background is painted by `platonSheetTopChrome`
    /// (Patch 73, SH-02), NOT here: painting it in both places
    /// would seam at the ScrollView's frame edge, so this helper
    /// paints nothing and MUST only be used under
    /// `.platonSheetTopChrome` (applied OUTSIDE this modifier, on
    /// the result). Apply it to the page's bare content (the
    /// `VStack` of cards), NOT to a view that already is a
    /// `ScrollView`: pages that already own a `ScrollView` use the
    /// identical inline pattern instead (margin + clearance
    /// inside it, no field background of their own), so no page
    /// ever nests two `ScrollView`s. Keep sheet chrome (Cancel/
    /// Done) out of pushed pages — Done lives in the chrome
    /// bar's trailing slot. Other workers adopt this helper for
    /// their pushed pages; this patch applies it (or the inline
    /// pattern) to every pushed page in the Patch 31 chrome scope.
    func platonPushedPage() -> some View {
        ScrollView {
            self
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
        }
    }
}

/// One shared selectable option row (Patch 31, UM-32): label left
/// (+ optional `.td` subtitle, Patch 67 V-06), `.theme-check`
/// circle right (Patch 67 V-67), tinted fill when selected.
/// Previously a local helper in ProfileSetupView; now the shared
/// component so option rows cannot drift between pages.
///
/// Patch 59 (D-40): the selected-state colors are parameters with
/// defaults matching the governing `.pg-goal-opt.sel` rule (L2432:
/// link-soft-2 fill + link border). The reference selected state
/// VARIES by page (theme rows: glass-line border + surface-2;
/// sex rows: link-bg fill + volt check), so callers pass their
/// page's pattern instead of one hard-coded style serving all.
struct PlatonOptionRow: View {
    var label: String
    /// Patch 67 (V-06): `.td` subtitle slot — muted 14/500 with
    /// 1pt top margin, rendered only when non-nil. Consumers pass
    /// it by this exact name.
    var subtitle: String? = nil
    var isSelected: Bool
    var action: () -> Void
    var selectedFill: Color = PlatonColor.linkSoft2
    var selectedBorderColor: Color = PlatonColor.accent
    var unselectedFill: Color = PlatonColor.surface
    /// Patch 67 (V-67): check ink for the `.theme-check` circle.
    /// Default volt-ink: the selected circle is volt-filled, so
    /// its check reads in volt-ink (L1101/L2427).
    var checkmarkColor: Color = PlatonColor.voltInk
    /// Patch 73 (SH-06): the `.theme-check` glyph size for this
    /// row's context — 13pt for goal/pace rows (L6027/L42561),
    /// 15pt for activity rows (L5989). Theme rows (12pt) and sex
    /// rows (11pt) do not use this component; their sizes live
    /// in `themeOption` / the sex buttons.
    var checkmarkSize: CGFloat = 13
    /// Patch 73 (SH-07): the `.pg-goal-opt.sel` inset 1px link
    /// ring (L2432), on by default — every current consumer is
    /// a goal/pace/activity option row. Pass `false` for any
    /// future non-goal context.
    var showsInsetRing: Bool = true

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .tracking(-0.16)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                Spacer()
                // Patch 67 (V-67): `.theme-check` circle — 25×25,
                // 2px surface-3 ring when unselected; selected:
                // volt fill + volt border + volt-ink check
                // (L1097–1101). The ring renders in both states;
                // only the check hides when unselected. Glyph size
                // is per-context (Patch 73, SH-06): 13pt goal/
                // pace, 15pt activity — the old uniform 16pt
                // semibold checkmark read heavier than the
                // reference in every context.
                ZStack {
                    Circle()
                        .fill(isSelected ? PlatonColor.volt : .clear)
                        .frame(width: 25, height: 25)
                        .overlay(
                            Circle()
                                .stroke(isSelected ? PlatonColor.volt : PlatonColor.surface3, lineWidth: 2)
                        )
                    Image(systemName: "checkmark")
                        .font(.system(size: checkmarkSize, weight: .semibold))
                        .foregroundStyle(isSelected ? checkmarkColor : .clear)
                }
            }
        }
        .buttonStyle(PlatonOptionRowStyle(
            isSelected: isSelected,
            selectedFill: selectedFill,
            selectedBorderColor: selectedBorderColor,
            unselectedFill: unselectedFill,
            showsInsetRing: showsInsetRing
        ))
        // Patch 100 Delta 3 (beauty #9): light selection tap
        // when the row's selection changes. The style twin is
        // used only through this view, so one site covers all
        // option rows; no haptic on plain row taps.
        .sensoryFeedback(.selection, trigger: isSelected)
        .foregroundStyle(PlatonColor.text)
    }
}

/// ButtonStyle twin of `PlatonButtonStyle` for option rows
/// (Patch 37): the row visuals render inside the style — the
/// same construction as every button verified working on
/// device (sex buttons, Continue) — instead of a `.plain`
/// button whose label carries its own background/clip. The
/// look is unchanged: full-width rounded rect, tinted when
/// selected, plain surface when not. (Patch 37 context: the
/// `.plain` construction never once registered a tap on
/// device — goal/activity rows are this component's only
/// uses — while the `PlatonButtonStyle` construction worked
/// everywhere; the wiring around the rows — state, action,
/// validation — verified correct, so the construction itself
/// was the remaining suspect.)
struct PlatonOptionRowStyle: ButtonStyle {
    var isSelected: Bool
    /// Selected fill. Default link-soft-2 (governing L2432 rule);
    /// pass the consuming page's pattern (e.g. surface-2 for
    /// theme rows, link-bg for sex rows) — do not rely on one
    /// page's selection style for all.
    var selectedFill: Color = PlatonColor.linkSoft2
    /// Selected border. Default link (L2432: link border + inset
    /// link ring — the ring renders as the inset overlay stroke
    /// in `makeBody`, Patch 73, SH-07).
    var selectedBorderColor: Color = PlatonColor.accent
    /// Patch 67 (V-05): unselected fill is surface — the
    /// `.pg-goal-opt` base (L2417; the `.sel` surface-2 at L2419
    /// is the selected state, not the base).
    var unselectedFill: Color = PlatonColor.surface
    /// Patch 73 (SH-07): the `.pg-goal-opt.sel` inset 1px link
    /// ring (L2432), rendered as a second overlay stroke inset
    /// 1pt inside the border, same link color. On by default:
    /// the style's defaults already encode the L2432 selected
    /// pattern (link-soft-2 + link border), and the ring
    /// completes it.
    var showsInsetRing: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Patch 59 (D-40): row-button geometry — min-height
            // 56, padding 14/16, radius 18. Padding sits inside
            // the min-height (content ~20pt + 28pt padding = ~48pt,
            // so the 56pt floor governs).
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            // Patch 42: the label is an HStack with a Spacer, and
            // without an explicit content shape the Spacer middle
            // of the row never hit-tests — taps (and XCTest's
            // center-point hittability check) land on dead space,
            // so the row looks tappable but never fires. The
            // rectangle makes the whole row rect tappable. This
            // is the actual root cause behind the setup rows never
            // selecting (Patch 37's rebuild kept the same label,
            // so it kept the dead zone; the sim walk's own log
            // proved it: both step-2 rows "unavailable" —
            // present but never hittable).
            .contentShape(Rectangle())
            .background(isSelected ? selectedFill : unselectedFill)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(isSelected ? selectedBorderColor : .clear, lineWidth: 1)
            )
            .overlay {
                if isSelected && showsInsetRing {
                    RoundedRectangle(cornerRadius: 17)
                        .stroke(selectedBorderColor, lineWidth: 1)
                        .padding(1)
                }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// One shared label/value row (Patch 31, UM-32): the label on the
/// left, caller-supplied trailing content on the right. Replaces
/// the local `recommendedRow` / `customMacroField` / `pickerRow`
/// helpers in ProfileSetup/Settings, which differed only in their
/// trailing content.
///
/// Patch 59 (D-41): the label defaults to 600 weight (reference
/// `.prow` labels are 600). This component is still the bare
/// HStack only — callers must wrap it in the `.prow` container
/// (surface fill, radius 18, padding 14/16) or sit it inside a
/// card/row that carries that geometry; the container was NOT
/// added to this component, so existing call sites' geometry is
/// unchanged.
struct PlatonLabeledRow<Trailing: View>: View {
    var label: String
    var labelWeight: Font.Weight
    let trailing: Trailing

    init(
        label: String,
        labelWeight: Font.Weight = .semibold,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.label = label
        self.labelWeight = labelWeight
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: PlatonType.body, weight: labelWeight))
            Spacer()
            trailing
        }
    }
}

/// One shared unit pill (Patch 31, UM-32): the small label shown
/// beside a field ("years", "ft", "in", "cm", "lb"/"kg").
/// Previously a local helper in ProfileSetupView.
///
/// Patch 59 (D-42): `.punit` — 16pt/700, radius 10, link-colored
/// text, surface-2 fill, padding 10/12. The ft/in variant pads
/// 10/9: pass `horizontalPadding: 9` for ft/in pills.
///
/// Patch 93.2: 1pt `line`-color border. The surface-2 fill alone
/// is near-invisible on a white Light-theme sheet (white 0.58
/// over white), so the pill read as bare blue text — the Add
/// Food Portion row's "tbsp" floated with no box. The border
/// uses the existing hairline token (visible in both themes),
/// adds no size (overlay), and lands everywhere this pill is
/// used — including every Menu label built on it.
struct PlatonUnitPill: View {
    var text: String
    var horizontalPadding: CGFloat = 12

    var body: some View {
        Text(text)
            .font(.system(size: PlatonType.body, weight: .bold))
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 10)
            .background(PlatonColor.surfaceSecondary)
            .foregroundStyle(PlatonColor.accent)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusXS)
                    .stroke(PlatonColor.line, lineWidth: 1)
            )
    }
}

/// The ONE search field (Patch 24): a pill with a magnifier, as on
/// the web build's picker pages. Plain rectangular
/// `.textFieldStyle(.roundedBorder)` search fields are not used
/// for picker search anywhere: pickers use this. The clear button
/// is assistant-chosen (standard search-field behaviour); the
/// pill + magnifier shape is the web pattern.
struct PlatonSearchField: View {
    var placeholder: String
    @Binding var text: String
    /// Magnifier ink. Patch 59 (D-09): the default is now the link
    /// color (reference `.searchbar` color), extended from the
    /// existing accent-magnifier parameter — no second parameter
    /// was added. The beverage picker passes the accent blue
    /// explicitly, as before, and is unaffected. The type stays
    /// optional so any `iconColor: nil` call site still compiles
    /// (nil resolves to the same link color).
    var iconColor: Color? = PlatonColor.accent

    var body: some View {
        // Patch 67 (V-02): `.searchbar` (L756–764) — surface
        // background (not surface-2), padding 0/16 (no container
        // vertical padding; the input carries 13pt vertical),
        // gap 10, link-colored magnifier, NO border: the 1pt
        // capsule stroke overlay is removed. The clear button is
        // KEPT deliberately: it is assistant-chosen standard
        // search-field behavior with no reference counterpart;
        // removing it is optional and was not done.
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                // Patch 120 (N-34): the reference searchbar
                // magnifier is 18pt; this shared field serves both
                // the food search and the beverage picker, so both
                // read the same size.
                .font(.system(size: 18))
                .foregroundStyle(iconColor ?? PlatonColor.accent)
            TextField(placeholder, text: $text)
                .font(.system(size: PlatonType.body))
                .padding(.vertical, 13)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .background(PlatonColor.surface)
        .clipShape(Capsule())
    }
}

/// The ONE card row (Patch 24): a surface row with an optional
/// star (favorites), an optional icon tile, a title + subtitle,
/// and caller-supplied trailing content (value text, a Toggle, or
/// a chevron via `showChevron`). Tapping anywhere except an inner
/// control runs `onTap`.
/// Inner controls (star, Toggle, trailing buttons) are sibling
/// controls inside the row: a tap on one runs that control, not
/// `onTap` — the same control-precedence the old Settings rows
/// relied on for their toggles. That precedence is device-only
/// to confirm for the star/trailing-button rows.
///
/// Patch 59 (D-35): the row is now the reference `.set-row`
/// surface variant — surface fill, radius 18, padding 14/16,
/// min-height 56 — NOT a 28pt glass `PlatonCard`. The three call
/// sites (Settings rows, Hydration `DrinkRowView`, FoodSearch
/// saved-meal rows) all use the same initializer, so all still
/// compile unchanged; the geometry change is the intended shared
/// fix, but Settings rows must be verified on device after it.
/// Food/Hydration rows inherit the `.set-row` geometry (the
/// reference `.foodrow` pads 11/12/11/8 — no separate food-row
/// variant was built; Phase 2 may add one). Title/subtitle follow
/// `.set-row .tn/.td`: title 16/700, −0.01em tracking; subtitle
/// muted 14/500. The icon tile is `.set-row .ric`: 46×46, radius
/// 14, link-soft fill, 1px glass-line border, link glyph (glyph
/// size 20pt is carried over — no reference glyph size is quoted
/// for `.ric`). No call site passes an icon tile except Settings,
/// so no tile parameterization was needed.
struct PlatonCardRow<Trailing: View>: View {
    var title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    var isStarred: Bool? = nil
    var onStar: (() -> Void)? = nil
    var showChevron: Bool = false
    /// Nil when the row is wrapped in a `NavigationLink` (which owns
    /// the tap): an `onTapGesture` on a link label swallows the
    /// link's tap, so the gesture is attached only when a handler
    /// is actually supplied (Patch 35: Settings rows were dead
    /// because they relied on an unbound path array; the link now
    /// owns the tap and `onTap` stays nil there).
    var onTap: (() -> Void)? = nil
    let trailing: Trailing

    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        isStarred: Bool? = nil,
        onStar: (() -> Void)? = nil,
        showChevron: Bool = false,
        onTap: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.isStarred = isStarred
        self.onStar = onStar
        self.showChevron = showChevron
        self.onTap = onTap
        self.trailing = trailing()
    }

    var body: some View {
        if let onTap {
            card
                .onTapGesture(perform: onTap)
        } else {
            card
        }
    }

    private var card: some View {
        HStack(spacing: 12) {
            if let isStarred, let onStar {
                Button(action: onStar) {
                    Image(systemName: isStarred ? "star.fill" : "star")
                        .font(.system(size: PlatonType.title2))
                        // Patch 67 (N-04): `.favbtn` (L770–774) —
                        // surface-3 when off, link when on. Glyph
                        // size is unquoted in the source, so the
                        // prior 20pt glyph is kept unchanged.
                        .foregroundStyle(isStarred ? PlatonColor.accent : PlatonColor.surface3)
                }
                .buttonStyle(.plain)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel(isStarred ? "Unstar \(title)" : "Star \(title)")
            }
            if let systemImage {
                ZStack {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                        .fill(PlatonColor.linkSoft)
                        .frame(width: 46, height: 46)
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusS)
                                .stroke(PlatonColor.glassLine, lineWidth: 1)
                        )
                    Image(systemName: systemImage)
                        // Patch 73 (SH-08): `.ric` glyphs are
                        // 21×21 in the reference static HTML
                        // (L4356–4406), stroke 1.9 — the old 20pt
                        // read 1pt small on all 10 settings rows.
                        // (The star glyph above keeps its 20pt:
                        // `.favbtn` size is unquoted.)
                        .font(.system(size: 21))
                        .foregroundStyle(PlatonColor.accent)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .tracking(-0.16)
                    // Patch 67 (V-07): `.set-row` (L1112) title
                    // color is var(--text), not SwiftUI `.primary`.
                    .foregroundStyle(PlatonColor.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        // Long subtitles grow cleanly: wrap
                        // without a line limit, and never let
                        // the trailing control/chevron compress
                        // the text column (UN-3d).
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 17))
                    .foregroundStyle(PlatonColor.faint)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        // Patch 73 (SH-11): `.set-row { border: 1px solid
        // transparent }` (L1108–1113) — border-box, no visible
        // size difference; the border is transparent, so this
        // overlay only records the rule.
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}

/// Pressed-state wash for card rows (Patch 73, SH-11): the
/// reference `.set-row:active { background: var(--surface-2) }`
/// (L1108–1113). Apply as the `ButtonStyle` of a `NavigationLink`
/// whose label is a `PlatonCardRow` (the Settings list rows) —
/// the wash overlays the row while pressed and vanishes on
/// release. It replaces `.plain` on those links; it changes no
/// activation behaviour, only the pressed rendering.
struct PlatonPressedWashStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .fill(PlatonColor.surface2)
                    .opacity(configuration.isPressed ? 1 : 0)
            }
    }
}

/// Width of the actions revealed by a swipe, for `SwipeableRow`:
/// the open/closed rest state blended with the live drag, clamped
/// to `[0, actionsWidth]`. A left drag is negative, so it increases
/// the revealed width; a right drag decreases it. Pure helper, kept
/// at file scope so tests can pin the clamping without views.
func swipeableRevealedWidth(isOpen: Bool, dragTranslation: CGFloat, actionsWidth: CGFloat) -> CGFloat {
    let base = isOpen ? actionsWidth : 0
    return min(actionsWidth, max(0, base - dragTranslation))
}

/// The one swipe Delete block (Patch 91.7): trash icon over the
/// "Delete" label, white ink in BOTH themes, `deleteFill` fill —
/// the reference `.swipe-act.del` form (v.126 L983–989: column
/// flex, 3px gap, footnote/600, white; L32627:
/// `TRASH_SVG + "<span>Delete</span>"`). Used by the Hydration
/// log row, the Hydration picker row, and the Nutrition Delete,
/// so the three can never drift apart again. Width is
/// caller-supplied (all three pass the shared 76pt
/// `swipeActionWidth`); the disabled gate stays at the call
/// site, because each surface gates it differently. NOTE:
/// white ink deliberately, NOT `buttonInk` — `buttonInk` is
/// dark ink in Dark mode (Design.swift:141), while the reference
/// Delete is white in both themes.
struct PlatonSwipeDeleteButton: View {
    var width: CGFloat
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: "trash")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                Text("Delete")
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(PlatonColor.deleteFill)
        .foregroundStyle(Color.white)
    }
}

/// Swipe-left-to-reveal row actions. SwiftUI's `.swipeActions` only
/// works inside a `List`; these rows live in a ScrollView, so the
/// stock modifier compiled fine and silently did nothing. This
/// component reproduces the behavior with a drag gesture: drag left
/// to reveal the actions, release past halfway to stay open, tap the
/// row to close it, tap it while closed to run `onTap`.
///
/// Geometry (Patch 67, N-01): the content TRANSLATES left to
/// reveal the actions beneath it (reference `.swipe .food`,
/// L995: `transition: transform 0.22s ease`). The actions sit
/// fixed at the trailing edge, under the content; the content
/// offsets left by the revealed width, tracking the finger
/// while dragging (CSS `transition: none` while dragging,
/// L1000) and animating with `PlatonMotion.spring` on release (Patch 100: the shared spring replaces the ad-hoc 0.22s curve). The clip
/// radius is 14 (reference `.swipe`). Actions are tappable
/// only when fully open. No per-row field gradient is painted
/// here (UN-1g): the row sits on its parent's background, so
/// no gradient seam can appear. The actions width stays
/// caller-supplied; the Copy action fill stays caller-supplied
/// — nothing about fills changed here. NOTE: this shared
/// component currently has NO live call site (Nutrition's
/// `FoodRow` owns a local translate variant; Hydration rows
/// are local too), so this motion change alters no live
/// surface until a caller adopts the component.
struct SwipeableRow<Content: View, Actions: View>: View {
    var onTap: () -> Void
    var actionsWidth: CGFloat
    var content: Content
    var actions: Actions

    @State private var isOpen = false
    /// Live drag offset (Patch 91.5): @State, NOT @GestureState —
    /// the same fix as the live rows. This component currently
    /// has no call site, so nothing on screen changes; the
    /// pattern is fixed here so a future caller does not inherit
    /// the double-take (a @GestureState reset is framework-driven
    /// and outside the release `withAnimation` transaction).
    @State private var dragOffset: CGFloat = 0

    /// Direction lock (Patch 91.14, ported from Hydration's
    /// 91.7): once vertical dominance is established, the drag
    /// is vertical for the rest of the gesture and the slot
    /// stays pinned shut. No live call site exists, so this
    /// changes nothing on screen; it is here so a future
    /// adopter does not inherit the scroll stick. Reset in
    /// `onEnded` on every path; a system-cancelled gesture
    /// skips `onEnded` and the next normally-ending drag
    /// clears it (same edge as the live rows).
    @State private var verticalLocked = false

    /// Swipe-commit flag (Patch 91.14, ported from Hydration's
    /// 91.13): no sample may move the slot until horizontal
    /// intent is COMMITTED — at least 24pt traveled and more
    /// than twice as horizontal as vertical (the Hydration
    /// values, quoted verbatim). Reset in `onEnded` on every
    /// path; a system-cancelled gesture skips `onEnded` and
    /// leaves it latched for one gesture (same edge as
    /// `verticalLocked`).
    @State private var swipeCommitted = false

    init(
        onTap: @escaping () -> Void,
        actionsWidth: CGFloat,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.onTap = onTap
        self.actionsWidth = actionsWidth
        self.content = content()
        self.actions = actions()
    }

    private var revealedWidth: CGFloat {
        swipeableRevealedWidth(isOpen: isOpen, dragTranslation: dragOffset, actionsWidth: actionsWidth)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Actions sit beneath, fixed at the trailing edge.
            actions
                .frame(width: actionsWidth)
                .disabled(revealedWidth < actionsWidth)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                // Patch 67 (N-01): content translates left by the
                // revealed width, revealing the actions beneath.
                // CSS `ease` is cubic-bezier(0.25, 0.1, 0.25, 1).
                .offset(x: -revealedWidth)
                .onTapGesture {
                    if isOpen {
                        // Patch 100: shared spring (beauty #1).
                        withAnimation(PlatonMotion.spring) {
                            isOpen = false
                        }
                    } else {
                        onTap()
                    }
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    // Direction lock + commit gate + decisive-
                    // horizontal gate (Patch 91.14, ported from
                    // Hydration 91.7 / 91.13 / 91.11): the slot
                    // must not move until horizontal intent is
                    // COMMITTED (≥24pt traveled, more than 2x as
                    // horizontal as vertical), and only a CLEARLY
                    // horizontal drag may move it after commit
                    // (1.4 ratio, 12pt floor — the Hydration
                    // values, quoted verbatim). No live call site
                    // exists, so this changes nothing on screen;
                    // it is here so a future adopter does not
                    // inherit the scroll stick. After commit,
                    // tracking is byte-identical to before.
                    let t = value.translation
                    if verticalLocked {
                        dragOffset = 0
                        return
                    }
                    if abs(t.height) > abs(t.width), abs(t.height) >= 12 {
                        verticalLocked = true
                        dragOffset = 0
                        return
                    }
                    if !swipeCommitted {
                        guard abs(t.width) >= 24, abs(t.width) > abs(t.height) * 2.0 else {
                            dragOffset = 0
                            return
                        }
                        swipeCommitted = true
                    }
                    dragOffset = abs(t.width) > abs(t.height) * 1.4 && abs(t.width) >= 12 ? t.width : 0
                }
                .onEnded { value in
                    // Direction lock + commit flag reset on EVERY
                    // end path (Patch 91.14, ported from Hydration
                    // 91.7 / 91.13): the guard below returns early
                    // for vertical drags, and neither flag must
                    // survive into the next gesture.
                    verticalLocked = false
                    swipeCommitted = false
                    let drag = value.translation.width
                    guard abs(drag) > abs(value.translation.height) else {
                        // Park shut (Patch 91.14, ported from
                        // Hydration 91.13): a committed swipe whose
                        // finger returned near the origin can end
                        // here with a small nonzero offset; the
                        // slot would otherwise sit visibly peeked.
                        // No-op when the offset is already 0.
                        withAnimation(PlatonMotion.spring) { dragOffset = 0 }
                        return
                    }
                    let revealed = swipeableRevealedWidth(
                        isOpen: isOpen,
                        dragTranslation: value.translation.width,
                        actionsWidth: actionsWidth
                    )
                    // Single-transaction settle (Patch 91.5):
                    // the @State drag offset resets inside the
                    // same transaction as the open-state change.
                    // Threshold formula unchanged; the settle
                    // animation is now the shared spring (Patch 100).
                    // The translation is now gated pre-commit
                    // (Patch 91.14), where it was previously
                    // ungated.
                    withAnimation(PlatonMotion.spring) {
                        isOpen = revealed > actionsWidth / 2
                        dragOffset = 0
                    }
                }
        )
    }
}

// MARK: - Hand-built UIKit swipe rows (Patch 110, F21)

/// Layout mode for `SwipeRowHost`: how the revealed actions are
/// exposed. Each live row keeps the motion it already had —
/// the mode is caller-chosen so neither row's look changes.
///
/// - `growSlot`: the content keeps its leading edge and
///   shrinks as the action slot grows beside it (the Hydration
///   rows' long-standing form).
/// - `translateContent`: the actions sit fixed at the trailing
///   edge beneath the content, and the content translates left
///   to reveal them (the Nutrition `FoodRow` form).
enum SwipeRowLayout {
    case growSlot
    case translateContent
}

/// Settle formula for `SwipeRowHost`, keyed to the row that
/// already used it. Both formulas decide from the gesture's
/// TOTAL translation and the settled open state; they differ
/// only at the exact halfway tie, so each row keeps its own
/// verbatim.
///
/// - `hydration`: from open, a rightward drag keeps the row
///   open while `dx <= width / 2`; from closed, it opens only
///   while `dx < -width / 2`.
/// - `food`: open when the revealed width
///   `(open ? width : 0) - dx` is strictly greater than
///   `width / 2`.
enum SwipeRowSettleRule {
    case hydration
    case food
}

/// Hand-built UIKit swipe row (Patch 110, F21). The row's
/// `DragGesture` is gone: SwiftUI's gesture installs no UIKit
/// recogniser anywhere reachable (109.2/109.3 sweep evidence),
/// so its arbitration against the enclosing `ScrollView` happened
/// inside SwiftUI's black box and stuck vertical flicks through
/// five gating rounds. This component owns the swipe end to end
/// with ONE `UIPanGestureRecognizer` on a real `UIView`, so its
/// delegate IS consulted and vertical drags fail fast.
///
/// Structure: the row's SwiftUI content and its SwiftUI action
/// slot are hosted in two `UIHostingController`s inside one
/// wrapper view. The slot sits BEHIND the content; the wrapper
/// positions both imperatively (see `SwipeRowHostCoordinator`)
/// and clips to the row shape. No SwiftUI state is written
/// during a drag — the drag drives the layout directly, and
/// only the settled open/closed state is reported back through
/// the `isOpen` binding, so the row's tap handlers keep reading
/// the settled state exactly as before. The slot buttons are
/// the caller's own SwiftUI views, so the look, labels, icons,
/// colors, and callbacks are unchanged by construction.
///
/// Arbitration: the pan's delegate answers
/// `gestureRecognizerShouldBegin` with NO for a predominantly
/// vertical drag (`|dy| >= 12` and `|dy| > |dx| * 1.4` — the
/// app's own thresholds, reused verbatim), so the row pan fails
/// before it begins and the scroll view's pan takes the touch.
/// Anything else returns YES. No failure requirement is set
/// against the scroll view's pan and the scroll view's
/// recognisers and delegates are never touched: whichever pan
/// begins first wins the touch under UIKit's standard
/// simultaneous-recognition default, and a drag that proves
/// vertical mid-gesture yields outright (see the lock branch in
/// `handlePan`). The settle animation keeps each row's own
/// duration and delay; the tap-to-close animation uses the
/// same duration with no delay, as before.
///
/// This type is intentionally NOT private: the Hydration and
/// Nutrition rows in other files construct it (the Patch 107
/// lesson — a private shared component is invisible to its
/// call sites).
struct SwipeRowHost<Content: View, Actions: View>: UIViewRepresentable {
    var actionsWidth: CGFloat
    var layout: SwipeRowLayout
    var settleRule: SwipeRowSettleRule
    var settleDuration: TimeInterval
    var settleDelay: TimeInterval
    var cornerRadius: CGFloat
    @Binding var isOpen: Bool
    var content: Content
    var actions: Actions

    init(
        actionsWidth: CGFloat,
        layout: SwipeRowLayout,
        settleRule: SwipeRowSettleRule,
        settleDuration: TimeInterval,
        settleDelay: TimeInterval,
        cornerRadius: CGFloat,
        isOpen: Binding<Bool>,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.actionsWidth = actionsWidth
        self.layout = layout
        self.settleRule = settleRule
        self.settleDuration = settleDuration
        self.settleDelay = settleDelay
        self.cornerRadius = cornerRadius
        self._isOpen = isOpen
        self.content = content()
        self.actions = actions()
    }

    func makeCoordinator() -> SwipeRowHostCoordinator {
        SwipeRowHostCoordinator()
    }

    func makeUIView(context: Context) -> SwipeRowHostView {
        let hostView = SwipeRowHostView()
        context.coordinator.attach(to: hostView)
        updateUIView(hostView, context: context)
        return hostView
    }

    func updateUIView(_ uiView: SwipeRowHostView, context: Context) {
        context.coordinator.update(
            hostView: uiView,
            content: AnyView(content),
            actions: AnyView(actions),
            actionsWidth: actionsWidth,
            layout: layout,
            settleRule: settleRule,
            settleDuration: settleDuration,
            settleDelay: settleDelay,
            cornerRadius: cornerRadius,
            isOpen: $isOpen
        )
    }

    /// The row's height comes from its SwiftUI content: ask the
    /// content hosting view for its fitting height at the
    /// proposed width. A nil width proposal or a degenerate
    /// fitting height falls back to SwiftUI's default sizing.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SwipeRowHostView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let fitted = context.coordinator.contentHost.view.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        guard fitted.height > 0 else { return nil }
        return CGSize(width: width, height: fitted.height)
    }
}

/// The wrapper view: a plain `UIView` whose children are
/// positioned by its coordinator. It owns the row-shape clip
/// (the hosted content's own clip moves with the content while
/// translating, so the fixed wrapper clip is the binding one).
final class SwipeRowHostView: UIView {
    weak var layoutOwner: (any SwipeRowHostLayoutOwner)?

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutOwner?.layoutChildren(in: self)
    }
}

/// Layout source for `SwipeRowHostView`: the coordinator owns
/// the revealed width and positions the hosted children from
/// it, so `layoutSubviews` stays a pure function of
/// coordinator state.
protocol SwipeRowHostLayoutOwner: AnyObject {
    func layoutChildren(in hostView: SwipeRowHostView)
}

/// The UIKit half of `SwipeRowHost`: owns the two hosting
/// controllers, the one pan recogniser, the drag gates, the
/// settle animation, and the `isOpen` binding bridge.
///
/// The hosting controllers are type-erased (`AnyView` roots)
/// on purpose: a generic coordinator would put the pan action
/// and delegate methods on a generic `NSObject` subclass, which
/// cannot be verified without a compiler on this machine. The
/// erased roots are refreshed from the representable on every
/// update; the wrapped views diff inside their hosting
/// controllers exactly as they would unhosted.
///
/// State discipline: `revealedWidth` is the single layout
/// truth. During a drag it is written directly from the pan
/// handler and the wrapper lays out immediately — no SwiftUI
/// state write, no body invalidation, no animation. On settle,
/// the target open state is reported through the binding at
/// decision time (matching the old `onEnded`, which flipped
/// the open state inside its animation transaction) and the
/// layout animates to the settled position. `currentOpen`
/// mirrors the binding outside an interaction; while an
/// interaction runs, the coordinator owns it.
final class SwipeRowHostCoordinator: NSObject, UIGestureRecognizerDelegate, SwipeRowHostLayoutOwner {
    let contentHost = UIHostingController(rootView: AnyView(EmptyView()))
    let actionsHost = UIHostingController(rootView: AnyView(EmptyView()))

    private weak var hostView: SwipeRowHostView?
    private let pan = UIPanGestureRecognizer()

    private var actionsWidth: CGFloat = 0
    private var layout: SwipeRowLayout = .translateContent
    private var settleRule: SwipeRowSettleRule = .food
    private var settleDuration: TimeInterval = 0.2
    private var settleDelay: TimeInterval = 0
    private var isOpenBinding: Binding<Bool>?

    private var currentOpen = false
    private var lastAppliedOpen: Bool?
    private var revealedWidth: CGFloat = 0
    private var isInteracting = false
    private var animationToken = 0

    private var gestureBaseOpen = false
    private var verticalLocked = false
    private var swipeCommitted = false

    // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP: per-gesture log counters.
    private var diagGestureID = 0 // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
    private var diagChangedCount = 0 // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
    private var diagMaxAbsDx: CGFloat = 0 // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
    private var diagMaxAbsDy: CGFloat = 0 // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP

    override init() {
        super.init()
        contentHost.view.backgroundColor = .clear
        contentHost.view.isOpaque = false
        actionsHost.view.backgroundColor = .clear
        actionsHost.view.isOpaque = false
        pan.addTarget(self, action: #selector(handlePan(_:)))
        pan.delegate = self
    }

    func attach(to hostView: SwipeRowHostView) {
        self.hostView = hostView
        hostView.layoutOwner = self
        hostView.clipsToBounds = true
        // Actions first: behind the content.
        hostView.addSubview(actionsHost.view)
        hostView.addSubview(contentHost.view)
        hostView.addGestureRecognizer(pan)
        hostView.setNeedsLayout()
    }

    func update(
        hostView: SwipeRowHostView,
        content: AnyView,
        actions: AnyView,
        actionsWidth: CGFloat,
        layout: SwipeRowLayout,
        settleRule: SwipeRowSettleRule,
        settleDuration: TimeInterval,
        settleDelay: TimeInterval,
        cornerRadius: CGFloat,
        isOpen: Binding<Bool>
    ) {
        self.actionsWidth = actionsWidth
        self.layout = layout
        self.settleRule = settleRule
        self.settleDuration = settleDuration
        self.settleDelay = settleDelay
        self.isOpenBinding = isOpen
        hostView.layer.cornerRadius = cornerRadius
        contentHost.rootView = content
        actionsHost.rootView = actions
        let open = isOpen.wrappedValue
        // While a drag or settle animation runs, the coordinator
        // owns the open state; a stray update carrying the stale
        // pre-settle value must not clobber it.
        if !isInteracting {
            currentOpen = open
        }
        guard !isInteracting else { return }
        if let applied = lastAppliedOpen, applied == open {
            return
        }
        if lastAppliedOpen == nil {
            // First layout: apply the settled position without
            // animating (a row never animates in on appear).
            lastAppliedOpen = open
            revealedWidth = open ? actionsWidth : 0
            hostView.setNeedsLayout()
            return
        }
        // A SwiftUI-side open change (the tap-to-close path):
        // animate the layout with the tap-close curve — the
        // settle duration, no delay.
        animateSettled(to: open, delay: 0)
    }

    // MARK: Layout

    func layoutChildren(in hostView: SwipeRowHostView) {
        let bounds = hostView.bounds
        let revealed = revealedWidth
        switch layout {
        case .growSlot:
            let contentWidth = max(0, bounds.width - revealed)
            contentHost.view.frame = CGRect(x: 0, y: 0, width: contentWidth, height: bounds.height)
            actionsHost.view.frame = CGRect(x: contentWidth, y: 0, width: revealed, height: bounds.height)
            contentHost.view.transform = .identity
        case .translateContent:
            actionsHost.view.frame = CGRect(
                x: bounds.width - actionsWidth, y: 0, width: actionsWidth, height: bounds.height
            )
            contentHost.view.frame = bounds
            contentHost.view.transform = CGAffineTransform(translationX: -revealed, y: 0)
        }
    }

    private func settledRevealed() -> CGFloat {
        currentOpen ? actionsWidth : 0
    }

    private func applyRevealed(_ revealed: CGFloat) {
        let clamped = min(actionsWidth, max(0, revealed))
        guard clamped != revealedWidth else { return }
        revealedWidth = clamped
        hostView?.setNeedsLayout()
        hostView?.layoutIfNeeded()
    }

    /// Animates the layout to a settled open/closed position.
    /// The completion only clears the interaction flag for the
    /// animation it started (a newer gesture invalidates the
    /// token) and re-reports the state, which is a no-op when
    /// the decision-time report already landed.
    private func animateSettled(to open: Bool, delay: TimeInterval) {
        animationToken += 1
        let token = animationToken
        lastAppliedOpen = open
        isInteracting = true
        let target = open ? actionsWidth : 0
        UIView.animate(
            withDuration: settleDuration,
            delay: delay,
            options: [.curveEaseOut, .beginFromCurrentState],
            animations: {
                self.revealedWidth = target
                self.hostView?.setNeedsLayout()
                self.hostView?.layoutIfNeeded()
            },
            completion: { [weak self] _ in
                guard let self, token == self.animationToken else { return }
                self.isInteracting = false
                self.reportOpen(open)
            }
        )
    }

    /// Reports a settled open state to SwiftUI. The coordinator's
    /// mirror updates synchronously so a gesture starting on the
    /// next runloop turn reads the decided state; the binding
    /// write hops to the next runloop turn (the in-tree
    /// `KeyboardOverlapReader` precedent) so SwiftUI never sees
    /// state change mid-update.
    private func reportOpen(_ open: Bool) {
        guard open != currentOpen else { return }
        currentOpen = open
        guard let binding = isOpenBinding else { return }
        DispatchQueue.main.async {
            if binding.wrappedValue != open {
                binding.wrappedValue = open
            }
        }
    }

    private func cancelInFlightAnimation() {
        animationToken += 1
        contentHost.view.layer.removeAllAnimations()
        actionsHost.view.layer.removeAllAnimations()
        hostView?.layer.removeAllAnimations()
    }

    // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP: read-only walk to the enclosing
    // scroll view's pan state, for logging only — no reference is kept and // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
    // nothing is mutated. State raw values: 0 possible, 1 began, 2 changed, // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
    // 3 ended, 4 cancelled, 5 failed. // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
    private func diagScrollState() -> String { // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
        var view: UIView? = hostView // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
        while let v = view { // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            if let scrollView = v as? UIScrollView { // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
                return "scrollPan=\(scrollView.panGestureRecognizer.state.rawValue)" // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            } // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            if let pan = v.gestureRecognizers?.first(where: { $0 is UIPanGestureRecognizer }) as? UIPanGestureRecognizer { // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
                return "ancestorPan=\(pan.state.rawValue)" // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            } // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            view = v.superview // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
        } // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
        return "scrollPan=none" // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
    } // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP

    // MARK: Arbitration

    /// The gate the SwiftUI gesture could never provide: this
    /// recogniser is ours and its delegate is consulted. A
    /// predominantly vertical drag — past the app's own 12pt
    /// floor and 1.4x ratio, the same numbers the old SwiftUI
    /// gates used — fails the row pan before it begins, so the
    /// scroll view's pan takes the touch at once. Anything
    /// else, including a drag too small to judge yet, defers
    /// (returns true) and is decided by the drag handler.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let view = pan.view else { return true }
        let translation = pan.translation(in: view)
        let vertical = abs(translation.y) >= 12 && abs(translation.y) > abs(translation.x) * 1.4
        print("HOSTDIAG shouldBegin dx=\(translation.x) dy=\(translation.y) vertical=\(vertical) decision=\(vertical ? "FAIL" : "BEGIN") \(diagScrollState())") // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
        if vertical {
            return false
        }
        return true
    }

    // MARK: Drag handling

    /// The drag gates, ported verbatim in shape from the old
    /// SwiftUI `onChanged` handlers: direction lock first, then
    /// the 24pt / 2.0x commit gate, then 1.4x / 12pt tracking —
    /// all on the gesture's TOTAL translation, exactly as the
    /// `DragGesture` value reported it. The one addition is the
    /// yield: when a drag proves vertical mid-gesture, the row
    /// pan disables and re-enables itself, failing outright so
    /// the scroll view owns the rest of the touch (the old code
    /// could only pin the slot shut and leave the recogniser
    /// competing). A cancelled gesture needs no flag reset here:
    /// the flags are per-gesture locals, re-initialised in
    /// `.began`, so the old cancelled-gesture latch edge is gone
    /// by construction.
    @objc func handlePan(_ pan: UIPanGestureRecognizer) {
        guard let hostView else { return }
        switch pan.state {
        case .began:
            cancelInFlightAnimation()
            gestureBaseOpen = currentOpen
            verticalLocked = false
            swipeCommitted = false
            isInteracting = true
            diagGestureID += 1 // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            diagChangedCount = 0 // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            diagMaxAbsDx = 0 // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            diagMaxAbsDy = 0 // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            print("HOSTDIAG #\(diagGestureID) began baseOpen=\(gestureBaseOpen) layout=\(layout) width=\(actionsWidth) \(diagScrollState())") // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            applyRevealed(settledRevealed())
        case .changed:
            let translation = pan.translation(in: hostView)
            diagChangedCount += 1 // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            diagMaxAbsDx = max(diagMaxAbsDx, abs(translation.x)) // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            diagMaxAbsDy = max(diagMaxAbsDy, abs(translation.y)) // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            print("HOSTDIAG #\(diagGestureID) changed n=\(diagChangedCount) dx=\(translation.x) dy=\(translation.y) revealed=\(revealedWidth) locked=\(verticalLocked) committed=\(swipeCommitted)") // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            if verticalLocked {
                return
            }
            if abs(translation.y) > abs(translation.x), abs(translation.y) >= 12 {
                verticalLocked = true
                applyRevealed(settledRevealed())
                isInteracting = false
                pan.isEnabled = false
                pan.isEnabled = true
                print("HOSTDIAG #\(diagGestureID) YIELD dx=\(translation.x) dy=\(translation.y) afterChanged=\(diagChangedCount) \(diagScrollState())") // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
                return
            }
            if !swipeCommitted {
                guard abs(translation.x) >= 24, abs(translation.x) > abs(translation.y) * 2.0 else {
                    applyRevealed(settledRevealed())
                    return
                }
                swipeCommitted = true
                print("HOSTDIAG #\(diagGestureID) COMMIT dx=\(translation.x) dy=\(translation.y)") // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            }
            let tracked = abs(translation.x) > abs(translation.y) * 1.4 && abs(translation.x) >= 12
                ? translation.x : 0
            applyRevealed((gestureBaseOpen ? actionsWidth : 0) - tracked)
        case .ended, .cancelled, .failed:
            let translation = pan.translation(in: hostView)
            let target: Bool
            if abs(translation.x) <= abs(translation.y) {
                // Vertical-dominant ending: park at the settled
                // position, open state unchanged.
                target = currentOpen
            } else {
                switch settleRule {
                case .hydration:
                    target = currentOpen
                        ? translation.x <= actionsWidth / 2
                        : translation.x < -actionsWidth / 2
                case .food:
                    target = (currentOpen ? actionsWidth : 0) - translation.x > actionsWidth / 2
                }
            }
            // Report at decision time, as the old `onEnded` did,
            // so taps during the settle animation read the
            // settled state. A park uses no delay, matching the
            // old park-shut branch; a real open/close uses the
            // row's settle delay. (Capture the pre-report state
            // first: `reportOpen` moves `currentOpen` to the
            // target, so the comparison must precede it.)
            print("HOSTDIAG #\(diagGestureID) END state=\(pan.state.rawValue) dx=\(translation.x) dy=\(translation.y) changed=\(diagChangedCount) maxDx=\(diagMaxAbsDx) maxDy=\(diagMaxAbsDy) locked=\(verticalLocked) committed=\(swipeCommitted) target=\(target) \(diagScrollState())") // DIAGNOSTIC-110.3 — REMOVE BEFORE SHIP
            let wasOpen = currentOpen
            reportOpen(target)
            animateSettled(to: target, delay: target == wasOpen ? 0 : settleDelay)
        default:
            break
        }
    }
}

struct PlatonEmptyState: View {
    let message: String
    var systemImage: String = "tray"
    /// Compact variant (Dashboard fresh-profile note, Patch 75):
    /// smaller text/icon/padding so the Dashboard fits one screen.
    /// Default false preserves the geometry at every other call site.
    var compact: Bool = false
    /// Patch 100 (beauty #11): title for the
    /// `init(icon:title:message:)` form. Empty by default, so the
    /// long-standing `init(message:systemImage:compact:)` call
    /// sites render exactly as before — no title line appears
    /// unless a caller supplies one.
    var title: String = ""

    // Patch 59 (D-37): ONLY the message color changed — faint
    // instead of system `.secondary`. No single reference empty
    // state exists, so NO one geometry was forced on the 28 call
    // sites: the icon, sizes, spacing, and padding are left
    // exactly as they were (the icon is an assistant-chosen
    // addition; removing icons app-wide is a product decision).
    // Per-surface empty-state geometry is a Phase 2 / per-tab
    // decision, not a shared-component change.
    var body: some View {
        VStack(spacing: compact ? 6 : 8) {
            emptyStateIcon
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: compact ? PlatonType.body : PlatonType.title3, weight: .bold))
                    .foregroundStyle(PlatonColor.text)
                    .multilineTextAlignment(.center)
            }
            Text(message)
                .font(.system(size: compact ? PlatonType.footnote : PlatonType.sub))
                .foregroundStyle(PlatonColor.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 12 : 20)
    }

    /// The icon for the empty state. The verified philosopher
    /// avatar asset (`"philosopher"`, in the asset catalog and
    /// already loaded by the launch screen and the Dashboard
    /// philosopher button) renders as a 64pt circle when the
    /// caller passes that asset name; every other name renders
    /// as an SF Symbol, exactly as this component always has.
    /// No asset name is invented here, and no image file is
    /// added. If the avatar asset ever fails to load at
    /// runtime, the avatar form degrades to the
    /// `person.crop.circle` SF Symbol rather than rendering
    /// nothing.
    private var emptyStateIcon: some View {
        Group {
            if systemImage == "philosopher" {
                if let uiImage = UIImage(named: "philosopher") ?? UIImage(named: "PlatonAvatar") {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(Circle())
                } else {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: compact ? PlatonType.body : PlatonType.title2))
                        .foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: systemImage)
                    // Patch 31 (UN-1e): the 22pt literal is now the
                    // `title2` token (20pt) — assistant-chosen nearest
                    // token; no 22pt token exists.
                    .font(.system(size: compact ? PlatonType.body : PlatonType.title2))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// Patch 100 (beauty #11): the avatar empty-state form. This init
// lives in an extension DELIBERATELY — a custom init inside the
// struct body would suppress the synthesized memberwise init
// that the existing `PlatonEmptyState(message:systemImage:)`
// call sites use. As an extension init, both forms coexist:
// existing call sites are untouched, and new empty states are
// built as `PlatonEmptyState(icon:title:message:)`. `icon` is an
// SF Symbol name, or `"philosopher"` for the verified avatar
// asset (see `emptyStateIcon`). No button: the component
// carries no action, so the 44pt minimum does not apply here;
// callers that need an action place their own button below it.
extension PlatonEmptyState {
    init(icon: String, title: String, message: String) {
        self.message = message
        self.systemImage = icon
        self.title = title
        self.compact = false
    }
}

// MARK: - Completion check (Patch 100 Delta 3, beauty #3)

/// The reference checklist check (v.126 check SVG, 12×12
/// viewBox: M2 6.5 L4.8 9 L10 3), shared so the draw-on
/// moment renders identically everywhere. Previously a
/// private duplicate lived in DashboardView.swift; the one
/// definition is here now.
struct PlatonCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 12
        var path = Path()
        path.move(to: CGPoint(x: 2 * s, y: 6.5 * s))
        path.addLine(to: CGPoint(x: 4.8 * s, y: 9 * s))
        path.addLine(to: CGPoint(x: 10 * s, y: 3 * s))
        return path
    }
}

/// A completion moment (beauty #3): the volt circle with the
/// check drawing itself on, reusing the launch screen's
/// `trim` technique (`LaurelWreathView` in PlatonApp.swift)
/// at small size, on the shared spring, with a light success
/// haptic. Subtle by design — no confetti, no scale bounce.
///
/// Firing rule: the draw + haptic fire only when the view
/// goes from incomplete to complete while mounted, or on
/// appear when `animateOnAppear` is set (the wrap-up page,
/// which mounts at the completion moment). A view that
/// mounts already complete renders complete silently — no
/// haptic for work done in an earlier session. Reduced
/// motion renders the completed state with no draw
/// animation. Defaults reproduce the Dashboard checklist
/// box exactly (29pt circle, 13pt check, 2.4pt stroke).
struct PlatonCompletionCheck: View {
    var isComplete: Bool
    var animateOnAppear: Bool = false
    var diameter: CGFloat = 29
    var checkSize: CGFloat = 13
    var lineWidth: CGFloat = 2.4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawProgress: Double = 0
    @State private var mounted: Bool = false
    @State private var hapticPulse: Int = 0

    var body: some View {
        ZStack {
            Circle()
                .fill(isComplete ? PlatonColor.volt : Color.clear)
            Circle()
                .stroke(isComplete ? PlatonColor.volt : PlatonColor.surface3, lineWidth: 2)
            PlatonCheckmarkShape()
                .trim(from: 0, to: drawProgress)
                .stroke(PlatonColor.voltInk, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                .frame(width: checkSize, height: checkSize)
        }
        .frame(width: diameter, height: diameter)
        .sensoryFeedback(.success, trigger: hapticPulse)
        .onAppear {
            guard !mounted else { return }
            mounted = true
            guard isComplete else { return }
            if animateOnAppear, !reduceMotion {
                withAnimation(PlatonMotion.spring) { drawProgress = 1 }
                hapticPulse += 1
            } else {
                drawProgress = 1
            }
        }
        .onChange(of: isComplete) { _, newValue in
            if newValue {
                if reduceMotion {
                    drawProgress = 1
                } else {
                    drawProgress = 0
                    withAnimation(PlatonMotion.spring) { drawProgress = 1 }
                }
                hapticPulse += 1
            } else {
                drawProgress = 0
            }
        }
    }
}

// MARK: - Shared field variants, switches, segment control, dialogs (Patch 59)
//
// New shared components from the reference §3 values. NONE of them
// is wired to a call site by this patch — Phase 2 workers wire
// call sites. Nothing here changes existing call sites' behavior.

/// `.textin`-style field (reference §3.4, D-38): surface fill, no
/// border, radius 14, 16pt/600 text, padding 13 vertical / 14
/// horizontal, faint placeholder. Single-line input. This is a
/// NEW component; `platonField()` (system `.roundedBorder`) is
/// untouched — migrate call sites per variant, never by
/// restyling the shared style. The `.rcp-name` variant (same +
/// glass-line border, padding 15/16) was NOT built: no §7 item
/// orders it; compose it from this component + a border if a
/// call site needs it.
struct PlatonTextInput: View {
    var placeholder: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .default

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(PlatonColor.muted))
            .font(.system(size: PlatonType.body, weight: .semibold))
            .foregroundStyle(PlatonColor.text)
            .keyboardType(keyboardType)
            .padding(.vertical, 13)
            .padding(.horizontal, 14)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
    }
}

/// `.pinput`-style field (reference §3.4, D-38): surface-2 fill,
/// radius 10, link-colored 16pt/700 centered input, padding
/// 10/4, 84pt total width, tabular numbers. Pair it with
/// `PlatonUnitPill` (`.punit`) for the unit label beside it.
/// The 84pt width is the TOTAL width including padding; pass
/// `width` for the full-width (`.grow`) form.
///
/// Patch 93.2: 1pt `line`-color border, for the same reason as
/// `PlatonUnitPill` — the fill alone vanishes on a white
/// Light-theme sheet, so the amount read as bare blue text
/// with no box. Overlay stroke: no size change, no behaviour
/// change (focus, keyboard, and editing are untouched).
struct PlatonPInput: View {
    var placeholder: String = ""
    @Binding var text: String
    var width: CGFloat = 84
    var keyboardType: UIKeyboardType = .decimalPad

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(PlatonColor.muted))
            .font(.system(size: PlatonType.body, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(PlatonColor.accent)
            .multilineTextAlignment(.center)
            .keyboardType(keyboardType)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .frame(width: width)
            .background(PlatonColor.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusXS)
                    .stroke(PlatonColor.line, lineWidth: 1)
            )
    }
}

/// `.meso-switch` toggle style (reference §3.3, D-43): 46×28,
/// radius 99, surface-3 background + 1px line border; knob 22×22
/// surface-solid at top/left 2px with `0 2px 6px rgba(0,0,0,0.3)`
/// shadow; on-state volt background/border with the knob at left
/// 20px. Knob travel (2 → 20) is the specified positions exactly,
/// not the symmetric inset (which would be 22) — the reference
/// values govern. Apply with `.platonMesoSwitch()` on a `Toggle`.
/// Which rows take this size vs `.pg-switch` is a per-screen
/// mapping Phase 2 confirms from §3.3/§9.2 — do NOT apply one
/// size everywhere.
struct PlatonMesoSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 0) {
            configuration.label
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(configuration.isOn ? PlatonColor.volt : PlatonColor.surface3)
                    .overlay(
                        Capsule()
                            .stroke(configuration.isOn ? PlatonColor.volt : PlatonColor.line, lineWidth: 1)
                    )
                Circle()
                    .fill(PlatonColor.surfaceSolid)
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(0.3), radius: 6, x: 0, y: 2)
                    .padding(.leading, configuration.isOn ? 20 : 2)
            }
            .frame(width: 46, height: 28)
            // Patch 100 Delta 3 (beauty #1/#9): the knob rides
            // the shared spring, and flipping the switch gives
            // the light selection tap. The knob travel stays
            // the reference 2 → 20 positions exactly.
            .animation(PlatonMotion.spring, value: configuration.isOn)
            .sensoryFeedback(.selection, trigger: configuration.isOn)
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.$isOn.wrappedValue.toggle() }
    }
}

/// `.pg-switch` toggle style (reference §3.3, D-43): 52×32,
/// radius 99, surface-3 background (no border); knob 26×26 white
/// at top/left 3px with `0 2px 6px rgba(0,0,0,0.35)` shadow;
/// on-state volt background with the knob at left 23px
/// (52 − 26 − 3). Apply with `.platonPgSwitch()` on a `Toggle`.
/// See `PlatonMesoSwitchStyle` for the per-screen mapping rule.
struct PlatonPgSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 0) {
            configuration.label
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(configuration.isOn ? PlatonColor.volt : PlatonColor.surface3)
                Circle()
                    .fill(Color.white)
                    .frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 2)
                    .padding(.leading, configuration.isOn ? 23 : 3)
            }
            .frame(width: 52, height: 32)
            // Patch 100 Delta 3 (beauty #1/#9): shared spring
            // for the knob, light selection tap on flip. Knob
            // travel stays the reference 3 → 23 positions.
            .animation(PlatonMotion.spring, value: configuration.isOn)
            .sensoryFeedback(.selection, trigger: configuration.isOn)
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.$isOn.wrappedValue.toggle() }
    }
}

extension View {
    /// Apply the `.meso-switch` style (46×28, volt on-state).
    func platonMesoSwitch() -> some View { toggleStyle(PlatonMesoSwitchStyle()) }
    /// Apply the `.pg-switch` style (52×32, volt on-state).
    func platonPgSwitch() -> some View { toggleStyle(PlatonPgSwitchStyle()) }
}

/// `.seg` pill-group control (reference §3.3, D-44): surface-2
/// container, radius 99, 4pt padding, 2pt gap; buttons 14pt/600,
/// padding 7/16, min-height 36, radius 99; active button
/// link-soft-2 fill + link-light text, inactive muted text.
/// The `.exseg` variant (48pt buttons, surface-solid active +
/// shadow) is SEPARATE and was deliberately NOT built here — do
/// not conflate the two. Options size to content (inline-flex);
/// callers that need equal full-width segments own that layout.
struct PlatonSegmentControl<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    init(options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String) {
        self.options = options
        self._selection = selection
        self.title = title
    }

    /// String options use the string itself as the label.
    init(options: [String], selection: Binding<String>) where Value == String {
        self.options = options
        self._selection = selection
        self.title = { $0 }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isActive = selection == option
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        // Patch 73 (SH-05): governing unified `.seg`
                        // rule (L2664): 40pt min-height, 8/16
                        // padding — the 36pt/7pt base rule (L1008)
                        // is superseded (same specificity, later wins).
                        .padding(.vertical, 8)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .background(isActive ? PlatonColor.linkSoft2 : .clear)
                        .foregroundStyle(isActive ? PlatonColor.accent : PlatonColor.muted)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(Capsule())
        // Patch 100 Delta 3 (beauty #9): light selection tap
        // when the active segment changes.
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// `.pop-card` chrome only (reference §3.5, D-45): surface-solid
/// fill, 1px glass-line border, radius 22, padding 22, stretches
/// to the available width capped at 330, shadow
/// `0 24px 60px rgba(0,0,0,0.45)`, `max-height: 84vh` with
/// vertical scroll for tall content (L1739–1743, Patch 67,
/// N-03). Use when a dialog needs a custom header; otherwise
/// use `PlatonPopDialog`, which adds the scrim, centering, and
/// standard header.
struct PlatonPopCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        // Patch 67 (N-03): `.pop-card` (L1739–1743) —
        // `max-height: 84vh; overflow-y: auto`. The GeometryReader
        // measures the dialog container (84% of its height caps
        // the card); the ScrollView scrolls tall content; the
        // fixedSize keeps short content shrink-wrapped instead
        // of stretching the card to the cap. The outer frame
        // centers the card in the container. DEVICE CHECK: the
        // rest-timer dialog's wheel Picker now sits inside a
        // ScrollView — wheel drag feel vs the scroll view, and
        // short-dialog card heights, are device-only.
        GeometryReader { proxy in
            ScrollView {
                content
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 330)
            .frame(maxHeight: proxy.size.height * 0.84)
            .fixedSize(horizontal: false, vertical: true)
            .background(PlatonColor.surfaceSolid)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusRow)
                    .stroke(PlatonColor.glassLine, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 60, x: 0, y: 24)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

/// Centered `.pop` dialog (reference §3.5, D-45): theme-specific
/// scrim background, 24pt outer padding, centered card
/// (`PlatonPopCard`), header row with `.pop-title` (18pt/700,
/// −0.02em tracking, line-height 1.2), `.pop-sub` (muted 14pt,
/// 2pt top margin), and `.pop-x` (32×32 surface-2 circle, muted
/// X). Present as a full-screen overlay (e.g. `.overlay { ... }`
/// at a tab root); the component fills its container.
/// The X glyph is the reference inline SVG: 16×16, stroke 2.4
/// (e.g. L5203/5301/5326/5876; the info pop at L5921 uses a
/// 15×15 SVG — the 16px majority governs). Tapping the scrim
/// dismisses, per the JS backdrop-tap handlers (stype pop
/// L37576, effort pop L37602, rest pop L37653, info pop L42368,
/// weight pop L37489, goal pop L41757): the scrim tap runs the
/// same `onClose` as the X. Pass `dismissOnScrimTap: false` to
/// opt a call site out; no current call site does. The
/// `.pop-start` action button is
/// `PlatonPopStartButtonStyle` (`.platonPopStart()`); content
/// owns the 14pt top margin before it (reference `.pop-start`
/// `margin-top: 14px`).
struct PlatonPopDialog<Content: View>: View {
    var title: String
    var subtitle: String? = nil
    var onClose: () -> Void
    /// Patch 67 (N-02): scrim-tap dismissal opt-out. Defaults to
    /// `true` (dismissible); pass `false` only for a call site
    /// that must not dismiss on scrim tap.
    var dismissOnScrimTap: Bool = true
    let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        onClose: @escaping () -> Void,
        dismissOnScrimTap: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onClose = onClose
        self.dismissOnScrimTap = dismissOnScrimTap
        self.content = content()
    }

    var body: some View {
        ZStack {
            PlatonColor.scrim.ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    if dismissOnScrimTap {
                        onClose()
                    }
                }
            PlatonPopCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: PlatonType.title3, weight: .bold))
                                .tracking(-0.36)
                                .foregroundStyle(PlatonColor.text)
                            if let subtitle {
                                Text(subtitle)
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                        Spacer()
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                // Patch 67 (V-03): 16×16 SVG,
                                // stroke 2.4 (was 14pt semibold).
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                                .frame(width: 32, height: 32)
                                .background(PlatonColor.surfaceSecondary)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close")
                    }
                    content
                }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// `.pop-start` action button (reference §3.5, D-45): full width,
/// radius 99, link-bg gradient + link-ink text, 16pt/700,
/// padding 13, min-height 48. Apply with `.platonPopStart()`.
/// The 14pt top margin is the caller's (content spacing), not
/// part of this style.
struct PlatonPopStartButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .bold))
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(PlatonGradient.primaryButton)
            .foregroundStyle(PlatonColor.buttonInk)
            .clipShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

extension Button {
    @MainActor func platonPopStart() -> some View { buttonStyle(PlatonPopStartButtonStyle()) }
}

/// A bar whose fill is value / top-of-range, plus one contrasting
/// remainder segment. No range-band shading.
struct PlatonBar: View {
    var value: Double
    var topOfRange: Double
    var fillColor: Color
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { geometry in
            let fill = barFill(value: value, topOfRange: topOfRange)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(PlatonColor.remainder)
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(fillColor)
                    .frame(width: max(0, geometry.size.width * CGFloat(fill)))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Date helpers shared by the views

extension Calendar {
    func startOfWeek(for date: Date, weekStart: WeekStart) -> Date {
        var calendar = self
        calendar.firstWeekday = (weekStart == .sunday) ? 1 : 2
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: components) ?? startOfDay(for: date)
    }
}

extension Date {
    func isSameDay(as other: Date) -> Bool {
        Calendar.current.isDate(self, inSameDayAs: other)
    }

    var dayStart: Date { Calendar.current.startOfDay(for: self) }

    var greetingPeriod: String {
        // Reference `updateGreeting` (index.html L6083–6086): h < 12
        // morning, h < 17 afternoon, else evening — 00:00–04:59 is
        // morning (not evening) and 17:00–17:59 is evening (not
        // afternoon). Patch 78 (D-13).
        let hour = Calendar.current.component(.hour, from: self)
        switch hour {
        case 0..<12: return "morning"
        case 12..<17: return "afternoon"
        default: return "evening"
        }
    }
}

extension Double {
    var cleanNumber: String {
        // Non-finite values must never reach Int(...) (which traps
        // on infinity) or format as "nan"/"inf": show the "—"
        // placeholder callers already use for missing values. All
        // call sites interpolate the result into display text or
        // an editable field, where "—" is inert (it parses to nil
        // wherever a field is parsed back). Non-finite stored
        // values cannot arise from UI-validated input in practice;
        // this guard is defence against the trap, not a data path.
        guard isFinite else { return "—" }
        if let whole = Int(exactly: self) { return String(whole) }
        return String(format: "%.1f", self)
    }

    /// Patch 106 (F22): macro displays show whole numbers rounded
    /// UP, never decimals. Display-only: stored values and CSV
    /// keep full precision, and editable field texts keep
    /// `cleanNumber` so a save never writes the rounded value.
    /// Weights, servings, paces, and micronutrients keep
    /// `cleanNumber`. Non-finite values show "—", like
    /// `cleanNumber`; absurd magnitudes fall back to "—" rather
    /// than trapping in Int(...).
    var macroWholeNumber: String {
        guard isFinite else { return "—" }
        let ceiled = ceil(self)
        guard ceiled < Double(Int.max), ceiled > Double(Int.min) else { return "—" }
        return String(Int(ceiled))
    }
}

/// Crash-safe `Int` conversion for display (Patch 93.4): `Int()`
/// TRAPS when a Double is out of range, and amount fields are
/// uncapped plain text, so a very large typed amount (for example
/// 1e20 grams) scaled into a displayed total crashed the render.
/// In-range values are bit-identical to `Int(value.rounded())`;
/// out-of-range values clamp to `Int.max`/`Int.min` instead of
/// trapping, and non-finite values read 0. Use this everywhere a
/// user-scaled value is rendered as an integer.
func cappedInt(_ value: Double) -> Int {
    guard value.isFinite else { return 0 }
    let rounded = value.rounded()
    if let exact = Int(exactly: rounded) { return exact }
    return rounded > 0 ? Int.max : Int.min
}

// MARK: - Shared profile helper

/// Calorie / macro targets from Logic (free functions in the Logic
/// module), from the profile only. Returns nil whenever the profile
/// is incomplete, so views show honest empty states instead of
/// invented targets.
///
/// TDEE follows the delegated blended model: Mifflin-St Jeor BMR x
/// activity-level picker, blended 50/50 with measured activity
/// (logged cardio calories + steps at 0.0004 kcal/step/kg), capped
/// at +/-15%. When no measured data is passed, the picker value is
/// used (the Logic blend falls back to picker-only).
///
/// `weightLbs` is supplied by the caller from logged weigh-ins (see
/// `tdeeWeight`): the weight entered once at profile setup never
/// feeds this math.
enum PlatonTargets {
    static func tdee(
        profile: Profile,
        weightLbs: Double?,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> Double? {
        guard let sex = profile.sex,
              let age = profile.ageYears,
              let height = profile.heightInches,
              let weight = weightLbs else { return nil }
        let bmr = bmrMifflin(sex: sex, ageYears: age, heightInches: height, weightLbs: weight)
        let factor = activityFactor(profile.activityLevel)
        let measured = measuredActivityCalories(
            cardioCaloriesByDay: cardioCaloriesByDay,
            stepsByDay: stepsByDay,
            weightLbs: weight,
            endDate: Date(),
            windowDays: 28
        )
        return blendedTDEE(bmr: bmr, pickerFactor: factor, measured: measured).tdee
    }

    /// User-picked targets win when all four are set (the "Pick my
    /// own" path); otherwise the computed recommendation applies.
    static func calorieCenter(
        profile: Profile,
        weightLbs: Double?,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> Double? {
        if let custom = profile.customCalorieCenter,
           profile.customProteinTop != nil,
           profile.customCarbsTop != nil,
           profile.customFatTop != nil {
            return custom
        }
        guard let tdee = tdee(profile: profile, weightLbs: weightLbs, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay) else { return nil }
        return Double(calorieTargetCenter(tdee: tdee, goal: profile.goal, paceLbsPerWeek: profile.paceLbsPerWeek))
    }

    /// Macro tops = the TOP of each Logic range (the bar rule: 100%
    /// fill is the top of the target range). User-picked tops win
    /// when all four custom values are set.
    static func macroTargets(
        profile: Profile,
        weightLbs: Double?,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> (protein: Double, carbs: Double, fat: Double)? {
        if let protein = profile.customProteinTop,
           let carbs = profile.customCarbsTop,
           let fat = profile.customFatTop,
           profile.customCalorieCenter != nil {
            return (protein: protein, carbs: carbs, fat: fat)
        }
        guard let center = calorieCenter(profile: profile, weightLbs: weightLbs, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay),
              let weight = weightLbs else { return nil }
        let ranges = Platon.macroTargets(calorieCenter: cappedInt(center), weightLbs: weight)
        return (
            protein: Double(ranges.protein.upperBound),
            carbs: Double(ranges.carbs.upperBound),
            fat: Double(ranges.fat.upperBound)
        )
    }

    /// Full macro RANGES (Patch 99, for the Full Breakdown's
    /// low–high display). Nil when the user picked their own
    /// tops: a picked top is a single number, not a range, so
    /// the breakdown falls back to the tops-only display
    /// rather than inventing a low bound. Existing callers of
    /// `macroTargets` are untouched.
    static func macroRanges(
        profile: Profile,
        weightLbs: Double?,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> (protein: ClosedRange<Int>, carbs: ClosedRange<Int>, fat: ClosedRange<Int>)? {
        if profile.customProteinTop != nil,
           profile.customCarbsTop != nil,
           profile.customFatTop != nil,
           profile.customCalorieCenter != nil {
            return nil
        }
        guard let center = calorieCenter(profile: profile, weightLbs: weightLbs, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay),
              let weight = weightLbs else { return nil }
        let ranges = Platon.macroTargets(calorieCenter: cappedInt(center), weightLbs: weight)
        // Patch 108: construct the (protein:carbs:fat:) tuple
        // explicitly — returning the Logic tuple directly
        // triggered an implicit-reordering deprecation warning.
        // Labels stay attached to the same values; no math change.
        return (
            protein: ranges.protein,
            carbs: ranges.carbs,
            fat: ranges.fat
        )
    }
    /// Picker-only recommendation helpers: the computed values from
    /// the profile alone, bypassing the `custom*` override fields
    /// entirely — the same direct computation profile setup uses
    /// (TDEE via Mifflin-St Jeor x activity picker, then
    /// `calorieTargetCenter`, then macro ranges). They return nil
    /// when the profile inputs are incomplete, exactly like that
    /// computation. `calorieCenter`/`macroTargets` above
    /// intentionally keep returning the user's customs first when
    /// all four are set; do not change that behaviour — callers
    /// that need the true recommendation use these helpers.
    static func recommendationCalorieCenter(profile: Profile, weightLbs: Double?) -> Double? {
        guard let tdee = tdee(profile: profile, weightLbs: weightLbs) else { return nil }
        return Double(calorieTargetCenter(tdee: tdee, goal: profile.goal, paceLbsPerWeek: profile.paceLbsPerWeek))
    }

    static func recommendationMacroTargets(profile: Profile, weightLbs: Double?) -> (protein: Double, carbs: Double, fat: Double)? {
        guard let center = recommendationCalorieCenter(profile: profile, weightLbs: weightLbs),
              let weight = weightLbs else { return nil }
        let ranges = Platon.macroTargets(calorieCenter: cappedInt(center), weightLbs: weight)
        return (
            protein: Double(ranges.protein.upperBound),
            carbs: Double(ranges.carbs.upperBound),
            fat: Double(ranges.fat.upperBound)
        )
    }
}

/// Returns the single Profile, inserting a blank one (no personal
/// values) when none exists yet.
@MainActor
func ensureProfile(in context: ModelContext, existing: [Profile]) -> Profile {
    if let profile = existing.first { return profile }
    let profile = Profile()
    context.insert(profile)
    try? context.save()
    return profile
}
