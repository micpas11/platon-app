import SwiftUI
import SwiftData

/// Cycle tracking: opt-in, off by default, visible only when the
/// profile's sex is female (enforced by the callers in Dashboard and
/// Settings). Discreet mode hides phase detail everywhere.
struct CycleViews: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var cycleStates: [CycleState]
    @Query private var profiles: [Profile]

    @State private var showLogSheet = false

    private var profile: Profile? { profiles.first }
    private var cycleState: CycleState? { cycleStates.first }

    var body: some View {
        PlatonSheet {
            NavigationStack {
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

                    Button("Log period start") { showLogSheet = true }
                        .platonPrimary()

                    if let starts = cycleState?.periodStarts, !starts.isEmpty {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Logged starts")
                                    .font(.system(size: PlatonType.title3, weight: .semibold))
                                ForEach(starts.sorted(by: >), id: \.self) { start in
                                    Text(start, style: .date)
                                        .font(.system(size: PlatonType.body))
                                }
                            }
                        }
                    }
                }
                .padding(PlatonLayout.margin)
            }
            .navigationTitle("Cycle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showLogSheet) {
                CycleLogSheet()
            }
            }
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
                color: .pink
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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var cycleStates: [CycleState]

    @State private var startDate = Date()

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(spacing: PlatonLayout.gap) {
                    DatePicker("Period start", selection: $startDate, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    Button("Save") {
                        let state: CycleState
                        if let existing = cycleStates.first {
                            state = existing
                        } else {
                            state = CycleState()
                            modelContext.insert(state)
                        }
                        var starts = state.periodStarts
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
                .padding(PlatonLayout.margin)
                .navigationTitle("Log period start")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }
}
