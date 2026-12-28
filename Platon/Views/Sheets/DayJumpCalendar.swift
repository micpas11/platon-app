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

    /// Patch 192 (F137): the popover must open on the viewed
    /// day's month, not today's. Derive the initial visible
    /// month from `selectedDate` here so the first frame is
    /// already correct; `onAppear`/`onChange` below re-sync it
    /// if this view's state survives across presentations or
    /// the viewed day changes while it is open.
    init(selectedDate: Date, allowFutureDays: Bool = false, onSelect: @escaping (Date) -> Void) {
        self.selectedDate = selectedDate
        self.allowFutureDays = allowFutureDays
        self.onSelect = onSelect
        self._visibleMonth = State(initialValue: Self.startOfMonth(for: selectedDate))
    }

    private static func startOfMonth(for date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(from: calendar.dateComponents([.year, .month], from: date))
            ?? calendar.startOfDay(for: date)
    }

    private var calendar: Calendar { Calendar.current }
    private var today: Date { calendar.startOfDay(for: Date()) }

    /// Patch 377: shared formatters (was one per body pass
    /// and one per day cell for the accessibility label).
    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter
    }()
    private static let dayLabelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        return formatter
    }()

    private var monthTitle: String {
        Self.monthFormatter.string(from: visibleMonth)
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
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            HStack {
                Text(monthTitle)
                    .platonFont(PlatonType.body, weight: .bold)
                    .tracking(PlatonType.trackingRow)
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                Button { stepMonth(-1) } label: {
                    Image(systemName: "chevron.left")
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.text)
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Previous month")
                Button { stepMonth(1) } label: {
                    Image(systemName: "chevron.right")
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(canGoForward ? PlatonColor.text : PlatonColor.muted)
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                // Patch 565: press style owns the disabled dim.
                .buttonStyle(PlatonPressOpacityStyle())
                .disabled(!canGoForward)
                .accessibilityLabel("Next month")
            }
            // Patch 282 (D47): weekday header, week-start aware.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PlatonLayout.space2), count: 7), spacing: PlatonLayout.space4) {
                ForEach(0..<7, id: \.self) { offset in
                    Text(calendar.veryShortWeekdaySymbols[(calendar.firstWeekday - 1 + offset) % 7])
                        .platonFont(PlatonType.caption, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PlatonLayout.space2), count: 7), spacing: PlatonLayout.space4) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day)
                    } else {
                        Color.clear.frame(width: 28, height: 28)
                    }
                }
            }
            Text("Tap a day to jump to it.")
                .platonFont(PlatonType.footnote, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
        }
        // Patch 538: popover corner clearance — the month
        // title sat 9.5pt from the popover's rounded corner;
        // side margin + a little extra on top, bottom as was.
        .padding(.horizontal, PlatonLayout.margin)
        .padding(.top, PlatonLayout.space14)
        .padding(.bottom, PlatonLayout.cardPadV)
        // Patch 566 (Apple-feel #15): 300 -> 344 wide, so
        // each of the 7 day columns reaches the 44pt hit
        // width (344 - 24 padding - 12 grid spacing = 308
        // = 7 x 44). The day circles keep their 28pt look;
        // only the popover and the tap columns grow.
        .frame(width: 344)
        // Patch 569 (Apple handling #6): the calendar pages
        // by swipe, not chevrons only — the whole popover
        // tracks the finger on the shared gesture, resisting
        // toward next month at Hydration's current-month
        // clamp. Day taps are untouched (12pt travel,
        // vertical drags rejected).
        .platonDaySwipe(
            canMove: { direction in direction < 0 || canGoForward },
            onMove: { stepMonth($0) }
        )
        .onAppear {
            // Patch 192 (F137): re-sync on every presentation,
            // in case state survived a previous opening on a
            // different viewed day. Month stepping inside the
            // popover only moves `visibleMonth`, never
            // `selectedDate`, so this cannot fight the chevrons.
            visibleMonth = Self.startOfMonth(for: selectedDate)
        }
        .onChange(of: selectedDate) { _, newValue in
            // Patch 192 (F137): keep the visible month in step
            // when the viewed day changes.
            visibleMonth = Self.startOfMonth(for: newValue)
        }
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
                .platonFont(PlatonType.sub, weight: isSelected || isToday ? .bold : .medium)
                .monospacedDigit()
                .foregroundStyle(isSelected ? PlatonColor.buttonInk : (isDisabled ? PlatonColor.faint : PlatonColor.text))
                .frame(width: 28, height: 28)
                .background(isSelected ? PlatonColor.accent : Color.clear, in: Circle())
                // Patch 566 (#15): today's ring hugs the 28pt
                // circle itself (it was overlaid on the
                // 44-tall hit frame, so it drew as an oval).
                .overlay {
                    if isToday, !isSelected {
                        Circle().stroke(PlatonColor.accent, lineWidth: 1.5)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .disabled(isDisabled)
        .accessibilityLabel(dayAccessibilityLabel(day, isToday: isToday, isSelected: isSelected))
    }

    private func dayAccessibilityLabel(_ day: Date, isToday: Bool, isSelected: Bool) -> String {
        var label = Self.dayLabelFormatter.string(from: day)
        if isToday { label += ", today" }
        if isSelected { label += ", selected" }
        return label
    }

    private func stepMonth(_ delta: Int) {
        // Patch 569 (#6): the forward clamp lives here, not
        // only on the chevron's disabled state, so the
        // swipe can never page past it either; one tick
        // when the month actually changes, chevron and
        // swipe alike.
        if delta > 0, !canGoForward { return }
        guard let next = calendar.date(byAdding: .month, value: delta, to: visibleMonth) else { return }
        PlatonHaptics.selection()
        visibleMonth = calendar.startOfDay(for: next)
    }
}
