import SwiftUI
import SwiftData
import UIKit

// MARK: - Type scale (body 16pt base)

enum PlatonType {
    static let hero: CGFloat = 34
    static let title: CGFloat = 26
    static let title2: CGFloat = 20
    static let title3: CGFloat = 18
    static let body: CGFloat = 16
    static let sub: CGFloat = 14
    static let caption: CGFloat = 11
    static let micro: CGFloat = 10
}

// MARK: - Layout

enum PlatonLayout {
    static let margin: CGFloat = 20
    static let gap: CGFloat = 12
    static let bottomClearance: CGFloat = 96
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
    /// Cycle pink: period markers and cycle UI.
    static let cycle = dynamic(
        light: UIColor(red: 0.839, green: 0.271, blue: 0.412, alpha: 1),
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
    /// dark ink in Dark, per the spec).
    static let buttonInk = dynamic(
        light: UIColor(white: 1.0, alpha: 1),
        dark: UIColor(red: 0.031, green: 0.102, blue: 0.180, alpha: 1)
    )
}

/// The ONE primary-button gradient (Patch 31, UM-32): previously
/// the same raw `Color(red:)` literal was duplicated in
/// `PlatonButtonStyle` and `PlatonCompactButtonStyle`. Both styles
/// now use this token, so a gradient change lands in both.
enum PlatonGradient {
    static let primaryButton = LinearGradient(
        colors: [Color(red: 0.290, green: 0.639, blue: 0.910),
                 Color(red: 0.169, green: 0.486, blue: 0.827)],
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
        let sx = rect.width / 22
        let sy = rect.height / 16
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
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
        // 1.3pt as the outline, as a separate subpath.
        path.move(to: pt(9.0, 8.6))
        path.addQuadCurve(to: pt(10.3, 11.3), control: pt(8.9, 10.0))
        return path
    }
}

/// Grid outline for the Dashboard tab button. The SF
/// `square.grid.2x2` symbol at 26pt rendered a 16.0pt glyph
/// against the reference's 15.3x15.3pt grid, so the glyph is
/// drawn by hand: four rounded squares, 6.7pt each, 2.0pt
/// gaps, 1.3pt corner radius. Stroke-only, never filled.
struct GridOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 22
        let sy = rect.height / 16
        func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: rect.minX + x * sx, y: rect.minY + y * sy, width: w * sx, height: h * sy)
        }
        var path = Path()
        path.addRoundedRect(in: rrect(3.3, 0.3, 6.7, 6.7), cornerSize: CGSize(width: 1.3 * sx, height: 1.3 * sy))
        path.addRoundedRect(in: rrect(12.0, 0.3, 6.7, 6.7), cornerSize: CGSize(width: 1.3 * sx, height: 1.3 * sy))
        path.addRoundedRect(in: rrect(3.3, 8.9, 6.7, 6.7), cornerSize: CGSize(width: 1.3 * sx, height: 1.3 * sy))
        path.addRoundedRect(in: rrect(12.0, 8.9, 6.7, 6.7), cornerSize: CGSize(width: 1.3 * sx, height: 1.3 * sy))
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
/// ratio). Stroke-only at the 1.3pt bar language — never
/// filled. Replaces `AppleOutlineShape` (Patch 56); the apple
/// had no other use in the tree.
struct ForkKnifeOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 22
        let sy = rect.height / 16
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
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

