import SwiftUI
import SwiftData

/// Cycle tracking: opt-in, off by default, visible only when the
/// profile's sex is female (enforced by the callers in Dashboard and
/// Settings — this view adds no second gate, so it cannot break the
/// Dashboard entry point). Discreet mode hides phase detail
/// everywhere: the phase/prediction cards and the logged-starts
/// list (start dates are phase history) are hidden, while the
/// "Log period start" action stays — logging a start reveals no
/// phase, and hiding the action would strand the user. The first
/// CycleState is created inside CycleLogSheet's Save, so this
/// view can log a first period with no state yet; reaching it the
/// first time needs a Dashboard entry point (see the H-13 seam
/// note in the Patch 20 report).
///
/// Patch 24 (one pattern): the tracking content is
/// `CycleTrackingView` — plain content with no sheet and no
/// NavigationStack, pushed inside the caller's single stack
/// (Dashboard / Settings). `CycleViews` below is only the sheet
/// wrapper (via `PlatonSheetScaffold`, the one sheet root) for
/// callers that still present it modally.
struct CycleViews: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatonSheetScaffold(
            title: "Cycle",
            onDismiss: { dismiss() },
            cancelLabel: nil,
            doneLabel: "Done",
            onDone: { dismiss() }
        ) {
            CycleTrackingView()
        }
    }
}

