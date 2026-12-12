import SwiftUI

/// One completed counting set inside an expanded wrap-up row,
/// paired BY SET POSITION with the previous session's counting
/// sets (Set 1 ↔ previous Set 1, etc. — the same pairing rule
/// as `previousSets` in the caller, which returns completed
/// sets in stored order). Previous values are nil when the
/// previous session has no set at that position. `isHold`
/// marks timed holds (Patch 185), whose values render as
/// mm:ss instead of weight × reps.
struct WrapUpSetDetail: Equatable {
    var weight: Double
    var reps: Int
    var seconds: TimeInterval?
    var previousWeight: Double?
    var previousReps: Int?
    var previousSeconds: TimeInterval?
    var isHold: Bool
}

/// One "Exercise by exercise" row, in the reference `buildWrapData`
/// shape (index.html L37888–L37933): EVERY exercise with counting
/// (Working + Drop, checked-off) sets — including exercises that
/// are new to this workout or have no previous completion to
/// compare against. The legacy `perExerciseComparison` /
/// `perExerciseVolume` pair drops those rows (the caller only
/// builds them when a previous best exists), so when `rows` is
/// supplied it is the authoritative row source and the legacy
/// pair is ignored for row rendering.
///
/// Patch 186: `sets` carries the exercise's completed counting
/// sets with their position-paired previous values, for the
/// expandable rows. Empty for the legacy path (no set data),
/// where rows do not expand.
struct WrapUpExerciseRow: Equatable {
    var exerciseName: String
    var volume: Double
    var previousVolume: Double?
    var isNew: Bool
    var hasPR: Bool
    var sets: [WrapUpSetDetail] = []
}