/// Dumbbell glyph for the Workout tab button, drawn as a FILLED
/// shape in the shared 22x16pt box. The reference renders the
/// plates solid, not as outlines (Patch 52's stroke-only plates
/// read as two tall "0-0" capsules): a tall inner plate and a
/// shorter outer plate on each side, joined by a thin bar at
/// mid-height. Measured span 16.3x10.0pt. Filled, never
/// stroked — the custom tab bar (`PlatonFloatingTabBar`) fills
/// it directly as a `Shape` view.
struct DumbbellShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 22
        let sy = rect.height / 16
        func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: rect.minX + x * sx, y: rect.minY + y * sy, width: w * sx, height: h * sy)
        }
        var path = Path()
        // Inner plates: tall, 1.3pt wide, 10.0pt tall.
        path.addRoundedRect(in: rrect(5.15, 3.0, 1.3, 10.0), cornerSize: CGSize(width: 0.65 * sx, height: 0.65 * sy))
        path.addRoundedRect(in: rrect(15.55, 3.0, 1.3, 10.0), cornerSize: CGSize(width: 0.65 * sx, height: 0.65 * sy))
        // Outer plates: shorter, 1.0pt wide, 6.0pt tall.
        path.addRoundedRect(in: rrect(2.85, 5.0, 1.0, 6.0), cornerSize: CGSize(width: 0.5 * sx, height: 0.5 * sy))
        path.addRoundedRect(in: rrect(18.15, 5.0, 1.0, 6.0), cornerSize: CGSize(width: 0.5 * sx, height: 0.5 * sy))
        // Bar: inner plate edge to inner plate edge, 0.6pt tall.
        path.addRect(CGRect(x: rect.minX + 6.45 * sx, y: rect.minY + 7.7 * sy, width: 9.1 * sx, height: 0.6 * sy))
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
/// the 1.3pt bar language — never filled. Replaces
/// `ChartShape` (Patch 56); the filled bars had no other use
/// in the tree.
struct LineChartOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 22
        let sy = rect.height / 16
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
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
/// (`PlatonFloatingTabBar` in MainTabView.swift), matching the
/// reference crop: pale glass capsule, white active pill, slate
/// inactive items. Dark mode has NO reference: the bar
/// background, border, and shadow mirror the `PlatonCard`
/// glass tokens, and the pill is white at 0.16 alpha over the
/// glass bar — dark mode as a whole is flagged for a device
/// check. The slate inactive colour and the pill values are
/// carried over from the Patch 48 stock-bar attempt
/// (`PlatonTabBarStyle`, removed with the system bar). The
/// selected colour is the volt token.
enum PlatonFloatingTabBarStyle {
    /// Inactive icon + label colour: slate grey-blue.
    /// Assistant-chosen (no hex specified): light #5C6E82,
    /// dark a lighter slate so it stays readable on the deep
    /// blue field.
    static func inactiveColor(isDark: Bool) -> Color {
        isDark
            ? Color(red: 0.62, green: 0.70, blue: 0.79)
            : Color(red: 0.36, green: 0.43, blue: 0.51)
    }

    /// Active pill fill: the reference pill's sampled colour
    /// (247, 252, 255) in Light — near-white with a faint blue
    /// tint, NOT pure white (the current pure-white pill read
    /// stark against the bar); white at 0.16 alpha in Dark, the
    /// `PlatonCard` border token's dark value, so the pill reads
    /// as glass rather than a white block.
    static func activePillColor(isDark: Bool) -> Color {
        isDark ? Color(white: 1.0, opacity: 0.16) : Color(red: 247 / 255, green: 252 / 255, blue: 1.0)
    }

    /// Bar background: the reference bar's sampled fill, flat and
    /// near-opaque — (229, 246, 255) at every sampled height, no
    /// visible gradient and no field bleed-through. The
    /// translucent white-glass gradient (white 0.52 -> 0.34) let
    /// the blue field show through and read blue-grey (measured
    /// (214-225, 230-237, 243-249) against the field), so Light
    /// is now the flat sampled colour at full opacity. Dark
    /// keeps the translucent glass values (no reference) and is
    /// flagged for a device check.
    static func barBackground(isDark: Bool) -> LinearGradient {
        LinearGradient(
            stops: [
                .init(color: isDark ? Color.white.opacity(0.10) : Color(red: 229 / 255, green: 246 / 255, blue: 1.0), location: 0),
                .init(color: isDark ? Color.white.opacity(0.05) : Color(red: 229 / 255, green: 246 / 255, blue: 1.0), location: 0.55),
                .init(color: isDark ? Color.white.opacity(0.035) : Color(red: 229 / 255, green: 246 / 255, blue: 1.0), location: 1),
            ],
            startPoint: UnitPoint(x: 0.35, y: 0),
            endPoint: UnitPoint(x: 0.65, y: 1)
        )
    }

    /// Bar border: the `PlatonCard` border token.
    static func borderColor(isDark: Bool) -> Color {
        Color.white.opacity(isDark ? 0.16 : 0.65)
    }

    /// Bar shadow: the `PlatonCard` shadow token.
    static func shadowColor(isDark: Bool) -> Color {
        isDark
            ? Color.black.opacity(0.35)
            : Color(red: 0.122, green: 0.306, blue: 0.549).opacity(0.13)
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
                center: .topTrailing,
                startRadius: 0,
                endRadius: 320
            )
            RadialGradient(
                colors: [glowLeft, .clear],
                center: .leading,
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

struct PlatonCard<Content: View>: View {
    let content: Content

    @Environment(\.colorScheme) private var colorScheme

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 28))
            .shadow(color: shadowColor, radius: 17, x: 0, y: 7)
            .overlay(
                RoundedRectangle(cornerRadius: 28)
                    .stroke(borderColor, lineWidth: 1)
            )
    }

    /// Translucent white glass gradient (165deg). The field shows
    /// through the alpha, which is what makes it read as glass.
    private var cardBackground: some View {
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

    private var borderColor: Color {
        Color.white.opacity(colorScheme == .dark ? 0.16 : 0.65)
    }

    private var shadowColor: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.35)
            : Color(red: 0.122, green: 0.306, blue: 0.549).opacity(0.13)
    }
}

