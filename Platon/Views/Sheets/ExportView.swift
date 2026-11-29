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
    @Query(sort: \ActivityLog.date) private var activities: [ActivityLog]
    @Query(sort: \CheckInRecord.weekStartDate) private var checkIns: [CheckInRecord]
    @Query private var cycleStates: [CycleState]
    @Query private var profiles: [Profile]
    @Query(sort: \CustomFood.name) private var customFoods: [CustomFood]
    @Query(sort: \SavedMeal.createdAt) private var savedMeals: [SavedMeal]

    @State private var shareURLs: [URL] = []
    @State private var isSharePresented = false
    @State private var showExportError = false

    var body: some View {
        PlatonSheet {
            NavigationStack {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    Text("One CSV file per section. Sections with no entries export headers only. Your data stays on your device; sharing sends the files only where you choose.")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)

                    ForEach(exportSummary, id: \.0) { name, detail in
                        HStack {
                            Text(name).font(.system(size: PlatonType.body))
                            Spacer()
                            Text(detail)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button("Export CSV files") { prepareShare() }
                        .platonPrimary()
                    Spacer()
                }
                .padding(PlatonLayout.margin)
                .navigationTitle("Export your data")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .sheet(isPresented: $isSharePresented) {
                    ActivityView(activityItems: shareURLs)
                }
                .alert("Export failed", isPresented: $showExportError) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("No files could be written. Nothing was shared — try again.")
                }
            }
        }
    }

    /// Summary counts match the CSV rows honestly: workout sessions
    /// are labelled as sessions with their set-row count beside
    /// them (the CSV has one row per set, plus a placeholder row
    /// for a set-less exercise), and saved meals likewise.
    private var exportSummary: [(String, String)] {
        [
            ("Weigh-ins", "\(weighIns.count) rows"),
            ("Food entries", "\(foodEntries.count) rows"),
            ("Workouts", "\(sessions.count) sessions · \(workoutRowCount) rows"),
            ("Hydration", "\(hydrationEntries.count) rows"),
            ("Tape measurements", "\(photoSets.flatMap { $0.tapeMeasurements }.count) rows"),
            ("Activities", "\(activities.count) rows"),
            ("Check-ins", "\(checkIns.count) rows"),
            ("Cycle starts", "\(cycleStates.flatMap { $0.periodStarts }.count) rows"),
            ("Profile & targets", "\(profiles.count) rows"),
            ("Custom foods", "\(customFoods.count) rows"),
            ("Saved meals", "\(savedMeals.count) meals · \(savedMealRowCount) rows"),
        ]
    }

    /// Rows workouts.csv will contain: one per set, one placeholder
    /// row for a set-less exercise, one for a session with no
    /// exercises at all.
    private var workoutRowCount: Int {
        sessions.reduce(0) { total, session in
            if session.exercises.isEmpty { return total + 1 }
            return total + session.exercises.reduce(0) { $0 + max(1, $1.sets.count) }
        }
    }

    private var savedMealRowCount: Int {
        savedMeals.reduce(0) { $0 + max(1, $1.snapshotEntries.count) }
    }

    private func prepareShare() {
        let files = CSVExportService.exportFiles(
            weighIns: weighIns,
            foodEntries: foodEntries,
            sessions: sessions,
            hydrationEntries: hydrationEntries,
            photoSets: photoSets,
            activities: activities,
            checkIns: checkIns,
            cycleStates: cycleStates,
            profiles: profiles,
            customFoods: customFoods,
            savedMeals: savedMeals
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
        // If every write failed, show an error instead of presenting
        // an empty share sheet.
        guard !urls.isEmpty else {
            showExportError = true
            return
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
