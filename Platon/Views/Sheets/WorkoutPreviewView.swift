import SwiftUI
import SwiftData

/// Workout preview (Patch 68) — the native counterpart of the
/// reference workout-detail sheet (`woSheet`: v.126
/// `openWorkout` / `renderWoBody`, L36691–36760). The ONLY
/// surface that shows the day-level Target Muscles percentage
/// rows (user decision, Nov 30, 2026): never on schedule
/// cards, never during the live workout.
///
/// Layout/composition follow the user's preview screenshots;
/// every MEASUREMENT comes from the v.126 code via the
/// Platón tokens (16px scale, Liquid Glass). Where the
/// screenshots and the code disagree, the code wins — the
/// conflicts are flagged in the Patch 68 fix log.
///
/// Pushed page on the tab's single NavigationStack (the
/// pushed-page architecture): the custom `.wo-head` header
/// replaces the system bar (toolbar hidden), and the
/// exercise-detail destination pushes from here. The plan is
/// re-derived by the parent on every evaluation, so
/// day-editor saves refresh this view (no stale snapshots).
struct WorkoutPreviewView: View {
    var plan: WeekDayPlan
    var session: WorkoutSession?
    var onStart: () -> Void
    var onEdit: () -> Void
    var onOpenLibrary: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var detailEntry: ExerciseEntry?
    @State private var showWarmup = false

    // MARK: - Derived data

    private var isCompleted: Bool { session != nil }

    private var displayName: String {
        let name = session?.workoutName ?? plan.workoutName
        return name.isEmpty ? "Workout" : name
    }

    /// `woEyebrowFor` (v.126 L36700–36705): today's / tomorrow's /
    /// completed-with-date / plain date. Rest days bypass the
    /// helper and read the plain date string (unreachable here:
    /// the preview never opens for a rest day, but the branch
    /// is kept for parity).
    private var eyebrowText: String {
        let calendar = Calendar.current
        let dateStr = "\(plan.date.formatted(.dateTime.weekday(.abbreviated))), \(plan.date.formatted(.dateTime.month(.abbreviated).day()))"
        if plan.isRest { return dateStr }
        if calendar.isDateInToday(plan.date) { return "Today's Workout" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()),
           calendar.isDate(plan.date, inSameDayAs: tomorrow) {
            return "Tomorrow's Workout"
        }
        if isCompleted { return "Completed · \(dateStr)" }
        return dateStr
    }

    /// Exercise ids the Target Muscles shares + the warmup check
    /// resolve from: the PROGRAM items only (Patch 84, W-27).
    /// The reference `renderWoBody` (v.126 L36723–36726) uses
    /// `wkItemsStore(d)` program items, and the heading/rows
    /// render only when program items exist — so the preview
    /// must not describe a recorded session when the program
    /// is empty, even if a session exists. The session-first
    /// preference is removed; the counting math in
    /// `dayTargetMuscleShares` is untouched (user-delegated
    /// rule, deliberately different from `wkTargetsFor`,
    /// L36396–36408). Chip name casing (raw vs `.capitalized`)
    /// lives in `DayTargetMuscleChip` (`WorkoutView.swift:5155`)
    /// — another worker's file, not changed here.
    private var sourceExerciseIds: [String] {
        plan.exercises.map(\.exerciseId)
    }

    private var targets: [(name: String, percent: Int, exerciseId: String)] {
        dayTargetMuscleShares(exerciseIds: sourceExerciseIds)
    }

    /// One preview row: the day's exercises as the reference
    /// `renderWoBody` lists them. Program rows carry the
    /// prescribed sets + rep range; session rows carry the
    /// recorded set count + the performed rep spread (the
    /// session stores no prescribed range — flagged).
    private var rows: [PreviewRow] {
        let library = ExerciseLibrary.loadAll()
        if let session, !session.exercises.isEmpty {
            return session.exercises.map { logged in
                let recorded = logged.sets.map(\.reps).filter { $0 > 0 }
                return PreviewRow(
                    exerciseId: logged.exerciseId,
                    name: logged.exerciseName,
                    sets: logged.sets.count,
                    repLower: recorded.min(),
                    repUpper: recorded.max(),
                    isSupersetWithNext: logged.isSupersetWithNext
                )
            }
        }
        return plan.exercises.map { programExercise in
            PreviewRow(
                exerciseId: programExercise.exerciseId,
                name: library.first { $0.id == programExercise.exerciseId }?.name ?? programExercise.exerciseId,
                sets: programExercise.sets,
                repLower: programExercise.repRangeLower,
                repUpper: programExercise.repRangeUpper,
                isSupersetWithNext: false
            )
        }
    }

