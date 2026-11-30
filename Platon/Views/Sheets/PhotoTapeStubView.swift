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

    @State private var note = ""
    @State private var entryDate = Date()
    @State private var tapeSite = ""
    @State private var tapeFirst = ""
    @State private var tapeSecond = ""
    @State private var tapeUnit = "in"
    @State private var tapes: [TapeMeasurement] = []
    @State private var tapeError: String?
    @State private var setPendingDelete: ProgressPhotoSet?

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
                                        .fill(PlatonGradient.primaryButton)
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

                // Tape measurements (D36/D39).
                stepKicker("TAPE")
                stepPrompt("Tape measurements")
                ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("New measurement")
                            .font(.system(size: PlatonType.body, weight: .bold))
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Site")
                                .font(.system(size: PlatonType.footnote, weight: .semibold))
                                .foregroundStyle(PlatonColor.faint)
                            PlatonTextInput(placeholder: "Site (for example: waist)", text: $tapeSite)
                        }
                        .padding(.top, 12)
                        HStack(alignment: .bottom, spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("First")
                                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                                    .foregroundStyle(PlatonColor.faint)
                                PlatonPInput(placeholder: "First", text: $tapeFirst, width: 84)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Second")
                                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                                    .foregroundStyle(PlatonColor.faint)
                                PlatonPInput(placeholder: "Second", text: $tapeSecond, width: 84)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Unit")
                                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                                    .foregroundStyle(PlatonColor.faint)
                                Picker("Unit", selection: $tapeUnit) {
                                    Text("in").tag("in")
                                    Text("cm").tag("cm")
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 110)
                            }
                        }
                        .padding(.top, 12)
                        Button("Add measurement") {
                            // Validation is surfaced, never
                            // silent: the old guard returned
                            // with no feedback at all. Site is
                            // trimmed (whitespace-only fails),
                            // readings must be finite, positive,
                            // and within a sane range for a tape
                            // reading (assistant-chosen bounds,
                            // flagged: 0–120 in / 0–300 cm).
                            let site = tapeSite.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !site.isEmpty else {
                                tapeError = "Enter a measurement site (for example: waist)."
                                return
                            }
                            guard let first = Double(tapeFirst.trimmingCharacters(in: .whitespaces)),
                                  let second = Double(tapeSecond.trimmingCharacters(in: .whitespaces)),
                                  first.isFinite, second.isFinite else {
                                tapeError = "Enter two numbers for the readings."
                                return
                            }
                            let maxReading = tapeUnit == "cm" ? 300.0 : 120.0
                            guard first > 0, second > 0, first <= maxReading, second <= maxReading else {
                                tapeError = "Readings must be greater than 0 and no more than \(tapeUnit == "cm" ? "300 cm" : "120 in")."
                                return
                            }
                            tapeError = nil
                            tapes.append(TapeMeasurement(site: site, first: first, second: second, unit: tapeUnit))
                            tapeSite = ""
                            tapeFirst = ""
                            tapeSecond = ""
                        }
                        .platonSecondary()
                        .padding(.top, 12)
                        if let tapeError {
                            Text(tapeError)
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.danger)
                                .padding(.top, 12)
                        }
                        if tapes.isEmpty {
                            Text("No tape measurements entered yet.")
                                .font(.system(size: PlatonType.sub, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.top, 12)
                        }
                    }
                }
                ForEach(tapes) { tape in
                    ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
                        tapeContent(tape)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(PlatonColor.amber, lineWidth: tapeNeedsRemeasure(tape) ? 1.5 : 0)
                    )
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
                        // No camera capture exists in this build, so
                        // photoFilenames is honestly empty: no photo
                        // was taken or stored. Tape measurements and
                        // the note below are the real values entered.
                        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        let set = ProgressPhotoSet(
                            date: entryDate,
                            photoFilenames: [],
                            tapeMeasurements: tapes,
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
                    .disabled(tapes.isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.top, 6)

                // Saved entries (D36, `.pc-setrow`).
                stepKicker("SAVED")
                stepPrompt("Your entries")
                if photoSets.isEmpty {
                    ProgressEmptyText(message: "No progress photo entries yet.", variant: .hist)
                } else {
                    ForEach(photoSets) { set in
                        ProgressFlatTile(fill: PlatonColor.surface, verticalPadding: 16, horizontalPadding: 16) {
                            VStack(alignment: .leading, spacing: 0) {
                                HStack {
                                    Text(set.date, style: .date)
                                        .font(.system(size: PlatonType.body, weight: .bold))
                                    Spacer()
                                    Button("Delete") { setPendingDelete = set }
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(PlatonColor.danger)
                                }
                                Text("\(set.photoFilenames.isEmpty ? "No photos stored in this build" : "\(set.photoFilenames.count) photos") · \(set.tapeMeasurements.count) tape measurements")
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .lineSpacing(14 * 0.4)
                                    .foregroundStyle(PlatonColor.muted)
                                    .padding(.top, 1)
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
                                    .foregroundStyle(PlatonColor.faint)
                                    .padding(.top, 12)
                            }
                        }
                    }
                }
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Patch 31 (UH-1): the field background (the ScrollView already
        // carried margin + clearance); the Done toolbar item is removed
        // (UM-22) — this is a pushed page, so the back chevron is the exit.
        .background(PlatonField())
        .platonPageTitle("Progress Photos")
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
            .foregroundStyle(PlatonColor.faint)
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
                        .foregroundStyle(PlatonColor.faint)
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
                    Text("AVERAGE")
                        .font(.system(size: PlatonType.footnote, weight: .semibold))
                        .foregroundStyle(PlatonColor.faint)
                    Text("\(((tape.first + tape.second) / 2).cleanNumber) \(tape.unit)")
                        .font(.system(size: PlatonType.body, weight: .bold))
                        .monospacedDigit()
                }
                .frame(minWidth: 76, alignment: .trailing)
            }
            if tapeNeedsRemeasure(tape) {
                Text("Re-measure: readings differ by more than \(tape.unit == "cm" ? "1.3 cm" : "0.5 in").")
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
            .foregroundStyle(PlatonColor.faint)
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
                        .foregroundStyle(PlatonColor.faint)
                    Text(label)
                        .font(.system(size: PlatonType.caption, weight: .bold))
                        .tracking(0.33)
                        .foregroundStyle(PlatonColor.faint)
                }
                .padding(.bottom, 8)
            }
        }
        .aspectRatio(3 / 3.4, contentMode: .fit)
        .frame(maxWidth: .infinity)
    }
}
