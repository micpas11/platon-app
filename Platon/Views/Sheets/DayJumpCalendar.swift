import SwiftUI

/// Patch 106 (F26): the small calendar card shown when the day
/// label ("Today") is tapped on the Hydration and Nutrition tabs.
/// A popover, not a sheet: it floats over the tab, dismisses on a
/// tap outside, and jumps straight to the tapped day. Hydration
/// and Nutrition only — the Dashboard already has its week strip
/// and the Workout tab its own day navigation.
///
/// Rules: the selected day is the accent fill, today gets the
/// accent ring when it is not the selection; chevrons move one
/// month at a time. Whether future days are tappable follows the
/// tab: Hydration's chevrons never go past today, so its popover
/// mutes future days and clamps the visible month at the current
/// month; Nutrition's chevrons reach future days (honestly empty),
/// so its popover lets any day be picked and the month move
/// freely. The popover is 180pt tall so it never covers the whole
/// tab; the calendar column is the compact 7-across grid, not the
/// Dashboard's week strip.
struct DayJumpCalendarPopover: View {
    /// The day the tab is currently showing.
    var selectedDate: Date
    /// Whether days after today are tappable (Nutrition: true —
    /// its chevrons reach future days; Hydration: false).
    var allowFutureDays: Bool = false
    /// Jump to this day (start of day) and dismiss the popover.
    var onSelect: (Date) -> Void

    @State private var visibleMonth: Date = Calendar.current.startOfDay(for: Date())

    private var calendar: Calendar { Calendar.current }
    private var today: Date { calendar.startOfDay(for: Date()) }

    private var monthTitle: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: visibleMonth)
    }

    /// The 42 cells (6 weeks) of the visible month, leading blanks
    /// included, so every month renders the same height.
    private var cells: [Date?] {
        guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: visibleMonth)),
              let range = calendar.range(of: .day, in: .month, for: monthStart) else { return [] }
        let leadingBlanks = calendar.component(.weekday, from: monthStart) - calendar.firstWeekday
        let blanks = Array<Date?>(repeating: nil, count: (leadingBlanks + 7) % 7)
        let days = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: monthStart) }
        return blanks + days
    }

    private var canGoForward: Bool {
        // Nutrition's popover lets the month move freely (its
        // chevrons reach future days); Hydration's clamps at the
        // current month.
        guard !allowFutureDays else { return true }
        guard let next = calendar.date(byAdding: .month, value: 1, to: visibleMonth),
              let nextMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: next)),
              let currentMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) else { return false }
        return nextMonth <= currentMonth
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(monthTitle)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                Button { stepMonth(-1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(PlatonColor.text)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                Button { stepMonth(1) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .foregroundStyle(canGoForward ? PlatonColor.text : PlatonColor.muted)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .disabled(!canGoForward)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day)
                    } else {
                        Color.clear.frame(width: 28, height: 28)
                    }
                }
            }
            Text("Tap a day to jump to it.")
                .font(.system(size: PlatonType.footnote, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        }
        .padding(14)
        .frame(width: 300)
    }

    @ViewBuilder
    private func dayCell(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
        let isToday = calendar.isDate(day, inSameDayAs: today)
        let isFuture = day > today
        let isDisabled = isFuture && !allowFutureDays
        Button {
            guard !isDisabled else { return }
            onSelect(day)
        } label: {
            Text("\(calendar.component(.day, from: day))")
                .font(.system(size: PlatonType.sub, weight: isSelected || isToday ? .bold : .medium))
                .monospacedDigit()
                .foregroundStyle(isSelected ? PlatonColor.buttonInk : (isDisabled ? PlatonColor.muted.opacity(0.5) : PlatonColor.text))
                .frame(width: 28, height: 28)
                .background(isSelected ? PlatonColor.accent : Color.clear, in: Circle())
                .overlay {
                    if isToday, !isSelected {
                        Circle().stroke(PlatonColor.accent, lineWidth: 1.5)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(dayAccessibilityLabel(day, isToday: isToday, isSelected: isSelected))
    }

    private func dayAccessibilityLabel(_ day: Date, isToday: Bool, isSelected: Bool) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        var label = formatter.string(from: day)
        if isToday { label += ", today" }
        if isSelected { label += ", selected" }
        return label
    }

    private func stepMonth(_ delta: Int) {
        guard let next = calendar.date(byAdding: .month, value: delta, to: visibleMonth) else { return }
        visibleMonth = calendar.startOfDay(for: next)
    }
}
