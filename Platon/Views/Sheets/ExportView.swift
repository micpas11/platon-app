import SwiftUI
import SwiftData
import UIKit

/// Data export: one CSV per section, shared with the system share sheet.
/// Headers only when a section is empty.
struct ExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]
    @Query(sort: \FoodEntry.date) private var foodEntries: [FoodEntry]
    @Query(sort: \WorkoutSession.date) private var sessions: [WorkoutSession]
    @Query(sort: \HydrationEntry.date) private var hydrationEntries: [HydrationEntry]
    @Query(sort: \ProgressPhotoSet.date) private var photoSets: [ProgressPhotoSet]

    @State private var shareURLs: [URL] = []
    @State private var isSharePresented = false

    var body: some View {
        PlatonSheet {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Export your data")
                    .font(.system(size: PlatonType.title2, weight: .semibold))
                Text("One CSV file per section. Sections with no entries export headers only. Your data stays on your device; sharing sends the files only where you choose.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)

                ForEach(exportSummary, id: \.0) { name, count in
                    HStack {
                        Text(name).font(.system(size: PlatonType.body))
                        Spacer()
                        Text("\(count) rows")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }

                Button("Export CSV files") { prepareShare() }
                    .platonPrimary()
                Button("Done") { dismiss() }
                    .platonSecondary()
                Spacer()
            }
            .padding(PlatonLayout.margin)
            .sheet(isPresented: $isSharePresented) {
                ActivityView(activityItems: shareURLs)
            }
        }
    }

    private var exportSummary: [(String, Int)] {
        [
            ("Weigh-ins", weighIns.count),
            ("Food entries", foodEntries.count),
            ("Workouts", sessions.count),
            ("Hydration", hydrationEntries.count),
            ("Tape measurements", photoSets.flatMap { $0.tapeMeasurements }.count),
        ]
    }

    private func prepareShare() {
        let files = CSVExportService.exportFiles(
            weighIns: weighIns,
            foodEntries: foodEntries,
            sessions: sessions,
            hydrationEntries: hydrationEntries,
            photoSets: photoSets
        )
        let directory = FileManager.default.temporaryDirectory
        var urls: [URL] = []
        for file in files {
            let url = directory.appendingPathComponent(file.filename)
            // Only share files that actually wrote: a failed write
            // must not hand the share sheet a missing file.
            do {
                try file.csv.write(to: url, atomically: true, encoding: .utf8)
                urls.append(url)
            } catch {
                continue
            }
        }
        shareURLs = urls
        isSharePresented = true
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