    /// Consecutive superset-linked rows share one grouped card
    /// (the screenshot composition; the same run-grouping the
    /// live view uses). Program days never link supersets
    /// (`ProgramExercise` carries no link flag), so groups
    /// only form for recorded sessions — flagged.
    private var rowGroups: [[PreviewRow]] {
        var groups: [[PreviewRow]] = []
        var current: [PreviewRow] = []
        for row in rows {
            current.append(row)
            if !row.isSupersetWithNext {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    private var countText: String {
        rows.count == 1 ? "1 exercise" : "\(rows.count) exercises"
    }

    /// The reference sets one label, always "Start Workout"
    /// (v.126 L36712; no done-day variant exists). The
    /// completed-day "View Workout" label follows the user's
    /// preview screenshot instead — flagged.
    private var ctaLabel: String {
        isCompleted ? "View Workout" : "Start Workout"
    }

    // MARK: - Warmup (verbatim v.126 `wo-warm` action)

    /// Lower-body check (v.126 L36766–36768): any item whose
    /// group is Quadriceps / Hamstrings / Glutes & Hips /
    /// Calves. The native bundle's group taxonomy uses the
    /// uppercase keys QUADRICEPS / HAMSTRINGS / GLUTES /
    /// CALVES — the mapping is flagged.
    private var isLowerBodyDay: Bool {
        let library = ExerciseLibrary.loadAll()
        let lowerGroups: Set<String> = ["QUADRICEPS", "HAMSTRINGS", "GLUTES", "CALVES"]
        return sourceExerciseIds.contains { id in
            guard let entry = library.first(where: { $0.id == id }) else { return false }
            return lowerGroups.contains(entry.group)
        }
    }

    private var warmupRows: [(String, String)] {
        isLowerBodyDay ? [
            ("Easy bike or incline walk", "5 min"),
            ("Bodyweight squats", "10 reps"),
            ("Leg swings, front-to-back", "10 each side"),
            ("Ramp-up sets of your first exercise", "2 light sets"),
        ] : [
            ("Easy bike or rower", "5 min"),
            ("Band pull-aparts", "15 reps"),
            ("Arm circles", "10 each way"),
            ("Ramp-up sets of your first exercise", "2 light sets"),
        ]
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    headerView
                        .padding(.top, PlatonLayout.margin)
                    if !targets.isEmpty {
                        DayTargetMusclesRow(targets: targets)
                    }
                    countRow
                    if rows.isEmpty {
                        emptyNote
                    } else {
                        VStack(spacing: PlatonLayout.gapRow) {
                            ForEach(Array(rowGroups.enumerated()), id: \.offset) { _, group in
                                groupCard(group)
                            }
                        }
                    }
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.margin)
            }
            footerView
        }
        .background(PlatonField())
        .background(PlatonField())
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .navigationDestination(isPresented: Binding(
            get: { detailEntry != nil },
            set: { if !$0 { detailEntry = nil } }
        )) {
            if let entry = detailEntry {
                ExerciseDetailView(entry: entry)
            }
        }
        .sheet(isPresented: $showWarmup) { warmupSheet }
    }

    // MARK: - Header (`.wo-head`)

