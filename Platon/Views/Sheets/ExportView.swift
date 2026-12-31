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
    /// Patch 304.3: true only for the root-level import host
    /// MainTabView presents as a fullScreenCover. The pushed
    /// Settings instance leaves this false and its import
    /// button hands off to the root instead of presenting
    /// the picker from inside the navigation stack.
    var importHost = false
    @Environment(\.dismiss) private var dismiss
    @State private var didAutoPresentImportPicker = false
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
    // Patch 265 (P1-14): day-plan additions/names.
    @Query(sort: \DayPlanAddition.date) private var dayPlanAdditions: [DayPlanAddition]
    @Query(sort: \DayPlanName.date) private var dayPlanNames: [DayPlanName]
    /// Patch 275: daily check-in history (AppStorage series).
    @AppStorage(dailyCheckInHistoryStorageKey) private var dailyCheckInHistoryRaw = ""

    // Patch 100: import applies its outcomes through this
    // context, on the main actor, and saves once per import.
    @Environment(\.modelContext) private var modelContext

    @State private var showExportError = false
    @State private var exportErrorMessage = ""
    @State private var activeExportIsAll: Bool?
    @State private var lastExportIsAll = true
    @State private var lastSelectedFilenames: [String] = []
    @State private var exportGeneration = 0
    @State private var currentExportRequest: ExportShareRequest?
    @State private var shareItem: ExportShareItem?
    @State private var shareCompleted = false
    @State private var pendingShareSections: [ExportSection] = []
    @State private var pendingShareURLs: [URL] = []
    /// Patch 100: import picker / summary / error state. The
    /// summary text is the per-file added/updated/skipped
    /// report; the error text covers picker failures and
    /// runs where every file failed or was unknown.
    /// Patch 304: the import picker's delegate, retained
    /// for exactly the picker's lifetime (see
    /// `presentImportPicker`).
    @State private var importPickerCoordinator: ImportPickerCoordinator?
    @State private var isImporting = false
    /// Patch 279 (QA S2): stored so leaving mid-preparation cancels it.
    @State private var importTask: Task<Void, Never>?
    @State private var importSummaryText = ""
    @State private var showImportSummary = false
    @State private var importErrorText = ""
    @State private var showImportError = false
    /// Patch 704: latched once an import result has shown
    /// in the root host, so tapping OK (which clears the
    /// result and dismisses the cover together) cannot
    /// flash the spinner/Cancel back during dismissal.
    @State private var importResultPresented = false
    /// Patch 304.8: no review/choose window (user, Dec 19,
    /// 2026: "just remove that whole window. its pointless,
    /// just do it from the previous window"). Picking files
    /// on the Import/Export page imports them directly and
    /// only the result dialog shows.
    /// Patch 265 (P0-2): the blob-quarantine notice, cached
    /// in state (reading it loads the preserved copies) and
    /// refreshed on appear and on the quarantine
    /// notification.
    @State private var quarantineNotice: String?
    /// Patch 31 (UN-3f): true while CSV files are being written
    /// off the main thread; the button is disabled and a progress
    /// indicator shows instead of a frozen tap.
    @State private var isExporting = false
    /// Patch 704: display only. `isExporting` stays true
    /// until the share sheet completes (it is the
    /// re-entrancy guard), but once the files are handed
    /// to the share sheet the busy spinner / "Preparing
    /// export…" / Cancel must stop showing behind it —
    /// the Dec 30 Simulator run saw them stranded there,
    /// looking stuck. Set when the share request is
    /// posted, cleared when its outcome lands.
    @State private var exportSharePresented = false

    /// Sections that have been downloaded this session, by
    /// filename: their `.td` rewrites to the "Downloaded · …"
    /// wording (JS `renderExportPanel`, L39897).
    @State private var downloadedFilenames: Set<String> = []
    /// Patch 424: user-defaults row count cached in state.
    /// Computing it in `exportSections` built and re-parsed
    /// the whole user-defaults CSV on every body pass.
    /// Patch 514: every derived row count is cached the
    /// same way (workouts/tape/saved meals/programs/
    /// recipes/daily check-ins/cycle starts/user
    /// defaults), keyed by filename — each body pass used
    /// to re-walk all sessions x exercises x sets and
    /// re-decode the daily check-in history just to redraw
    /// counts after a selection tap. Refreshed on appear,
    /// when any table's row count changes, after an
    /// import applies, and on a quarantine notice. The
    /// Patch 424 refresh was wired only to the quarantine
    /// notification, so the user-defaults count read 0 on
    /// every ordinary visit.
    @State private var cachedRowCounts: [String: Int] = [:]

    /// Patch 103: selected section filenames for multi-select
    /// export. A row tap toggles membership; Export All selects
    /// every section; Share Selected shares only these.
    @State private var selectedFilenames: Set<String> = []

    var body: some View {
        // Patch 304.5: the root import host is its OWN
        // opaque screen, never a second copy of this Export
        // page. Rendering the full page inside the cover
        // showed the user a duplicate/ghost Export screen
        // before the picker opened and again behind the
        // result dialog (user video, Dec 18, 2026: "why
        // does the screen do that / show that when I select
        // to import"). The host below is solid
        // `PlatonColor.bg` edge to edge — nothing of the
        // pushed Export page shows through or repeats.
        Group {
            if importHost {
                importHostBody
            } else {
                exportPageBody
            }
        }
    }

    /// Patch 304.8: the root import host is no longer a
    /// "choose your file" window — it has no buttons or
    /// instructions to tap. It exists only as the root
    /// cover (Patch 304.3) whose hierarchy presents the
    /// Files picker, so the picker's dismissal cannot
    /// unwind the Settings stack; the user taps Choose
    /// CSV files on the Import/Export page, picks, the
    /// import runs, and only the result dialog shows
    /// here before OK returns to Import/Export. While
    /// the picker opens / the import runs this is just
    /// a plain progress screen.
    private var importHostBody: some View {
        // Patch 344: opaque edge-to-edge host. The Dec 20 video
        // showed the Progress tab bleeding through this cover,
        // cropped, with Cancel stranded at the bottom — the
        // host now paints its own solid field behind everything
        // and Cancel sits directly under the status line.
        ZStack {
            PlatonColor.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            PlatonSectionHeader(title: "Import from CSV")
            // Patch 704: once the result dialog is up, the
            // "Opening Files… / Importing…" spinner and
            // Cancel hide — they were visible behind
            // "Import complete", looking stuck. The slot
            // keeps its height so nothing jumps behind
            // the sheet.
            if !showImportSummary && !showImportError && !importResultPresented {
            HStack(spacing: PlatonLayout.gapRow) {
                // Patch 691.8: qualified — bare ProgressView() is
                // Platón's Progress TAB (name shadow), which
                // inserted its NavigationStack here and popped
                // Dashboard->Settings->Export on tap.
                SwiftUI.ProgressView()
                Text(isImporting ? "Importing…" : "Opening Files…")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, PlatonLayout.gap)
            // Patch 331: always an exit. If the picker
            // presentation silently fails, this cover used to
            // strand the user until force-quit. Patch 344: it
            // sits under the status, never stranded at the
            // bottom of the screen.
            if !isImporting {
                Button("Cancel") { closeImportHostIfNeeded() }
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            } else {
                Color.clear.frame(height: 44 + PlatonLayout.gap + 44)
            }
            Spacer()
            }
            .padding(PlatonLayout.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .presentationBackground(PlatonColor.bg)
        .overlay { importDialogs }
        .onChange(of: showImportSummary) { _, shown in
            if shown { importResultPresented = true }
        }
        .onChange(of: showImportError) { _, shown in
            if shown { importResultPresented = true }
        }
        .onAppear { hostOnAppear() }
        .onDisappear { pageOnDisappear() }
    }

    private var exportPageBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Patch 59 (E-02): `.set-sec` heading above the
                // intro (it duplicates the page title, as the
                // Appearance heading does).
                PlatonSectionHeader(title: "Import/Export")
                // Patch 67 (V-81): `.set-note` — faint 14/500,
                // line-height 1.45. Wording is unchanged: the
                // reference wording says "in this session"
                // (the web prototype); native data persists on
                // the device, so the session wording would be
                // wrong here.
                Text("Export All writes one CSV file with every section, in order — each section keeps its own header row, and sections with no entries export headers only. Custom exercises are included. Progress photo files are not in the CSV — only their filenames and measurements are, so keep the app (or its photo files) if you need the photos themselves. Your data stays on your device; sharing sends the file only where you choose. Tap a row to select it, then share just the selected sections as individual CSV files below — or export everything at once.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)

                // Patch 265 (P0-2): blob-quarantine notice, in
                // the storage-warning banner's treatment. The
                // wording is BlobQuarantine.userMessage, shared
                // with the app-root banner wiring.
                if let quarantineNotice {
                    HStack(alignment: .top, spacing: PlatonLayout.gap) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.amber)
                        Text(quarantineNotice)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.text)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PlatonLayout.gap)
                    .background(PlatonColor.amber.opacity(0.18))
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                }

                // Patch 295: warn before sharing when photo
                // files exist that the CSV cannot carry.
                if photoSets.contains(where: { !$0.photoFilenames.isEmpty }) {
                    HStack(alignment: .top, spacing: PlatonLayout.gap) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.amber)
                        Text("Your progress photos themselves are not included in any CSV export — only their filenames, dates, and tape measurements. Restoring this file on a new phone will not bring the photo files back.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.text)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PlatonLayout.gap)
                    .background(PlatonColor.amber.opacity(0.18))
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                }

                // Patch 103.1: Export All sits at the top, right
                // after the intro text; Share Selected stays in
                // the footer below. Exactly one Export All
                // button exists on this page.
                Button {
                    // Patch 279 (QA S18): no select-all side
                    // effect — Share Selected count survives.
                    shareMergedExport()
                } label: {
                    // Patch 572: busy grammar in the button
                    // itself, not only the row below it.
                    PlatonBusyLabel(
                        title: "Export All",
                        busyTitle: "Preparing export…",
                        isBusy: isExporting && !exportSharePresented && activeExportIsAll == true)
                }
                .platonPrimary()
                .disabled(isImporting)

                // Patch 691.7: fixed-height busy slot. 691.5
                // kept an animating ProgressView in layout at
                // opacity 0; opening Import/Export then crashed
                // in NavigationPath comparison. Spinner exists
                // only while busy; slot height never changes.
                ZStack {
                    // Patch 704: busy shows only while work is
                    // actually preparing — not behind the
                    // share sheet, and not behind an import
                    // result. The guards (`isExporting` /
                    // `isImporting`) are untouched; this is
                    // display only, and the slot below keeps
                    // its fixed height either way.
                    if (isExporting && !exportSharePresented)
                        || (isImporting && !showImportSummary && !showImportError) {
                        HStack(spacing: PlatonLayout.gapRow) {
                            SwiftUI.ProgressView()
                            Text(isExporting ? "Preparing export…" : "Importing…")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                            if isExporting && !exportSharePresented {
                                Button("Cancel") { cancelExport() }
                                    .platonFont(PlatonType.sub, weight: .bold)
                                    .foregroundStyle(PlatonColor.accent)
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)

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
                                    .platonFont(PlatonType.sub, weight: .semibold)
                                    .foregroundStyle(selectedFilenames.contains(section.filename) ? PlatonColor.voltInk : .clear)
                                    .accessibilityHidden(!selectedFilenames.contains(section.filename))
                            }
                            VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                                Text(section.name)
                                    .platonFont(PlatonType.body, weight: .semibold)
                                    .tracking(PlatonType.trackingRow)
                                    .foregroundStyle(PlatonColor.text)
                                Text(sectionDetail(for: section))
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, PlatonLayout.cardPadV)
                        .padding(.horizontal, PlatonLayout.cardPadH)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .disabled(isExporting || isImporting)
                    // Patch 572: selected is a trait, not
                    // the volt circle alone.
                    .accessibilityAddTraits(
                        selectedFilenames.contains(section.filename) ? .isSelected : [])
                }

                // Patch 103: Share Selected shares only the
                // checked rows. Export All lives at the top,
                // right after the intro text (Patch 103.1) —
                // it is not duplicated here.
                Button {
                    shareSections(exportSections.filter { selectedFilenames.contains($0.filename) })
                } label: {
                    HStack(spacing: PlatonLayout.gap) {
                        if isExporting && !exportSharePresented && activeExportIsAll == false {
                            SwiftUI.ProgressView().controlSize(.small)
                        }
                        Text("Share selected (\(selectedFilenames.count))") // Visual revert (Patch 697): pre-691 label; busy slot kept, see fix log
                            .platonFont(PlatonType.body, weight: .bold)
                            .tracking(PlatonType.trackingRow)
                            .foregroundStyle(PlatonColor.text)
                        Spacer()
                        Image(systemName: "square.and.arrow.up")
                            .platonFont(PlatonLayout.glyphChevron, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.faint)
                    }
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .disabled(selectedFilenames.isEmpty || isImporting)
                .accessibilityHint(selectedFilenames.isEmpty ? "Select at least one file to share." : "")

                // Patch 100: CSV import (backup/restore). Same
                // heading/note/row treatment as the export
                // sections above; the button opens the system
                // file picker. Import merges into existing data:
                // entries for a day you already have update that
                // day, everything else is added, and nothing is
                // deleted. Files are matched by filename, so only
                // CSV files exported by Platón are read.
                PlatonSectionHeader(title: "Import from CSV")
                Text("Import merges into your existing data: entries for a day you already have update that day, everything else is added, and nothing is deleted. Choose CSV files exported by Platón — individual files are matched by name, and the single merged export file is recognized by its contents, so it imports even if renamed. Unknown files are skipped. Files import as soon as you choose them.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)
                Button {
                    // Patch 304.3: the pushed page never
                    // presents the picker itself — it asks
                    // MainTabView for the root import cover.
                    // Only the host instance (already in that
                    // cover) presents directly.
                    if importHost {
                        presentImportPicker()
                    } else {
                        NotificationCenter.default.post(
                            name: .platonOpenCSVImport, object: nil)
                    }
                } label: {
                    HStack(spacing: PlatonLayout.gap) {
                        Text("Choose CSV files")
                            .platonFont(PlatonType.body, weight: .bold)
                            .tracking(PlatonType.trackingRow)
                            .foregroundStyle(PlatonColor.text)
                        Spacer()
                        Image(systemName: "folder")
                            .platonFont(PlatonLayout.glyphChevron, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.faint)
                    }
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .disabled(isImporting || isExporting)

            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 31 (UH-1/UH-9): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper; the Done toolbar item is removed
        // (UM-22) — this is a pushed page, so the chrome bar's
        // back circle is the exit.
        .platonSheetTopChrome(title: "Import/Export")
        // Patch 100: the CSV importer, the per-file import
        // summary, and the import-failure dialog. The summary
        // dialog and the error dialog never show together: a run
        // where every file failed or was unknown reports as an
        // error; a run where at least one file imported reports
        // the summary, with the failed lines included in it.
        // Patch 304: no SwiftUI `.fileImporter` here — its
        // dismissal unwound the whole navigation stack to
        // the Dashboard root while `dashboardPath` still
        // held `.settings`, stranding the tab bar hidden
        // and the gear dead until a force-quit (user video,
        // Dec 18, 2026; the same double-dismissal failure
        // Patch 122 fixed for the share sheet). The picker
        // is a UIKit document picker presented from the
        // topmost view controller instead — see
        // `presentImportPicker`.
        // Patch 568: the export/import results — one grouped
        // overlay host (the three results never show
        // together); native alert / detent sheets.
        .overlay { importDialogs }
        // Patch 265 (P0-2): refresh the quarantine notice on
        // appear and whenever a blob is quarantined while
        // this page is up.
        .onAppear { hostOnAppear() }
        // Patch 514: refresh cached row counts when any
        // table grows/shrinks while the page is up (an
        // import, a background save). The signature is
        // table counts only — cheap per body pass.
        .onChange(of: rowCountSignature) { _, _ in
            refreshRowCounts()
        }
        .onReceive(NotificationCenter.default.publisher(for: .platonBlobQuarantined)) { _ in
            quarantineNotice = BlobQuarantine.userMessage
            refreshRowCounts()
        }
        // Patch 304.8: leaving mid-import cancels it — the
        // unsaved changes roll back and autosave is restored.
        .onDisappear { pageOnDisappear() }
    }


    /// Patch 304.8: result dialogs only — no Review
    /// import gate and no Import cancelled dialog. The
    /// import runs straight after the picker; this shows
    /// the outcome (complete / failed), shared by the
    /// pushed Import/Export page and the root host.
    // Patch 568: export failure is a native info alert; the
    // import results carry a long scrollable report, so they
    // are detent sheets (rich content) with the same text
    // and OK action — swipe/back answers exactly as OK did.
    private var importDialogs: some View {
        Group {
            // Patch 572: a failed export is a banner, not a
            // modal OK to dismiss before retrying (the
            // Patch 565 grammar). The import results below
            // stay detent sheets — they carry a long report
            // a banner would crush (Patch 568).
            if showExportError {
                PlatonFeedbackBanner(
                    message: exportErrorMessage,
                    actionTitle: "Retry",
                    action: { showExportError = false; retryLastExport() }
                ) { showExportError = false }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, PlatonLayout.gap)
            }
            Color.clear.platonDialogHost()
                .platonPickerSheet(
                    isPresented: $showImportSummary,
                    title: "Import complete",
                    onClose: { showImportSummary = false; closeImportHostIfNeeded() }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(importSummaryText)
                            .platonFont(PlatonType.body)
                            .lineSpacing(PlatonType.body * 0.55)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("OK") { showImportSummary = false; closeImportHostIfNeeded() }
                            .platonPopStart()
                            .padding(.top, PlatonLayout.space11)
                    }
                }
            Color.clear.platonDialogHost()
                .platonPickerSheet(
                    isPresented: $showImportError,
                    title: "Import failed",
                    onClose: { showImportError = false; closeImportHostIfNeeded() }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(importErrorText)
                            .platonFont(PlatonType.body)
                            .lineSpacing(PlatonType.body * 0.55)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("OK") { showImportError = false; closeImportHostIfNeeded() }
                            .platonPopStart()
                            .padding(.top, PlatonLayout.space11)
                    }
                }
        }
    }

    private func hostOnAppear() {
        quarantineNotice = BlobQuarantine.userMessage
        // Patch 514: counts refresh on EVERY appear — the
        // Patch 424 refresh only ran on a quarantine
        // notification, leaving user-defaults at 0.
        refreshRowCounts()
        // Patch 304.3: the root host opens the picker
        // itself once the cover has settled, so the
        // user lands straight in Files. The picker is
        // presented from the cover's hierarchy — its
        // dismissal returns here, never to a popped
        // Settings stack; the import then runs and only
        // its result dialog shows inside the cover
        // (Patch 304.8 — no review/choose window).
        if importHost, !didAutoPresentImportPicker {
            didAutoPresentImportPicker = true
            // Patch 572: no artificial 0.35s wait — one
            // runloop turn for the cover to settle, then
            // Files opens.
            DispatchQueue.main.async {
                presentImportPicker()
            }
        }
    }

    private func pageOnDisappear() {
        // Patch 279 (QA S2): leaving mid-import cancels it.
        if isImporting {
            importTask?.cancel()
            modelContext.rollback()
            modelContext.autosaveEnabled = true
        }
    }

    /// The `.td` subline for a section (JS `renderExportPanel`,
    /// L39892/L39897): counts are CSV data rows, singular/plural
    /// exact. After a download, the "Downloaded · …" wording.
    private func sectionDetail(for section: ExportSection) -> String {
        let count = section.rowCount
        // Patch 295: counts are CSV data rows (a workout
        // session is one row per set), so say rows.
        if downloadedFilenames.contains(section.filename) {
            if count == 0 {
                return "Downloaded · headers only — nothing logged yet"
            }
            return "Downloaded · \(count) \(count == 1 ? "row" : "rows")"
        }
        if count == 0 {
            return "Nothing logged yet · CSV with headers only"
        }
        return "\(count) \(count == 1 ? "row" : "rows") · CSV"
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
    /// Patch 514: the sections Export All carries — every
    /// section, cycle starts included, matching the page
    /// copy ("one CSV file with every section") and the
    /// Patch 376 comment. Before, Export All used the
    /// visible-rows list, so a male/unset profile's merged
    /// file silently omitted cycle-starts.csv.
    private var allExportSections: [ExportSection] {
        // Patch 514.1: two typed halves so the compiler
        // checks each separately (same order as before).
        let firstSections: [ExportSection] = [
            ExportSection(name: "Weigh-ins", filename: "weigh-ins.csv", rowCount: weighIns.count) {
                CSVExportService.weighInsCSV(weighIns)
            },
            ExportSection(name: "Food entries", filename: "food-entries.csv", rowCount: foodEntries.count) {
                CSVExportService.foodEntriesCSV(foodEntries)
            },
            ExportSection(name: "Workouts", filename: "workouts.csv", rowCount: cachedRowCounts["workouts.csv"] ?? workoutRowCount) {
                CSVExportService.workoutsCSV(sessions)
            },
            ExportSection(name: "Hydration", filename: "hydration.csv", rowCount: hydrationEntries.count) {
                CSVExportService.hydrationCSV(hydrationEntries)
            },
            ExportSection(name: "Tape measurements", filename: "tape-measurements.csv", rowCount: cachedRowCounts["tape-measurements.csv"] ?? tapeRowCount) {
                CSVExportService.tapeCSV(photoSets)
            },
            ExportSection(name: "Activities", filename: "activities.csv", rowCount: activities.count) {
                CSVExportService.activitiesCSV(activities)
            },
            ExportSection(name: "Check-ins", filename: "check-ins.csv", rowCount: checkIns.count) {
                CSVExportService.checkInsCSV(checkIns)
            },
            ExportSection(name: "Daily check-ins", filename: CSVExportService.dailyCheckInsFilename, rowCount: cachedRowCounts[CSVExportService.dailyCheckInsFilename] ?? dailyCheckInHistory(from: dailyCheckInHistoryRaw).count) {
                CSVExportService.dailyCheckInsCSV(dailyCheckInHistory(from: dailyCheckInHistoryRaw))
            },
            ExportSection(name: "Cycle starts", filename: "cycle-starts.csv", rowCount: cachedRowCounts["cycle-starts.csv"] ?? cycleStates.flatMap { $0.periodStarts }.count) {
                CSVExportService.cycleStartsCSV(cycleStates)
            },
            ExportSection(name: "Profile & targets", filename: "profile-targets.csv", rowCount: profiles.count) {
                CSVExportService.profileCSV(profiles, weighIns: weighIns)
            },
        ]
        let restSections: [ExportSection] = [
            ExportSection(name: "Custom foods", filename: "custom-foods.csv", rowCount: customFoods.count) {
                CSVExportService.customFoodsCSV(customFoods)
            },
            ExportSection(name: "Saved meals", filename: "saved-meals.csv", rowCount: cachedRowCounts["saved-meals.csv"] ?? savedMealRowCount) {
                CSVExportService.savedMealsCSV(savedMeals)
            },
            ExportSection(name: "Training programs", filename: "training-programs.csv", rowCount: cachedRowCounts["training-programs.csv"] ?? programRowCount) {
                CSVExportService.trainingProgramsCSV(trainingPrograms)
            },
            ExportSection(name: "Favorite foods", filename: "favorite-foods.csv", rowCount: favoriteFoods.count) {
                CSVExportService.favoriteFoodsCSV(favoriteFoods)
            },
            ExportSection(name: "Custom drinks", filename: "custom-drinks.csv", rowCount: customDrinks.count) {
                CSVExportService.customDrinksCSV(customDrinks)
            },
            ExportSection(name: "Recipes", filename: "recipes.csv", rowCount: cachedRowCounts["recipes.csv"] ?? recipeRowCount) {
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
            // Patch 265 (P1-14): day-plan additions/names,
            // before the user-defaults row (which stays last,
            // matching exportFiles order).
            ExportSection(name: "Day plans", filename: CSVExportService.dayPlanFilename, rowCount: dayPlanAdditions.count + dayPlanNames.count) {
                CSVExportService.dayPlanCSV(dayPlanAdditions, dayPlanNames)
            },
            // Patch 206 (F183/W6-11): UserDefaults user data
            // (custom units, last-used servings, favorite
            // drinks) — last row, matching exportFiles order.
            ExportSection(name: "User defaults", filename: CSVExportService.userDefaultsFilename, rowCount: userDefaultsRowCount) {
                CSVExportService.userDefaultsCSV()
            },
        ]
        return firstSections + restSections
    }

    /// The rows shown for selection. Patch 376: the Cycle
    /// starts row follows the female-only gate — hidden
    /// for a male/unset profile, unless starts were
    /// actually logged earlier, because hiding a user's
    /// own data from export would trap it. Export All
    /// (shareMergedExport) uses `allExportSections`, so
    /// the file carries the section either way; only the
    /// selectable row is gated.
    private var exportSections: [ExportSection] {
        let cycleVisible = cycleTrackingAvailable(sex: profiles.first?.sex)
            || !cycleStates.flatMap { $0.periodStarts }.isEmpty
        return cycleVisible ? allExportSections
            : allExportSections.filter { $0.filename != "cycle-starts.csv" }
    }

    /// Data rows in user-defaults.csv (header excluded).
    private var userDefaultsRowCount: Int {
        // Patch 295: parse, don't count lines — quoted
        // values may contain newlines. Patch 424/514:
        // cached in `cachedRowCounts`; refreshed on
        // appear (see `refreshRowCounts`).
        cachedRowCounts[CSVExportService.userDefaultsFilename] ?? 0
    }

    /// Patch 514: cheap change signature for the cached
    /// row counts — table counts plus the daily check-in
    /// raw string. A same-count edit made while this page
    /// is up cannot happen (the page is the top surface;
    /// imports refresh explicitly after applying).
    private var rowCountSignature: String {
        // Patch 514.1: explicit sub-expressions — the single
        // 19-element literal with `map(String.init)` timed
        // out the type checker (ExportView.swift:671).
        let firstCounts: [Int] = [weighIns.count, foodEntries.count,
                                  sessions.count, hydrationEntries.count,
                                  photoSets.count, activities.count,
                                  checkIns.count, cycleStates.count,
                                  profiles.count, customFoods.count]
        let restCounts: [Int] = [savedMeals.count, trainingPrograms.count,
                                 favoriteFoods.count, customDrinks.count,
                                 recipes.count, dexaResults.count,
                                 stepEntries.count, dayPlanAdditions.count,
                                 dayPlanNames.count]
        let counts: [Int] = firstCounts + restCounts
        let joined: String = counts.map { String($0) }.joined(separator: "|")
        return joined + "#" + dailyCheckInHistoryRaw
    }

    /// Patch 514: recompute every derived row count once
    /// and cache it. The user-defaults count still parses
    /// the built CSV (Patch 295: quoted values may contain
    /// newlines) — once per refresh, not per body pass.
    private func refreshRowCounts() {
        cachedRowCounts = [
            "workouts.csv": workoutRowCount,
            "tape-measurements.csv": tapeRowCount,
            CSVExportService.dailyCheckInsFilename:
                dailyCheckInHistory(from: dailyCheckInHistoryRaw).count,
            "cycle-starts.csv": cycleStates.flatMap { $0.periodStarts }.count,
            "saved-meals.csv": savedMealRowCount,
            "training-programs.csv": programRowCount,
            "recipes.csv": recipeRowCount,
            CSVExportService.userDefaultsFilename:
                (try? CSVImportService.parseRows(CSVExportService.userDefaultsCSV()).count) ?? 0,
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
        guard !isExporting, !isImporting, !sections.isEmpty else { return }
        isExporting = true
        exportSharePresented = false
        activeExportIsAll = false
        lastExportIsAll = false
        lastSelectedFilenames = sections.map(\.filename)
        exportGeneration += 1
        let generation = exportGeneration
        Task { @MainActor in
            // Patch 423: one yield so "Preparing export…"
            // paints, then build straight through. Yielding
            // between sections let the page body re-evaluate
            // per section — and every body pass recomputes
            // `exportSections`, including building and
            // re-parsing the whole user-defaults CSV just
            // for its row count — stretching a sub-second
            // build into seconds of apparent hang before
            // the share sheet (Dec 21 8:36 PM video).
            // Patch 691: yield did not guarantee a painted
            // busy frame before the main-actor CSV build.
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard generation == exportGeneration else { return }
            let files: [(filename: String, csv: String)] = sections.map {
                ($0.filename, $0.buildCSV())
            }
            writeAndShareSections(files: files, sections: sections, generation: generation)
        }
    }

    private func writeAndShareSections(files: [(String, String)], sections: [ExportSection], generation: Int) {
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
                guard generation == exportGeneration else { CSVExportService.cleanupExportFiles(finishedURLs); return }
                guard finishedWroteAll, !finishedURLs.isEmpty else {
                    CSVExportService.cleanupExportFiles(finishedURLs)
                    isExporting = false
                    activeExportIsAll = nil
                    exportErrorMessage = "Export failed — no files could be written. Nothing was shared."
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
        guard !isExporting, !isImporting else { return }
        isExporting = true
        exportSharePresented = false
        activeExportIsAll = true
        lastExportIsAll = true
        exportGeneration += 1
        let generation = exportGeneration
        Task { @MainActor in
            // Patch 423: one yield so "Preparing export…"
            // paints, then build straight through — see
            // `shareSections` for why per-section yields
            // stretched the build into an apparent hang.
            // Patch 691: yield did not guarantee a painted
            // busy frame before the main-actor CSV build.
            try? await Task.sleep(nanoseconds: 80_000_000)
            // Patch 377: sections (and their row counts)
            // computed once, not twice.
            // Patch 514: Export All carries EVERY section
            // (cycle starts included even when its row is
            // gated off the page) — see allExportSections.
            guard generation == exportGeneration else { return }
            let allSections = allExportSections
            let files: [(filename: String, csv: String)] = allSections.map {
                ($0.filename, $0.buildCSV())
            }
            // Patch 206 (W6-16): merged join + file write off
            // the main actor, into a unique temp directory.
            let merged = await CSVExportService.mergedCSVOffMain(files)
            let url = await Task.detached {
                try? CSVExportService.writeExportFile(
                    filename: CSVExportService.mergedExportFilename, csv: merged)
            }.value
            await MainActor.run {
                guard generation == exportGeneration else { if let url { CSVExportService.cleanupExportFiles([url]) }; return }
                guard let url else {
                    isExporting = false
                    activeExportIsAll = nil
                    exportErrorMessage = "Export failed — no files could be written. Nothing was shared."
                    showExportError = true
                    return
                }
                presentShareSheet(urls: [url], sections: allSections)
            }
        }
    }

    private func cancelExport() {
        exportGeneration += 1
        currentExportRequest?.cancel()
        currentExportRequest = nil
        isExporting = false
        exportSharePresented = false
        activeExportIsAll = nil
    }

    private func retryLastExport() {
        if lastExportIsAll {
            shareMergedExport()
        } else {
            let sections = exportSections.filter { lastSelectedFilenames.contains($0.filename) }
            shareSections(sections.isEmpty ? exportSections.filter { selectedFilenames.contains($0.filename) } : sections)
        }
    }

    /// Patch 525: the share sheet is presented by the
    /// root-level host in MainTabView, never from inside
    /// this pushed page. Evidence chain: Patch 122 moved
    /// the share sheet off SwiftUI's `.sheet` to a UIKit
    /// presentation from the topmost controller (Dec 6/10:
    /// sheet closed, stack fell back to the Dashboard, tab
    /// bar gone); Patches 304.1/423/424 refined WHICH
    /// controller that is (visible page, on-screen child).
    /// Dec 25, 2026 video, on a build with all of that:
    /// Export All is fast (~1s to the share sheet, 244 KB
    /// file), but the Dashboard is already behind the
    /// share sheet and the tab bar is gone after Save to
    /// Files — the stack unwound at presentation time and
    /// `dashboardPath` stranded, exactly the Patch 304
    /// import failure. Import was fixed by Patch 304.3's
    /// root-level host cover, outside the stack; export
    /// now uses the same proven pattern. This page only
    /// hands the written files over; the host presents
    /// the activity controller from the cover and calls
    /// back after the sheet AND the cover have fully
    /// dismissed, so no ExportView state changes inside a
    /// dismissal transition either (Patch 304.1 lesson).
    /// The callback does state work only and dismisses
    /// nothing (Patch 122.1). Dismissing always returns
    /// to this Export page, exactly as left.
    /// iPhone-only: no iPad popover source configuration
    /// is needed (the app is iPhone-only and the activity
    /// controller presents full-screen on iPhone).
    @MainActor
    private func presentShareSheet(urls: [URL], sections: [ExportSection]) {
        let request = ExportShareRequest(urls: urls) { [self] outcome in
            Task { @MainActor in
                self.isExporting = false
                self.exportSharePresented = false
                self.activeExportIsAll = nil
                self.currentExportRequest = nil
                switch outcome {
                case .finished(let completed):
                    if completed {
                        for section in sections {
                            self.downloadedFilenames.insert(section.filename)
                        }
                    }
                case .cancelled:
                    break
                case .failedToPresent:
                    self.exportErrorMessage = "Your export is ready, but the share sheet couldn't open. Nothing was shared."
                    self.showExportError = true
                }
                CSVExportService.cleanupExportFiles(urls)
            }
        }
        currentExportRequest = request
        // Patch 704: from here the share sheet owns the
        // screen — hide the busy spinner/Cancel behind it.
        // `isExporting` stays true as the guard until the
        // outcome callback above.
        exportSharePresented = true
        NotificationCenter.default.post(name: .platonOpenExportShare, object: request)
    }

    /// The topmost view controller in the key window's chain.
    /// Patch 304.1: descend into navigation/tab children to the
    /// actually-visible controller, not just the root hosting
    /// controller. Patch 304 presented the import picker from
    /// the root while Export was pushed two levels deep; the
    /// picker returned to Export, then the stack still unwound
    /// to the Dashboard root with `dashboardPath` stranded
    /// (user video, Dec 18, 2026). Presenting from the visible
    /// controller keeps the modal in the pushed page's own
    /// hierarchy. Main actor only: window-scene access must
    /// stay on the main thread.
    /// Patch 423: descend only through containers
    /// (presented / navigation / tab, plus a container
    /// child of a hosting controller) and STOP at the
    /// visible page's own controller. The old
    /// `children.last` descent kept going into arbitrary
    /// child hosting controllers of the Export page
    /// (overlays/dialog hosts), so the share sheet was
    /// presented from a controller that is not the page —
    /// Dec 21 8:36 PM video: Export All jumped straight
    /// to the Dashboard and the sheet arrived seconds
    /// later over it. The presenter is now the Export
    /// page itself; dismissal returns here.
    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) else { return nil }
        var top = window.rootViewController
        while let current = top {
            if let presented = current.presentedViewController {
                top = presented
            } else if let navigation = current as? UINavigationController,
                      let visible = navigation.visibleViewController {
                top = visible
            } else if let tab = current as? UITabBarController,
                      let selected = tab.selectedViewController {
                top = selected
            } else if let visibleChild = current.children.first(where: {
                Self.isOnScreen($0, in: window)
            }) {
                // Patch 424: descend only into the child that
                // is actually on screen. Patch 423 took the
                // FIRST navigation/tab container child — but
                // the SwiftUI TabView host contains every
                // tab's stack, so "first" is the Hydration
                // tab, not the selected Dashboard stack the
                // Export page lives in. Presenting from a
                // non-visible tab's controller is what kept
                // the share sheet slow and glitched the tabs
                // after 423 was rebuilt on the phone
                // (Dec 21, 8:48 PM: "still same issues").
                top = visibleChild
            } else {
                break
            }
        }
        return top
    }

    /// Patch 424: a child controller counts as on screen
    /// only when its view is in the key window, not hidden,
    /// and covers the window's centre — the selected tab's
    /// stack does; the other tabs' stacks are hidden or
    /// laid out off-centre by the TabView host.
    @MainActor
    private static func isOnScreen(_ controller: UIViewController, in window: UIWindow) -> Bool {
        // Patch 424.1: `UIViewController.view` is implicitly
        // unwrapped, so a plain `let view = controller.view`
        // infers `UIView?` and every member access after it
        // fails to compile (5 errors, Dec 21 9:19 PM).
        // Unwrap once; no view means not on screen.
        guard let view = controller.view,
              view.window === window, !view.isHidden, view.alpha > 0.01 else { return false }
        let frameInWindow = view.convert(view.bounds, to: window)
        let centre = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        return frameInWindow.contains(centre)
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
        // Patch 265 (P1-14): day-plan stores.
        var dayPlanAdditions: [DayPlanAddition]
        var dayPlanNames: [DayPlanName]
        /// Patch 206 (F183): prepared UserDefaults merges,
        /// applied only after the model save succeeds.
        /// Patch 514: at most ONE entry — the merge
        /// prepared from every user-defaults section picked
        /// so far, in pick order (see importRows).
        var pendingDefaults: [CSVImportService.UserDefaultsImport] = []
        /// Patch 514: every user-defaults row picked so
        /// far, accumulated so a second section prepares
        /// against the first section's merge instead of
        /// against pre-import defaults (which clobbered
        /// the first section's custom units, last-used
        /// servings, favorite drinks, live-food cache and
        /// custom exercises when both applied).
        var pendingDefaultsRows: [[String: String]] = []
        /// Patch 514: cumulative counts of the accumulated
        /// rows, so each section reports only its own
        /// marginal added/updated/skipped.
        var pendingDefaultsCounts = CSVImportService.ImportCounts()
        /// Patch 514: the pick carried weigh-in reminder
        /// settings — after applying, the scheduled
        /// reminder is re-synced/cancelled from the
        /// imported values (importing "off" used to leave
        /// the old reminder firing forever).
        var importedReminderSettings = false
        /// Patch 275: prepared daily check-in merges, applied
        /// only after the model save succeeds.
        var pendingDailyCheckIns: [CSVImportService.DailyCheckInImport] = []
        var dailyCheckInRaw: String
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
        case CSVExportService.dayPlanFilename:
            // Patch 265 (P1-14): additions and names share
            // one section; counts combine, unknown kinds
            // count skipped.
            let additions = CSVImportService.importDayPlanAdditions(rows, existing: state.dayPlanAdditions)
            applyImportOutcome(additions); state.dayPlanAdditions += additions.toInsert
            let names = CSVImportService.importDayPlanNames(rows, existing: state.dayPlanNames)
            applyImportOutcome(names); state.dayPlanNames += names.toInsert
            var counts = CSVImportService.ImportCounts()
            counts.inserted = additions.counts.inserted + names.counts.inserted
            counts.updated = additions.counts.updated + names.counts.updated
            counts.skipped = additions.counts.skipped + names.counts.skipped
                + CSVImportService.dayPlanUnknownKindCount(rows)
            return counts
        case CSVExportService.dailyCheckInsFilename:
            // Patch 275: prepare only — apply() runs after
            // the model save succeeds (importFiles).
            let prepared = CSVImportService.prepareDailyCheckInImport(
                rows, existingRaw: state.dailyCheckInRaw)
            state.dailyCheckInRaw = prepared.mergedRaw
            state.pendingDailyCheckIns.append(prepared)
            return prepared.counts
        case CSVExportService.userDefaultsFilename:
            // Patch 206 (F183/W6-11): prepare only — apply()
            // runs after the model save succeeds (importFiles).
            // Patch 514: accumulate rows across sections
            // and re-prepare the whole merge, replacing the
            // pending one — the same chaining daily
            // check-ins already had. Preparing each section
            // against pre-import defaults and applying both
            // made the second overwrite the first's merge.
            // The accumulated rows are a prefix of the new
            // preparation, so the count delta is exactly
            // this section's contribution.
            state.pendingDefaultsRows += rows
            if rows.contains(where: { row in
                (row["kind"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == "app_storage"
                    && (row["key"] == "platon.weighInReminderEnabled"
                        || row["key"] == "platon.weighInReminderMinutes")
            }) {
                state.importedReminderSettings = true
            }
            let prepared = CSVImportService.prepareUserDefaultsImport(state.pendingDefaultsRows)
            var delta = CSVImportService.ImportCounts()
            delta.inserted = prepared.counts.inserted - state.pendingDefaultsCounts.inserted
            delta.updated = prepared.counts.updated - state.pendingDefaultsCounts.updated
            delta.skipped = prepared.counts.skipped - state.pendingDefaultsCounts.skipped
            state.pendingDefaultsCounts = prepared.counts
            state.pendingDefaults = [prepared]
            return delta
        default:
            return nil
        }
    }

    /// Patch 304.3: closes the root import cover (result
    /// acknowledged, or picker cancelled),
    /// returning to the pushed Export page exactly as left.
    /// No-op on the pushed instance, whose dismiss would pop.
    private func closeImportHostIfNeeded() {
        if importHost { dismiss() }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importErrorText = "No files could be picked: \(error.localizedDescription)"
            showImportError = true
        case .success(let urls):
            importTask = Task { await importFiles(urls) }
        }
    }

    /// Patch 304: presents the CSV picker from UIKit, the
    /// Patch 122 pattern. SwiftUI's `.fileImporter` on this
    /// pushed page dismissed by unwinding the navigation
    /// stack to the Dashboard root without clearing
    /// `dashboardPath` — tab bar stranded hidden, gear
    /// dead, import cancelled by `onDisappear`, nothing
    /// saved (user video, Dec 18, 2026). Presenting a
    /// `UIDocumentPickerViewController` from the topmost
    /// view controller keeps SwiftUI navigation out of
    /// both the presentation and the dismissal: UIKit
    /// owns them, the delegate callbacks do state work
    /// only, and nothing here dismisses anything itself
    /// (the Patch 122.1 lesson). Patch 304.6:
    /// `asCopy: false` hands back the ORIGINAL file, not
    /// an Inbox copy. The saved-meals file lives in
    /// iCloud undownloaded (cloud badge in Files, Dec 19
    /// video/log); the Inbox copy of an undownloaded
    /// ubiquitous file arrived header-only, so the parser
    /// saw 0 rows and reported 0/0/0 even though the
    /// exact file parses to 135 rows / 22 meals. The
    /// original URL is security-scoped (accessed in
    /// `importFiles`) and can be materialized with
    /// `startDownloadingUbiquitousItem` + a coordinated
    /// read. Cancelling changes nothing and shows
    /// nothing, exactly as before.
    @MainActor
    private func presentImportPicker() {
        guard let presenter = Self.topViewController() else {
            importErrorText = "No files could be picked: the file picker could not be opened."
            showImportError = true
            return
        }
        let coordinator = ImportPickerCoordinator(
            onPick: { urls in
                Task { @MainActor in
                    self.importPickerCoordinator = nil
                    self.handleImportResult(.success(urls))
                }
            },
            onCancel: {
                Task { @MainActor in
                    self.importPickerCoordinator = nil
                    // Patch 304.3: cancelling the picker in
                    // the root host closes the cover and
                    // returns to Export untouched.
                    self.closeImportHostIfNeeded()
                }
            }
        )
        importPickerCoordinator = coordinator
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.commaSeparatedText], asCopy: false)
        picker.allowsMultipleSelection = true
        picker.delegate = coordinator
        presenter.present(picker, animated: true) {
            // Patch 331: a silently-failed presentation leaves
            // no delegate callback; surface it instead of
            // stranding the import host.
            if presenter.presentedViewController == nil {
                self.importPickerCoordinator = nil
                self.importErrorText = "No files could be picked: the file picker could not be opened."
                self.showImportError = true
            }
        }
    }

    /// Patch 304: the document picker's delegate. Retained
    /// by `importPickerCoordinator` state for the picker's
    /// lifetime and released in either callback. The
    /// callbacks forward the result and nothing else —
    /// UIKit dismisses the picker itself.
    private final class ImportPickerCoordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void
        private let onCancel: () -> Void

        init(onPick: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]
        ) {
            // Patch 304.1: the delegate fires BEFORE the
            // dismissal transition finishes. Starting the
            // import (state churn, model inserts, result
            // overlay) inside that transition is what still
            // unwound the stack after Patch 304 — the video
            // shows Export return, then pop to Dashboard.
            // Wait for the dismissal to complete, then hand
            // the URLs over. UIKit still owns the dismissal;
            // nothing here dismisses anything.
            if let coordinator = controller.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [onPick] _ in
                    onPick(urls)
                }
            } else {
                DispatchQueue.main.async { [onPick] in onPick(urls) }
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            if let coordinator = controller.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [onCancel] _ in
                    onCancel()
                }
            } else {
                DispatchQueue.main.async { [onCancel] in onCancel() }
            }
        }
    }

    /// Patch 304.5: decode picked CSV bytes. UTF-16 (a
    /// Files/Numbers re-save) is detected by BOM or by
    /// NUL bytes in the head — decoded as UTF-8 it would
    /// parse as garbage columns and import nothing.
    /// UTF-8 first, ISO-Latin-1 last, as before.
    private static func decodeCSVData(_ data: Data) -> String? {
        let head = [UInt8](data.prefix(200))
        let hasUTF16BOM = head.count >= 2
            && ((head[0] == 0xFF && head[1] == 0xFE)
                || (head[0] == 0xFE && head[1] == 0xFF))
        let nulCount = head.filter { $0 == 0 }.count
        if hasUTF16BOM || nulCount > head.count / 4 {
            if let text = String(data: data, encoding: .utf16) {
                return text.replacingOccurrences(of: "\u{FEFF}", with: "")
            }
        }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
    }

    /// Patch 304.5: the plain-English reason a file
    /// imported nothing, with the evidence (size, rows
    /// actually read, first columns seen) so a bare
    /// "0 added" never leaves the user guessing.
    private static func zeroImportReason(
        filename: String, bytes: Int, rowsRead: Int, text: String
    ) -> String {
        let kb = max(1, bytes / 1024)
        // Patch 304.7: CRLF is one Character; split(whereSeparator:) never matched it.
        // Patch 304.9: components(separatedBy:) already yields [String], so
        // .first is a String — .map(String.init) was ambiguous and failed to compile.
        let firstLine = text.components(separatedBy: .newlines).first ?? ""
        let columns = firstLine.split(separator: ",").prefix(4)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: ", ")
        if rowsRead == 0 {
            return "\(filename): no data rows were read from the file (\(kb) KB; first columns: \(columns)). Nothing was imported from it — in Files, make sure the file is downloaded (tap the cloud icon if one shows), then choose it again."
        }
        return "\(filename): \(rowsRead) row\(rowsRead == 1 ? " was" : "s were") read (\(kb) KB; first columns: \(columns)) but none matched a Platón section entry, so nothing was imported from it."
    }

    /// Patch 304.6: reads one picked CSV, materializing
    /// an undownloaded iCloud file first. Starts the
    /// ubiquitous download, then tries plain +
    /// coordinated reads (fuller decode wins, Patch
    /// 304.5); while the best read is still short of
    /// the file's reported size — or header-only for a
    /// file over 1 KB — it waits and re-reads, up to
    /// ~20 seconds. A local file reads once, as before.
    /// Returns nil only when nothing decodes at all.
    private static func readPickedCSV(
        _ url: URL
    ) async -> (text: String, bytes: Int, lines: Int)? {
        let values = try? url.resourceValues(forKeys: [
            .isUbiquitousItemKey, .fileSizeKey,
            .ubiquitousItemDownloadingStatusKey,
        ])
        let isUbiquitous = values?.isUbiquitousItem ?? false
        let expectedBytes = values?.fileSize ?? 0
        if isUbiquitous {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        }
        var best: (text: String, bytes: Int, lines: Int)?
        for attempt in 0..<21 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                if isUbiquitous {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                }
            }
            var candidates: [Data] = []
            if let plain = try? Data(contentsOf: url), !plain.isEmpty {
                candidates.append(plain)
            }
            var coordinatedData: Data?
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(
                readingItemAt: url, options: [], error: &coordinationError
            ) { readURL in
                coordinatedData = try? Data(contentsOf: readURL)
            }
            if coordinationError == nil, let coordinatedData,
               !coordinatedData.isEmpty,
               !candidates.contains(coordinatedData) {
                candidates.append(coordinatedData)
            }
            for data in candidates {
                guard let text = decodeCSVData(data) else { continue }
                let lines = text.components(separatedBy: .newlines) // Patch 304.7: see zeroImportReason
                    .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                    .count
                if best == nil || lines > best!.lines
                    || (lines == best!.lines && data.count > best!.bytes) {
                    best = (text, data.count, lines)
                }
            }
            // Complete when the bytes match the reported
            // size; a header-only read of a >1 KB file is
            // the undownloaded-placeholder shape and is
            // never accepted while retries remain.
            let status = (try? url.resourceValues(
                forKeys: [.ubiquitousItemDownloadingStatusKey]
            ))?.ubiquitousItemDownloadingStatus
            let isDownloaded = !isUbiquitous
                || status == .current || status == .downloaded
            if let best, isDownloaded,
               (expectedBytes > 0 && best.bytes >= expectedBytes)
                || (expectedBytes == 0 && best.lines > 1)
                || (isDownloaded && attempt >= 2 && best.bytes > 0) {
                return best
            }
            if !isUbiquitous, attempt >= 2 { break }
        }
        return best
    }

    /// Reads, parses, and imports each picked file in
    /// turn, then saves directly — Patch 304.8 removed
    /// the review/choose window at the user's request, so
    /// picking the files IS the confirmation and only the
    /// result dialog shows. Parsing runs off-main
    /// (Patch 206, W6-16); every model insert/update stays
    /// on the main actor. Picked URLs
    /// are security-scoped, so each is accessed only while it
    /// is being read. A file that cannot be read or parsed is
    /// reported on its own line and never blocks the rest.
    @MainActor
    private func importFiles(_ urls: [URL]) async {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        // Patch 279 (QA S2): autosave off BEFORE any insert/
        // update is applied, so a half-finished import
        // cannot persist on backgrounding. Restored on
        // every exit below (and by onDisappear if the page
        // goes away mid-import).
        modelContext.autosaveEnabled = false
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
            dexaResults: dexaResults, stepEntries: stepEntries,
            dayPlanAdditions: dayPlanAdditions, dayPlanNames: dayPlanNames,
            dailyCheckInRaw: dailyCheckInHistoryRaw
        )
        for url in urls {
            if Task.isCancelled {
                modelContext.rollback()
                modelContext.autosaveEnabled = true
                return
            }
            let filename = url.lastPathComponent
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            // Patch 304.6: materialize, then read. The
            // Dec 19 video still reported 0/0/0 for the
            // 21 KB iCloud saved-meals.csv (cloud badge,
            // Inbox copy in the log): 0/0/0 is only
            // reachable with zero parsed rows, and the
            // exact file parses off-device to 135 rows /
            // 22 meals / 0 skipped, so the bytes reaching
            // the parser were header-only — the
            // undownloaded iCloud file was never
            // materialized. `readPickedCSV` starts the
            // ubiquitous download, waits for it, and
            // re-reads until the bytes match the file's
            // reported size (or the wait expires, when
            // the 304.5 plain-English reason explains).
            guard let best = await Self.readPickedCSV(url) else {
                failedLines.append("\(filename): could not be read.")
                continue
            }
            let text = best.text
            let fileBytes = best.bytes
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
            if Task.isCancelled {
                modelContext.rollback()
                modelContext.autosaveEnabled = true
                return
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
                        // Patch 700: a skip the importer can
                        // explain says why, under its section.
                        for reason in counts.skipReasons {
                            lines.append("  \(reason)")
                        }
                        if counts.inserted == 0, counts.updated == 0, counts.skipped == 0 {
                            lines.append(Self.zeroImportReason(
                                filename: filename, bytes: fileBytes,
                                rowsRead: rows.count, text: text))
                        }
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
            if Task.isCancelled {
                modelContext.rollback()
                modelContext.autosaveEnabled = true
                return
            }
            // Patch 304.4: contents first, filename second.
            // A renamed / duplicate-suffixed copy still
            // imports as its real section and reaches the
            // import instead of 0 added.
            let sectionFilename = CSVImportService.sectionFilename(forHeaderText: text)
                ?? CSVImportService.normalizedSectionFilename(filename)
            guard let counts = importRows(rows, filename: sectionFilename, state: &state) else {
                failedLines.append("\(filename): skipped — unknown filename.")
                continue
            }
            if counts.inserted > 0 || counts.updated > 0 {
                didChange = true
            }
            lines.append("\(filename): \(counts.inserted) added, \(counts.updated) updated, \(counts.skipped) skipped.")
            // Patch 700: a skip the importer can explain
            // says why, under its file.
            for reason in counts.skipReasons {
                lines.append("  \(reason)")
            }
            // Patch 304.5: a 0/0/0 result always says why,
            // in plain English — never a bare zero.
            if counts.inserted == 0, counts.updated == 0, counts.skipped == 0 {
                lines.append(Self.zeroImportReason(
                    filename: filename, bytes: fileBytes,
                    rowsRead: rows.count, text: text))
            }
        }
        // Patch 304.8: no review gate — save directly.
        // The checked save runs first; the prepared
        // UserDefaults / daily check-in merges apply only
        // after it succeeds (Patch 206 F183 / Patch 275).
        // A failed save rolls everything back and reports
        // the failure; autosave is restored on every path.
        let defaultsChanged = state.pendingDefaults.contains {
            $0.counts.inserted > 0 || $0.counts.updated > 0
        } || state.pendingDailyCheckIns.contains {
            $0.counts.inserted > 0 || $0.counts.updated > 0
        }
        let allLines = lines + failedLines
        if didChange || defaultsChanged {
            modelContext.autosaveEnabled = true
            var saveError: Error?
            if didChange {
                do {
                    try modelContext.save()
                } catch {
                    modelContext.rollback()
                    saveError = error
                }
            }
            if saveError == nil {
                for defaults in state.pendingDefaults { defaults.apply() }
                for daily in state.pendingDailyCheckIns { daily.apply() }
                // Patch 514: imported reminder settings take
                // effect now, not at next foreground — and
                // importing "off" cancels the pending
                // reminder instead of leaving it firing.
                // No permission prompt during import: an
                // imported "on" schedules only if permission
                // was already granted (the Dashboard toggle
                // remains the prompting path), matching
                // reassertFromStoredValues.
                if state.importedReminderSettings {
                    let defaults = UserDefaults.standard
                    if defaults.bool(forKey: "platon.weighInReminderEnabled") {
                        let minutes = (defaults.object(forKey: "platon.weighInReminderMinutes") as? Int) ?? 420
                        Task { await WeighInReminderService.sync(
                            enabled: true, minutes: minutes,
                            requestPermissionIfNeeded: false) }
                    } else {
                        WeighInReminderService.cancelReminder()
                    }
                }
                // Patch 514: counts reflect the import.
                refreshRowCounts()
                importSummaryText = allLines.joined(separator: "\n")
                showImportSummary = true
            } else if let saveError {
                importErrorText = "The import could not be saved (\(saveError.localizedDescription)). Nothing was saved — try importing again."
                showImportError = true
            }
        } else if lines.isEmpty {
            modelContext.rollback()
            modelContext.autosaveEnabled = true
            importErrorText = allLines.isEmpty
                ? "No files were selected."
                : allLines.joined(separator: "\n")
            showImportError = true
        } else {
            modelContext.rollback()
            modelContext.autosaveEnabled = true
            importSummaryText = allLines.joined(separator: "\n")
            showImportSummary = true
        }
    }
}

