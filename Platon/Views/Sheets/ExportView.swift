import SwiftUI
import SwiftData
import UIKit

/// Data export: one CSV per section, shared with the system share sheet.
/// Headers only when a section is empty.
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the caller
/// presents this inside its flow's single NavigationStack. The
/// system share sheet is the only remaining modal here (see the
/// `.sheet` below): UIActivityViewController has no push
/// equivalent and is a share action, not a menu.
struct ExportView: View {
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
    @Query(sort: \TrainingProgram.createdAt) private var trainingPrograms: [TrainingProgram]
    @Query(sort: \FavoriteFood.foodKey) private var favoriteFoods: [FavoriteFood]
    @Query(sort: \CustomDrink.name) private var customDrinks: [CustomDrink]
    @Query(sort: \Recipe.name) private var recipes: [Recipe]

    @State private var shareURLs: [URL] = []
    @State private var isSharePresented = false
    @State private var showExportError = false
    @State private var showPartialExportError = false
    @State private var failedFilenames: [String] = []
    /// Patch 31 (UN-3f): true while CSV files are being written
    /// off the main thread; the button is disabled and a progress
    /// indicator shows instead of a frozen tap.
    @State private var isExporting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Patch 59 (E-02): `.set-sec` heading above the
                // intro (it duplicates the page title, as the
                // Appearance heading does).
                Text("Export your data")
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .tracking(-0.24)
                // Patch 59 (E-03): faint intro.
                Text("One CSV file per section. Sections with no entries export headers only. Your data stays on your device; sharing sends the files only where you choose.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(PlatonColor.faint)

                // Patch 59 (E-01): shared-row composition —
                // surface fill, radius 18, padding 14/16 — in
                // place of full glass cards. Name 16/600 left,
                // detail muted 14/500 right (`.export-note`).
                // Counts and contents are unchanged.
                ForEach(exportSummary, id: \.0) { name, detail in
                    HStack {
                        Text(name)
                            .font(.system(size: PlatonType.body, weight: .semibold))
                        Spacer()
                        Text(detail)
                            .font(.system(size: PlatonType.sub, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
                }

                Button("Export CSV files") { prepareShare() }
                    .platonPrimary()
                    .disabled(isExporting)
                    .alert("Some files could not be written", isPresented: $showPartialExportError) {
                        Button("Share the files that were written") {
                            isSharePresented = true
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("These sections failed to write and will not be in the shared export: \(failedFilenames.joined(separator: ", ")). Share the rest, or cancel and try again.")
                    }
                if isExporting {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Preparing export…")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Patch 31 (UH-1/UH-9): the field background (the ScrollView
        // already carried margin + clearance) and the shared page
        // title; the Done toolbar item is removed (UM-22) — this is
        // a pushed page, so the back chevron is the exit.
        .background(PlatonField())
        .platonPageTitle("Export your data")
        .sheet(isPresented: $isSharePresented) {
            ActivityView(activityItems: shareURLs)
        }
        .alert("Export failed", isPresented: $showExportError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("No files could be written. Nothing was shared — try again.")
        }
    }

    /// Summary counts match the CSV rows honestly: workout sessions
    /// are labelled as sessions with their set-row count beside
    /// them (the CSV has one row per set, plus a placeholder row
    /// for a set-less exercise), and saved meals, programs, and
    /// recipes likewise. Tape rows count one placeholder row per
    /// tape-less photo/tape set, matching tapeCSV.
    private var exportSummary: [(String, String)] {
        [
            ("Weigh-ins", "\(weighIns.count) rows"),
            ("Food entries", "\(foodEntries.count) rows"),
            ("Workouts", "\(sessions.count) sessions · \(workoutRowCount) rows"),
            ("Hydration", "\(hydrationEntries.count) rows"),
            ("Tape measurements", "\(tapeRowCount) rows"),
            ("Activities", "\(activities.count) rows"),
            ("Check-ins", "\(checkIns.count) rows"),
            ("Cycle starts", "\(cycleStates.flatMap { $0.periodStarts }.count) rows"),
            ("Profile & targets", "\(profiles.count) rows"),
            ("Custom foods", "\(customFoods.count) rows"),
            ("Saved meals", "\(savedMeals.count) meals · \(savedMealRowCount) rows"),
            ("Training programs", "\(trainingPrograms.count) programs · \(programRowCount) rows"),
            ("Favorite foods", "\(favoriteFoods.count) rows"),
            ("Custom drinks", "\(customDrinks.count) rows"),
            ("Recipes", "\(recipes.count) recipes · \(recipeRowCount) rows"),
        ]
    }

    private var tapeRowCount: Int {
        photoSets.reduce(0) { $0 + max(1, $1.tapeMeasurements.count) }
    }

    /// Rows training-programs.csv will contain, mirroring
    /// CSVExportService.trainingProgramsCSV: one per day exercise
    /// or routine exercise, one placeholder per exercise-less day
    /// or routine, one placeholder for a program with neither.
    private var programRowCount: Int {
        trainingPrograms.reduce(0) { total, program in
            let dayRows = program.days.reduce(0) { $0 + max(1, $1.exercises.count) }
            let routineRows = program.accessoryRoutines.reduce(0) { $0 + max(1, $1.exercises.count) }
            return total + max(1, dayRows + routineRows)
        }
    }

    private var recipeRowCount: Int {
        recipes.reduce(0) { $0 + max(1, $1.ingredientItems.count) }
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

    /// Builds the CSV strings on the main actor (the strings are
    /// read from the `@Query` models), then writes the files off
    /// the main thread (Patch 31, UN-3f) with a progress state.
    /// Only plain `(filename, csv)` pairs cross into the detached
    /// task, so no SwiftData model is touched off the main actor.
    /// The UI outcome (share sheet / partial / total failure) is
    /// applied back on the main actor, exactly as before.
    private func prepareShare() {
        guard !isExporting else { return }
        isExporting = true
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
            savedMeals: savedMeals,
            trainingPrograms: trainingPrograms,
            favoriteFoods: favoriteFoods,
            customDrinks: customDrinks,
            recipes: recipes
        )
        let fileData = files.map { ($0.filename, $0.csv) }
        Task.detached {
            let directory = FileManager.default.temporaryDirectory
            var urls: [URL] = []
            var failed: [String] = []
            for file in fileData {
                let url = directory.appendingPathComponent(file.0)
                // Only share files that actually wrote: a failed
                // write must not hand the share sheet a missing file.
                do {
                    try file.1.write(to: url, atomically: true, encoding: .utf8)
                    urls.append(url)
                } catch {
                    failed.append(file.0)
                    continue
                }
            }
            await MainActor.run {
                isExporting = false
                // If every write failed, show an error instead of
                // presenting an empty share sheet.
                guard !urls.isEmpty else {
                    showExportError = true
                    return
                }
                shareURLs = urls
                // A partial failure is surfaced, never silent: the
                // user chooses whether to share the subset that
                // wrote, knowing exactly which sections are
                // missing. (The service itself never throws — it
                // returns the CSV strings; failures happen at
                // these writes, and are collected here.)
                if !failed.isEmpty {
                    failedFilenames = failed
                    showPartialExportError = true
                    return
                }
                isSharePresented = true
            }
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