    /// `.wo-head`: flex, align flex-start, gap 10. Back circle
    /// (`.sheet-back`: 36pt circle, card-bg fill per the
    /// governing L2619 surface-2 rule, glass-line border,
    /// 19pt chevron — the same rendering as
    /// `PlatonSheetScaffold`'s back circle; the screenshot's
    /// plain chevron loses to the code value — flagged) +
    /// titles (flex 1, padding-top 2) + bolt (40×40, r12,
    /// link-soft fill, glass-line border, link bolt 20pt,
    /// opens the exercise database). No divider under the
    /// header: v.126 draws none (the screenshot's hairline
    /// loses — flagged).
    private var headerView: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: { dismiss() }) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 36, height: 36)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to schedule")
            VStack(alignment: .leading, spacing: 2) {
                Text(eyebrowText)
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                HStack(alignment: .center, spacing: 6) {
                    Text(displayName)
                        .font(.system(size: PlatonType.title, weight: .bold))
                        .tracking(-0.52)
                        .foregroundStyle(PlatonColor.text)
                    // Edit pencil: screenshot-only chrome (no
                    // v.126 counterpart — flagged). Same
                    // destination as the day editor.
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit workout")
                }
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onOpenLibrary) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(width: 40, height: 40)
                    .background(PlatonColor.linkSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(PlatonColor.glassLine, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open the exercise database")
        }
    }

    // MARK: - Count row (`.wo-count-row`)

    /// `.wo-count-row`: flex, gap 10, margin 26/0/6. The
    /// heading is `.wo-sec` with its margin zeroed by the
    /// row. The `+` button (`.wo-add`: 34pt circle, 21pt
    /// plus) opens the day editor — the native surface where
    /// exercises are added from the database (no standalone
    /// add-to-program flow exists — flagged). The screenshot's
    /// history/clock affordance is OMITTED: no v.126
    /// counterpart and no per-workout history destination
    /// exists — flagged.
    private var countRow: some View {
        HStack(spacing: 10) {
            Text(countText)
                .font(.system(size: PlatonType.title3, weight: .bold))
                .tracking(-0.27)
                .foregroundStyle(PlatonColor.text)
            Spacer()
            Button(action: onEdit) {
                Image(systemName: "plus")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(PlatonColor.text)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add an exercise from the database")
        }
        .padding(.top, 26)
        .padding(.bottom, 6)
    }

    /// `.wo-rest-note` (verbatim copy): muted, body, margin-top
    /// 16. The `+` it names opens the day editor, not the
    /// database directly — flagged.
    private var emptyNote: some View {
        Text("No exercises recorded for this workout yet. Tap + to build it from the exercise database.")
            .font(.system(size: PlatonType.body))
            .foregroundStyle(PlatonColor.muted)
            .padding(.top, 16)
    }

    // MARK: - Exercise rows (`.exrow`)

    /// One `.exrow` card, or one grouped card for a superset
    /// run: surface fill, transparent border, radius 24
    /// (`.radius-row`), padding 9/16, min-height 80, 8pt
    /// stack gap — the editor `.exrow` geometry, mirrored
    /// exactly (padding BEFORE the 80pt frame, so the
    /// min-height includes the padding, as the reference's
    /// global `box-sizing: border-box` dictates). Rows
    /// inside a group share the one card with 8pt between
    /// them (no v.126 grouped-card value exists — flagged).
    private func groupCard(_ group: [PreviewRow]) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            ForEach(group.indices, id: \.self) { index in
                exerciseRow(group[index], isGroupFirst: index == 0, groupSets: group[0].sets)
            }
        }
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow))
    }

    /// Row content: the 60×60 thumb filled EDGE-TO-EDGE
    /// (Patch 84, W-28) — `ExerciseThumbnailView(size: 60)`,
    /// exactly the library `ExRowView` construction
    /// (`WorkoutView.swift:6713+`): the photo fills the tile
    /// with `scaledToFill` + r12 clip (v.126 L1354–1355:
    /// `.exthumb img` 100% cover; `.exthumb:has(img)`
    /// overflows hidden), and the no-photo fallback draws
    /// its own surface-2 tile + line border. The old 48pt
    /// thumbnail centered in a 60×60 tile is removed. Name
    /// (`.exn` 600/16, −0.01em) is a SINGLE line with
    /// ellipsis — the explicit nowrap+ellipsis rule is
    /// `.wk-exn` (L1244); `.exrow .exn` (L1359) carries no
    /// nowrap of its own, and the single-line truncation is
    /// the task-specified translation of it. Subline (`.exs`
    /// muted 14/500 tabular; the sets run semibold in the
    /// text color), faint kebab. The row is a button to the
    /// exercise detail (v.126 `data-ex` behavior); the kebab
    /// is decorative there too — no preview-row menu exists
    /// natively, so none is invented (flagged). The first row
    /// of a superset group carries the screenshot's blue "N
    /// SETS • SUPERSET" label above its name (no v.126 value
    /// — flagged) and its subline drops the sets run, which
    /// the label already carries.
    private func exerciseRow(_ row: PreviewRow, isGroupFirst: Bool, groupSets: Int) -> some View {
        let isSupersetFirst = isGroupFirst && row.isSupersetWithNext
        return Button {
            if let entry = ExerciseLibrary.loadAll().first(where: { $0.id == row.exerciseId }) {
                detailEntry = entry
            }
        } label: {
            HStack(spacing: 13) {
                ExerciseThumbnailView(exerciseId: row.exerciseId, size: 60)
                VStack(alignment: .leading, spacing: 2) {
                    if isSupersetFirst {
                        HStack(spacing: 3) {
                            Text("\(groupSets) SETS • SUPERSET")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .tracking(0.5)
                                .foregroundStyle(PlatonColor.accent)
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(PlatonColor.accent)
                        }
                    }
                    Text(row.name)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .tracking(-0.16)
                        .foregroundStyle(PlatonColor.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    sublineText(for: row, hideSets: isSupersetFirst)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Decorative kebab (v.126: a faint span with no
                // handler; the row tap opens the detail).
                previewKebab
            }
            .padding(.vertical, PlatonLayout.rowPadV)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// `.exs` subline, the editor's `Text`-concatenation form:
    /// the sets run semibold in the text color, the rep range
    /// medium muted. A single rep value prints without a
    /// range dash.
    private func sublineText(for row: PreviewRow, hideSets: Bool) -> Text {
        let repsPart: String? = {
            guard let lower = row.repLower, let upper = row.repUpper else { return nil }
            if lower == upper { return "\(lower) reps" }
            return "\(lower)–\(upper) reps"
        }()
        if hideSets {
            return Text(repsPart ?? "")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        }
        var text = Text("\(row.sets) sets")
            .font(.system(size: PlatonType.sub, weight: .semibold))
            .foregroundStyle(PlatonColor.text)
        if let repsPart {
            text = text + Text(" · \(repsPart)")
                .font(.system(size: PlatonType.sub, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
        }
        return text
    }

    /// The codebase kebab geometry (three 3pt dots, 2.8pt
    /// spacing, faint) — `WkKebabGlyph` is private to
    /// WorkoutView.swift, so the glyph is drawn inline.
    private var previewKebab: some View {
        VStack(spacing: 2.8) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().frame(width: 3, height: 3)
            }
        }
        .frame(width: 20, height: 20)
        .foregroundStyle(PlatonColor.faint)
    }

    // MARK: - Footer (`.wo-actions`)

    /// `.wo-actions`: static footer, border-top 1px line,
    /// sheet background, padding 14/0/4. Explicit footer: the
    /// last child of the root VStack (Patch 71), NOT a bottom
    /// safe-area inset — the nested inset never rendered on a
    /// real iPhone (the tab bar already reserves the bottom safe
    /// area; the same defect hid the Add Beverage create-drink
    /// button). "See Warmup"
    /// (`.wo-warm`: 1.5px link border, link-light text,
    /// 600/16, r99, min-height 52) + Start (shared
    /// `.platonPrimary()`, 52pt — the reference `.wo-start`
    /// is 54pt; the 2pt delta is a shared-component question,
    /// flagged, not a local override). No `.active`/volt
    /// state: v.126 only ever REMOVES the class, never adds
    /// it — the rule is dead code there.
    private var footerView: some View {
        VStack(spacing: 10) {
            Button("See Warmup") { showWarmup = true }
                .font(.system(size: PlatonType.body, weight: .semibold))
                .foregroundStyle(PlatonColor.linkLight)
                .frame(maxWidth: .infinity, minHeight: 52)
                .overlay(
                    RoundedRectangle(cornerRadius: 99)
                        .stroke(PlatonColor.accent, lineWidth: 1.5)
                )
            Button(ctaLabel, action: onStart)
                .platonPrimary()
        }
        .padding(EdgeInsets(top: 14, leading: PlatonLayout.margin, bottom: 4, trailing: PlatonLayout.margin))
        .background(PlatonColor.sheetBg)
        .overlay(alignment: .top) {
            Rectangle().fill(PlatonColor.line).frame(height: 1)
        }
    }

    // MARK: - Warmup sheet (verbatim v.126 `warm-sheet`)

    /// `.sheet-top` chrome via the shared `PlatonSheetScaffold`
    /// (36pt back circle + centred "Warmup" title + spacer).
    /// `.dname` ("Before {name}", title2 20/700, −0.02em,
    /// margin-top 22) + `.dbrand` (verbatim: "About 8 minutes
    /// before your first working set", body 16/500 muted,
    /// margin-top 4) + `.facts` list (margin-top 14; rows
    /// 12pt vertical, border-top 1px line, first row none;
    /// fk muted 500, fv 600 tabular, no wrap).
    private var warmupSheet: some View {
        PlatonSheetScaffold(title: "Warmup", onDismiss: { showWarmup = false }, cancelLabel: nil) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Before \(displayName)")
                    .font(.system(size: PlatonType.title2, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, 22)
                Text("About 8 minutes before your first working set")
                    .font(.system(size: PlatonType.body, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(Array(warmupRows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Rectangle().fill(PlatonColor.line).frame(height: 1)
                        }
                        HStack(spacing: 16) {
                            Text(row.0)
                                .font(.system(size: PlatonType.body, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                            Spacer()
                            Text(row.1)
                                .font(.system(size: PlatonType.body, weight: .semibold))
                                .foregroundStyle(PlatonColor.text)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        .padding(.vertical, 12)
                    }
                }
                .padding(.top, 14)
                Spacer()
            }
            .padding(.horizontal, PlatonLayout.margin)
        }
    }
}

/// One exercise row on the workout preview.
private struct PreviewRow: Identifiable {
    let id = UUID()
    let exerciseId: String
    let name: String
    let sets: Int
    let repLower: Int?
    let repUpper: Int?
    let isSupersetWithNext: Bool
}