/// Patch 122: the SwiftUI `.sheet` + `ActivityView`
/// representable presentation is gone (see
/// `presentShareSheet` for the evidence chain).

/// Patch 525: one export share hand-off from ExportView
/// to MainTabView's root-level share host. Internal (not
/// private) because MainTabView reads it across files;
/// same module, no other callers. `onComplete` is called
/// once, after the share sheet and the host cover have
/// both dismissed; ExportView hops to the main actor
/// inside it, as the old completion handler did.
struct ExportShareItem: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ExportActivityView: UIViewControllerRepresentable {
    let urls: [URL]
    let onComplete: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.setValue("Platón export", forKey: "subject")
        controller.completionWithItemsHandler = { _, completed, _, error in
            onComplete(completed && error == nil)
            dismiss()
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

final class ExportShareRequest {
    enum Outcome {
        /// The sheet dismissed; `completed` is true only
        /// for a completed share with no error (Patch
        /// 206 W6-17 semantics, folded in by the host).
        case finished(completed: Bool)
        /// The sheet could not be presented at all.
        case failedToPresent
        /// Patch 691: Cancel tapped before sheet confirmed up.
        case cancelled
    }

    let urls: [URL]
    /// Patch 572: the share sheet's subject (Mail/Messages).
    let subject: String
    let onComplete: (Outcome) -> Void
    private(set) var isCancelled = false
    func cancel() { isCancelled = true }

    init(urls: [URL], subject: String = "Platón export", onComplete: @escaping (Outcome) -> Void) {
        self.urls = urls
        self.subject = subject
        self.onComplete = onComplete
    }
}
