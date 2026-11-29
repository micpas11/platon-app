import SwiftUI
import SwiftData

// MARK: - Type scale (body 16pt base)

enum PlatonType {
    static let hero: CGFloat = 34
    static let title: CGFloat = 26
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
    /// Opaque centred-dialog background.
    static let dialogBg = dynamic(
        light: UIColor(red: 0.910, green: 0.949, blue: 0.988, alpha: 1),
        dark: UIColor(red: 0.149, green: 0.216, blue: 0.302, alpha: 1)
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
    /// Muted grey for secondary chips/labels where a `Color` value
    /// is required (e.g. `PlatonChip` takes a `Color`, so the
    /// `.secondary` foreground style cannot be used there). System
    /// grey, so it adapts to the colour scheme. Added in Patch 22;
    /// no call site was migrated onto it.
    static let muted = Color(.systemGray)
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
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.vertical, 12)
            .background(
                Group {
                    if isPrimary {
                        LinearGradient(
                            colors: [Color(red: 0.290, green: 0.639, blue: 0.910),
                                     Color(red: 0.169, green: 0.486, blue: 0.827)],
                            startPoint: UnitPoint(x: 0, y: 0.2),
                            endPoint: UnitPoint(x: 1, y: 0.8)
                        )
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
        configuration.label
            .font(.system(size: PlatonType.body, weight: .semibold))
            .frame(minHeight: 36)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                Group {
                    if isPrimary {
                        LinearGradient(
                            colors: [Color(red: 0.290, green: 0.639, blue: 0.910),
                                     Color(red: 0.169, green: 0.486, blue: 0.827)],
                            startPoint: UnitPoint(x: 0, y: 0.2),
                            endPoint: UnitPoint(x: 1, y: 0.8)
                        )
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

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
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
                .stroke(Color.white.opacity(0.65), lineWidth: 1)
        )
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
    var onTap: () -> Void
    let trailing: Trailing

    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        isStarred: Bool? = nil,
        onStar: (() -> Void)? = nil,
        showChevron: Bool = false,
        onTap: @escaping () -> Void,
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
        PlatonCard {
            HStack(spacing: 12) {
                if let isStarred, let onStar {
                    Button(action: onStar) {
                        Image(systemName: isStarred ? "star.fill" : "star")
                            .font(.system(size: 20))
                            .foregroundStyle(isStarred ? PlatonColor.amber : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isStarred ? "Unstar \(title)" : "Star \(title)")
                }
                if let systemImage {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(PlatonColor.accent.opacity(0.12))
                            .frame(width: 44, height: 44)
                        Image(systemName: systemImage)
                            .font(.system(size: 20))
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
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
                if showChevron {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

/// Swipe-left-to-reveal row actions. SwiftUI's `.swipeActions` only
/// works inside a `List`; these rows live in a ScrollView, so the
/// stock modifier compiled fine and silently did nothing. This
/// component reproduces the behavior with a drag gesture: drag left
/// to reveal the actions, release past halfway to stay open, tap the
/// row to close it, tap it while closed to run `onTap`.
struct SwipeableRow<Content: View, Actions: View>: View {
    var onTap: () -> Void
    var actionsWidth: CGFloat
    var content: Content
    var actions: Actions

    @State private var restOffset: CGFloat = 0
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

    private var offset: CGFloat {
        min(0, max(-actionsWidth, restOffset + dragTranslation))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            actions
                .frame(width: actionsWidth)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PlatonField())
                .offset(x: offset)
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .updating($dragTranslation) { value, state, _ in
                            state = value.translation.width
                        }
                        .onEnded { value in
                            let total = restOffset + value.translation.width
                            withAnimation(.easeOut(duration: 0.2)) {
                                restOffset = total < -actionsWidth / 2 ? -actionsWidth : 0
                            }
                        }
                )
                .onTapGesture {
                    if restOffset != 0 {
                        withAnimation(.easeOut(duration: 0.2)) {
                            restOffset = 0
                        }
                    } else {
                        onTap()
                    }
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct PlatonEmptyState: View {
    let message: String
    var systemImage: String = "tray"

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 22))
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
    static var platon: Calendar { Calendar.current }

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
