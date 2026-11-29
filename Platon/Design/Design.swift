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

enum PlatonColor {
    /// Gold — the Platon brand accent. (Was Liquid Glass blue; the
    /// shipped app rendered flat blue everywhere, which read as a
    /// stock iOS app instead of Platon.)
    static let accent = Color(red: 0.80, green: 0.62, blue: 0.25)
    static let gold = Color(red: 0.80, green: 0.62, blue: 0.25)
    /// Macro colors: distinct in both light and dark schemes.
    static let protein = Color(red: 0.68, green: 0.60, blue: 0.95) // lavender
    static let carbs = Color(red: 0.30, green: 0.78, blue: 0.66) // mint / teal
    static let fat = Color(red: 0.95, green: 0.45, blue: 0.55) // rose
    static let calories = Color(red: 0.95, green: 0.65, blue: 0.25)
    static let remainder = Color.gray.opacity(0.30)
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

/// The warm field every tab sits on, so the glass cards read as
/// glass. Without it the cards sat on plain white and looked flat
/// gray. Light: warm ivory fading toward pale gold. Dark: deep warm
/// charcoal. Sheets keep their own opaque material and do not use it.
struct PlatonField: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(red: 0.11, green: 0.10, blue: 0.08), Color(red: 0.06, green: 0.05, blue: 0.04)]
                : [Color(red: 0.98, green: 0.96, blue: 0.91), Color(red: 0.93, green: 0.89, blue: 0.79)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

// MARK: - Shared components (one primary + one secondary button everywhere)

struct PlatonCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .shadow(color: Color.black.opacity(0.07), radius: 14, x: 0, y: 5)
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            )
    }
}

struct PlatonButtonStyle: ButtonStyle {
    var isPrimary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: PlatonType.body, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(isPrimary ? PlatonColor.accent : Color.primary.opacity(0.08))
            .foregroundStyle(isPrimary ? Color(red: 0.20, green: 0.15, blue: 0.07) : .primary)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

extension Button {
    func platonPrimary() -> some View { buttonStyle(PlatonButtonStyle(isPrimary: true)) }
    func platonSecondary() -> some View { buttonStyle(PlatonButtonStyle(isPrimary: false)) }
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

/// Opaque sheet background: sheets are never translucent.
struct PlatonSheet<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .background(.regularMaterial)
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
        if self == self.rounded() { return String(Int(self)) }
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

    static func calorieCenter(
        profile: Profile,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> Double? {
        guard let tdee = tdee(profile: profile, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay) else { return nil }
        return Double(calorieTargetCenter(tdee: tdee, goal: profile.goal, paceLbsPerWeek: profile.paceLbsPerWeek))
    }

    /// Macro tops = the TOP of each Logic range (the bar rule: 100%
    /// fill is the top of the target range).
    static func macroTargets(
        profile: Profile,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> (protein: Double, carbs: Double, fat: Double)? {
        guard let center = calorieCenter(profile: profile, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay),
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
