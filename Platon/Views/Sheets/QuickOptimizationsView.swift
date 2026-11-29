import SwiftUI

struct OptimizationRow: Identifiable {
    let id = UUID()
    let exerciseId: String
    let exerciseName: String
    let suggestion: String
}

/// Shown on every 4th completion of a workout. Nothing changes
/// without confirmation: each suggestion needs Confirm, or
/// "Keep as is" leaves the exercise untouched.
struct QuickOptimizationsView: View {
    var workoutName: String
    var rows: [OptimizationRow]
    var onDecision: (OptimizationRow, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var decided: Set<UUID> = []

    var body: some View {
        PlatonSheet {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("Quick optimizations")
                        .font(.system(size: PlatonType.title2, weight: .semibold))
                    Text("Suggestions for \(workoutName). Nothing changes unless you confirm it.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)

                    if rows.isEmpty {
                        PlatonEmptyState(message: "No optimizations to suggest right now.", systemImage: "checkmark.circle")
                    } else {
                        ForEach(rows) { row in
                            PlatonCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(row.exerciseName)
                                        .font(.system(size: PlatonType.title3, weight: .semibold))
                                    Text(row.suggestion)
                                        .font(.system(size: PlatonType.body))
                                    if decided.contains(row.id) {
                                        Text("Decision recorded.")
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(.secondary)
                                    } else {
                                        HStack(spacing: PlatonLayout.gap) {
                                            Button("Confirm") {
                                                onDecision(row, true)
                                                decided.insert(row.id)
                                            }
                                            .buttonStyle(PlatonButtonStyle(isPrimary: true))
                                            Button("Keep as is") {
                                                onDecision(row, false)
                                                decided.insert(row.id)
                                            }
                                            .buttonStyle(PlatonButtonStyle(isPrimary: false))
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Button("Done") { dismiss() }
                        .platonPrimary()
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
        }
    }
}