struct PlatonButtonStyle: ButtonStyle {
    var isPrimary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .semibold))
            // Patch 28: the label inset lives INSIDE the capsule.
            // This horizontal padding MUST stay before `.frame` /
            // `.background` / `.clipShape`: it insets the label
            // within the full-width capsule (20pt each side, the
            // page-margin token). Before this fix there was no
            // horizontal padding at all, so a leading label and a
            // trailing checkmark sat at the capsule's very edge
            // and were clipped by its curved ends, even though
            // the capsule itself sat inside the page margins.
            // Padding added AFTER `.frame(maxWidth: .infinity)`
            // would instead widen the button past the margins.
            // Callers must not add a second horizontal inset on
            // top of this style (e.g. a local option-row style
            // wrapping `PlatonButtonStyle` adds none of its own).
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.vertical, 12)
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
        configuration.label
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .font(.system(size: PlatonType.body, weight: .semibold))
            .frame(minHeight: 36)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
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
    func platonField() -> some View {
        font(.system(size: PlatonType.body))
            .textFieldStyle(.roundedBorder)
    }
}

struct PlatonChip: View {
    let text: String
    var color: Color = PlatonColor.accent

    var body: some View {
        Text(text)
            .lineLimit(1) // Patch 40: a chip's label never wraps.
            .font(.system(size: PlatonType.caption, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.18))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

struct PlatonSectionHeader: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: PlatonType.title3, weight: .semibold))
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
        }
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

/// Shared sheet chrome: one `NavigationStack` + opaque
/// `PlatonSheet` background + inline title + opaque toolbar, with
/// optional Cancel (leading) and Done/Save (trailing) toolbar
/// buttons. This promotes the four-line chrome every sheet
/// hand-rolls today into one helper so a new sheet cannot omit a
/// piece of it.
///
/// THE ONE PATTERN (Patch 24, menus unification): this scaffold is
/// the ONLY sheet root. A flow has at most one sheet, built with
/// this scaffold; every detail inside that flow is a PUSHED page
/// in the scaffold's single NavigationStack (plain content +
/// `.platonPageTitle(_)`), never a second sheet with its own
/// NavigationStack. Tab roots (Hydration, Nutrition, Dashboard,
/// Workout, Progress) each own one NavigationStack the same way.
/// No new code hand-rolls `PlatonSheet { NavigationStack { ... } }`.
///
/// - `onDismiss` is the dismiss action. Cancel runs `onCancel`
///   when one is given and otherwise falls back to `onDismiss`.
///   Cancel defaults to the "Cancel" label: pass
///   `cancelLabel: nil` for sheets with no Cancel button.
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
                content
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
                    .toolbar {
                        if let cancelLabel {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(cancelLabel) {
                                    (onCancel ?? onDismiss)()
                                }
                            }
                        }
                        if let doneLabel, let onDone {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(doneLabel, action: onDone)
                            }
                        }
                    }
            }
        }
    }
}