/// The cycle-tracking page content: pushed, never sheeted. Title
/// and exit chrome come from the caller (push destination title +
/// back chevron, or the `CycleViews` sheet wrapper). The log form
/// (`CycleLogSheet`) stays a sheet: it is the one genuinely modal
/// form in this flow, presented from the pushed page.
struct CycleTrackingView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var cycleStates: [CycleState]
    @Query private var profiles: [Profile]

    @State private var showLogSheet = false
    @State private var editingStart: Date?
    @State private var pendingDeleteStart: Date?

    private var profile: Profile? { profiles.first }
    private var cycleState: CycleState? { cycleStates.first }

    var body: some View {
        ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        if profile?.cycleDiscreetMode == true {
                        Text("Cycle tracking is in discreet mode. Phase details are hidden.")
                            .font(.system(size: PlatonType.body))
                    } else if let starts = cycleState?.periodStarts, !starts.isEmpty {
                        phaseCard(starts: starts)
                        predictionCard(starts: starts)
                    } else {
                        PlatonEmptyState(
                            message: "No period logged yet.",
                            systemImage: "calendar"
                        )
                    }

                    Button("Log period start") {
                        editingStart = nil
                        showLogSheet = true
                    }
                        .platonPrimary()

                    // The logged-starts list is phase history, so it
                    // respects discreet mode like the phase cards
                    // above: hidden while discreet is on. The Log
                    // button above stays — it reveals no phase.
                    // Each logged start can be edited (re-logged
                    // with a corrected date) or deleted: a mistyped
                    // start used to pollute the phase, prediction,
                    // and average permanently, with no correction
                    // path. Deleting asks first. Note: the average
                    // recomputes only while at least two starts
                    // remain (Logic setter rule); deleting down to
                    // one start leaves the previous average in
                    // place — flagged, not fixed here.
                    if profile?.cycleDiscreetMode != true,
                       let starts = cycleState?.periodStarts, !starts.isEmpty {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Logged starts")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                ForEach(starts.sorted(by: >), id: \.self) { start in
                                    HStack {
                                        Text(start, style: .date)
                                            .font(.system(size: PlatonType.body))
                                        Spacer()
                                        Button("Edit") {
                                            editingStart = start
                                            showLogSheet = true
                                        }
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(PlatonColor.accent)
                                        Button("Delete") { pendingDeleteStart = start }
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(PlatonColor.danger)
                                    }
                                }
                                Text("Delete a wrong date, then log the correct one, to fix a mistyped start.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(PlatonLayout.margin)
            }
            .sheet(isPresented: $showLogSheet) {
                CycleLogSheet(initialDate: editingStart ?? Date(), replacingDate: editingStart)
            }
            .alert(
                "Delete this logged start?",
                isPresented: Binding(
                    get: { pendingDeleteStart != nil },
                    set: { if !$0 { pendingDeleteStart = nil } }
                ),
                presenting: pendingDeleteStart
            ) { start in
                Button("Delete", role: .destructive) {
                    if let state = cycleState {
                        state.periodStarts = state.periodStarts.filter { !$0.isSameDay(as: start) }
                        try? modelContext.save()
                    }
                    pendingDeleteStart = nil
                }
                Button("Cancel", role: .cancel) { pendingDeleteStart = nil }
            } message: { start in
                Text("The logged start on \(start.formatted(date: .abbreviated, time: .omitted)) will be removed. This cannot be undone.")
            }
    }

    private func phaseCard(starts: [Date]) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("Current phase")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                if let last = starts.max() {
                    Text(cyclePhaseLabel(lastPeriodStart: last, averageCycleLengthDays: cycleState?.averageCycleLengthDays))
                        .font(.system(size: PlatonType.body))
                }
            }
        }
    }

    private func predictionCard(starts: [Date]) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("Predicted next start")
                    .font(.system(size: PlatonType.title3, weight: .semibold))
                if let next = predictedNextStart(starts: starts) {
                    Text(next, style: .date)
                        .font(.system(size: PlatonType.body))
                } else {
                    Text("Not enough logged starts to predict yet. Log at least two period starts.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Small pill shown on the Dashboard only when sex == female,
/// cycle tracking is enabled, a period is logged, and discreet
/// mode is off. Callers must check the gate before presenting it.
struct CyclePhasePill: View {
    var profile: Profile
    var cycleState: CycleState?

    var body: some View {
        if profile.sex == .female,
           profile.cycleTrackingEnabled,
           !profile.cycleDiscreetMode,
           let starts = cycleState?.periodStarts,
           let last = starts.max() {
            PlatonChip(
                text: cyclePhaseLabel(lastPeriodStart: last, averageCycleLengthDays: cycleState?.averageCycleLengthDays),
                color: PlatonColor.cycle
            )
        }
    }
}

/// Human-readable cycle phase from Logic's phaseForCycle.
/// Returns "—" when Logic returns nil (no valid phase for today).
func cyclePhaseLabel(lastPeriodStart: Date, averageCycleLengthDays: Int?) -> String {
    guard let result = phaseForCycle(
        lastPeriodStart: lastPeriodStart,
        averageCycleLengthDays: averageCycleLengthDays,
        today: Date()
    ) else { return "—" }
    return "\(result.phase.rawValue.capitalized) · day \(result.cycleDay)"
}

private struct CycleLogSheet: View {
    /// The date to edit, or nil when logging a new start. When set,
    /// the picker opens on that date and saving replaces it instead
    /// of adding a second start for the same period.
    var initialDate: Date = Date()
    var replacingDate: Date?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var cycleStates: [CycleState]

    @State private var startDate = Date()
    @State private var futureError: String?

    var body: some View {
        PlatonSheetScaffold(
            title: replacingDate == nil ? "Log period start" : "Edit period start",
            onDismiss: { dismiss() }
        ) {
            VStack(spacing: PlatonLayout.gap) {
                    // Future dates are rejected: a future start made
                    // the phase read "—" and skewed the prediction
                    // and average. The picker is bounded at today
                    // and the Save guard below is the second line of
                    // defence, with an honest message (never silent).
                    DatePicker("Period start", selection: $startDate, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    if let futureError {
                        Text(futureError)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.danger)
                    }
                    Button("Save") {
                        guard startDate.dayStart <= Date().dayStart else {
                            futureError = "A period start cannot be in the future. Pick today or an earlier date."
                            return
                        }
                        let state: CycleState
                        if let existing = cycleStates.first {
                            state = existing
                        } else {
                            state = CycleState()
                            modelContext.insert(state)
                        }
                        var starts = state.periodStarts
                        if let replacingDate {
                            starts.removeAll { $0.isSameDay(as: replacingDate) }
                        }
                        if !starts.contains(where: { $0.isSameDay(as: startDate) }) {
                            starts.append(startDate.dayStart)
                        }
                        state.periodStarts = starts
                        try? modelContext.save()
                        dismiss()
                    }
                    .platonPrimary()
                    Spacer()
                }
                .onAppear { startDate = initialDate }
                .padding(PlatonLayout.margin)
        }
    }
}
