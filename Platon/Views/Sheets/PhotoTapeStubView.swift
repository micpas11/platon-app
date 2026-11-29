import SwiftUI
import SwiftData

/// Progress photos + tape measurements. Capture only:
/// no body-fat estimate is computed anywhere in this view.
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

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Capture only — no body-fat estimate is computed")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            Text("Tape measurements and notes are stored for your own comparison. No photo is stored in this build. This app does not estimate body fat from them.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                    }

                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Before you capture")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            ForEach([
                                "Same lighting and background each time.",
                                "Same poses: front, side, back.",
                                "Same time of day, before eating.",
                                "Relaxed, not flexed, for the front photo.",
                            ], id: \.self) { item in
                                Label(item, systemImage: "checkmark.circle")
                                    .font(.system(size: PlatonType.sub))
                            }
                            Text("There is no photo gallery or face-blur control in this build. Nothing here takes, shows, blurs, or stores a photo.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                    }

                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Photo placeholders")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            HStack(spacing: PlatonLayout.gap) {
                                ForEach(["Front", "Side", "Back"], id: \.self) { label in
                                    VStack {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(Color.primary.opacity(0.08))
                                            .frame(height: 120)
                                            .overlay(
                                                Image(systemName: "camera")
                                                    .foregroundStyle(.secondary)
                                            )
                                        Text(label)
                                            .font(.system(size: PlatonType.caption))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Text("Camera capture is not wired up in this build. Placeholders only — no photo is taken or stored here, and a photo-only entry cannot be saved. An entry needs a tape measurement, a note, or both.")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                    }

                    PlatonCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Tape measurements")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            TextField("Site (for example: waist)", text: $tapeSite)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: PlatonType.body))
                            HStack(spacing: PlatonLayout.gap) {
                                TextField("First", text: $tapeFirst)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: PlatonType.body))
                                TextField("Second", text: $tapeSecond)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: PlatonType.body))
                                Picker("Unit", selection: $tapeUnit) {
                                    Text("in").tag("in")
                                    Text("cm").tag("cm")
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 110)
                            }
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
                            if let tapeError {
                                Text(tapeError)
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(PlatonColor.danger)
                            }
                            ForEach(tapes) { tape in
                                tapeRow(tape)
                            }
                            if tapes.isEmpty {
                                Text("No tape measurements entered yet.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    // Entry date: entries can be backdated (a
                    // measurement taken earlier, logged late), and
                    // future dates are bounded out. Previously every
                    // entry was stamped with the save moment.
                    DatePicker("Entry date", selection: $entryDate, in: ...Date(), displayedComponents: .date)
                        .font(.system(size: PlatonType.body))

                    TextField("Note", text: $note, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: PlatonType.body))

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

                    if photoSets.isEmpty {
                        PlatonEmptyState(message: "No progress photo entries yet.", systemImage: "photo")
                    } else {
                        ForEach(photoSets) { set in
                            PlatonCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(set.date, style: .date)
                                            .font(.system(size: PlatonType.title3, weight: .semibold))
                                        Spacer()
                                        Button("Delete") { setPendingDelete = set }
                                            .font(.system(size: PlatonType.sub))
                                            .foregroundStyle(PlatonColor.danger)
                                    }
                                    ForEach(set.tapeMeasurements) { tape in
                                        tapeRow(tape)
                                    }
                                    if let note = set.note {
                                        Text(note).font(.system(size: PlatonType.sub))
                                    }
                                    Text("Capture only — no body-fat estimate is computed")
                                        .font(.system(size: PlatonType.caption))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .navigationTitle("Progress Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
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
        }
    }

    /// One tape row: the two readings, their average, and a
    /// re-measure flag when the pair differs by more than 0.5 in
    /// (1.3 cm) — the prototype's re-measure rule.
    private func tapeRow(_ tape: TapeMeasurement) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(tape.site): \(tape.first.cleanNumber) / \(tape.second.cleanNumber) \(tape.unit) · avg \(((tape.first + tape.second) / 2).cleanNumber) \(tape.unit)")
                .font(.system(size: PlatonType.body))
            if tapeNeedsRemeasure(tape) {
                Text("Re-measure: readings differ by more than \(tape.unit == "cm" ? "1.3 cm" : "0.5 in").")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.amber)
            }
        }
    }

    private func tapeNeedsRemeasure(_ tape: TapeMeasurement) -> Bool {
        let threshold = tape.unit == "cm" ? 1.3 : 0.5
        return abs(tape.first - tape.second) > threshold
    }
}