/// Pushed-page chrome (Patch 24, the one pattern): the inline
/// title + opaque toolbar every pushed page carries, matching the
/// web build's back-arrow pages. Apply to pushed content only;
/// sheet roots use `PlatonSheetScaffold` instead, which owns the
/// NavigationStack. The toolbar background is the opaque sheet
/// background token, as every hand-rolled page used before.
extension View {
    func platonPageTitle(_ title: String) -> some View {
        self
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    /// The ONE shared pushed-page chrome (Patch 31, UH-1/UH-9):
    /// the Patch 28 Hydration pattern — a `ScrollView` whose content
    /// carries the page margin + 96pt bottom clearance, over the
    /// glass field background. Apply it to the page's bare content
    /// (the `VStack` of cards), NOT to a view that already is a
    /// `ScrollView`: pages that already own a `ScrollView` use the
    /// identical inline pattern instead (`.background(PlatonField())`
    /// on the `ScrollView`, margin + clearance inside it), so no
    /// page ever nests two `ScrollView`s. Apply
    /// `.platonPageTitle(_)` OUTSIDE this modifier (on the result),
    /// and keep sheet chrome (Cancel/Done) out of pushed pages.
    /// Other workers adopt this helper for their pushed pages;
    /// this patch applies it (or the inline pattern) to every
    /// pushed page in the Patch 31 chrome scope.
    func platonPushedPage() -> some View {
        ScrollView {
            self
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .background(PlatonField())
    }
}

/// One shared selectable option row (Patch 31, UM-32): label left,
/// checkmark when selected, tinted fill when selected. Previously
/// a local helper in ProfileSetupView; now the shared component so
/// option rows cannot drift between pages.
struct PlatonOptionRow: View {
    var label: String
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(label)
                    .font(.system(size: PlatonType.body))
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.accent)
                }
            }
        }
        .buttonStyle(PlatonOptionRowStyle(isSelected: isSelected))
        .foregroundStyle(.primary)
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

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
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
            .background(isSelected ? PlatonColor.accent.opacity(0.12) : PlatonColor.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// One shared label/value row (Patch 31, UM-32): the label on the
/// left, caller-supplied trailing content on the right. Replaces
/// the local `recommendedRow` / `customMacroField` / `pickerRow`
/// helpers in ProfileSetup/Settings, which differed only in their
/// trailing content.
struct PlatonLabeledRow<Trailing: View>: View {
    var label: String
    var labelWeight: Font.Weight
    let trailing: Trailing

    init(
        label: String,
        labelWeight: Font.Weight = .regular,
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

/// One shared unit pill (Patch 31, UM-32): the small capsule shown
/// beside a field ("years", "ft", "in", "cm", "lb"/"kg").
/// Previously a local helper in ProfileSetupView.
struct PlatonUnitPill: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: PlatonType.sub, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(PlatonColor.surfaceSecondary)
            .clipShape(Capsule())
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
    /// Magnifier ink. Nil (default) keeps the shared grey used by
    /// food and exercise search; the beverage picker passes the
    /// accent blue, matching the reference's blue magnifier
    /// (Patch 45), without changing any other search field.
    var iconColor: Color? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(iconColor ?? .secondary)
            TextField(placeholder, text: $text)
                .font(.system(size: PlatonType.body))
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
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                // Patch 31 (UN-1f, assistant-chosen): the stroke was
                // hard-coded white in both schemes and read heavier
                // in Dark. Light keeps the white stroke; Dark uses
                // the secondary stroke, which stays visible over the
                // deep-blue field without the white halo.
                .stroke(searchStroke, lineWidth: 1)
        )
    }

    private var searchStroke: Color {
        colorScheme == .dark
            ? Color.secondary.opacity(0.5)
            : Color.white.opacity(0.65)
    }
}

