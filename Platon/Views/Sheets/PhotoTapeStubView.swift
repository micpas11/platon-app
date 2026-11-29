import SwiftUI
import SwiftData

/// Progress photos + tape measurements. Capture only:
/// no body-fat estimate is computed anywhere in this view.
struct PhotoTapeStubView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ProgressPhotoSet.date, order: .reverse) private var photoSets: [ProgressPhotoSet]

    @State private var note = ""
    @State private var tapeSite = ""
    @State private var tapeFirst = ""
    @State private var tapeSecond = ""
    @State private var tapeUnit = "in"
    @State private var tapes: [TapeMeasurement] = []

    var body: some View {
        PlatonSheet {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    PlatonCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Capture only — no body-fat estimate is computed")
                                .font(.system(size: PlatonType.title3, weight: .semibold))
                            Text("Photos and tape measurements are stored for your own comparison. This app does not estimate body fat from them.")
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
                            Text("Photos can be blurred in the gallery. Blurring is a display choice only and does not change the stored photo.")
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
                            Text("Camera capture is not wired up in this build. Placeholders only — no photo is taken or stored here.")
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
                            HStack(spacing: PlatonLayout.gap) {
                                TextField("First", text: $tapeFirst)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                                TextField("Second", text: $tapeSecond)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                                Picker("Unit", selection: $tapeUnit) {
                                    Text("in").tag("in")
                                    Text("cm").tag("cm")
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 110)
                            }
                            Button("Add measurement") {
                                guard let first = Double(tapeFirst),
                                      let second = Double(tapeSecond),
                                      !tapeSite.isEmpty else { return }
                                tapes.append(TapeMeasurement(site: tapeSite, first: first, second: second, unit: tapeUnit))
                                tapeSite = ""
                                tapeFirst = ""
                                tapeSecond = ""
                            }
                            .platonSecondary()
                            ForEach(tapes) { tape in
                                Text("\(tape.site): \(tape.first.cleanNumber) / \(tape.second.cleanNumber) \(tape.unit)")
                                    .font(.system(size: PlatonType.body))
                            }
                            if tapes.isEmpty {
                                Text("No tape measurements entered yet.")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    TextField("Note", text: $note, axis: .vertical)
                        .textFieldStyle(.roundedBorder)

                    Button("Save entry") {
                        let set = ProgressPhotoSet(
                            date: Date(),
                            photoFilenames: [],
                            tapeMeasurements: tapes,
                            note: note.isEmpty ? nil : note
                        )
                        modelContext.insert(set)
                        try? modelContext.save()
                        dismiss()
                    }
                    .platonPrimary()

                    if photoSets.isEmpty {
                        PlatonEmptyState(message: "No progress photo entries yet.", systemImage: "photo")
                    } else {
                        ForEach(photoSets) { set in
                            PlatonCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(set.date, style: .date)
                                        .font(.system(size: PlatonType.title3, weight: .semibold))
                                    ForEach(set.tapeMeasurements) { tape in
                                        Text("\(tape.site): \(tape.first.cleanNumber) / \(tape.second.cleanNumber) \(tape.unit)")
                                            .font(.system(size: PlatonType.body))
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
        }
    }
}
