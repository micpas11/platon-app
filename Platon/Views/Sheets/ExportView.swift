import SwiftUI
import SwiftData
import UIKit
// Patch 100: UTType.commaSeparatedText for the CSV file importer.
import UniformTypeIdentifiers

/// Data export: Export All writes one merged CSV with every
/// section (Patch 127); Share Selected shares individual CSVs
/// per section. Headers only when a section is empty.
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the caller
/// presents this inside its flow's single NavigationStack. The
/// system share sheet is presented from UIKit directly (see
/// `presentShareSheet`, Patch 122): UIActivityViewController
/// has no push equivalent and is a share action, not a menu.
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
    // Patch 100: DEXA results export/import. (Requires
    // DEXAResult in the app schema — see the coordinator
    // report; this view only queries it.)
    @Query(sort: \DEXAResult.date) private var dexaResults: [DEXAResult]
    // Patch 103: Steps export/import (StepEntry rows are the
    // only step data; see CSVExportService.stepsCSV).
    @Query(sort: \StepEntry.date) private var stepEntries: [StepEntry]

    // Patch 100: import applies its outcomes through this
    // context, on the main actor, and saves once per import.
    @Environment(\.modelContext) private var modelContext

    @State private var showExportError = false
    /// Patch 100: import picker / summary / error state. The
    /// summary text is the per-file added/updated/skipped
    /// report; the error text covers picker failures and
    /// runs where every file failed or was unknown.
    @State private var showImporter = false
    @State private var isImporting = false
    @State private var importSummaryText = ""
    @State private var showImportSummary = false
    @State private var importErrorText = ""
    @State private var showImportError = false
    /// Patch 31 (UN-3f): true while CSV files are being written
    /// off the main thread; the button is disabled and a progress
    /// indicator shows instead of a frozen tap.
    @State private var isExporting = false

    /// Sections that have been downloaded this session, by
    /// filename: their `.td` rewrites to the "Downloaded · …"
    /// wording (JS `renderExportPanel`, L39897).
    @State private var downloadedFilenames: Set<String> = []

    /// Patch 103: selected section filenames for multi-select
    /// export. A row tap toggles membership; Export All selects
    /// every section; Share Selected shares only these.
    @State private var selectedFilenames: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Patch 59 (E-02): `.set-sec` heading above the
                // intro (it duplicates the page title, as the
                // Appearance heading does).
                PlatonSectionHeader(title: "Export your data")
                    .padding(.bottom, -PlatonLayout.gap)
                // Patch 67 (V-81): `.set-note` — faint 14/500,
                // line-height 1.45. Wording is unchanged: the
                // reference wording says "in this session"
                // (the web prototype); native data persists on
                // the device, so the session wording would be
                // wrong here.
                Text("Export All writes one CSV file with every section, in order — each section keeps its own header row, and sections with no entries export headers only. Your data stays on your device; sharing sends the file only where you choose. Tap a row to select it, then share just the selected sections as individual CSV files below — or export everything at once.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)

                // Patch 103.1: Export All sits at the top, right
                // after the intro text; Share Selected stays in
                // the footer below. Exactly one Export All
                // button exists on this page.
                Button("Export All") {
                    selectedFilenames = Set(exportSections.map(\.filename))
                    shareMergedExport()
                }
                .platonPrimary()
                .disabled(isExporting)

                // Patch 67 (V-81): each section is a `.set-row`
                // BUTTON (min-height 56, 14/16, r18) with `.tn`
                // 700/16 + `.td` muted 14/500. Patch 103: a row
                // tap TOGGLES the section's selection (leading
                // check circle, `.theme-check` look); sharing
                // happens from Export All above / Share Selected
                // below (see `shareSections`), which restores the
                // bulk share-all-in-one-tap convenience Patch 67
                // flagged as gone.
                ForEach(exportSections, id: \.filename) { section in
                    Button {
                        toggleSelection(section)
                    } label: {
                        HStack(spacing: PlatonLayout.gap) {
                            // Patch 103: `.theme-check` circle
                            // (PlatonOptionRow look) — 25×25, volt
                            // fill + volt-ink check when selected,
                            // 2px surface-3 ring when not. The
                            // trailing download icon is gone: the
                            // row selects, it no longer downloads.
                            ZStack {
                                Circle()
                                    .fill(selectedFilenames.contains(section.filename) ? PlatonColor.volt : .clear)
                                    .frame(width: 25, height: 25)
                                    .overlay(
                                        Circle()
                                            .stroke(selectedFilenames.contains(section.filename) ? PlatonColor.volt : PlatonColor.surface3, lineWidth: 2)
                                    )
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(selectedFilenames.contains(section.filename) ? PlatonColor.voltInk : .clear)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(section.name)
                                    .font(.system(size: PlatonType.body, weight: .bold))
                                    .tracking(PlatonType.trackingRow)
                                    .foregroundStyle(PlatonColor.text)
                                Text(sectionDetail(for: section))
                                    .font(.system(size: PlatonType.sub, weight: .medium))
                                    .foregroundStyle(PlatonColor.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, PlatonLayout.cardPadV)
                        .padding(.horizontal, PlatonLayout.cardPadH)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
                    }
                    .buttonStyle(.plain)
                    .disabled(isExporting)
                }

                // Patch 103: Share Selected shares only the
                // checked rows. Export All lives at the top,
                // right after the intro text (Patch 103.1) —
                // it is not duplicated here.
                Button {
                    shareSections(exportSections.filter { selectedFilenames.contains($0.filename) })
                } label: {
                    HStack(spacing: PlatonLayout.gap) {
                        Text("Share Selected (\(selectedFilenames.count))")
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .tracking(PlatonType.trackingRow)
                            .foregroundStyle(PlatonColor.text)
                        Spacer()
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: PlatonLayout.glyphChevron))
                            .foregroundStyle(PlatonColor.faint)
                    }
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
                }
                .buttonStyle(.plain)
                .disabled(selectedFilenames.isEmpty || isExporting)
                .opacity(selectedFilenames.isEmpty || isExporting ? PlatonOpacity.disabled : 1)

                if isExporting {
                    HStack(spacing: PlatonLayout.gapRow) {
                        ProgressView()
                        Text("Preparing export…")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .frame(maxWidth: .infinity)
                }

                // Patch 100: CSV import (backup/restore). Same
                // heading/note/row treatment as the export
                // sections above; the button opens the system
                // file picker. Import merges into existing data:
                // entries for a day you already have update that
                // day, everything else is added, and nothing is
                // deleted. Files are matched by filename, so only
                // CSV files exported by Platón are read.
                PlatonSectionHeader(title: "Import from CSV")
                    .padding(.bottom, -PlatonLayout.gap)
                Text("Import merges into your existing data: entries for a day you already have update that day, everything else is added, and nothing is deleted. Choose CSV files exported by Platón — individual files are matched by name, and the single merged export file is recognized by its contents, so it imports even if renamed. Unknown files are skipped.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)
                Button {
                    showImporter = true
                } label: {
                    HStack(spacing: PlatonLayout.gap) {
                        Text("Choose CSV files")
                            .font(.system(size: PlatonType.body, weight: .bold))
                            .tracking(PlatonType.trackingRow)
                            .foregroundStyle(PlatonColor.text)
                        Spacer()
                        Image(systemName: "folder")
                            .font(.system(size: PlatonLayout.glyphChevron))
                            .foregroundStyle(PlatonColor.faint)
                    }
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS))
                }
                .buttonStyle(.plain)
                .disabled(isImporting)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 31 (UH-1/UH-9): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper; the Done toolbar item is removed
        // (UM-22) — this is a pushed page, so the chrome bar's
        // back circle is the exit.
        .platonSheetTopChrome(title: "Export your data")
        // Patch 100: the CSV importer, the per-file import
        // summary, and the import-failure dialog. The summary
        // dialog and the error dialog never show together: a run
        // where every file failed or was unknown reports as an
        // error; a run where at least one file imported reports
        // the summary, with the failed lines included in it.
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.commaSeparatedText], allowsMultipleSelection: true) { result in
            handleImportResult(result)
        }
        // Patch 126 (P10): the export/import result dialogs —
        // one grouped overlay (the three results never show
        // together), custom centered dialogs, not system alerts.
        .overlay {
            if showExportError {
                PlatonPopDialog(title: "Export failed", onClose: { showExportError = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("No files could be written. Nothing was shared — try again.")
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("OK") { showExportError = false }
                            .platonPopStart()
                            .padding(.top, 14)
                    }
                }
            } else if showImportSummary {
                PlatonPopDialog(title: "Import complete", onClose: { showImportSummary = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(importSummaryText)
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("OK") { showImportSummary = false }
                            .platonPopStart()
                            .padding(.top, 14)
                    }
                }
            } else if showImportError {
                PlatonPopDialog(title: "Import failed", onClose: { showImportError = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(importErrorText)
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("OK") { showImportError = false }
                            .platonPopStart()
                            .padding(.top, 14)
                    }
                }
            }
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
    /// building one section's CSV never builds the others.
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
            // Patch 100: DEXA results.
            ExportSection(name: "DEXA results", filename: "dexa-results.csv", rowCount: dexaResults.count) {
                CSVExportService.dexaResultsCSV(dexaResults)
            },
            // Patch 103: Steps.
            ExportSection(name: "Steps", filename: "steps.csv", rowCount: stepEntries.count) {
                CSVExportService.stepsCSV(stepEntries)
            },
            // Patch 206 (F183/W6-11): UserDefaults user data
            // (custom units, last-used servings, favorite
            // drinks) — last row, matching exportFiles order.
            ExportSection(name: "User defaults", filename: CSVExportService.userDefaultsFilename, rowCount: userDefaultsRowCount) {
                CSVExportService.userDefaultsCSV()
            },
        ]
    }

    /// Data rows in user-defaults.csv (header excluded).
    private var userDefaultsRowCount: Int {
        max(0, CSVExportService.userDefaultsCSV().components(separatedBy: "\n").count - 1)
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

    /// Patch 103: a row tap toggles the section's membership
    /// in `selectedFilenames`.
    private func toggleSelection(_ section: ExportSection) {
        if selectedFilenames.contains(section.filename) {
            selectedFilenames.remove(section.filename)
        } else {
            selectedFilenames.insert(section.filename)
        }
    }

    /// Builds each given section's CSV string on the main actor
    /// (the strings are read from the `@Query` models), then
    /// writes the files off the main thread (Patch 31, UN-3f)
    /// with a progress state, and presents ONE share sheet for
    /// all of them — the Share Selected path. Only
    /// the plain `(filename, csv)` pairs cross into the
    /// detached task, so no SwiftData model is touched off the
    /// main actor. Any failed write shows the export-failed
    /// dialog instead of a partial share sheet (all or nothing,
    /// matching the old single-file wording); when the share
    /// sheet completes, every shared section is marked
    /// downloaded (Patch 154, F114), rewriting their `.td`
    /// lines. Building only
    /// the given sections keeps the lazy-builder benefit:
    /// sharing two sections never builds the other fifteen.
    private func shareSections(_ sections: [ExportSection]) {
        // Patch 122: `isExporting` stays true from the tap
        // until the activity controller's completion fires, so
        // this guard is the only re-entrancy protection — a
        // second tap while the sheet is up is ignored, and
        // there is no SwiftUI sheet binding anywhere in the
        // presentation path (see `presentShareSheet`).
        guard !isExporting, !sections.isEmpty else { return }
        isExporting = true
        let files = sections.map { ($0.filename, $0.buildCSV()) }
        Task.detached {
            var urls: [URL] = []
            var wroteAll = true
            for fileData in files {
                // Patch 206 (W6-16): unique temp directory per
                // file, cleaned up on share completion — no
                // fixed-name export lingers in tmp.
                do {
                    urls.append(try CSVExportService.writeExportFile(filename: fileData.0, csv: fileData.1))
                } catch {
                    wroteAll = false
                }
            }
            let finishedURLs = urls
            let finishedWroteAll = wroteAll
            let finishedSections = sections
            await MainActor.run {
                guard finishedWroteAll, !finishedURLs.isEmpty else {
                    CSVExportService.cleanupExportFiles(finishedURLs)
                    isExporting = false
                    showExportError = true
                    return
                }
                presentShareSheet(urls: finishedURLs, sections: finishedSections)
            }
        }
    }

    /// Patch 127: Export All writes ONE merged CSV file with
    /// every section (see `CSVExportService.mergedCSV`), shares
    /// that single file, and marks every section downloaded on
    /// a completed share (Patch 154, F114). Same shape as `shareSections`: the merged
    /// string is built on the main actor (the strings are read
    /// from the `@Query` models), the single file is written
    /// off the main thread, and a failed write shows the
    /// export-failed dialog instead of a partial share (all or
    /// nothing). The presentation path is untouched — the same
    /// `presentShareSheet` (Patch 122, state-only handler per
    /// Patch 122.1) presents the one URL, and passing all
    /// sections is what marks every row downloaded.
    private func shareMergedExport() {
        // Same re-entrancy protection as `shareSections`: the
        // guard is the only one, and `isExporting` stays true
        // until the activity controller's completion fires.
        guard !isExporting else { return }
        isExporting = true
        let files = exportSections.map { ($0.filename, $0.buildCSV()) }
        let allSections = exportSections
        Task {
            // Patch 206 (W6-16): merged join + file write off
            // the main actor, into a unique temp directory.
            let merged = await CSVExportService.mergedCSVOffMain(files)
            let url = await Task.detached {
                try? CSVExportService.writeExportFile(
                    filename: CSVExportService.mergedExportFilename, csv: merged)
            }.value
            await MainActor.run {
                guard let url else {
                    isExporting = false
                    showExportError = true
                    return
                }
                presentShareSheet(urls: [url], sections: allSections)
            }
        }
    }

    /// Patch 122: presents the share sheet from UIKit
    /// directly — no SwiftUI `.sheet` anywhere in this path.
    /// The old presentation (Patch 103 `ActivityView`
    /// representable inside `.sheet`, plus the Patch 103.1
    /// Coordinator/completion handshake) froze the app after
    /// Export All on the phone: the sheet closed, the stack
    /// fell back to the Dashboard with the tab bar gone, and
    /// touches stopped responding until a force-quit
    /// (user-confirmed Dec 6 and again Dec 10, on BOTH the
    /// clean Configurator-installed keeper build and an Xcode
    /// debug build — cross-install reproduction, so the
    /// presentation path itself is the fault, not the install).
    /// The 103.1 handshake did not fix it. The failure mode is
    /// a double dismissal: SwiftUI's sheet teardown and
    /// UIKit's own dismissal of the activity controller unwind
    /// the view-controller hierarchy too far. Presenting from
    /// the topmost view controller removes the fragile pattern
    /// entirely: UIKit owns the presentation and the dismissal,
    /// and no SwiftUI binding participates in either. The
    /// completion handler does state work only — it resets
    /// `isExporting` and, on a completed share only (Patch
    /// 154, F114), marks the shared sections downloaded,
    /// all on the main actor — and must never
    /// dismiss anything itself (Patch 122.1: the explicit
    /// dismiss here over-unwound the stack on the Save path).
    /// Dismissing always returns to this Export page;
    /// this page is never dismissed by the share flow.
    /// iPhone-only: no iPad popover source configuration is
    /// needed (the app is iPhone-only and the activity
    /// controller presents full-screen on iPhone).
    @MainActor
    private func presentShareSheet(urls: [URL], sections: [ExportSection]) {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        let presenter = Self.topViewController()
        controller.completionWithItemsHandler = { _, completed, _, error in
            Task { @MainActor in
                // Patch 122.1: UIKit owns dismissal of the
                // activity controller in every path (Cancel,
                // Save, activity pick) — the handler does
                // state work only. The explicit dismiss that
                // was here over-unwound the UIKit stack on
                // the Save path (the Files picker presents
                // a second controller on top), stranding
                // `dashboardPath` while the stack showed
                // the Dashboard root.
                self.isExporting = false
                // Patch 154 (F114): only a completed share
                // marks sections downloaded. Cancel (and a
                // failed save) leaves `completed` false, so
                // the sublines keep their pre-share wording
                // instead of rewriting to "Downloaded".
                // `isExporting` still resets on every path —
                // the page must never strand disabled.
                // Patch 206 (W6-17): downloaded only on a
                // completed share with no error.
                if completed, error == nil {
                    for section in sections {
                        self.downloadedFilenames.insert(section.filename)
                    }
                }
                // Patch 206 (W6-16): remove the unique temp
                // export directories on every completion path.
                CSVExportService.cleanupExportFiles(urls)
            }
        }
        guard let presenter else {
            // No presenting view controller (no key window):
            // never strand the page with `isExporting` stuck
            // true — report the failure instead.
            CSVExportService.cleanupExportFiles(urls)
            isExporting = false
            showExportError = true
            return
        }
        presenter.present(controller, animated: true, completion: nil)
    }

    /// The topmost view controller in the key window's chain,
    /// following `presentedViewController` links. Main actor
    /// only: window-scene access must stay on the main thread.
    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) else { return nil }
        var top = window.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    // MARK: - Patch 100: CSV import

    /// Applies one import outcome on the main actor: new objects
    /// are inserted, then the update closures run against the
    /// existing objects. The caller saves once, after all files
    /// in the pick have been applied.
    private func applyImportOutcome<Model: PersistentModel>(_ outcome: CSVImportService.ImportOutcome<Model>) {
        for object in outcome.toInsert {
            modelContext.insert(object)
        }
        for update in outcome.toUpdate {
            update.apply(update.existing)
        }
    }

    /// Patch 206 (F217): per-type arrays seeded from the
    /// @Query snapshots and appended with each outcome's
    /// inserts, so a second file (or duplicate merged section)
    /// in the same pick dedupes against current state, not
    /// the stale snapshot the view rendered with.
    private struct ImportState {
        var weighIns: [WeighIn]
        var foodEntries: [FoodEntry]
        var sessions: [WorkoutSession]
        var hydrationEntries: [HydrationEntry]
        var photoSets: [ProgressPhotoSet]
        var activities: [ActivityLog]
        var checkIns: [CheckInRecord]
        var cycleStates: [CycleState]
        var profiles: [Profile]
        var customFoods: [CustomFood]
        var savedMeals: [SavedMeal]
        var trainingPrograms: [TrainingProgram]
        var favoriteFoods: [FavoriteFood]
        var customDrinks: [CustomDrink]
        var recipes: [Recipe]
        var dexaResults: [DEXAResult]
        var stepEntries: [StepEntry]
        /// Patch 206 (F183): prepared UserDefaults merges,
        /// applied only after the model save succeeds.
        var pendingDefaults: [CSVImportService.UserDefaultsImport] = []
    }

    /// Dispatches one parsed file by exact filename to its
    /// import function and applies the outcome. Unknown
    /// filenames return nil and are never guessed: the caller
    /// reports them as skipped.
    private func importRows(
        _ rows: [[String: String]],
        filename: String,
        state: inout ImportState
    ) -> CSVImportService.ImportCounts? {
        switch filename {
        case "weigh-ins.csv":
            let outcome = CSVImportService.importWeighIns(rows, existing: state.weighIns)
            applyImportOutcome(outcome); state.weighIns += outcome.toInsert
            return outcome.counts
        case "food-entries.csv":
            let outcome = CSVImportService.importFoodEntries(rows, existing: state.foodEntries)
            applyImportOutcome(outcome); state.foodEntries += outcome.toInsert
            return outcome.counts
        case "workouts.csv":
            let outcome = CSVImportService.importWorkouts(rows, existing: state.sessions)
            applyImportOutcome(outcome); state.sessions += outcome.toInsert
            return outcome.counts
        case "hydration.csv":
            let outcome = CSVImportService.importHydration(rows, existing: state.hydrationEntries)
            applyImportOutcome(outcome); state.hydrationEntries += outcome.toInsert
            return outcome.counts
        case "tape-measurements.csv":
            let outcome = CSVImportService.importTapeMeasurements(rows, existing: state.photoSets)
            applyImportOutcome(outcome); state.photoSets += outcome.toInsert
            return outcome.counts
        case "activities.csv":
            let outcome = CSVImportService.importActivities(rows, existing: state.activities)
            applyImportOutcome(outcome); state.activities += outcome.toInsert
            return outcome.counts
        case "check-ins.csv":
            let outcome = CSVImportService.importCheckIns(rows, existing: state.checkIns)
            applyImportOutcome(outcome); state.checkIns += outcome.toInsert
            return outcome.counts
        case "cycle-starts.csv":
            let outcome = CSVImportService.importCycleStarts(rows, existing: state.cycleStates)
            applyImportOutcome(outcome); state.cycleStates += outcome.toInsert
            return outcome.counts
        case "profile-targets.csv":
            let outcome = CSVImportService.importProfile(rows, existing: state.profiles)
            applyImportOutcome(outcome); state.profiles += outcome.toInsert
            return outcome.counts
        case "custom-foods.csv":
            let outcome = CSVImportService.importCustomFoods(rows, existing: state.customFoods)
            applyImportOutcome(outcome); state.customFoods += outcome.toInsert
            return outcome.counts
        case "saved-meals.csv":
            let outcome = CSVImportService.importSavedMeals(rows, existing: state.savedMeals)
            applyImportOutcome(outcome); state.savedMeals += outcome.toInsert
            return outcome.counts
        case "training-programs.csv":
            let outcome = CSVImportService.importTrainingPrograms(rows, existing: state.trainingPrograms)
            applyImportOutcome(outcome); state.trainingPrograms += outcome.toInsert
            return outcome.counts
        case "favorite-foods.csv":
            let outcome = CSVImportService.importFavoriteFoods(rows, existing: state.favoriteFoods)
            applyImportOutcome(outcome); state.favoriteFoods += outcome.toInsert
            return outcome.counts
        case "custom-drinks.csv":
            let outcome = CSVImportService.importCustomDrinks(rows, existing: state.customDrinks)
            applyImportOutcome(outcome); state.customDrinks += outcome.toInsert
            return outcome.counts
        case "recipes.csv":
            let outcome = CSVImportService.importRecipes(rows, existing: state.recipes)
            applyImportOutcome(outcome); state.recipes += outcome.toInsert
            return outcome.counts
        case "dexa-results.csv":
            let outcome = CSVImportService.importDEXAResults(rows, existing: state.dexaResults)
            applyImportOutcome(outcome); state.dexaResults += outcome.toInsert
            return outcome.counts
        case "steps.csv":
            let outcome = CSVImportService.importSteps(rows, existing: state.stepEntries)
            applyImportOutcome(outcome); state.stepEntries += outcome.toInsert
            return outcome.counts
        case CSVExportService.userDefaultsFilename:
            // Patch 206 (F183/W6-11): prepare only — apply()
            // runs after the model save succeeds (importFiles).
            let prepared = CSVImportService.prepareUserDefaultsImport(rows)
            state.pendingDefaults.append(prepared)
            return prepared.counts
        default:
            return nil
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importErrorText = "No files could be picked: \(error.localizedDescription)"
            showImportError = true
        case .success(let urls):
            Task { await importFiles(urls) }
        }
    }

    /// Reads, parses, and imports each picked file in turn,
    /// then saves once and reports one line per file
    /// (added/updated/skipped). Parsing runs off-main
    /// (Patch 206, W6-16); every model insert/update stays
    /// on the main actor. Picked URLs
    /// are security-scoped, so each is accessed only while it
    /// is being read. A file that cannot be read or parsed is
    /// reported on its own line and never blocks the rest.
    @MainActor
    private func importFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }
        var lines: [String] = []
        var failedLines: [String] = []
        var didChange = false
        var state = ImportState(
            weighIns: weighIns, foodEntries: foodEntries, sessions: sessions,
            hydrationEntries: hydrationEntries, photoSets: photoSets,
            activities: activities, checkIns: checkIns, cycleStates: cycleStates,
            profiles: profiles, customFoods: customFoods, savedMeals: savedMeals,
            trainingPrograms: trainingPrograms, favoriteFoods: favoriteFoods,
            customDrinks: customDrinks, recipes: recipes,
            dexaResults: dexaResults, stepEntries: stepEntries
        )
        for url in urls {
            let filename = url.lastPathComponent
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else {
                failedLines.append("\(filename): could not be read.")
                continue
            }
            // Patch 127: a merged export file is detected by
            // its section markers, never by its name, so it
            // imports even renamed. Each chunk feeds the
            // existing per-section importer unchanged; unknown
            // sections and malformed chunks are reported on
            // their own lines and never block the rest.
            let mergedChunks: [CSVImportService.MergedChunk]?
            do {
                mergedChunks = try await CSVImportService.splitMergedSectionsOffMain(text)
            } catch {
                failedLines.append("\(filename): could not be parsed — \(error.localizedDescription)")
                continue
            }
            if let chunks = mergedChunks {
                for chunk in chunks {
                    switch chunk {
                    case .section(let sectionFilename, let rows):
                        guard let counts = importRows(rows, filename: sectionFilename, state: &state) else {
                            failedLines.append("\(filename): [\(sectionFilename)] skipped — unknown section.")
                            continue
                        }
                        if counts.inserted > 0 || counts.updated > 0 {
                            didChange = true
                        }
                        lines.append("\(filename): [\(sectionFilename)] \(counts.inserted) added, \(counts.updated) updated, \(counts.skipped) skipped.")
                    case .malformed(let sectionFilename, let message):
                        failedLines.append("\(filename): [\(sectionFilename)] could not be imported — \(message)")
                    }
                }
                continue
            }
            let rows: [[String: String]]
            do {
                rows = try await CSVImportService.parseRowsOffMain(text)
            } catch {
                failedLines.append("\(filename): could not be parsed — \(error.localizedDescription)")
                continue
            }
            guard let counts = importRows(rows, filename: filename, state: &state) else {
                failedLines.append("\(filename): skipped — unknown file name.")
                continue
            }
            if counts.inserted > 0 || counts.updated > 0 {
                didChange = true
            }
            lines.append("\(filename): \(counts.inserted) added, \(counts.updated) updated, \(counts.skipped) skipped.")
        }
        // Patch 154 (F117): the final save is checked, not
        // swallowed. If it throws, the run reports failure
        // instead of "Import complete" — nothing persisted,
        // and the user is told so. Per-file parse failures
        // above are unchanged: they stay reported on their
        // own lines, honestly, whether or not the save runs.
        var saveError: Error?
        if didChange {
            do {
                try modelContext.save()
            } catch {
                // Patch 206 (F215): roll back the pending
                // inserts/updates so "Nothing was saved" is
                // true and a later unrelated save cannot
                // persist this failed import.
                modelContext.rollback()
                saveError = error
            }
        }
        // Patch 206 (F183): UserDefaults merges apply only
        // after the model save succeeded (or when no model
        // change needed saving).
        if saveError == nil {
            for pending in state.pendingDefaults { pending.apply() }
        }
        let allLines = lines + failedLines
        if let saveError {
            importErrorText = "The import could not be saved: \(saveError.localizedDescription) Nothing was saved — try importing again."
            showImportError = true
        } else if lines.isEmpty {
            importErrorText = allLines.isEmpty
                ? "No files were selected."
                : allLines.joined(separator: "\n")
            showImportError = true
        } else {
            importSummaryText = allLines.joined(separator: "\n")
            showImportSummary = true
        }
    }
}

/// Patch 122: the SwiftUI `.sheet` + `ActivityView`
/// representable presentation is gone (see
/// `presentShareSheet` for the evidence chain). Nothing
/// below this line references it.
