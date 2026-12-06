import SwiftUI
import SwiftData

/// Progress photos + tape measurements. Capture only:
/// no body-fat estimate is computed anywhere in this view.
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the caller
/// presents this inside its flow's single NavigationStack. Camera
/// capture is still unwired (see the honest wording in the body);
/// nothing here claims otherwise.
///
/// Patch 59 (D35–D37/D39): the capture stage, thumbnail strip,
/// and review/face-blur surfaces are GEOMETRY ONLY, built from
/// the quoted `.pc-*` values. No camera implementation exists
/// behind them — that is an implementation dependency, flagged
/// wherever the geometry appears. The silhouette in the stage
/// is the existing Workout-tab `HumanSilhouette` art, not the
/// reference SVG. All tape/save/delete behavior is unchanged.
struct PhotoTapeStubView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ProgressPhotoSet.date, order: .reverse) private var photoSets: [ProgressPhotoSet]
    @Query private var profiles: [Profile]

    @State private var note = ""
    @State private var entryDate = Date()
    /// Fixed tape sites (`.pc-site`, `PC_SITES`): each site
    /// carries its two readings; a site is saved only when
    /// both readings are entered (see `draftTapes`). The
    /// unit follows the profile length preference, as the
    /// reference follows `PREFS.length` — there is no
    /// per-form unit picker.
    @State private var siteDrafts: [TapeSiteDraft] = TapeSiteDraft.allSites
    @State private var tapeError: String?
    @State private var setPendingDelete: ProgressPhotoSet?

    /// Tape unit from the profile length preference
    /// ("in" unless centimetres is chosen).
    private var tapeUnit: String {
        profiles.first?.unitsLength == .centimeters ? "cm" : "in"
    }

    private let prepItems = [
        "Same lighting and background each time.",
        "Same poses: front, side, back.",
        "Same time of day, before eating.",
        "Relaxed, not flexed, for the front photo.",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Scope card (D39, `.pc-scope`): surface, radius 18,
                // padding 16, margin-top 16 (the pushed-page top
                // margin already supplies the offset here).
                ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Capture only — no body-fat estimate is computed")
                            .font(.system(size: PlatonType.body, weight: .bold))
                        Text("Tape measurements and notes are stored for your own comparison. No photo is stored in this build. This app does not estimate body fat from them.")
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .lineSpacing(14 * 0.55)
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.top, 6)
                    }
                }

                // Prep (D36/D39): step kicker + prompt, then
                // numbered `.pc-prep` rows.
                stepKicker("PREPARE")
                stepPrompt("Before you capture")
                VStack(spacing: 8) {
                    ForEach(Array(prepItems.enumerated()), id: \.offset) { index, item in
                        ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 14, horizontalPadding: 16) {
                            HStack(alignment: .top, spacing: 12) {
                                ZStack {
                                    Circle()
                                        // `.pc-prep .n` (L2336):
                                        // solid `var(--link)` fill.
                                        .fill(PlatonColor.accent)
                                        .frame(width: 26, height: 26)
                                    Text("\(index + 1)")
                                        .font(.system(size: PlatonType.sub, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(PlatonColor.buttonInk)
                                }
                                .padding(.top, 1)
                                Text(item)
                                    .font(.system(size: PlatonType.body, weight: .medium))
                                    .lineSpacing(16 * 0.45)
                            }
                        }
                    }
                }
                Text("There is no photo gallery or face-blur control in this build. Nothing here takes, shows, blurs, or stores a photo.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)

                // Capture stage + strip (D37, geometry only).
                stepKicker("CAPTURE")
                stepPrompt("Take front, side, and back photos")
                captureStage
                HStack(spacing: 8) {
                    PhotoThumbTile(label: "Front")
                    PhotoThumbTile(label: "Side")
                    PhotoThumbTile(label: "Back")
                }

                // Review + face blur (D37, geometry only): no photos
                // exist to review and no blur control is wired, so
                // the tiles are empty geometry with an honest note.
                // The `.pc-fl` face label chip is omitted: it would
                // claim a blur state that does not exist.
                stepPrompt("Review your photos")
                HStack(spacing: 8) {
                    PhotoFaceTile(label: "Front")
                    PhotoFaceTile(label: "Side")
                    PhotoFaceTile(label: "Back")
                }
                ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 14, horizontalPadding: 16) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Blur faces")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Text("Face blur is not wired up in this build.")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .lineSpacing(14 * 0.4)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        Spacer()
                    }
                }
                Text("Review and face blur appear here once capture is wired.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)

                // Tape measurements (D36/D39, `.pc-site`):
                // the eight fixed sites, each with its name
                // (`.pc-sn` 700/16), description (`.pc-sd`),
                // two full-width inputs (`.pc-sinputs` /
                // `.pinput`), a live average, and the
                // re-measure flag. Optional — skip any site.
                stepKicker("TAPE")
                stepPrompt("Measure each site twice")
                Text("Optional — skip any site. Averages update as you type, in \(tapeUnit == "cm" ? "centimetres" : "inches").")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .lineSpacing(14 * 0.5)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 8)
                ForEach($siteDrafts) { $draft in
                    tapeSiteCard(draft: $draft)
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(PlatonColor.amber, lineWidth: tapeSiteNeedsRemeasure(draft) ? 1.5 : 0)
                        )
                }
                if let tapeError {
                    Text(tapeError)
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.danger)
                        .padding(.top, 12)
                }

                // Entry date: entries can be backdated (a
                // measurement taken earlier, logged late), and
                // future dates are bounded out. Previously every
                // entry was stamped with the save moment.
                DatePicker("Entry date", selection: $entryDate, in: ...Date(), displayedComponents: .date)
                    .font(.system(size: PlatonType.body))

                // Note field keeps the rounded-border field: no
                // multiline `.textin` variant exists in the shared
                // field components, and switching to a single-line
                // field would change the note behavior.
                TextField("Note", text: $note, axis: .vertical)
                    .platonField()

                // Actions (D37, `.pc-actions`).
                VStack(spacing: 10) {
                    Button("Save entry") {
                        // Tape validation is surfaced, never
                        // silent. A site with exactly one
                        // reading, an unreadable reading, or a
                        // reading outside the sane tape range
                        // (assistant-chosen bounds, flagged:
                        // 0–120 in / 0–300 cm) blocks the save
                        // with the site named; complete sites
                        // save as tape measurements.
                        if let error = tapeValidationError {
                            tapeError = error
                            return
                        }
                        tapeError = nil
                        // No camera capture exists in this build, so
                        // photoFilenames is honestly empty: no photo
                        // was taken or stored. Tape measurements and
                        // the note below are the real values entered.
                        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        let set = ProgressPhotoSet(
                            date: entryDate,
                            photoFilenames: [],
                            tapeMeasurements: draftTapes,
                            note: trimmedNote.isEmpty ? nil : trimmedNote
                        )
                        modelContext.insert(set)
                        try? modelContext.save()
                        dismiss()
                    }
                    .platonPrimary()
                    // Tape-only, note-only, or both may be saved. An
                    // entry with neither is not saved. Photo-only is
                    // impossible while no camera capture exists.
                    .disabled(draftTapes.isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.top, 6)

                // Saved entries (D36, `.pc-setrow`).
                stepKicker("SAVED")
                stepPrompt("Your entries")
                if photoSets.isEmpty {
                    ProgressEmptyText(message: "No progress photo entries yet.", variant: .hist)
                } else {
                    ForEach(photoSets) { set in
                        VStack(spacing: 10) {
                            ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
                                VStack(alignment: .leading, spacing: 0) {
                                    // `.pc-setrow`: 32×38 thumbs,
                                    // date + subline, `.pc-chip`
                                    // "No estimate computed". The
                                    // thumbs are placeholders: no
                                    // photos are stored in this
                                    // build, so no photo is shown.
                                    HStack(spacing: 12) {
                                        HStack(spacing: 4) {
                                            ForEach(["Front", "Side", "Back"], id: \.self) { label in
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 6)
                                                        .fill(PlatonColor.surfaceSecondary)
                                                    Image(systemName: "camera")
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(PlatonColor.faint)
                                                }
                                                .frame(width: 32, height: 38)
                                                .accessibilityLabel("\(label) photo placeholder")
                                            }
                                        }
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(set.date, style: .date)
                                                .font(.system(size: PlatonType.body, weight: .bold))
                                            Text("\(set.photoFilenames.isEmpty ? "No photos stored in this build" : "\(set.photoFilenames.count) photos") · \(set.tapeMeasurements.count) tape measurements")
                                                .font(.system(size: PlatonType.sub, weight: .medium))
                                                .lineSpacing(14 * 0.4)
                                                .foregroundStyle(PlatonColor.muted)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        Text("No estimate computed")
                                            .font(.system(size: PlatonType.caption, weight: .bold))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .background(PlatonColor.surfaceSecondary)
                                            .foregroundStyle(PlatonColor.muted)
                                            .clipShape(Capsule())
                                            .lineLimit(1)
                                    }
                                    ForEach(set.tapeMeasurements) { tape in
                                        tapeContent(tape)
                                            .padding(.top, 12)
                                    }
                                    if let note = set.note {
                                        Text(note).font(.system(size: PlatonType.sub))
                                            .padding(.top, 12)
                                    }
                                    Text("Capture only — no body-fat estimate is computed")
                                        .font(.system(size: PlatonType.footnote, weight: .medium))
                                        .foregroundStyle(PlatonColor.muted)
                                        .padding(.top, 12)
                                }
                            }
                            // Delete lives on the danger button
                            // in the set view (`.dangerbtn`), not
                            // as an in-row action — the tile
                            // above IS the set view in this
                            // build (no separate page exists).
                            Button("Delete this entry") { setPendingDelete = set }
                                .font(.system(size: PlatonType.body, weight: .bold))
                                .foregroundStyle(PlatonColor.danger)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(PlatonColor.surface)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Patch 31 (UH-1): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper; the Done toolbar item is removed
        // (UM-22) — this is a pushed page, so the chrome bar's
        // back circle is the exit.
        .platonSheetTopChrome(title: "Progress Photos")
        .alert(
            "Delete this entry?",
            isPresented: Binding(
                get: { setPendingDelete != nil },
                set: { if !$0 { setPendingDelete = nil } }
            ),
            presenting: setPendingDelete
        ) { set in
            Button("Delete", role: .destructive) {
                modelContext.delete(set)
                try? modelContext.save()
                setPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { setPendingDelete = nil }
        } message: { _ in
            Text("The saved tape measurements and note will be removed.")
        }
    }

    /// `.pc-step-k` (D39): faint 12/700, 0.06em tracking,
    /// uppercase, 20pt top margin (the stack gap supplies 12pt;
    /// the extra 8pt here makes 20pt). Kicker words are the
    /// existing section labels, uppercased — no new wording.
    private func stepKicker(_ text: String) -> some View {
        Text(text)
            .font(.system(size: PlatonType.footnote, weight: .bold))
            .tracking(0.72)
            .foregroundStyle(PlatonColor.muted)
            .padding(.top, 8)
    }

    /// `.pc-prompt` (D39): display 20/700, −0.015em tracking,
    /// line-height 1.25, 6pt top margin.
    private func stepPrompt(_ text: String) -> some View {
        Text(text)
            .font(.system(size: PlatonType.title2, weight: .bold))
            .tracking(-0.3)
            .lineSpacing(20 * 0.25)
    }

    /// Capture stage (D37, `.pc-stage`, geometry only): radius 20,
    /// surface-2 fill, aspect 3/4, silhouette at 94% height, and
    /// the `.pc-empty` bottom text. No camera, no countdown
    /// overlay (`.pc-count` is a live-capture overlay and is not
    /// rendered without capture). The silhouette is the reused
    /// Workout-tab art, stroked like the Progress figure.
    private var captureStage: some View {
        GeometryReader { geometry in
            ZStack {
                HumanSilhouette(isBack: false)
                    .fill(PlatonColor.figFill)
                    .frame(width: geometry.size.width * 0.6, height: geometry.size.height * 0.94)
                    .overlay(
                        HumanSilhouette(isBack: false)
                            .stroke(PlatonColor.accent, lineWidth: 2)
                            .frame(width: geometry.size.width * 0.6, height: geometry.size.height * 0.94)
                    )
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "camera")
                        .font(.system(size: 34))
                        .foregroundStyle(PlatonColor.faint)
                    Text("Camera capture is not wired up in this build. Placeholders only — no photo is taken or stored here, and a photo-only entry cannot be saved. An entry needs a tape measurement, a note, or both.")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 34)
                .padding(.bottom, 18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(3 / 4, contentMode: .fit)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    /// One `.pc-site` card: name + description, two
    /// full-width inputs (`.pc-sinputs`), the live average
    /// (`.pc-avg`), and the re-measure flag when the pair
    /// differs by more than 0.5 in (1.3 cm).
    private func tapeSiteCard(draft: Binding<TapeSiteDraft>) -> some View {
        ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text(draft.wrappedValue.name)
                    .font(.system(size: PlatonType.body, weight: .bold))
                Text(draft.wrappedValue.desc)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .lineSpacing(14 * 0.5)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 3)
                HStack(alignment: .bottom, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("1st measure (\(tapeUnit))")
                            .font(.system(size: PlatonType.footnote, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        TapePInput(text: draft.first)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("2nd measure (\(tapeUnit))")
                            .font(.system(size: PlatonType.footnote, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        TapePInput(text: draft.second)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .trailing, spacing: 8) {
                        Text("Average")
                            .font(.system(size: PlatonType.footnote, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                        Text(tapeSiteAverageText(draft.wrappedValue))
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .frame(minWidth: 76, alignment: .trailing)
                }
                .padding(.top, 12)
                if tapeSiteNeedsRemeasure(draft.wrappedValue) {
                    Text("These two readings differ by more than 0.5 in (1.3 cm). Re-measure this site — tape level and snug, not compressing — so the average is reliable.")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .lineSpacing(14 * 0.45)
                        .foregroundStyle(PlatonColor.amber)
                        .padding(.top, 10)
                }
            }
        }
    }

    /// Parsed readings for a draft: nil for a blank field,
    /// a value for a number, `.invalid` for unreadable text.
    private func tapeSiteReadings(_ draft: TapeSiteDraft) -> (first: Double?, second: Double?, invalid: Bool) {
        func parse(_ text: String) -> (value: Double?, invalid: Bool) {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return (nil, false) }
            guard let value = Double(trimmed), value.isFinite else { return (nil, true) }
            return (value, false)
        }
        let first = parse(draft.first)
        let second = parse(draft.second)
        return (first.value, second.value, first.invalid || second.invalid)
    }

    /// Live average for a draft (JS `pcTapeAvgIn`): the mean
    /// of the readings entered, or "—" when none is entered.
    private func tapeSiteAverageText(_ draft: TapeSiteDraft) -> String {
        let readings = tapeSiteReadings(draft)
        let values = [readings.first, readings.second].compactMap { $0 }.filter { $0 > 0 }
        guard !values.isEmpty else { return "—" }
        let average = values.reduce(0, +) / Double(values.count)
        return "\(average.cleanNumber) \(tapeUnit)"
    }

    /// Whether a draft's pair is flagged: both readings
    /// present and positive, differing by more than 0.5 in
    /// (1.3 cm) — the same threshold as the saved rows
    /// (`tapeNeedsRemeasure`).
    private func tapeSiteNeedsRemeasure(_ draft: TapeSiteDraft) -> Bool {
        let readings = tapeSiteReadings(draft)
        guard let first = readings.first, let second = readings.second,
              first > 0, second > 0, !readings.invalid else { return false }
        let threshold = tapeUnit == "cm" ? 1.3 : 0.5
        return abs(first - second) > threshold
    }

    /// Complete sites as saved measurements: both readings
    /// entered. A site with a single reading is NOT saved
    /// (the stored model needs two readings, and a second
    /// reading must never be invented) — see
    /// `tapeValidationError`.
    private var draftTapes: [TapeMeasurement] {
        siteDrafts.compactMap { draft in
            let readings = tapeSiteReadings(draft)
            guard let first = readings.first, let second = readings.second, !readings.invalid else { return nil }
            return TapeMeasurement(site: draft.name, first: first, second: second, unit: tapeUnit)
        }
    }

    /// First blocking validation problem across the sites,
    /// if any: a half-entered, unreadable, or out-of-range
    /// site. Empty sites are skipped, never errors.
    private var tapeValidationError: String? {
        let maxReading = tapeUnit == "cm" ? 300.0 : 120.0
        for draft in siteDrafts {
            let readings = tapeSiteReadings(draft)
            if readings.invalid {
                return "Enter numbers for both readings at \(draft.name), or clear the site."
            }
            let entered = [readings.first, readings.second].compactMap { $0 }
            if entered.count == 1 {
                return "Enter both readings for \(draft.name), or clear the site — a single reading is not saved."
            }
            if entered.count == 2, entered.contains(where: { $0 <= 0 || $0 > maxReading }) {
                return "Readings at \(draft.name) must be greater than 0 and no more than \(tapeUnit == "cm" ? "300 cm" : "120 in")."
            }
        }
        return nil
    }

    /// One tape measurement's content: site + readings on the
    /// left, the average column on the right (`.pc-avg`:
    /// min-width 76, faint 12/600 label, 16/700 tabular value),
    /// and the amber re-measure flag (`.pc-flag`) when the pair
    /// differs by more than 0.5 in (1.3 cm) — the prototype's
    /// re-measure rule. Callers supply the card container.
    private func tapeContent(_ tape: TapeMeasurement) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tape.site)
                        .font(.system(size: PlatonType.body, weight: .bold))
                    Text("\(tape.first.cleanNumber) / \(tape.second.cleanNumber) \(tape.unit)")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    Text("Average")
                        .font(.system(size: PlatonType.footnote, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                    Text("\(((tape.first + tape.second) / 2).cleanNumber) \(tape.unit)")
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .monospacedDigit()
                }
                .frame(minWidth: 76, alignment: .trailing)
            }
            if tapeNeedsRemeasure(tape) {
                Text("These two readings differ by more than 0.5 in (1.3 cm). Re-measure this site — tape level and snug, not compressing — so the average is reliable.")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                    .lineSpacing(14 * 0.45)
                    .foregroundStyle(PlatonColor.amber)
                    .padding(.top, 10)
            }
        }
    }

    private func tapeNeedsRemeasure(_ tape: TapeMeasurement) -> Bool {
        let threshold = tape.unit == "cm" ? 1.3 : 0.5
        return abs(tape.first - tape.second) > threshold
    }
}

/// One fixed tape site's draft readings (`PC_SITES`,
/// L41202–41211): name + description verbatim, two reading
/// strings. The site list is fixed — no free-form site entry.
private struct TapeSiteDraft: Identifiable {
    var id: String
    var name: String
    var desc: String
    var first: String = ""
    var second: String = ""

    static let allSites: [TapeSiteDraft] = [
        TapeSiteDraft(id: "neck", name: "Neck", desc: "Around the middle of the neck, just below the Adam's apple. Tape level and snug — not compressing the skin."),
        TapeSiteDraft(id: "shoulders", name: "Shoulders", desc: "Around the widest point of the shoulders and upper arms, arms relaxed at your sides. Tape level all the way round."),
        TapeSiteDraft(id: "chest", name: "Chest", desc: "Around the fullest part of the chest, under the arms and across the shoulder blades. Breathe out normally; tape snug, not tight."),
        TapeSiteDraft(id: "waist", name: "Waist", desc: "Around the narrowest point of the torso, usually just above the belly button. Stand relaxed — don't pull your stomach in."),
        TapeSiteDraft(id: "abdomen", name: "Abdomen", desc: "Around the abdomen at the level of the belly button. Tape level and snug, not compressing."),
        TapeSiteDraft(id: "hips", name: "Hips", desc: "Around the widest point of the hips and glutes, feet together. Tape level all the way round."),
        TapeSiteDraft(id: "thigh", name: "Thigh", desc: "Around the fullest part of one thigh, just below the glute fold. Same leg each time, weight even on both feet."),
        TapeSiteDraft(id: "arm", name: "Upper Arm", desc: "Around the fullest part of one upper arm, arm relaxed and hanging down. Same arm each time; tape snug, not compressing."),
    ]
}

/// Full-width `.pinput` field for a tape reading. The shared
/// `PlatonPInput` carries a fixed 84pt frame and cannot flex
/// to the `.pc-sin` full width (`.pc-sin .pinput { width:
/// 100% }`, L2368–2369), so this local field repeats its
/// styling (surface-2, r10, link 700/16, 10/4 padding) with
/// a flexible width. Design.swift is untouched.
private struct TapePInput: View {
    @Binding var text: String

    var body: some View {
        TextField("", text: $text, prompt: Text("—").foregroundStyle(PlatonColor.muted))
            .font(.system(size: PlatonType.body, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(PlatonColor.accent)
            .multilineTextAlignment(.center)
            .keyboardType(.decimalPad)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background(PlatonColor.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS))
    }
}

/// Placeholder thumbnail (D35, `.pc-thumb`): radius 12,
/// surface-2 fill, aspect 3/3.1, column-centred, gap 5, faint
/// 11/700 label INSIDE the tile, 2pt transparent border. The
/// `.cur` link-border state has no selection model behind it
/// here and is not rendered; the `.pc-done` badge has no done
/// state (no photos exist) and is omitted.
private struct PhotoThumbTile: View {
    var label: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(PlatonColor.surfaceSecondary)
            VStack(spacing: 5) {
                Image(systemName: "camera")
                    .font(.system(size: PlatonType.body))
                Text(label)
                    .font(.system(size: PlatonType.caption, weight: .bold))
                    .tracking(0.33)
            }
            .foregroundStyle(PlatonColor.muted)
        }
        .aspectRatio(3 / 3.1, contentMode: .fit)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.clear, lineWidth: 2)
        )
        .frame(maxWidth: .infinity)
    }
}

