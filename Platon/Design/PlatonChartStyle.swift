import SwiftUI
import Charts
import Accessibility // Patch 566: AXChartDescriptor for VoiceOver chart exploration
import UIKit // Patch 565: Reduce Motion check for the chart animation

// MARK: - Patch 262: one shared chart style (gold rule)
//
// Charts review Dec 16, 2026: the three Swift Charts surfaces each
// spoke their own dialect (gridline weight, axis labels, point
// symbols on every datum, no line hierarchy). This file is the ONE
// chart style every chart adopts: shared axis chrome, line widths
// (primary 2.5 / secondary 1.5), point policy (endpoints +
// selection only — raw observations may draw as small faint dots),
// one callout card, one animation for range/metric changes.
// Animation attaches to the Chart itself, never its container
// (ghost-transition lessons, Patches 252/257/259).

enum PlatonChartStyle {
    /// The series that matters (trend, exercise progression).
    static let primaryLineWidth: CGFloat = 2.5
    /// Supporting series (DEXA fat line beside lean).
    static let secondaryLineWidth: CGFloat = 1.5
    /// Hairline gridlines, one weight everywhere.
    static let gridLineWidth: CGFloat = 0.5
    /// Raw-observation dots (weigh-ins): small and faint.
    static let rawDotSize: CGFloat = 18
    /// Endpoint dots on the primary line.
    static let endpointDotSize: CGFloat = 36
    /// The scrub selection dot.
    static let selectionDotSize: CGFloat = 72
    /// Range/metric change animation, chart-scoped only.
    /// Patch 565 (Apple-feel #11): Reduce Motion cuts the
    /// morph — the new range/metric simply appears, the
    /// way Apple's charts behave with the setting on.
    static var animation: Animation? {
        UIAccessibility.isReduceMotionEnabled
            ? nil
            : .easeInOut(duration: 0.35)
    }