/// Shown when a workout is finished.
///
/// Patch 186 (Concept B, "Victory Lap"): the hero leads — a big
/// green completion check, "Workout complete.", the workout
/// name + date, the hero volume number, and a subline with the
/// real duration, exercise count, and "all sets done" only when
/// every set was ticked. A best-moment callout appears only
/// when the data supports one (a PR, else the largest positive
/// volume change); there is no Done button and no per-row done
/// checkmarks — finishing the workout is the statement. Rows
/// are expandable cards (collapsed by default) revealing one
/// card per completed set with its position-paired previous
/// value, plus the comparison chips and a small PR badge only
/// on rows that hit a PR. The trend chart stays below the list
/// with its ≥3-completion gate and volume series. Exit is the
/// pushed-page chrome back affordance; share is the chrome
/// trailing action and shares a plain-text summary built only
/// from this view's in-memory data.
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the caller
/// presents this inside its flow's single NavigationStack, so it no
/// longer stacks a sheet over the live-workout flow.
///
/// Display-only: every comparison is computed in memory from
/// recorded sessions (`WrapUpData` is never persisted) and
/// nothing about the comparisons is written to any export or log.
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
    /// The workout's date, for the date label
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
    /// Whether every set in the finished session was ticked
    /// complete, supplied by the caller. Gates the "all sets
    /// done" claim in the hero subline — a partial finish
    /// never claims it.
    var allSetsComplete: Bool = false

    /// Expanded exercise rows, by row index. Collapsed by
    /// default, matching the app's collapsed-by-default
    /// pattern (every Workout day starts collapsed).
    @State private var expandedRows: Set<Int> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Patch 186 hero: the big green check (the
                // launch screen's trim technique + success
                // haptic, as before, at celebration size),
                // "Workout complete.", then the name + date.
                // No Done button, no per-row done marks.
                PlatonCompletionCheck(isComplete: true, animateOnAppear: true, diameter: 64, checkSize: 28, lineWidth: 4)
                    .padding(.top, 18)
                Text("Workout complete.")
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .tracking(-0.4)
                    .padding(.top, 12)
                Text(workoutName)
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .padding(.top, 4)
                if let dateLabel {
                    Text(dateLabel)
                        .font(.system(size: PlatonType.body, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, 2)
                }

                // Hero volume: the real total, formatted as
                // the old stat tile did ("—" at zero volume).
                Text(workingVolume > 0 ? wrapVolumeText(workingVolume) : "—")
                    .font(.system(size: PlatonType.hero, weight: .heavy))
                    .tracking(-0.68)
                    .monospacedDigit()
                    .padding(.top, 20)
                Text(heroSubline)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 4)

                // Best-moment callout: real data only — a PR
                // first, else the largest positive volume
                // change. Absent when neither exists.
                if let callout = bestMomentCallout {
                    HStack(spacing: 8) {
                        Image(systemName: "trophy.fill")
                            .foregroundStyle(PlatonColor.amber)
                        Text(callout)
                            .font(.system(size: PlatonType.sub, weight: .bold))
                            .foregroundStyle(PlatonColor.text)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PlatonColor.amber.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(PlatonColor.amber.opacity(0.35), lineWidth: 1))
                    .padding(.top, 16)
                }

                // Warmup/light exclusion note (L37971–L37977,
                // v.124): rendered only when such sets exist.
                if let exclusionNote {
                    setNote(exclusionNote)
                        .padding(.top, 12)
                }

                if hasCountingExercises {
                    // Patch 186: the count header from the
                    // user's target shot ("7 Exercises").
                    Text("\(rowModels.count) Exercises")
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
                    // Expandable exercise cards (Patch 186):
                    // collapsed by default; tapping the header
                    // reveals one card per completed counting
                    // set with its position-paired previous
                    // value. The comparison chip and the small
                    // PR badge (rows that hit a PR only) live
                    // in the header.
                    VStack(spacing: 10) {
                        ForEach(rowModels.indices, id: \.self) { index in
                            let row = rowModels[index]
                            let isExpanded = expandedRows.contains(index)
                            VStack(spacing: 0) {
                                Button {
                                    guard !row.sets.isEmpty else { return }
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        if isExpanded {
                                            expandedRows.remove(index)
                                        } else {
                                            expandedRows.insert(index)
                                        }
                                    }
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            if row.isNew && hasPreviousCompletion {
                                                Text("+ ADDED")
                                                    .font(.system(size: PlatonType.caption, weight: .heavy))
                                                    .tracking(0.33)
                                                    .foregroundStyle(PlatonColor.linkLight)
                                            }
                                            Text(row.name)
                                                .font(.system(size: PlatonType.body, weight: .semibold))
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            if let volume = row.volume {
                                                volumeChangeSlot(vol: volume, prevVol: row.previousVolume, isNew: row.isNew)
                                            }
                                        }
                                        if row.hasPR {
                                            wrapPRBadge
                                        }
                                        if !row.sets.isEmpty {
                                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                                .foregroundStyle(PlatonColor.muted)
                                                .frame(minWidth: 28, minHeight: 28)
                                        }
                                    }
                                    .padding(14)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(row.name)
                                if isExpanded {
                                    Rectangle().fill(PlatonColor.line).frame(height: 1)
                                        .padding(.horizontal, 14)
                                    VStack(spacing: 8) {
                                        ForEach(row.sets.indices, id: \.self) { setIndex in
                                            wrapUpSetCard(detail: row.sets[setIndex], number: setIndex + 1)
                                        }
                                    }
                                    .padding(14)
                                }
                            }
                            .background(PlatonColor.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(PlatonColor.line, lineWidth: 1))
                        }
                    }
                    // Trend (L37998–L38001): gated on ≥3
                    // completions, BELOW the exercise list
                    // (Patch 186 — kept, volume series and
                    // gate unchanged, no date labels added).
                    // Heading "{name} trend" (`.wo-sec`), the
                    // line chart, and the note. No gating copy:
                    // below 3 completions the block is simply
                    // absent.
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
        // Patch 31 (UH-1): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper. The chrome title stays the workout
        // name. Patch 186: the trailing slot carries Share
        // (plain-text summary, real data only); exit is the
        // chrome back affordance — there is no Done button and
        // no Continue button on this page.
        .platonSheetTopChrome(title: workoutName) {
            Button {
                presentShare()
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(minWidth: 36, minHeight: 36)
            }
            .accessibilityLabel("Share workout summary")
        }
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

    /// Hero subline (Patch 186): real duration + exercise count,
    /// plus "all sets done" only when the caller confirmed
    /// every set was ticked. A partial finish never claims it.
    private var heroSubline: String {
        var parts = [durationText, "\(rowModels.count) exercise\(rowModels.count == 1 ? "" : "s")"]
        if allSetsComplete, hasCountingExercises {
            parts.append("all sets done")
        }
        return parts.joined(separator: " · ")
    }

    /// Best-moment callout (Patch 186): the first row (in list
    /// order) that hit a PR wins; otherwise the largest
    /// positive volume change. Nil when neither exists, and
    /// the callout is omitted entirely. Percentages reuse the
    /// `volumeChangeSlot` rounding (half up).
    private var bestMomentCallout: String? {
        if let prRow = rowModels.first(where: { $0.hasPR }) {
            return "New best on \(prRow.name)."
        }
        var best: (name: String, pct: Int)?
        for row in rowModels {
            guard let volume = row.volume, let prevVol = row.previousVolume, prevVol > 0, !row.isNew else { continue }
            let pct = Int(floor((volume / prevVol - 1) * 100 + 0.5))
            if pct > 0, best.map({ pct > $0.pct }) ?? true {
                best = (row.name, pct)
            }
        }
        if let best {
            return "Biggest jump: \(best.name), up \(best.pct)% on last time."
        }
        return nil
    }

    /// One expanded set card (Patch 186): "Set N" left, this
    /// session's value bold right with its position-paired
    /// previous value muted below it ("Last: —" when the
    /// previous session has no set at this position). Holds
    /// render mm:ss, never weight × reps.
    private func wrapUpSetCard(detail: WrapUpSetDetail, number: Int) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("Set \(number)")
                .font(.system(size: PlatonType.body, weight: .medium))
                .foregroundStyle(PlatonColor.text)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(setValueText(detail))
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .monospacedDigit()
                Text("Last: \(setPreviousText(detail))")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            }
        }
        .padding(12)
        .background(PlatonColor.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// This session's value for one set card: mm:ss for holds
    /// ("—" when no time was recorded), weight × reps otherwise.
    private func setValueText(_ detail: WrapUpSetDetail) -> String {
        if detail.isHold {
            return detail.seconds.map { fmtMMSS(Int($0)) } ?? "—"
        }
        return "\(detail.weight.cleanNumber) lbs × \(detail.reps)"
    }

    /// The position-paired previous value for one set card:
    /// "—" when the previous session has no set at this
    /// position (or, for holds, no recorded time).
    private func setPreviousText(_ detail: WrapUpSetDetail) -> String {
        if detail.isHold {
            guard let previousSeconds = detail.previousSeconds else { return "—" }
            return fmtMMSS(Int(previousSeconds))
        }
        guard let previousWeight = detail.previousWeight, let previousReps = detail.previousReps else { return "—" }
        return "\(previousWeight.cleanNumber) × \(previousReps)"
    }

    /// Zero-padded mm:ss ("01:00"), mirroring the live
    /// view's `fmtRest`. Local copy: this view has no access
    /// to the live view's private formatter.
    private func fmtMMSS(_ seconds: Int) -> String {
        "\(String(format: "%02d", seconds / 60)):\(String(format: "%02d", seconds % 60))"
    }

    /// Plain-text share summary (Patch 186, veto-able payload):
    /// workout name + date, hero totals, then one line per
    /// exercise from the same chip branches as the rows.
    /// Built only from this view's in-memory data; nothing
    /// is persisted or logged.
    private var shareText: String {
        var lines: [String] = []
        if let dateLabel {
            lines.append("\(workoutName) — \(dateLabel)")
        } else {
            lines.append(workoutName)
        }
        lines.append("Volume lifted: \(workingVolume > 0 ? wrapVolumeText(workingVolume) : "—") · Duration: \(durationText) · \(rowModels.count) exercises")
        for row in rowModels {
            lines.append("\(row.name): \(shareSummary(for: row))")
        }
        return lines.joined(separator: "\n")
    }

    /// One exercise's share line, from the same branches as
    /// `volumeChangeSlot`: plain volume with no previous
    /// completion, NEW for added exercises, the % change, or
    /// plain volume when there is no previous volume.
    private func shareSummary(for row: (name: String, volume: Double?, previousVolume: Double?, isNew: Bool, hasPR: Bool, sets: [WrapUpSetDetail])) -> String {
        guard let volume = row.volume else { return "" }
        if !hasPreviousCompletion {
            return wrapVolumeText(volume)
        }
        if row.isNew {
            return "new to this workout"
        }
        if let prevVol = row.previousVolume, prevVol > 0 {
            let pct = Int(floor((volume / prevVol - 1) * 100 + 0.5))
            if pct == 0 { return "no change vs. last session" }
            return (pct > 0 ? "+" : "−") + "\(abs(pct))% volume vs. last time"
        }
        return wrapVolumeText(volume)
    }

    /// Presents the system share sheet with the plain-text
    /// summary, via the UIKit-direct pattern from the export
    /// flow (Patch 122): `UIActivityViewController` presented
    /// from the topmost view controller. No completion handler
    /// state work: nothing is marked or persisted by sharing.
    @MainActor
    private func presentShare() {
        let controller = UIActivityViewController(activityItems: [shareText], applicationActivities: nil)
        guard let presenter = Self.topViewController() else { return }
        presenter.present(controller, animated: true, completion: nil)
    }

    /// The topmost view controller in the key window's chain,
    /// following `presentedViewController` links — the same
    /// helper as the export flow's `presentShareSheet`.
    /// Main actor only: window-scene access must stay on the
    /// main thread.
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) else { return nil }
        var top = window.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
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
    /// entry carries no change slot. Legacy rows carry no set
    /// detail and do not expand.
    private var rowModels: [(name: String, volume: Double?, previousVolume: Double?, isNew: Bool, hasPR: Bool, sets: [WrapUpSetDetail])] {
        if let rows {
            return rows.map {
                (name: $0.exerciseName, volume: $0.volume, previousVolume: $0.previousVolume, isNew: $0.isNew, hasPR: $0.hasPR, sets: $0.sets)
            }
        }
        return perExerciseComparison.indices.map { index in
            let row = perExerciseComparison[index]
            if index < perExerciseVolume.count {
                let entry = perExerciseVolume[index]
                return (name: row.exerciseName, volume: entry.vol, previousVolume: entry.prevVol, isNew: entry.isNew, hasPR: prExerciseNames.contains(row.exerciseName), sets: [])
            }
            return (name: row.exerciseName, volume: nil, previousVolume: nil, isNew: false, hasPR: prExerciseNames.contains(row.exerciseName), sets: [])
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

    /// The comparison chip for one exercise row (Patch 186
    /// styling; semantics unchanged from the `.wrap-chg` /
    /// `.wv2` slot, V-54, JS L37986–L37994 — branch order
    /// VERIFIED, kept): no previous completion → plain volume;
    /// new exercise → nothing here (the "+ ADDED" label sits
    /// above the name); previous volume > 0 → a pill ("no
    /// change" or the integer %) plus the muted trailing
    /// text; otherwise plain volume. The % uses JavaScript
    /// `Math.round` semantics (half up) via `floor(x + 0.5)`,
    /// and the reference "−" minus sign. `.wrap-chg` colours
    /// are kept: up volt, down amber, muted for no change.
    @ViewBuilder
    private func volumeChangeSlot(vol: Double, prevVol: Double?, isNew: Bool) -> some View {
        if !hasPreviousCompletion {
            Text(wrapVolumeText(vol))
                .font(.system(size: PlatonType.sub, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
        } else if isNew {
            // "+ ADDED" renders above the name; no chip here.
            EmptyView()
        } else if let prevVol, prevVol > 0 {
            let pct = Int(floor((vol / prevVol - 1) * 100 + 0.5))
            HStack(spacing: 6) {
                if pct == 0 {
                    Text("no change")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .padding(.vertical, 3)
                        .padding(.horizontal, 9)
                        .background(PlatonColor.surface3)
                        .foregroundStyle(PlatonColor.muted)
                        .clipShape(Capsule())
                    Text("vs. last session")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                } else {
                    Text((pct > 0 ? "+" : "−") + "\(abs(pct))%")
                        .font(.system(size: PlatonType.sub, weight: .heavy))
                        .monospacedDigit()
                        .padding(.vertical, 3)
                        .padding(.horizontal, 9)
                        .background((pct > 0 ? PlatonColor.volt : PlatonColor.amber).opacity(0.22))
                        .foregroundStyle(pct > 0 ? PlatonColor.volt : PlatonColor.amber)
                        .clipShape(Capsule())
                    Text("volume vs. last time")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                }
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
    /// 0.03em tracking. Rendered in each row that hit a PR —
    /// rows without a PR show no badge. There is no separate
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
