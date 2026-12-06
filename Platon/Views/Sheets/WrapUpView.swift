import SwiftUI

/// One "Exercise by exercise" row, in the reference `buildWrapData`
/// shape (index.html L37888–L37933): EVERY exercise with counting
/// (Working + Drop, checked-off) sets — including exercises that
/// are new to this workout or have no previous completion to
/// compare against. The legacy `perExerciseComparison` /
/// `perExerciseVolume` pair drops those rows (the caller only
/// builds them when a previous best exists), so when `rows` is
/// supplied it is the authoritative row source and the legacy
/// pair is ignored for row rendering.
struct WrapUpExerciseRow: Equatable {
    var exerciseName: String
    var volume: Double
    var previousVolume: Double?
    var isNew: Bool
    var hasPR: Bool
}

/// Shown when a workout is finished: duration, working volume,
/// PRs, per-exercise comparison with last time, and a trend chart
/// once the same workout has been completed at least 3 times.
///
/// Rebuilt per the reference `openWrapUp` (index.html L37961–
/// L38005) and `buildWrapData` (L37888–L37933): `.dname` workout
/// name + `.dbrand` date label as the header; 3 stats (Duration /
/// Volume lifted / PR count); the warmup/light exclusion note;
/// the empty-exercises notes; "Exercise by exercise" only when
/// exercises exist; rows with name + change slot + PR badge
/// only; the trend as an SVG line chart. The in-content header
/// is the `.dname`/`.dbrand` block — the chrome title stays the
/// workout name (see the `platonSheetTopChrome` call below).
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the caller
/// presents this inside its flow's single NavigationStack, so it no
/// longer stacks a sheet over the live-workout flow.
///
/// FLAGGED — caller wiring (Patch 84, coordinator): DONE.
/// `finish()` in `LiveWorkoutView` now passes `rows`,
/// `excludedWarmupSets` / `excludedDeloadSets`,
/// `anyLoggedSets`, `prCount`, and `workoutDate`, so the
/// empty-exercises branch and the first-completion note
/// resolve from the reference-faithful data.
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
    /// The workout's date, for the `.dbrand` date label
    /// (reference `dateLabelFor`, L36457: "Mon D, YYYY").
    /// Nil omits the label — FLAGGED: the reference always
    /// has a date; the caller must pass it.
    var workoutDate: Date? = nil
    /// Checked-off Warmup sets excluded from the working
    /// volume (reference `wrapData.exclWarm`, L37971–L37976).
    var excludedWarmupSets: Int = 0
    /// Checked-off Light / Deload sets excluded from the
    /// working volume (reference `wrapData.exclDel`).
    var excludedDeloadSets: Int = 0
    /// Whether ANY set was checked off in this session
    /// (reference `wrapData.anyLogged`, L37898–L37900: any
    /// done set, even one that turns out to be warmup/deload
    /// only). Selects the empty-exercises note variant. Nil
    /// (unwired caller) reads as the no-sets variant.
    var anyLoggedSets: Bool? = nil
    /// The reference `wrapData.prCount` (L37909–L37910):
    /// exercises whose best set beat the previous best-ever
    /// set. Nil falls back to counting `personalRecords`
    /// entries that are not "first logged best" records (the
    /// reference PR test needs a previous best to beat, so
    /// first-logged-best records are not PRs).
    var prCount: Int? = nil
    /// Reference-faithful row source (see
    /// `WrapUpExerciseRow`). Nil renders from the legacy pair.
    var rows: [WrapUpExerciseRow]? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Patch 100 Delta 3 (beauty #3): the
                    // completion moment — the check draws itself
                    // on with the launch screen's trim technique
                    // + a light success haptic when this page
                    // mounts at the finish. The removed
                    // "Workout complete" eyebrow stays removed;
                    // the check carries the moment, and the name
                    // keeps its leading alignment (top padding
                    // 18 → 8 so the header does not drop a full
                    // extra row).
                    PlatonCompletionCheck(isComplete: true, animateOnAppear: true, diameter: 44, checkSize: 20, lineWidth: 3)
                        .padding(.top, 18)
                    // `.dname` (L900–901): display font 20/700,
                    // −0.02em, line-height 1.2; the inline
                    // `margin-top:18px` in `openWrapUp` (L37964)
                    // overrides the base 22px top margin.
                    // The "Workout complete" eyebrow is REMOVED:
                    // the reference header is the name + date.
                    Text(workoutName)
                        .font(.system(size: PlatonType.title2, weight: .bold))
                        .tracking(-0.4)
                        .padding(.top, 8)
                    // `.dbrand` (L901): muted 16/500,
                    // margin-top 4.
                    if let dateLabel {
                        Text(dateLabel)
                            .font(.system(size: PlatonType.body, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.top, 4)
                    }

                    // `.wrap-stats` (L2878–2881): 3-column grid,
                    // gap 10, margin-top 16; tiles surface/line
                    // r18 14/10, values 20/800 tabular, labels
                    // faint 11/700 0.04em uppercase (see
                    // `WrapStatTile` — geometry VERIFIED, kept).
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        // Duration (L37963): `d._durationMins ?
                        // "N min" : "Under a minute"`. No "—"
                        // fallback: nil or 0 reads "Under a
                        // minute".
                        WrapStatTile(value: durationText, label: "DURATION")
                        // Volume (L37968): `totalVol > 0 ?
                        // wrapVolText : "—"` — the "—" REMAINS
                        // for zero volume; it is the reference
                        // value here, not the duration fallback.
                        WrapStatTile(value: workingVolume > 0 ? wrapVolumeText(workingVolume) : "—", label: "VOLUME LIFTED")
                        // PR count (L37969): `prCount`, label
                        // "PR" for exactly 1, "PRs" otherwise.
                        // The invented COMPLETIONS third stat is
                        // REMOVED.
                        WrapStatTile(value: "\(prCountValue)", label: prCountValue == 1 ? "PR" : "PRs")
                    }
                    .padding(.top, 16)

                    // Warmup/light exclusion note (L37971–
                    // L37977, v.124): rendered only when such
                    // sets exist; `.set-note` with inline
                    // margin-top 12.
                    if let exclusionNote {
                        setNote(exclusionNote)
                            .padding(.top, 12)
                    }

                    if hasCountingExercises {
                        // `.wo-sec` (L1311): display font 18/700,
                        // −0.015em, margin 26/0/14. Shown ONLY
                        // when exercises exist.
                        Text("Exercise by exercise")
                            .font(.system(size: PlatonType.title3, weight: .bold))
                            .tracking(-0.27)
                            .padding(.top, 26)
                            .padding(.bottom, 14)
                        // First-completion note (L37984): ONLY
                        // when exercises exist AND there is no
                        // previous completion (`!hasPrev`).
                        if !hasPreviousCompletion {
                            setNote("First completion of this workout — finish it again to see how each exercise compares.")
                                .padding(.bottom, 14)
                        }
                        // Comparison rows (L37985–L37997):
                        // `.wrap-row` dividers with the volume
                        // change slot and the `.wrap-pr` badge
                        // LAST. Rows carry ONLY name + change
                        // slot + badge — the invented "Best
                        // this time W lb × R" line is REMOVED.
                        VStack(spacing: 0) {
                            ForEach(rowModels.indices, id: \.self) { index in
                                let row = rowModels[index]
                                VStack(spacing: 0) {
                                    Rectangle().fill(PlatonColor.line).frame(height: 1)
                                    HStack(spacing: 10) {
                                        Text(row.name)
                                            .font(.system(size: PlatonType.body, weight: .semibold))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        if let volume = row.volume {
                                            volumeChangeSlot(vol: volume, prevVol: row.previousVolume, isNew: row.isNew)
                                        }
                                        if row.hasPR {
                                            wrapPRBadge
                                        }
                                    }
                                    .padding(.vertical, 13)
                                }
                            }
                        }
                        // Trend (L37998–L38001): gated on ≥3
                        // completions, nested inside the
                        // exercises-exist branch exactly as in
                        // the reference. Heading "{name} trend"
                        // (`.wo-sec`), the line chart, and the
                        // note. No gating copy: below 3
                        // completions the block is simply absent.
                        if completionCount >= 3 {
                            Text("\(workoutName) trend")
                                .font(.system(size: PlatonType.title3, weight: .bold))
                                .tracking(-0.27)
                                .padding(.top, 26)
                                .padding(.bottom, 14)
                            WrapTrendChart(points: trendPoints)
                            setNote("Total volume across \(completionCount) completions of this workout.")
                        }
                    } else {
                        // Empty-exercises notes (L37978–L37982):
                        // `.set-note` with inline margin-top 16.
                        // The variant is gated on `anyLogged`:
                        // every checked-off set was warmup/deload
                        // vs no sets checked off at all.
                        setNote(anyLoggedSets == true
                            ? "Every checked-off set was a warmup or light / deload set, so no working volume was counted — the workout is saved on the day either way."
                            : "No sets were checked off in this session, so there is nothing to break down yet — the workout is saved on the day either way.")
                            .padding(.top, 16)
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }

            // Sticky `.logwrap` footer (L939) + `.logbtn` "Done"
            // (wrap-sheet HTML, L4838–L4839): pinned bottom,
            // 18pt top / 2pt bottom padding, sheet-bg
            // background — the Patch 71 footer pattern.
            Button("Done") {
                dismiss()
            }
            .platonPrimary()
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, 18)
            .padding(.bottom, 2)
            .background(PlatonColor.sheetBg)
        }
        // Patch 31 (UH-1): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper. The chrome title stays the workout
        // name; the in-content `.dname`/`.dbrand` header above
        // is the reference header. Done is the in-body sticky
        // footer above, not sheet chrome.
        .platonSheetTopChrome(title: workoutName)
    }

    /// `.set-note` (L1082): faint 14/500, line-height 1.45,
    /// margin-bottom 14. The tree's convention for 1.45–1.5
    /// line-height at 14pt is `lineSpacing(3)`.
    private func setNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: PlatonType.sub, weight: .medium))
            .lineSpacing(3)
            .foregroundStyle(PlatonColor.muted)
    }

    /// `dateLabelFor` (L36457): "Mon D, YYYY" — no weekday, no
    /// leading zero. Nil when the caller passed no date.
    private var dateLabel: String? {
        guard let workoutDate else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en-US")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: workoutDate)
    }

    /// Duration text (L37963): "N min" when a positive duration
    /// exists, "Under a minute" otherwise.
    private var durationText: String {
        if let durationMinutes, durationMinutes > 0 {
            return "\(durationMinutes) min"
        }
        return "Under a minute"
    }

    /// PR count for the third stat: the caller-supplied
    /// `prCount`, else the filtered `personalRecords` count
    /// (see the `prCount` parameter doc).
    private var prCountValue: Int {
        prCount ?? personalRecords.filter { !$0.contains("first logged best") }.count
    }

    /// The exclusion note (L37974–L37977), or nil when no
    /// warmup/light sets were excluded. Gating and
    /// pluralization are the reference's exactly: each part
    /// appears only when its count is positive; "1 warmup
    /// set" / "N warmup sets"; "1 light / deload set" / "N
    /// light / deload sets"; parts joined with " and ".
    private var exclusionNote: String? {
        var parts: [String] = []
        if excludedWarmupSets > 0 {
            parts.append("\(excludedWarmupSets) warmup set\(excludedWarmupSets == 1 ? "" : "s")")
        }
        if excludedDeloadSets > 0 {
            parts.append("\(excludedDeloadSets) light / deload set\(excludedDeloadSets == 1 ? "" : "s")")
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " and ") + " not counted in the volume above."
    }

    /// Whether any exercise with counting sets exists
    /// (reference `wrapData.exercises.length`, L37978). From
    /// `rows` when supplied; from the legacy pair otherwise
    /// (see the file-header flagged ambiguity).
    private var hasCountingExercises: Bool {
        if let rows { return !rows.isEmpty }
        return !perExerciseComparison.isEmpty
    }

    /// Unified row models: the reference-faithful `rows` when
    /// supplied, else the legacy pair (name + volumes + PR
    /// badge membership). A legacy row with no parallel volume
    /// entry carries no change slot.
    private var rowModels: [(name: String, volume: Double?, previousVolume: Double?, isNew: Bool, hasPR: Bool)] {
        if let rows {
            return rows.map {
                (name: $0.exerciseName, volume: $0.volume, previousVolume: $0.previousVolume, isNew: $0.isNew, hasPR: $0.hasPR)
            }
        }
        return perExerciseComparison.indices.map { index in
            let row = perExerciseComparison[index]
            if index < perExerciseVolume.count {
                let entry = perExerciseVolume[index]
                return (name: row.exerciseName, volume: entry.vol, previousVolume: entry.prevVol, isNew: entry.isNew, hasPR: prExerciseNames.contains(row.exerciseName))
            }
            return (name: row.exerciseName, volume: nil, previousVolume: nil, isNew: false, hasPR: prExerciseNames.contains(row.exerciseName))
        }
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
        return (formatter.string(from: NSNumber(value: volume)) ?? "\(cappedInt(volume))") + " lbs"
    }

    /// `.wrap-chg` / `.wv2` slot (V-54, JS L37986–L37994 — branch
    /// order VERIFIED, kept): the volume change for one
    /// "Exercise by exercise" row. No previous completion →
    /// plain volume; new exercise → NEW; previous volume > 0 →
    /// the integer % (or "no change vs. last time" at 0%);
    /// otherwise plain volume. `.wrap-chg` is 800/sub
    /// tabular — up volt, down amber, new link-light;
    /// `.wv2` is muted 14/500 tabular. The % uses
    /// JavaScript `Math.round` semantics (half up) via
    /// `floor(x + 0.5)`, and the reference "−" minus sign.
    @ViewBuilder
    private func volumeChangeSlot(vol: Double, prevVol: Double?, isNew: Bool) -> some View {
        if !hasPreviousCompletion {
            Text(wrapVolumeText(vol))
                .font(.system(size: PlatonType.sub, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
        } else if isNew {
            Text("NEW — just added")
                .font(.system(size: PlatonType.sub, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.linkLight)
                .lineLimit(1)
        } else if let prevVol, prevVol > 0 {
            let pct = Int(floor((vol / prevVol - 1) * 100 + 0.5))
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
            Text(wrapVolumeText(vol))
                .font(.system(size: PlatonType.sub, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
        }
    }

    /// Splits a builder PR string ("Name: detail") on the
    /// first ": ". See the `prExerciseNames` note above.
    private func splitPR(_ record: String) -> (name: String, detail: String) {
        guard let range = record.range(of: ": ") else { return (record, "") }
        return (String(record[..<range.lowerBound]), String(record[range.upperBound...]))
    }

    /// `.wrap-pr` badge (L2889–2891): 3/9 padding,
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

/// The trend line chart: a SwiftUI `Path` reproduction of the
/// reference `wrapTrendSVG` (index.html L37946–L37959), read in
/// full. There are NO axes, NO gridlines, and NO labels in the
/// reference construction — the SVG is only the polyline plus
/// dots (FLAGGED per the task: the absence is quoted from the
/// function itself, not assumed). Geometry: viewBox 320×92,
/// padding left/right 6, top 10, bottom 8; the value range is
/// `max − min` (or 1 when all volumes are equal); the polyline
/// is `var(--link)` (native `PlatonColor.accent`, the `--link`
/// token) at stroke-width 2.4 with round caps/joins; dots are
/// r 3.4 filled `var(--link)`. Points render in supplied order
/// (the caller sorts by date, matching `WO_LOG` order).
private struct WrapTrendChart: View {
    var points: [(date: Date, volume: Double)]

    var body: some View {
        if points.isEmpty {
            Color.clear.frame(height: 0)
        } else {
            GeometryReader { geometry in
                WrapTrendChartContent(size: geometry.size, points: points)
            }
            .aspectRatio(320 / 92, contentMode: .fit)
            .accessibilityLabel("Volume trend across completions")
        }
    }
}

/// The chart's drawing surface, sized by the parent
/// `GeometryReader`. Point positions are computed in plain code
/// (not inside a ViewBuilder) from the `wrapTrendSVG` formulas.
private struct WrapTrendChartContent: View {
    var size: CGSize
    var points: [(date: Date, volume: Double)]

    /// Polyline/dot centres in the rendered frame, from the
    /// reference `X(i)` / `Y(v)` formulas (L37950–L37951).
    private var positions: [CGPoint] {
        let scaleX = size.width / 320
        let scaleY = size.height / 92
        let volumes = points.map(\.volume)
        let lo = volumes.min() ?? 0
        let hi = volumes.max() ?? 0
        let range = (hi - lo) == 0 ? 1 : (hi - lo)
        return points.indices.map { index in
            // A single point has no interval to spread over
            // (the reference divides by `vols.length - 1`);
            // it is centred defensively — unreachable when
            // the ≥3-completion gate holds.
            let x = points.count > 1
                ? (6 + 308 * Double(index) / Double(points.count - 1)) * scaleX
                : 160 * scaleX
            let y = (10 + 74 * (1 - (volumes[index] - lo) / range)) * scaleY
            return CGPoint(x: x, y: y)
        }
    }

    private var strokeWidth: CGFloat { 2.4 * (size.width / 320) }
    private var dotDiameter: CGFloat { 6.8 * (size.width / 320) }

    var body: some View {
        ZStack {
            Path { path in
                for (index, position) in positions.enumerated() {
                    if index == 0 {
                        path.move(to: position)
                    } else {
                        path.addLine(to: position)
                    }
                }
            }
            .stroke(PlatonColor.accent, style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round))
            ForEach(positions.indices, id: \.self) { index in
                Circle()
                    .fill(PlatonColor.accent)
                    .frame(width: dotDiameter, height: dotDiameter)
                    .position(positions[index])
            }
        }
    }
}

/// `.wrap-stat` tile (L2878–2881, VERIFIED — kept): surface/line
/// r18, 14/10 padding, centred; `.wv` 20/800 tabular; `.wk2`
/// faint 11/700 0.04em uppercase, 3pt top margin. Local — not
/// `PlatonCard`.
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
                .foregroundStyle(PlatonColor.muted)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(PlatonColor.line, lineWidth: 1))
    }
}