    /// Soft area gradient under a primary line, in the line's own
    /// color family (token color at fixed alphas — no per-chart
    /// retuning).
    static func areaGradient(_ color: Color) -> LinearGradient {
        LinearGradient(
            colors: [color.opacity(0.28), color.opacity(0.04)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

extension View {
    /// Shared Y axis: leading footnote muted labels, hairline
    /// gridlines in the `line` token. Pass `format` for grouped /
    /// clean-number labels; nil keeps Charts' default label.
    func platonChartYAxis(
        format: ((Double) -> String)? = nil,
        desiredCount: Int? = nil,
        position: AxisMarkPosition = .leading
    ) -> some View {
        chartYAxis {
            AxisMarks(
                position: position,
                values: desiredCount.map { .automatic(desiredCount: $0) } ?? .automatic
            ) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: PlatonChartStyle.gridLineWidth))
                    .foregroundStyle(PlatonColor.line)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(format?(number) ?? number.cleanNumber)
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
            }
        }
    }

    /// Shared X axis: footnote muted labels, no gridlines (the
    /// Y gridlines already carry the reading guide).
    func platonChartXAxis(desiredCount: Int? = nil) -> some View {
        chartXAxis {
            AxisMarks(values: desiredCount.map { .automatic(desiredCount: $0) } ?? .automatic) { _ in
                // Patch 560.1: `AxisValueLabel` is an axis
                // mark, not a View, so the View-only
                // `platonFont` cannot attach to it. The
                // default label keeps Charts' own date
                // formatting; only the font is stated, at
                // the same locked footnote size.
                AxisValueLabel()
                    .font(.system(size: PlatonType.footnote, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
            }
        }
    }

    /// Patch 316: X axis pinned to explicit dates (the weight
    /// chart passes evenly spaced weigh-in dates including the
    /// first and the latest, so the newest reading is always
    /// labelled instead of falling between automatic ticks).
    func platonChartXAxis(dates: [Date], longRange: Bool = false, monthOnly: Bool = false) -> some View {
        chartXAxis {
            AxisMarks(values: dates) { value in
                // Patch 560.1: the label text is a real
                // `Text` inside the mark (the Y-axis form),
                // so `platonFont` and Dynamic Type apply;
                // the date formats are unchanged.
                // Patch 611: monthOnly (weight 6mo) labels
                // each month by name alone at the locked
                // caption size, so six of them fit across
                // the card without crowding.
                AxisValueLabel(centered: true) {
                    if let date = value.as(Date.self) {
                        Text(date, format: monthOnly
                            ? .dateTime.month(.abbreviated)
                            : longRange
                            ? .dateTime.month(.abbreviated).year(.twoDigits)
                            : .dateTime.month(.abbreviated).day())
                            .platonFont(monthOnly ? PlatonType.caption : PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
            }
        }
    }

    /// X axis with one narrow weekday initial per day (macro and
    /// step bars): S M T W T F S, footnote muted.
    func platonChartWeekdayAxis() -> some View {
        chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 1)) { value in
                AxisValueLabel(centered: true) {
                    if let date = value.as(Date.self) {
                        Text(date, format: .dateTime.weekday(.narrow))
                            .platonFont(PlatonType.footnote, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
            }
        }
    }

    /// X axis with abbreviated month labels on a monthly stride
    /// (exercise / DEXA long ranges).
    func platonChartMonthAxis() -> some View {
        chartXAxis {
            AxisMarks(values: .stride(by: .month, count: 1)) { value in
                AxisValueLabel(centered: true) {
                    if let date = value.as(Date.self) {
                        Text(date, format: .dateTime.month(.abbreviated))
                            .platonFont(PlatonType.footnote, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
            }
        }
    }

    /// Patch 532: Stocks/Health-style chart scrubbing, the ONE
    /// scrub behaviour every chart shares (gold rule). The
    /// Patch 262 `chartXSelection` already moves the selection
    /// with the finger and each chart snaps it to its nearest
    /// plotted point (rule + dot + `PlatonChartCallout`); what
    /// it never did was let go — the callout stayed pinned
    /// after the finger lifted, and crossing a point was
    /// silent. This wrapper adds exactly those two behaviours
    /// and changes nothing else:
    ///
    /// - Release snaps back: a simultaneous zero-distance drag
    ///   watches the same touch and clears the selection when
    ///   it ends, so the chart returns to its default reading.
    ///   Simultaneous, never exclusive: it cannot trap the
    ///   page scroll, block a tap, or fight the range segment
    ///   below the chart — the scroll view and
    ///   `chartXSelection` keep owning the touch exactly as
    ///   before, this only hears the lift. A plain tap now
    ///   flashes the callout and clears on release instead of
    ///   pinning it (the Stocks pattern).
    /// - Haptic tick per point: `tick` is the snapped point's
    ///   date (nil when nothing is selected); the selection
    ///   haptic fires only when the snapped point actually
    ///   changes to a new point — never continuously as the
    ///   raw touch date slides, and not on release. Same
    ///   `.selection` feedback as the tape ruler and segment
    ///   controls.
    ///
    /// No animation is added, so Reduce Motion needs no gate:
    /// the callout follows the finger 1:1 and disappears the
    /// instant the finger lifts, with no travel or bounce.
    func platonChartScrub(selection: Binding<Date?>, tick: Date?) -> some View {
        modifier(PlatonChartScrubModifier(selection: selection, tick: tick))
    }
}

/// Patch 571 (Apple handling #22): direction lock for
/// the shared scrub. A vertical scroll that starts on a
/// chart used to keep selecting and ticking as it went —
/// `chartXSelection` follows the finger's x no matter
/// which way the touch is travelling. Now the first
/// ~10pt of travel decides, Stocks/Health style: mostly
/// horizontal locks the scrub for the whole touch;
/// mostly vertical hands the touch to the page scroll —
/// the selection clears, ticks stop, and the pager post
/// never fires. A tap (no travel) still flashes the
/// callout and clears on release, as Patch 532 shipped.
private struct PlatonChartScrubModifier: ViewModifier {
    var selection: Binding<Date?>
    var tick: Date?

    private enum Lock {
        case undecided
        case scrubbing
        case scrolling
    }
    @State private var lock: Lock = .undecided
    /// Resets even when the system cancels the touch
    /// (onEnded alone does not arrive then), so a
    /// cancelled scroll can never leave the next scrub
    /// locked out.
    @GestureState private var touchActive = false

    func body(content: Content) -> some View {
        content
            .chartXSelection(value: selection)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .updating($touchActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        let dx = abs(value.translation.width)
                        let dy = abs(value.translation.height)
                        switch lock {
                        case .undecided:
                            if max(dx, dy) > 10 {
                                if dy > dx {
                                    // Vertical wins: page
                                    // scroll owns this
                                    // touch from here.
                                    lock = .scrolling
                                    selection.wrappedValue = nil
                                } else {
                                    lock = .scrubbing
                                }
                            } else if dx > 4, dx > dy {
                                // Patch 569 (#6): a
                                // horizontal scrub owns
                                // the touch — an enclosing
                                // week/day pager stands
                                // down. Posted past 4pt,
                                // before the pager's 12pt
                                // start.
                                NotificationCenter.default.post(
                                    name: .platonInnerHorizontalDragged,
                                    object: nil)
                            }
                        case .scrubbing:
                            break
                        case .scrolling:
                            // chartXSelection keeps
                            // re-selecting under the
                            // scrolling finger; keep
                            // clearing so no callout
                            // rides the scroll.
                            if selection.wrappedValue != nil {
                                selection.wrappedValue = nil
                            }
                        }
                    }
                    .onEnded { _ in
                        selection.wrappedValue = nil
                        lock = .undecided
                    }
            )
            .onChange(of: touchActive) { _, active in
                if !active {
                    lock = .undecided
                    selection.wrappedValue = nil
                }
            }
            // No ticks once the scroll has won the touch.
            .sensoryFeedback(
                .selection,
                trigger: lock == .scrolling ? nil : tick
            ) { oldTick, newTick in
                newTick != nil && oldTick != newTick
            }
    }
}

/// Patch 566 (Apple-feel #16): VoiceOver chart exploration.
/// None of the six charts carried an `AXChartDescriptor`,
/// so a VoiceOver user got the surrounding text but could
/// not explore the data the way Apple's Health/Stocks
/// charts allow (swipe through points, hear the trend
/// summary). This is the ONE descriptor every chart now
/// supplies: categorical x (the date labels already on
/// the axis), numeric y, one entry per plotted series —
/// the same series the marks draw, no second data path.
/// `summary` is one plain sentence (latest value / range),
/// built by the caller from the same numbers its header
/// already shows.
struct PlatonChartDescriptor: AXChartDescriptorRepresentable {
    struct Series {
        var name: String
        var points: [(label: String, value: Double)]
    }

    var title: String
    var summary: String
    var yAxisTitle: String
    var series: [Series]

    func makeChartDescriptor() -> AXChartDescriptor {
        var categories: [String] = []
        for entry in series {
            for point in entry.points where !categories.contains(point.label) {
                categories.append(point.label)
            }
        }
        let values = series.flatMap { $0.points.map(\.value) }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let pad = max((high - low) * 0.1, 0.5)
        let yAxis = AXNumericDataAxisDescriptor(
            title: yAxisTitle,
            range: (low - pad)...(high + pad),
            gridlinePositions: []
        ) { value in
            value == value.rounded()
                ? String(format: "%.0f", value)
                : String(format: "%.1f", value)
        }
        let xAxis = AXCategoricalDataAxisDescriptor(
            title: "",
            categoryOrder: categories)
        return AXChartDescriptor(
            title: title,
            summary: summary,
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: series.map { entry in
                AXDataSeriesDescriptor(
                    name: entry.name,
                    isContinuous: false,
                    dataPoints: entry.points.map {
                        AXDataPoint(x: $0.label, y: $0.value)
                    })
            })
    }
}

extension View {
    /// Patch 566 (#16): attach the shared VoiceOver chart
    /// descriptor (see `PlatonChartDescriptor`).
    func platonChartAccessibility(
        title: String,
        summary: String,
        yAxisTitle: String,
        series: [PlatonChartDescriptor.Series]
    ) -> some View {
        accessibilityChartDescriptor(
            PlatonChartDescriptor(
                title: title, summary: summary,
                yAxisTitle: yAxisTitle, series: series))
    }
}

/// One row of a chart callout: color dot, label, value.
struct PlatonChartCalloutRow: Identifiable {
    let id = UUID()
    var color: Color
    var label: String
    var value: String
}

/// The ONE scrub callout card: date/title line, optional detail
/// line (bucket note, target state), then dot/label/value rows.
/// Callers position it toward the scrub side (leading/trailing)
/// so it follows the touch instead of pinning one corner.
struct PlatonChartCallout: View {
    var title: String
    var detail: String? = nil
    var rows: [PlatonChartCalloutRow]

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space2) {
            Text(title)
                .platonFont(PlatonType.footnote, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
                .padding(.bottom, detail == nil ? 4 : 1)
            if let detail {
                Text(detail)
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.bottom, PlatonLayout.space4)
            }
            ForEach(rows) { row in
                HStack(spacing: PlatonLayout.space7) {
                    Circle()
                        .fill(row.color)
                        .frame(width: 8, height: 8)
                    Text(row.label)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                    Spacer()
                    Text(row.value)
                        .platonFont(PlatonType.sub, weight: .bold)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, PlatonLayout.space9)
        .padding(.horizontal, PlatonLayout.margin)
        .frame(minWidth: 182, alignment: .leading)
        .background(PlatonColor.surfaceSolid)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                .stroke(PlatonColor.glassLine, lineWidth: 1)
        )
        .platonShadow(.menu)
    }
}