/// The ONE card row (Patch 24): a white-glass `PlatonCard` row
/// with an optional star (favorites), an optional 44pt icon tile,
/// a title + subtitle, and caller-supplied trailing content
/// (value text, a Toggle, or a chevron via `showChevron`).
/// Tapping anywhere except an inner control runs `onTap`.
/// Inner controls (star, Toggle, trailing buttons) are sibling
/// controls inside the card: a tap on one runs that control, not
/// `onTap` — the same control-precedence the old Settings rows
/// relied on for their toggles. That precedence is device-only
/// to confirm for the star/trailing-button rows.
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
        PlatonCard {
            HStack(spacing: 12) {
                if let isStarred, let onStar {
                    Button(action: onStar) {
                        Image(systemName: isStarred ? "star.fill" : "star")
                            .font(.system(size: PlatonType.title2))
                            .foregroundStyle(isStarred ? PlatonColor.amber : .secondary)
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel(isStarred ? "Unstar \(title)" : "Star \(title)")
                }
                if let systemImage {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(PlatonColor.accent.opacity(0.12))
                            .frame(width: 44, height: 44)
                        Image(systemName: systemImage)
                            .font(.system(size: PlatonType.title2))
                            .foregroundStyle(PlatonColor.accent)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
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
                        .font(.system(size: PlatonType.title3))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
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

/// Swipe-left-to-reveal row actions. SwiftUI's `.swipeActions` only
/// works inside a `List`; these rows live in a ScrollView, so the
/// stock modifier compiled fine and silently did nothing. This
/// component reproduces the behavior with a drag gesture: drag left
/// to reveal the actions, release past halfway to stay open, tap the
/// row to close it, tap it while closed to run `onTap`.
///
/// Geometry (Patch 31, UH-2 — rewritten): the content NEVER moves.
/// The actions slide in from the trailing edge OVER the content's
/// trailing area (clipped to the row bounds), tracking the finger
/// via `swipeableRevealedWidth`. The previous implementation offset
/// the content left by up to `actionsWidth` inside the clipped
/// stack, pushing the leading name/serving text off-screen when
/// open. With the content full-width and untranslated, its leading
/// text stays visible at every reveal amount; the actions cover
/// only trailing space (the Nutrition consumer's content ends in
/// a `Spacer`, so nothing readable is covered there). Actions are
/// tappable only when fully open, matching the Hydration local row.
/// No per-row field gradient is painted here (UN-1g): the row sits
/// on its parent's background, so no gradient seam can appear.
struct SwipeableRow<Content: View, Actions: View>: View {
    var onTap: () -> Void
    var actionsWidth: CGFloat
    var content: Content
    var actions: Actions

    @State private var isOpen = false
    @GestureState private var dragTranslation: CGFloat = 0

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
        swipeableRevealedWidth(isOpen: isOpen, dragTranslation: dragTranslation, actionsWidth: actionsWidth)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .onTapGesture {
                    if isOpen {
                        withAnimation(.easeOut(duration: 0.2)) {
                            isOpen = false
                        }
                    } else {
                        onTap()
                    }
                }
            actions
                .frame(width: actionsWidth)
                // Revealed 0: offset by the full actions width, so
                // the actions sit entirely outside the clipped row.
                // Revealed == actionsWidth: offset 0, fully in.
                .offset(x: actionsWidth - revealedWidth)
                .disabled(revealedWidth < actionsWidth)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .gesture(
            DragGesture(minimumDistance: 12)
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation.width
                }
                .onEnded { value in
                    let revealed = swipeableRevealedWidth(
                        isOpen: isOpen,
                        dragTranslation: value.translation.width,
                        actionsWidth: actionsWidth
                    )
                    withAnimation(.easeOut(duration: 0.2)) {
                        isOpen = revealed > actionsWidth / 2
                    }
                }
        )
    }
}

struct PlatonEmptyState: View {
    let message: String
    var systemImage: String = "tray"

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                // Patch 31 (UN-1e): the 22pt literal is now the
                // `title2` token (20pt) — assistant-chosen nearest
                // token; no 22pt token exists.
                .font(.system(size: PlatonType.title2))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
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
        let hour = Calendar.current.component(.hour, from: self)
        switch hour {
        case 5..<12: return "morning"
        case 12..<18: return "afternoon"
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
enum PlatonTargets {
    static func tdee(
        profile: Profile,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> Double? {
        guard let sex = profile.sex,
              let age = profile.ageYears,
              let height = profile.heightInches,
              let weight = profile.weightLbs else { return nil }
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
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> Double? {
        if let custom = profile.customCalorieCenter,
           profile.customProteinTop != nil,
           profile.customCarbsTop != nil,
           profile.customFatTop != nil {
            return custom
        }
        guard let tdee = tdee(profile: profile, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay) else { return nil }
        return Double(calorieTargetCenter(tdee: tdee, goal: profile.goal, paceLbsPerWeek: profile.paceLbsPerWeek))
    }

    /// Macro tops = the TOP of each Logic range (the bar rule: 100%
    /// fill is the top of the target range). User-picked tops win
    /// when all four custom values are set.
    static func macroTargets(
        profile: Profile,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> (protein: Double, carbs: Double, fat: Double)? {
        if let protein = profile.customProteinTop,
           let carbs = profile.customCarbsTop,
           let fat = profile.customFatTop,
           profile.customCalorieCenter != nil {
            return (protein: protein, carbs: carbs, fat: fat)
        }
        guard let center = calorieCenter(profile: profile, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay),
              let weight = profile.weightLbs else { return nil }
        let ranges = Platon.macroTargets(calorieCenter: Int(center.rounded()), weightLbs: weight)
        return (
            protein: Double(ranges.protein.upperBound),
            carbs: Double(ranges.carbs.upperBound),
            fat: Double(ranges.fat.upperBound)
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
    static func recommendationCalorieCenter(profile: Profile) -> Double? {
        guard let tdee = tdee(profile: profile) else { return nil }
        return Double(calorieTargetCenter(tdee: tdee, goal: profile.goal, paceLbsPerWeek: profile.paceLbsPerWeek))
    }

    static func recommendationMacroTargets(profile: Profile) -> (protein: Double, carbs: Double, fat: Double)? {
        guard let center = recommendationCalorieCenter(profile: profile),
              let weight = profile.weightLbs else { return nil }
        let ranges = Platon.macroTargets(calorieCenter: Int(center.rounded()), weightLbs: weight)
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
