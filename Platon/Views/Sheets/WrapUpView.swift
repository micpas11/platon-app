import SwiftUI

/// Shown when a workout is finished: duration, working volume, PRs,
/// per-exercise comparison with last time, and a trend chart once the
/// same workout has been completed at least 3 times.
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the caller
/// presents this inside its flow's single NavigationStack, so it no
/// longer stacks a sheet over the live-workout flow.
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
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Workout complete")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)

            // `.wrap-stats` (W-48): 3-column grid, gap 10,
            // margin-top 16 (the parent stack's 12 + 4 here);
            // tiles surface/line r18 14/10, values 20/800
            // tabular, labels faint 11/700 0.04em uppercase.
            // The third tile reuses the view's EXISTING
            // `completionCount` value ("Completions"): the
            // third stat's identity has NO reference value, so
            // no new stat is invented — this is flagged
            // prominently in the fix log.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                WrapStatTile(value: durationMinutes.map { "\($0) min" } ?? "—", label: "DURATION")
                // Volume is weight x reps, so the
                // unit is lb x reps, not lb: "lb"
                // alone would read as a weight.
                // Weights are entered in lb
                // throughout the live workout.
                WrapStatTile(value: "\(workingVolume.cleanNumber) lb·reps", label: "VOLUME")
                WrapStatTile(value: "\(completionCount)", label: "COMPLETIONS")
            }
            .padding(.top, 4)

            // PRs as `.wrap-row`s (W-49): gap 10, 13/0
            // padding, top divider on every row; `.wn` name
            // 600 flex 1; `.wrap-pr` badge (3/9, r8, 1.5px
            // amber-65% border, amber 11/800 0.03em); the
            // detail as `.wv2` muted 14/500 tabular. The
            // "Name: detail" split is on the FIRST ": " — the
            // builder's own format (see finish()); a string
            // without ": " renders as name + badge only.
            // The section is plain (no card): the divider rows
            // span the full width, as the reference rule's
            // zero horizontal padding implies. Flagged.
            VStack(alignment: .leading, spacing: 6) {
                Text("Personal records").font(.system(size: PlatonType.title3, weight: .semibold))
                if personalRecords.isEmpty {
                    Text("No new personal records this session.")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(personalRecords, id: \.self) { record in
                            let parts = splitPR(record)
                            VStack(spacing: 0) {
                                Rectangle().fill(PlatonColor.line).frame(height: 1)
                                HStack(spacing: 10) {
                                    Text(parts.name)
                                        .font(.system(size: PlatonType.body, weight: .semibold))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    wrapPRBadge
                                    if !parts.detail.isEmpty {
                                        Text(parts.detail)
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .monospacedDigit()
                                            .foregroundStyle(PlatonColor.muted)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.vertical, 13)
                            }
                        }
                    }
                }
            }

            // Comparison rows (W-50): `.wrap-row` dividers +
            // `.wv2` this-time best (muted 14/500 nowrap
            // tabular) + `.wrap-chg` % change in estimated 1RM
            // (800/14 nowrap tabular; up volt, down amber).
            // The % is computed from the builder's own summary
            // format ("Best last time W lb × R. Best this time
            // W lb × R."); a summary that does not parse falls
            // back to the full text, muted — flagged. The
            // `.new` (link-light) state never arises from these
            // strings (comparisons only exist with a previous
            // best), so it is not rendered.
            VStack(alignment: .leading, spacing: 6) {
                Text("Compared with last time").font(.system(size: PlatonType.title3, weight: .semibold))
                if perExerciseComparison.isEmpty {
                    Text("No previous session of this workout to compare with yet.")
                        .font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                } else {
                    // Indices as identity: the same
                    // exercise can appear twice in one
                    // workout.
                    VStack(spacing: 0) {
                        ForEach(perExerciseComparison.indices, id: \.self) { index in
                            let row = perExerciseComparison[index]
                            VStack(spacing: 0) {
                                Rectangle().fill(PlatonColor.line).frame(height: 1)
                                if let parsed = parsedComparison(row.summary) {
                                    comparisonChangeRow(row: row, parsed: parsed)
                                } else {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.exerciseName).font(.system(size: PlatonType.body, weight: .semibold))
                                        Text(row.summary).font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 13)
                                }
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

            Button("Done") {
                dismiss()
            }
            .platonPrimary()
        }
        .padding(PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Patch 31 (UH-1): the field background (the ScrollView
        // already carried margin + clearance). Done is an in-body
        // primary button (coordinator reconciliation, UH-7/UM-22):
        // the wrap-up's completion action, not sheet chrome — it
        // calls dismiss(), and the caller's explicit onChange path
        // drives QO-or-dismiss. The back chevron pops the same way.
        .background(PlatonField())
        .platonPageTitle(workoutName)
    }

    /// One parsed comparison row (W-50): extracted so the
    /// ViewBuilder branch stays free of local lets.
    private func comparisonChangeRow(row: (exerciseName: String, summary: String), parsed: (prev: (weight: Double, reps: Int), current: (weight: Double, reps: Int))) -> some View {
        let prev1RM = estimated1RM(weight: parsed.prev.weight, reps: parsed.prev.reps)
        let cur1RM = estimated1RM(weight: parsed.current.weight, reps: parsed.current.reps)
        let change = prev1RM > 0 ? (cur1RM - prev1RM) / prev1RM * 100 : 0
        return HStack(spacing: 10) {
            Text(row.exerciseName)
                .font(.system(size: PlatonType.body, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Best this time \(parsed.current.weight.cleanNumber) lb × \(parsed.current.reps)")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
            Text(String(format: "%+.1f%%", change))
                .font(.system(size: PlatonType.sub, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(change >= 0 ? PlatonColor.volt : PlatonColor.effortMax)
                .lineLimit(1)
        }
        .padding(.vertical, 13)
    }

    /// Splits a builder PR string ("Name: detail") on the
    /// first ": ". See the W-49 note in the body.
    private func splitPR(_ record: String) -> (name: String, detail: String) {
        guard let range = record.range(of: ": ") else { return (record, "") }
        return (String(record[..<range.lowerBound]), String(record[range.upperBound...]))
    }

    /// Parses the builder comparison summary
    /// ("Best last time W lb × R. Best this time W lb × R.")
    /// into the two best sets, or nil when the format does
    /// not match (the row falls back to full text).
    private func parsedComparison(_ summary: String) -> (prev: (weight: Double, reps: Int), current: (weight: Double, reps: Int))? {
        let parts = summary.split(separator: ".", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        func best(from part: Substring, prefix: String) -> (Double, Int)? {
            let text = part.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix(prefix) else { return nil }
            let comps = text.dropFirst(prefix.count).split(separator: " ")
            guard comps.count == 4, comps[1] == "lb", comps[2] == "×",
                  let weight = Double(comps[0]), let reps = Int(comps[3]) else { return nil }
            return (weight, reps)
        }
        guard let prev = best(from: parts[0], prefix: "Best last time "),
              let current = best(from: parts[1], prefix: "Best this time ") else { return nil }
        return (prev, current)
    }

    /// `.wrap-pr` badge (W-49): 3/9 padding, r8, 1.5px
    /// amber-65% border, amber 11/800 0.03em. The badge text
    /// "PR" follows the class name; the reference values quote
    /// the geometry, not the text — flagged.
    private var wrapPRBadge: some View {
        Text("PR")
            .font(.system(size: PlatonType.caption, weight: .heavy))
            .tracking(0.33)
            .foregroundStyle(PlatonColor.effortMax)
            .padding(.vertical, 3)
            .padding(.horizontal, 9)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PlatonColor.effortMax.opacity(0.65), lineWidth: 1.5))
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
                    // Bar rule (Patch 28, P-06/D-15): every bar is
                    // a fill plus ONE neutral remainder segment.
                    // The remainder is the full-height track behind
                    // the fill, so a small volume reads as a short
                    // fill in a full track — not as a floating bar.
                    // Height scale and the 6pt minimum are
                    // unchanged from before.
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(PlatonColor.remainder)
                            .frame(width: 22, height: 90)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(PlatonColor.accent)
                            .frame(width: 22, height: max(6, 90 * CGFloat(point.volume / max(maxVolume, 1))))
                    }
                    Text(point.date, format: .dateTime.month(.abbreviated).day())
                        .font(.system(size: PlatonType.micro))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// `.wrap-stat` tile (W-48): surface/line r18, 14/10 padding,
/// centred; `.wv` 20/800 tabular; `.wk2` faint 11/700 0.04em
/// uppercase, 3pt top margin. Local — not `PlatonCard`.
private struct WrapStatTile: View {
    var value: String
    var label: String

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: PlatonType.title2, weight: .heavy))
                .monospacedDigit()
            Text(label)
                .font(.system(size: PlatonType.caption, weight: .bold))
                .tracking(0.44)
                .foregroundStyle(PlatonColor.faint)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(PlatonColor.line, lineWidth: 1))
    }
}
