import SwiftUI

/// Shown when a workout is finished: duration, working volume, PRs,
/// per-exercise comparison with last time, and a trend chart once the
/// same workout has been completed at least 3 times.
struct WrapUpView: View {
    var workoutName: String
    var durationMinutes: Int?
    var workingVolume: Double
    var personalRecords: [String]
    var perExerciseComparison: [(exerciseName: String, summary: String)]
    var completionCount: Int
    var trendPoints: [(date: Date, volume: Double)]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Workout complete")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)

                    HStack(spacing: PlatonLayout.gap) {
                        PlatonCard {
                            VStack(alignment: .leading) {
                                Text("Duration").font(.system(size: PlatonType.caption)).foregroundStyle(.secondary)
                                Text(durationMinutes.map { "\($0) min" } ?? "—")
                                    .font(.system(size: PlatonType.title2, weight: .semibold))
                            }
                        }
                        PlatonCard {
                            VStack(alignment: .leading) {
                                Text("Working volume").font(.system(size: PlatonType.caption)).foregroundStyle(.secondary)
                                // Volume is weight x reps, so the
                                // unit is lb x reps, not lb: "lb"
                                // alone would read as a weight.
                                // Weights are entered in lb
                                // throughout the live workout.
                                Text("\(workingVolume.cleanNumber) lb·reps")
                                    .font(.system(size: PlatonType.title2, weight: .semibold))
                            }
                        }
                    }

                    PlatonCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Personal records").font(.system(size: PlatonType.title3, weight: .semibold))
                            if personalRecords.isEmpty {
                                Text("No new personal records this session.")
                                    .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                            } else {
                                ForEach(personalRecords, id: \.self) { record in
                                    Label(record, systemImage: "trophy.fill")
                                        .font(.system(size: PlatonType.body))
                                }
                            }
                        }
                    }

                    PlatonCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Compared with last time").font(.system(size: PlatonType.title3, weight: .semibold))
                            if perExerciseComparison.isEmpty {
                                Text("No previous session of this workout to compare with yet.")
                                    .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                            } else {
                                // Indices as identity: the same
                                // exercise can appear twice in one
                                // workout.
                                ForEach(perExerciseComparison.indices, id: \.self) { index in
                                    let row = perExerciseComparison[index]
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.exerciseName).font(.system(size: PlatonType.body, weight: .semibold))
                                        Text(row.summary).font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    PlatonCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Trend").font(.system(size: PlatonType.title3, weight: .semibold))
                            if completionCount < 3 || trendPoints.count < 3 {
                                Text("The trend chart appears after 3 completions of this workout. Completed \(completionCount) time(s) so far.")
                                    .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                            } else {
                                TrendBars(points: trendPoints)
                            }
                        }
                    }

                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
                }
                .navigationTitle(workoutName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }
}

private struct TrendBars: View {
    var points: [(date: Date, volume: Double)]

    var body: some View {
        let maxVolume = points.map(\.volume).max() ?? 1
        HStack(alignment: .bottom, spacing: 8) {
            // Indices as identity: two sessions can share a date.
            ForEach(Array(points.suffix(12).enumerated()), id: \.offset) { _, point in
                VStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(PlatonColor.accent)
                        .frame(width: 22, height: max(6, 90 * CGFloat(point.volume / max(maxVolume, 1))))
                    Text(point.date, format: .dateTime.month(.abbreviated).day())
                        .font(.system(size: PlatonType.micro))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