/// Review face tile (D37, `.pc-review` / `.pc-face`, geometry
/// only): aspect 3/3.4, surface-2 fill, radius 12, with the
/// `.pc-facezone` blur ellipse (left/right 15%, top 3%, height
/// 27%) over the reused silhouette. No photo exists, so the
/// tile shows the silhouette + "No photo" label; the `.pc-fl`
/// chip is omitted (it would claim a blur state).
private struct PhotoFaceTile: View {
    var label: String

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(PlatonColor.surfaceSecondary)
                HumanSilhouette(isBack: false)
                    .fill(PlatonColor.figFill)
                    .frame(width: geometry.size.width * 0.6, height: geometry.size.height * 0.8)
                Ellipse()
                    .fill(Color.white.opacity(0.05))
                    .background(.ultraThinMaterial)
                    .frame(
                        width: geometry.size.width * 0.7,
                        height: geometry.size.height * 0.27
                    )
                    .position(
                        x: geometry.size.width / 2,
                        y: geometry.size.height * 0.03 + geometry.size.height * 0.135
                    )
                VStack(spacing: 4) {
                    Spacer()
                    Text("No photo")
                        .font(.system(size: PlatonType.caption, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                    Text(label)
                        .font(.system(size: PlatonType.caption, weight: .bold))
                        .tracking(0.33)
                        .foregroundStyle(PlatonColor.muted)
                }
                .padding(.bottom, 8)
            }
        }
        .aspectRatio(3 / 3.4, contentMode: .fit)
        .frame(maxWidth: .infinity)
    }
}
