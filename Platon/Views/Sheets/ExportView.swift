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
    /// Patch 31 (UN-3f): true while CSV files are being written
    /// off the main thread; the button is disabled and a progress
    /// indicator shows instead of a frozen tap.
    @State private var isExporting = false

    /// Sections that have been downloaded this session, by
    /// filename: their `.td` rewrites to the "Downloaded · …"
    /// wording (JS `renderExportPanel`, L39897).
    @State private var downloadedFilenames: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Patch 59 (E-02): `.set-sec` heading above the
                // intro (it duplicates the page title, as the
                // Appearance heading does).
                Text("Export your data")
                    .font(.system(size: PlatonType.body, weight: .bold))
                    .tracking(-0.24)
                // Patch 67 (V-81): `.set-note` — faint 14/500,
                // line-height 1.45. Wording is unchanged: the
                // reference wording says "in this session"
                // (the web prototype); native data persists on
                // the device, so the session wording would be
                // wrong here.
                Text("One CSV file per section. Sections with no entries export headers only. Your data stays on your device; sharing sends the files only where you choose.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.faint)
                    .lineSpacing(3)

                // Patch 67 (V-81): each section is a `.set-row`
                // BUTTON (min-height 56, 14/16, r18) with `.tn`
                // 700/16 + `.td` muted 14/500 + the download
                // icon (the reference's download SVG in the
                // `.rchev` slot, L39892); tapping a row
                // downloads that section's CSV and rewrites its
                // `.td`. The separate "Export CSV files" button
                // is gone: every file is reachable from its own
                // row, as in the reference — the one-at-a-time
                // share sheet is the native download path (see
                // `downloadSection`). FLAGGED: the bulk
                // share-all-in-one-tap convenience is gone with
                // it; restore the button if that is wanted.
                ForEach(exportSections, id: \.filename) { section in
                    Button {
                        downloadSection(section)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(section.name)
                                    .font(.system(size: PlatonType.body, weight: .bold))
                                    .tracking(-0.16)
                                    .foregroundStyle(PlatonColor.text)
                                Text(sectionDetail(for: section))
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.down.to.line")
                                .font(.system(size: 17))
                                .foregroundStyle(PlatonColor.faint)
                        }
                        .padding(.vertical, 14)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
                    }
                    .buttonStyle(.plain)
                    .disabled(isExporting)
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
        // Patch 31 (UH-1/UH-9): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper; the Done toolbar item is removed
        // (UM-22) — this is a pushed page, so the chrome bar's
        // back circle is the exit.
        .platonSheetTopChrome(title: "Export your data")
        .sheet(isPresented: $isSharePresented) {
            ActivityView(activityItems: shareURLs)
        }
        .alert("Export failed", isPresented: $showExportError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("No files could be written. Nothing was shared — try again.")
        }
    }

    /// The `.td` subline for a section (JS `renderExportPanel`,
    /// L39892/L39897): counts are CSV data rows, singular/plural
    /// exact. After a download, the "Downloaded · …" wording.
    private func sectionDetail(for section: ExportSection) -> String {
        let count = section.rowCount
        if downloadedFilenames.contains(section.filename) {
            if count == 0 {
                return "Downloaded · headers only — nothing logged yet"
            }
            return "Downloaded · \(count) \(count == 1 ? "entry" : "entries")"
        }
        if count == 0 {
            return "Nothing logged yet · CSV with headers only"
        }
        return "\(count) \(count == 1 ? "entry logged" : "entries logged") · CSV"
    }

    /// One section's CSV definition: its display name, filename
    /// (from `CSVExportService.exportFiles`, in the same order),
    /// CSV data-row count (matching what its CSV will contain —
    /// see the count helpers below), and a lazy CSV builder so
    /// building one section's CSV never builds the other
    /// fourteen.
    private struct ExportSection {
        let name: String
        let filename: String
        let rowCount: Int
        let buildCSV: () -> String
    }

    /// All sections, in the reference/export order. Counts match
    /// the CSV rows honestly: workout sessions, saved meals,
    /// programs, and recipes count their CSV rows (one per set /
    /// snapshot entry / program row / ingredient, plus a
    /// placeholder row for an empty one), and tape rows count
    /// one placeholder row per tape-less photo/tape set.
    private var exportSections: [ExportSection] {
        [
            ExportSection(name: "Weigh-ins", filename: "weigh-ins.csv", rowCount: weighIns.count) {
                CSVExportService.weighInsCSV(weighIns)
            },
            ExportSection(name: "Food entries", filename: "food-entries.csv", rowCount: foodEntries.count) {
                CSVExportService.foodEntriesCSV(foodEntries)
            },
            ExportSection(name: "Workouts", filename: "workouts.csv", rowCount: workoutRowCount) {
                CSVExportService.workoutsCSV(sessions)
            },
            ExportSection(name: "Hydration", filename: "hydration.csv", rowCount: hydrationEntries.count) {
                CSVExportService.hydrationCSV(hydrationEntries)
            },
            ExportSection(name: "Tape measurements", filename: "tape-measurements.csv", rowCount: tapeRowCount) {
                CSVExportService.tapeCSV(photoSets)
            },
            ExportSection(name: "Activities", filename: "activities.csv", rowCount: activities.count) {
                CSVExportService.activitiesCSV(activities)
            },
            ExportSection(name: "Check-ins", filename: "check-ins.csv", rowCount: checkIns.count) {
                CSVExportService.checkInsCSV(checkIns)
            },
            ExportSection(name: "Cycle starts", filename: "cycle-starts.csv", rowCount: cycleStates.flatMap { $0.periodStarts }.count) {
                CSVExportService.cycleStartsCSV(cycleStates)
            },
            ExportSection(name: "Profile & targets", filename: "profile-targets.csv", rowCount: profiles.count) {
                CSVExportService.profileCSV(profiles)
            },
            ExportSection(name: "Custom foods", filename: "custom-foods.csv", rowCount: customFoods.count) {
                CSVExportService.customFoodsCSV(customFoods)
            },
            ExportSection(name: "Saved meals", filename: "saved-meals.csv", rowCount: savedMealRowCount) {
                CSVExportService.savedMealsCSV(savedMeals)
            },
            ExportSection(name: "Training programs", filename: "training-programs.csv", rowCount: programRowCount) {
                CSVExportService.trainingProgramsCSV(trainingPrograms)
            },
            ExportSection(name: "Favorite foods", filename: "favorite-foods.csv", rowCount: favoriteFoods.count) {
                CSVExportService.favoriteFoodsCSV(favoriteFoods)
            },
            ExportSection(name: "Custom drinks", filename: "custom-drinks.csv", rowCount: customDrinks.count) {
                CSVExportService.customDrinksCSV(customDrinks)
            },
            ExportSection(name: "Recipes", filename: "recipes.csv", rowCount: recipeRowCount) {
                CSVExportService.recipesCSV(recipes)
            },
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

    /// Builds one section's CSV string on the main actor (the
    /// string is read from the `@Query` models), then writes
    /// the file off the main thread (Patch 31, UN-3f) with a
    /// progress state, and presents the share sheet for that
    /// one file — the native download path. Only the plain
    /// `(filename, csv)` pair crosses into the detached task,
    /// so no SwiftData model is touched off the main actor.
    /// A failed write shows the export-failed alert instead
    /// of an empty share sheet; a successful write marks the
    /// section downloaded, rewriting its `.td`.
    private func downloadSection(_ section: ExportSection) {
        guard !isExporting else { return }
        isExporting = true
        let fileData = (section.filename, section.buildCSV())
        Task.detached {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileData.0)
            // Only share a file that actually wrote: a failed
            // write must not hand the share sheet a missing file.
            let wrote: Bool
            do {
                try fileData.1.write(to: url, atomically: true, encoding: .utf8)
                wrote = true
            } catch {
                wrote = false
            }
            await MainActor.run {
                isExporting = false
                guard wrote else {
                    showExportError = true
                    return
                }
                shareURLs = [url]
                downloadedFilenames.insert(section.filename)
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
