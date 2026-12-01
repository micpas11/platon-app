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
    /// Per-exercise volumes (V-54), parallel to
    /// `perExerciseComparison` (same order, same count),
    /// supplied by the caller — this view never recomputes
    /// volumes. Each entry: the current session's counting
    /// volume, the previous session's counting volume (nil
    /// when there is none to compare), and whether the
    /// exercise is new to this workout. The % in each row is
    /// rendered from these values only; an estimated-1RM %
    /// or best-set product would be the wrong quantity.
    var perExerciseVolume: [(vol: Double, prevVol: Double?, isNew: Bool)] = []
    /// Whether any prior completion of this workout exists
    /// (the reference `wrapData.hasPrev`), supplied by the
    /// caller alongside the volumes.
    var hasPreviousCompletion: Bool = true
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
                // `wrapVolText` (JS L37942–37944): rounded,
                // thousands-separated + " lbs" (the unit is
                // `wUnit()` — "lbs", not "lb"). The "lb·reps"
                // unit was invented against that format.
                WrapStatTile(value: workingVolume > 0 ? wrapVolumeText(workingVolume) : "—", label: "VOLUME")
                WrapStatTile(value: "\(completionCount)", label: "COMPLETIONS")
            }
            .padding(.top, 4)

            // Comparison rows (W-50): `.wo-sec` "Exercise by
            // exercise" + the "First completion…" set-note, then
            // `.wrap-row` dividers with the current best as
            // `.wv2` (muted 14/500 tabular), the volume-change
            // slot (V-54, from the caller's per-exercise
            // volumes), and the `.wrap-pr` badge LAST in the
            // row. The % is a % of per-exercise VOLUME only
            // (L37990–37993) — never an estimated-1RM %: the
            // estimated-1RM % this replaced was the wrong
            // quantity, and a best-set product is not volume.
            VStack(alignment: .leading, spacing: 6) {
                Text("Exercise by exercise").font(.system(size: PlatonType.title3, weight: .bold)).tracking(-0.27)
                if perExerciseComparison.isEmpty {
                    Text("First completion of this workout — finish it again to see how each exercise compares.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .lineSpacing(6)
                        .foregroundStyle(PlatonColor.muted)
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
                                    HStack(spacing: 10) {
                                        Text(row.exerciseName)
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        Text("Best this time \(parsed.current.weight.cleanNumber) lb × \(parsed.current.reps)")
                                            .font(.system(size: PlatonType.sub, weight: .medium))
                                            .monospacedDigit()
                                            .foregroundStyle(PlatonColor.muted)
                                            .lineLimit(1)
                                        if index < perExerciseVolume.count {
                                            volumeChangeSlot(for: perExerciseVolume[index])
                                        }
                                        if prExerciseNames.contains(row.exerciseName) {
                                            wrapPRBadge
                                        }
                                    }
                                    .padding(.vertical, 13)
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
        // Patch 31 (UH-1): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper. Done is an in-body primary button
        // (coordinator reconciliation, UH-7/UM-22): the wrap-up's
        // completion action, not sheet chrome — it calls
        // dismiss(), and the caller's explicit onChange path
        // drives QO-or-dismiss. The chrome bar's back circle
        // pops the same way.
        .platonSheetTopChrome(title: workoutName)
    }

    /// Exercise names carrying a PR badge in the
    /// "Exercise by exercise" rows, derived from the caller's
    /// PR strings ("Name: detail" — the split is on the first
    /// ": "). "First logged best" records are NOT PRs in the
    /// reference (JS `pr` needs a previous best to beat), so
    /// they carry no badge. The caller's PR test is
    /// estimated-1RM-based while the JS test beats the previous
    /// best-ever set by weight then reps — a caller-side
    /// difference this view cannot see.
    private var prExerciseNames: Set<String> {
        Set(personalRecords.filter { !$0.contains("first logged best") }.map { splitPR($0).name })
    }

    /// `wrapVolText` (JS L37942–37944): rounded,
    /// thousands-separated, + " lbs". No kg conversion here:
    /// this view has no units input, and weights are entered
    /// in lb throughout the live workout.
    private func wrapVolumeText(_ volume: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en-US")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        formatter.roundingMode = .halfUp
        return (formatter.string(from: NSNumber(value: volume)) ?? "\(Int(volume.rounded()))") + " lbs"
    }

    /// `.wrap-chg` slot (V-54, JS L37988–37994): the volume
    /// change for one "Exercise by exercise" row, from the
    /// caller's per-exercise volumes. Branch order follows
    /// the reference exactly: no previous completion → plain
    /// volume; new exercise → NEW; previous volume > 0 →
    /// the integer % (or "no change vs. last time" at 0%);
    /// otherwise plain volume. `.wrap-chg` is 800/sub
    /// tabular — up volt, down amber, new link-light;
    /// `.wv2` is muted 14/500 tabular. The % uses
    /// JavaScript `Math.round` semantics (half up) via
    /// `floor(x + 0.5)`, and the reference "−" minus sign.
    @ViewBuilder
    private func volumeChangeSlot(for entry: (vol: Double, prevVol: Double?, isNew: Bool)) -> some View {
        if !hasPreviousCompletion {
            Text(wrapVolumeText(entry.vol))
                .font(.system(size: PlatonType.sub, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
        } else if entry.isNew {
            Text("NEW — just added")
                .font(.system(size: PlatonType.sub, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.linkLight)
                .lineLimit(1)
        } else if let prevVol = entry.prevVol, prevVol > 0 {
            let pct = Int(floor((entry.vol / prevVol - 1) * 100 + 0.5))
            if pct == 0 {
                Text("no change vs. last time")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
            } else {
                Text((pct > 0 ? "+" : "−") + "\(abs(pct))%")
                    .font(.system(size: PlatonType.sub, weight: .heavy))
                    .monospacedDigit()
                    .foregroundStyle(pct > 0 ? PlatonColor.volt : PlatonColor.amber)
                    .lineLimit(1)
                Text("volume vs. last time")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
            }
        } else {
            Text(wrapVolumeText(entry.vol))
                .font(.system(size: PlatonType.sub, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
        }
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

    /// `.wrap-pr` badge (W-49, L2889–2891): 3/9 padding,
    /// r8, 1.5px SOLID amber border, amber 11/800 text,
    /// 0.03em tracking. Rendered LAST in each
    /// "Exercise by exercise" row — there is no separate
    /// "Personal records" section in the reference.
    private var wrapPRBadge: some View {
        Text("PR")
            .font(.system(size: PlatonType.caption, weight: .heavy))
            .tracking(0.33)
            .foregroundStyle(PlatonColor.amber)
            .padding(.vertical, 3)
            .padding(.horizontal, 9)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(PlatonColor.amber, lineWidth: 1.5))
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
